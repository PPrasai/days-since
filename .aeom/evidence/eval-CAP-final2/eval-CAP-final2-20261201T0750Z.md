# Evaluator report: AC-001, AC-023, AC-043 against https://rails.pprasai.io (2026-12-01 ~07:49 UTC)

Actor: evaluator:claude-opus-5-5, fresh context. Read-only: curl, script/live_checks.sh read-only subcommands
(site, freshness, round_trip only read /incidents.json), Playwright browser. No Kit calls, no kit:*/canary:* tasks,
no SSH, no token spend. No secret printed.

Files: incidents.json (07:49:03Z snapshot), board.html + board.headers, live_site.txt, live_freshness.txt,
live_round_trip.txt, AC-001-live-390.png, AC-001-live-1280.png.

## Cross-check of the harness-supplied owner claims
- incidents.json: webhook_round_trip pass ran_at 2026-12-01T07:37:34Z duration_ms 5178 (matches "pass 5178ms";
  owner said "about 07:50", actual run 07:37). milestone_correctness pass 07:44:09Z 1848 ms (matches). All 6 checks
  pass. 5 incidents, all closed (ids 1,5 the two seeds, cause kit, found_while_building true; 2,3,4 cause pending,
  closed by the next pass). Signs kit days 2 ok, ours days 1 ok. All claims consistent.
- Code: src/app/services/canary/checks/webhook_round_trip.rb passes only when a WebhookEvent subscriber.created row
  for the newly created subscriber id, created after the run started, appears within WAIT_SECONDS=120.
  So pass + 5178 ms implies the real Kit delivery was recorded in ~5 s (well within 120 s).

## AC-001 (must, evaluator_browser): PASS (on production)
Steps name localhost + canary:run_all; that would make a Kit write, forbidden here, so the item's given
("seeds loaded and at least one run of every check recorded") was established on production instead, where it holds.
Observed at 390x844 and 1280x900:
- "Days since Kit surprised us" 2 days ok; "Days since we surprised ourselves" 1 day ok (whole numbers).
- Checks: 6 rows = config/app_manifest.yml ids (contract_drift, webhook_round_trip, signature_replay, token_health,
  milestone_correctness, rate_budget), each with result (pass) and UTC time and duration.
- Timeline lists both seed entries ("Kit's token lifetime is not what its docs say", "Kit accepted the same refresh
  token twice"), Cause Kit, "found while building".
- This month: December 2026, Incidents 2, Median time to fix 4 h 20 min, Human minutes 0 min.
- "How this works" section present; footer "Days Since is independent, not made by Kit."
- Console: 0 messages (0 errors, 0 warnings) at both widths. Network: GET / 200, CSS 200, nothing failed.
- No horizontal scroll: scrollWidth == clientWidth at both widths (375/375, 1265/1265).
Low notes (not failing the item): closed pending incidents still say "Cause not yet classified." (D-7);
"cause pending" incidents are counted in "this month" which is per spec.

## AC-043 (must, live): PASS
`bash script/live_checks.sh freshness` at 07:49:05Z: "freshness: OK (every must check ran within 26 h)", exit 0.
Independently: the five must checks ran between 03:00:01Z and 07:44:09Z today. Given "up for at least one night":
nightly schedules ran (contract_drift 03:00, signature_replay 03:20; earlier incidents from 2026-11-30 15:00).

## AC-023 (must, live): NOT MARKED (two clauses unproven)
Proven:
- A real Kit subscriber.created delivery reached production and was recorded within 120 s (pass requires a fresh
  WebhookEvent row for the created subscriber; run took 5.2 s total incl. Kit calls). Source: incidents.json + code
  + owner output (kit POST /v4/subscribers 201).
- "the check SHALL show pass on the board": seen in the browser (webhook_round_trip pass, 07:37 UTC).
- `bash script/live_checks.sh round_trip` (the item's `check`): OK, exit 0. It only reads /incidents.json; it makes
  no Kit write, so the owner need not run anything Kit-writing for it.
Not proven:
- "the request log SHALL show the delivery answered 200 in under 1 s": no evidence. By D-14 live_checks.sh does
  not test it (the script says so). Nothing public records the webhook response time. Needs the owner to read the
  production Rails/proxy log line for POST to the Kit webhook path around 2026-12-01 07:37:3x UTC (expect
  "Completed 200 OK in <1000ms") and paste it (no secrets). Reading it needs SSH, which this evaluator may not use.
- The given says "endpoint 6030 is active". 6030 no longer exists (incident 3: "endpoint 6030 is not listed");
  the passing run used new endpoint 6153 (owner claim; the configured id is not visible publicly). The frozen
  item text names 6030, so the owner should record that 6153 replaces 6030 (change record / note) before or when
  this item is marked.
Once the owner supplies the log line (<1 s, 200) and accepts the 6030->6153 substitution, AC-023 can be marked PASS
--live with this file plus the log excerpt.
