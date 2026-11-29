#!/usr/bin/env bash
# Bring the app up for testing at http://localhost:3000 and return once /up answers.
# Same image and mounts as ./rd, but detached and named ds-dev so it can be stopped:
#   docker rm -f ds-dev
# Solid Queue runs inside Puma in development once Slice 0 gives it a dev queue database (SPEC §5.4).
set -euo pipefail
cd "$(dirname "$0")/.."

docker rm -f ds-dev >/dev/null 2>&1 || true
MSYS_NO_PATHCONV=1 docker run -d --name ds-dev \
  -v "$(pwd -W 2>/dev/null || pwd)/src:/app" \
  -v "$(pwd -W 2>/dev/null || pwd)/fixtures:/fixtures:ro" \
  -v ds-bundle:/usr/local/bundle \
  -v "$HOME/.certs/norton-root.pem:/usr/local/share/ca-certificates/norton.crt:ro" \
  --env-file .env -p 3000:3000 -w /app ruby:3.4 \
  bash -c 'update-ca-certificates >/dev/null 2>&1; export SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt
           rm -f tmp/pids/server.pid   # a killed container leaves it behind, and pid 1 is always alive in a fresh one
           bundle install --quiet && bin/rails db:prepare && bin/rails db:seed && exec bin/rails server -b 0.0.0.0 -p 3000' \
  >/dev/null

for _ in $(seq 1 90); do
  if curl -fs -o /dev/null http://localhost:3000/up; then
    echo "OK: app up at http://localhost:3000"
    exit 0
  fi
  if [ "$(docker inspect -f '{{.State.Running}}' ds-dev 2>/dev/null)" != "true" ]; then
    echo "FAIL: ds-dev exited. Last logs:" >&2
    docker logs --tail 40 ds-dev >&2
    exit 1
  fi
  sleep 2
done
echo "FAIL: /up did not answer within 180 s. Last logs:" >&2
docker logs --tail 40 ds-dev >&2
exit 1
