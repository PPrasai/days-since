#!/usr/bin/env bash
# Live checks against a running app and the real Kit. Each subcommand exits non-zero on failure.
#   bash script/live_checks.sh site         # GET / and /up on PUBLIC_BASE_URL (default: production, https://rails.pprasai.io)
#   PUBLIC_BASE_URL=http://localhost:3000 bash script/live_checks.sh site   # against the local dev server
#   bash script/live_checks.sh freshness    # every must-priority check ran within 26 h (reads $base/incidents.json)
#   bash script/live_checks.sh round_trip   # webhook_round_trip passed within 26 h (reads $base/incidents.json)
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

# Runs Python 3 on this machine: python3 where it works, else python. There is no jq here.
py() {
  if python3 -c '' >/dev/null 2>&1; then python3 "$@"; else python "$@"; fi
}

# Reads /incidents.json on stdin. Prints the ids of must checks that never ran or ran more than 26 h ago, one per line.
STALE_MUST='
import json, sys
from datetime import datetime, timedelta, timezone
board = json.load(sys.stdin)
limit = datetime.now(timezone.utc) - timedelta(hours=26)
for check in board["checks"]:
    if check["priority"] != "must":
        continue
    ran = check["ran_at"]
    if ran is None or datetime.fromisoformat(ran.replace("Z", "+00:00")) < limit:
        print(check["id"])
'

# Reads /incidents.json on stdin. Prints "ok" when webhook_round_trip passed within 26 h, else the reason.
ROUND_TRIP_STATE='
import json, sys
from datetime import datetime, timedelta, timezone
board = json.load(sys.stdin)
row = next((c for c in board["checks"] if c["id"] == "webhook_round_trip"), None)
limit = datetime.now(timezone.utc) - timedelta(hours=26)
if row is None:
    print("webhook_round_trip is not on the board")
elif row["status"] != "pass":
    print("webhook_round_trip status is " + row["status"])
elif row["ran_at"] is None or datetime.fromisoformat(row["ran_at"].replace("Z", "+00:00")) < limit:
    print("webhook_round_trip last ran at " + str(row["ran_at"]) + ", more than 26 h ago")
else:
    print("ok")
'

# AC-043: every check with priority must has run in the last 26 hours.
freshness() {
  local body stale
  echo "freshness: checking $base/incidents.json"
  body=$(curl -fsS --max-time 15 "$base/incidents.json") || { echo "freshness: GET $base/incidents.json failed" >&2; return 1; }
  stale=$(py -c "$STALE_MUST" <<<"$body") || { echo "freshness: could not read the JSON" >&2; return 1; }
  if [ -n "$stale" ]; then
    echo "freshness: stale or never run: $(paste -sd' ' <<<"$stale")" >&2
    return 1
  fi
  echo "freshness: OK (every must check ran within 26 h)"
}

# AC-023: the webhook round trip passed in the last 26 hours. The clause "answered 200 in under 1 s" is not checked
# here: the owner reads it in the request log (decision D-14).
round_trip() {
  local body state
  echo "round_trip: checking $base/incidents.json"
  body=$(curl -fsS --max-time 15 "$base/incidents.json") || { echo "round_trip: GET $base/incidents.json failed" >&2; return 1; }
  state=$(py -c "$ROUND_TRIP_STATE" <<<"$body") || { echo "round_trip: could not read the JSON" >&2; return 1; }
  if [ "$state" != "ok" ]; then
    echo "round_trip: $state" >&2
    return 1
  fi
  echo "round_trip: OK (webhook_round_trip passed within 26 h)"
  echo "round_trip: the 'answered 200 in under 1 s' clause of AC-023 is read by the owner in the request log"
}

refresh()    { not_built refresh; }
milestone()  { not_built milestone; }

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
