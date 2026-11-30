#!/usr/bin/env bash
# Proves a bare live_checks.sh refresh spends nothing: without LIVE_REFRESH_OK=1 it exits non-zero, says why and
# never reaches ./rd. A fake `rd` that records its call stands in for the real one. Run: bash script/test_live_checks_refresh.sh
set -u
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/script"
cp "$here/live_checks.sh" "$tmp/script/"
printf '#!/usr/bin/env bash\necho called >> "%s/rd_calls"\n' "$tmp" > "$tmp/rd"
fail=0
out=$(env -u LIVE_REFRESH_OK bash "$tmp/script/live_checks.sh" refresh 2>&1); code=$?
[ "$code" -ne 0 ] || { echo "FAIL: refresh without the opt-in exited 0"; fail=1; }
[ ! -e "$tmp/rd_calls" ] || { echo "FAIL: refresh without the opt-in reached rd"; fail=1; }
grep -q "LIVE_REFRESH_OK" <<<"$out" || { echo "FAIL: the refusal does not name LIVE_REFRESH_OK"; fail=1; }
out=$(LIVE_REFRESH_OK=0 bash "$tmp/script/live_checks.sh" refresh 2>&1); code=$?
[ "$code" -ne 0 ] && [ ! -e "$tmp/rd_calls" ] || { echo "FAIL: LIVE_REFRESH_OK=0 is not a refusal"; fail=1; }
LIVE_REFRESH_OK=1 bash "$tmp/script/live_checks.sh" refresh >/dev/null 2>&1
[ -e "$tmp/rd_calls" ] || { echo "FAIL: with the opt-in, refresh never called rd"; fail=1; }
[ "$fail" -eq 0 ] && echo "ok: refresh refuses without LIVE_REFRESH_OK=1"
exit "$fail"
