#!/usr/bin/env bash
# Installed on the VPS as /usr/local/bin/days-since-deploy (root-owned) by bootstrap-vps.sh.
# CI reaches it only through the days-since-ci SSH key:  ssh days-since-ci@<vps> "deploy <commit sha>"
# CI sends its short-lived GITHUB_TOKEN on stdin; it is used for this pull only and never stored.
# Pulls that commit's image, starts it, waits for /up, and rolls back on failure.
set -Eeuo pipefail

dir=/opt/pprasai/projects/days-since
image=ghcr.io/pprasai/days-since
tag="${1:-}"
if [[ ! "$tag" =~ ^[0-9a-f]{40}$ || $# -ne 1 ]]; then
  echo "usage: days-since-deploy <40-character commit sha>" >&2
  exit 2
fi

cd "$dir"
exec 9>"$dir/.deploy.lock"
flock -w 900 9
[[ -f .env ]] || { echo "$dir/.env is missing; create it first (deploy/README.md)" >&2; exit 1; }

prev=$(cat .deployed-tag 2>/dev/null || true)

# Registry login for this run only. The token is the CI job's own GITHUB_TOKEN (expires with the
# job). It is written only to a root-only folder on /run, which is in memory (tmpfs), never to disk,
# and the folder is deleted on exit. Docker's "stored unencrypted" warning refers to that file.
token=""
if [[ ! -t 0 ]]; then IFS= read -r token || true; fi
pull_config="${DOCKER_CONFIG:-$HOME/.docker}"
if [[ -n "$token" ]]; then
  pull_config=$(mktemp -d -p /run days-since-pull.XXXXXX)
  trap 'rm -rf "$pull_config"' EXIT
  if ! out=$(printf '%s' "$token" | DOCKER_CONFIG="$pull_config" docker login ghcr.io -u github-actions --password-stdin 2>&1); then
    echo "$out" >&2
    exit 1
  fi
fi
unset token

echo "Pulling $tag"
DOCKER_CONFIG="$pull_config" docker pull -q "$image:$tag" >/dev/null

# Refuse a compose file that asks for more than this app needs. It comes out of the image, so it is
# checked as data before docker compose ever reads it.
check_compose() {
  local f=$1 bad
  bad=$(grep -nE '^[[:space:]]*(privileged:|cap_add:|pid:|network_mode:[[:space:]]*["'"'"']?host|-[[:space:]]*["'"'"']?(/|\./|\.\./|~))' "$f" || true)
  if [[ -n "$bad" ]]; then
    echo "compose.yaml asks for something not allowed (privileged, cap_add, pid, host network, host bind mount):" >&2
    echo "$bad" >&2
    return 1
  fi
}

# Wait for /up. Returns 0 when it answers, 1 after about 90 seconds.
wait_healthy() {
  local _
  for _ in $(seq 1 45); do
    if curl -fsS -o /dev/null http://127.0.0.1:8003/up; then return 0; fi
    sleep 2
  done
  return 1
}

rollback() {
  trap - ERR
  set +e
  echo "Deploy of $tag failed. Last app logs:" >&2
  DAYS_SINCE_TAG="$tag" docker compose logs --no-color --tail 80 app >&2
  if [[ -n "$prev" && -f compose.prev.yaml ]]; then
    cp compose.prev.yaml compose.yaml
    DAYS_SINCE_TAG="$prev" docker compose up -d --remove-orphans
    if wait_healthy; then
      echo "Rolled back to $prev and it is healthy" >&2
    else
      echo "Rolled back to $prev but /up still does not answer" >&2
    fi
  else
    echo "No previous version to roll back to" >&2
  fi
  exit 1
}

# Take compose.yaml from the image so it always matches the code being deployed.
[[ -f compose.yaml ]] && cp compose.yaml compose.prev.yaml
docker run --rm --entrypoint cat "$image:$tag" /rails/deploy/compose.yaml >compose.yaml.new
if ! check_compose compose.yaml.new; then
  rm -f compose.yaml.new
  exit 1
fi
mv compose.yaml.new compose.yaml

# From here on, any failing command rolls back.
trap rollback ERR
DAYS_SINCE_TAG="$tag" docker compose up -d --remove-orphans

if wait_healthy; then
  trap - ERR
  echo "$tag" >.deployed-tag
  docker image prune -f --filter "until=168h" >/dev/null || true
  echo "Deployed $tag"
  exit 0
fi
rollback
