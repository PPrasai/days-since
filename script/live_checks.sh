#!/usr/bin/env bash
# Live checks against a running app and the real Kit. Each subcommand exits non-zero on failure.
#   bash script/live_checks.sh site         # GET / and /up on PUBLIC_BASE_URL (default: production, https://rails.pprasai.io)
#   PUBLIC_BASE_URL=http://localhost:3000 bash script/live_checks.sh site   # against the local dev server
#   bash script/live_checks.sh              # runs all of them; ends non-zero while any is "not built yet"
# Subcommands whose slice has not landed print "not built yet" and exit 1, so a green run means every check is real.
set -uo pipefail

# The default is production on purpose, so a bare run can never pass against a dev server by accident.
# A local run must say so: PUBLIC_BASE_URL=http://localhost:3000
base="${PUBLIC_BASE_URL:-https://rails.pprasai.io}"
base="${base%/}"

site() {
  local page
  echo "site: checking $base"
  # No -k: a bad certificate must fail the check, not be skipped.
  page=$(curl -fsS --max-time 15 "$base/") || { echo "site: GET $base/ failed" >&2; return 1; }
  grep -q "not made by Kit" <<<"$page" || { echo "site: $base/ is missing the footer text 'not made by Kit'" >&2; return 1; }
  curl -fsS --max-time 15 -o /dev/null "$base/up" || { echo "site: GET $base/up failed" >&2; return 1; }
  echo "site: OK ($base/ has the footer and $base/up answers)"
}

not_built() {
  echo "$1: not built yet" >&2
  return 1
}

refresh()    { not_built refresh; }
round_trip() { not_built round_trip; }
milestone()  { not_built milestone; }
freshness()  { not_built freshness; }

all="site refresh round_trip milestone freshness"
names="${1:-$all}"
failed=0
for name in $names; do
  case "$name" in
    site|refresh|round_trip|milestone|freshness) "$name" || failed=1 ;;
    *) echo "unknown check: $name (use: $all)" >&2; exit 2 ;;
  esac
done
exit "$failed"
