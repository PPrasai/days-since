#!/usr/bin/env bash
# Live checks against a running app and the real Kit. Each subcommand exits non-zero on failure.
#   bash script/live_checks.sh site         # GET / and /up on PUBLIC_BASE_URL (default: production, https://rails.pprasai.io)
#   PUBLIC_BASE_URL=http://localhost:3000 bash script/live_checks.sh site   # against the local dev server
#   bash script/live_checks.sh freshness    # every must-priority check ran within 26 h (reads $base/incidents.json)
#   bash script/live_checks.sh round_trip   # webhook_round_trip passed within 26 h (reads $base/incidents.json)
#   LIVE_REFRESH_OK=1 bash script/live_checks.sh refresh      # AC-014: one REAL refresh of the dev Kit token, then GET /v4/account (spends the token: owner only)
#   LIVE_MILESTONE_OK=1 bash script/live_checks.sh milestone # AC-033: tags the real Canary subscriber in Kit once (owner only)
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

# Reads the key=value lines of kit:refresh_now on stdin. Prints "ok" when the refresh looks right, else the reason.
REFRESH_STATE='
import sys
values = dict(line.strip().split("=", 1) for line in sys.stdin if "=" in line)
try:
    hours = float(values["hours_left"])
    status = values["account_status"]
    reuse = values["refresh_reuse_accepted"]
except (KeyError, ValueError):
    print("the output of kit:refresh_now is missing hours_left, account_status or refresh_reuse_accepted")
    sys.exit(0)
if not 47 <= hours <= 49:
    print("expires_at is " + str(hours) + " hours ahead, expected 47 to 49")
elif status != "200":
    print("GET /v4/account answered " + status + ", expected 200")
elif reuse not in ("true", "false"):
    print("refresh_reuse_accepted is " + reuse + ", expected true or false")
else:
    print("ok")
'

# AC-014: one real refresh of the stored Kit token, then one real GET /v4/account. It SPENDS AND ROTATES the real
# refresh token and runs the reuse probe, so run it by hand and only when the owner agrees (decision D-2). It uses
# the development connection (kit:connect_from_env makes it) through ./rd, and prints no token.
refresh() {
  local root out state
  # A bare run (build.json#checks.live, build_gate --stage done) runs every check, so this one refuses unless the
  # owner opts in on purpose. Nothing is sent and ./rd is not called before this test.
  if [ "${LIVE_REFRESH_OK:-}" != "1" ]; then
    echo "refresh: needs the owner's go (D-2): it spends the real refresh token. Run LIVE_REFRESH_OK=1 bash script/live_checks.sh refresh" >&2
    return 1
  fi
  root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
  echo "refresh: running kit:refresh_now (this spends the real refresh token)"
  out=$(cd "$root" && bash rd bin/rails kit:refresh_now) || { echo "refresh: kit:refresh_now failed" >&2; echo "$out" | grep -v -i 'token' >&2; return 1; }
  state=$(py -c "$REFRESH_STATE" <<<"$out") || { echo "refresh: could not read the output" >&2; return 1; }
  if [ "$state" != "ok" ]; then
    echo "refresh: $state" >&2
    return 1
  fi
  echo "refresh: OK ($(grep -E '^(hours_left|account_status|refresh_reuse_accepted)=' <<<"$out" | paste -sd' '))"
}
milestone() {
  local root out
  # Same rule as refresh: a bare run refuses, sends nothing and never reaches ./rd.
  if [ "${LIVE_MILESTONE_OK:-}" != "1" ]; then
    echo "milestone: needs the owner's go: it tags a real subscriber in Kit. Run LIVE_MILESTONE_OK=1 bash script/live_checks.sh milestone" >&2
    return 1
  fi
  root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
  echo "milestone: running kit:milestone_probe (this tags the real Canary subscriber)"
  out=$(cd "$root" && LIVE_MILESTONE_OK=1 bash rd bin/rails kit:milestone_probe) || { echo "milestone: kit:milestone_probe failed" >&2; echo "$out" | grep -v -i 'token' >&2; return 1; }
  for key in total_count subscriber_id tag_id tagged_at; do
    grep -q "^$key=." <<<"$out" || { echo "milestone: the output has no $key" >&2; return 1; }
  done
  echo "milestone: OK ($(grep -E '^(total_count|tag_id|tagged_at)=' <<<"$out" | paste -sd' '))"
}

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
