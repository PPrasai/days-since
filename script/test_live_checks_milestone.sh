#!/usr/bin/env bash
# Proves a bare live_checks.sh milestone spends nothing: without LIVE_MILESTONE_OK=1 it exits non-zero, says why and
# never reaches ./rd. A fake `rd` that records its call stands in for the real one. Run: bash script/test_live_checks_milestone.sh
set -u
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/script"
cp "$here/live_checks.sh" "$tmp/script/"
printf '#!/usr/bin/env bash\necho called >> "%s/rd_calls"\n' "$tmp" > "$tmp/rd"
fail=0
out=$(env -u LIVE_MILESTONE_OK bash "$tmp/script/live_checks.sh" milestone 2>&1); code=$?
[ "$code" -ne 0 ] || { echo "FAIL: milestone without the opt-in exited 0"; fail=1; }
[ ! -e "$tmp/rd_calls" ] || { echo "FAIL: milestone without the opt-in reached rd"; fail=1; }
grep -q "LIVE_MILESTONE_OK" <<<"$out" || { echo "FAIL: the refusal does not name LIVE_MILESTONE_OK"; fail=1; }
out=$(LIVE_MILESTONE_OK=0 bash "$tmp/script/live_checks.sh" milestone 2>&1); code=$?
[ "$code" -ne 0 ] && [ ! -e "$tmp/rd_calls" ] || { echo "FAIL: LIVE_MILESTONE_OK=0 is not a refusal"; fail=1; }
LIVE_MILESTONE_OK=1 bash "$tmp/script/live_checks.sh" milestone >/dev/null 2>&1
[ -e "$tmp/rd_calls" ] || { echo "FAIL: with the opt-in, milestone never called rd"; fail=1; }
[ "$fail" -eq 0 ] && echo "ok: milestone refuses without LIVE_MILESTONE_OK=1"
exit "$fail"
