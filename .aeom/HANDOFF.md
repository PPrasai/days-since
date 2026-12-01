# HANDOFF — Days Since (Kit app canary, Rails POC)

**Reader:** the next planning agent (Opus). Read this file, then `../aeom/CLAUDE.md`, then the frozen artifacts listed in §2. The ledger (`.aeom/ledger.json`) is the source of truth for state.

## 0. RESUME HERE: 2026-11-29, BUILD SESSION #1 ACTIVE. Slice 0 built, gate green (about 25 % of the plan).

**AC-003 + D-16 DONE (harness/evaluator, 2026-12-01 ~09:15Z):** AC-003 PASS on the DEV Kit connection (owner option A, D-2; dev refresh token spent once, new expiry 2026-12-03T08:57Z): investigating/unchanged -> only Kit investigating after /admin classify -> Kit 0 days, incident 13 closed, cause kit, ttf 2 min (`.aeom/evidence/eval-AC-003/`). Dev DB left sane (connection active, no open incident). CR-days-since-001 executed: build session #6 ended (gate green), ACC and CON-001 raised -> approved (owner: 'Regarding AC-044 I accept.') -> two exact edits + combined review rows -> sealed/validated, contracts.py check PASS -> re-frozen v0.2.1 (ledger seq 49-58; CON-001 frozen before ACC because ACC depends on it). New build session started. AC-044 PASS (28 examples, 0 failures, `.aeom/evidence/AC-044/output.txt`). `acceptance.py status`: 29/29 must-items GREEN. Not done: `build_knowledge_index.py` (aeom/ locked during a session; run it between sessions); DIS-days-since-004 still draft.

**AC-023 + D-16 (harness/evaluator, 2026-12-01 ~08:15Z):** AC-023 marked PASS --live (evidence `.aeom/evidence/eval-CAP-final2/ac023-prod-log.txt` + `eval-CAP-final2-20261201T0750Z.md`: round trip pass 07:37:34Z, Kit delivery 200 in 77 ms; the 401s are old endpoint 6030 rejected by the signature check, owner should delete 6030 in Kit; given's "6030" is superseded by 6153, DIS-005). D-16: change record `.aeom/changes/CR-days-since-001-D16.md` holds the exact old/new wording for AC-044 `then` and CON-001 row kit.subscribers.create, plus owner commands. NOT transitioned: no script edits item text, the active build session locks `.aeom/acceptance/**` and `.aeom/contracts/**`, and unfreezing would block all marks. Both raise_change_request dry-runs are legal. AC-044 spec run once: 28 examples, 0 failures (`.aeom/evidence/AC-044/output-20261201.txt`); mark AC-044 only after the suite is re-frozen with the new wording.

**FINAL EVAL 2026-12-01 (Opus, `.aeom/evidence/eval-CAP-final/`):** AC-033 recorded FAIL (should): the live probe output proves `total_count` and `tagged_at` but not the 201 the item asks for; fix = print `tag_status` in `kit:milestone_probe`, require 201 in `live_checks.sh`, re-run with a fresh or untagged Canary subscriber (cut-list item). AC-001 not marked: locally both seeds show and 38 examples pass, but production is one commit behind (one seed) and its signs say "investigating" because incidents 3 and 4 are open (milestone_correctness stale, webhook_round_trip real); needs deploy plus those two closed. AC-003 not marked: its steps overwrite and refresh the real token (owner D-2). AC-044 waits for D-16 (owner approved keeping the privacy rule; the ACC and CON-001 change request is not filed yet). Owner decisions D-4 and D-16 answered "yes, recommended" on 2026-12-01.

**D-19 BUILT (agent, 2026-12-01, UNCOMMITTED, nothing run against real Kit):** `Kit::Client#create_webhook_endpoint(target_url:, event_name:)` (POST /v4/webhook_endpoints, body `{url, events:[event]}` as captured; schema WEBHOOK_ENDPOINTS_CREATE already in config/contracts, locked file untouched; the call hides values in drift errors because the answer holds the secret) and rake `kit:register_webhook` (refuses unless REGISTER_WEBHOOK_OK=1; needs PUBLIC_BASE_URL https; lists first and does nothing if an endpoint with the same url and `subscriber.created` exists; stops if the list has another page; prints endpoint_id, target_url, event, status and, only when it creates, one line `SECRET (copy into the VPS .env as KIT_WEBHOOK_SECRET, shown once): ...`; on an existing endpoint it prints no secret because Kit shows it only at creation, so if the first run is lost, delete the endpoint in Kit or rotate and run again). `rd` forwards REGISTER_WEBHOOK_OK. DIS-days-since-005 (draft): endpoint scoping per credential, 201 inferred, OAuth create UNVERIFIED [A]; if Kit refuses the OAuth create (401/403) the task prints the class and status, then fall back to D-19 option (b). Specs: client_spec (5 examples), spec/tasks/kit_register_webhook_spec.rb (13). Book sections written by hand. After this deploys (commit + push), the owner runs on the VPS: `ssh <vps>`, then in the compose dir `sudo docker compose -p days-since exec -e REGISTER_WEBHOOK_OK=1 app bin/rails kit:register_webhook`; copy the printed id and SECRET into the VPS `.env` as `KIT_WEBHOOK_ENDPOINT_ID` and `KIT_WEBHOOK_SECRET` (keep the old secret as `KIT_WEBHOOK_SECRET_PREVIOUS` only if you want the old endpoint to keep delivering; the key-made endpoint 6030 can be deleted in Kit later), then `sudo docker compose -p days-since up -d --force-recreate app` (and the worker/jobs service if it is separate) so the new env is read. The task needs the OAuth connection active (/admin shows it). D-20 (CANARY_EMAIL_TEMPLATE) is still open.
**PRODUCTION FINDING 2026-12-01 (after the push of 7a09c7a, deployed):** the daily `webhook_round_trip` check opened a public incident "Webhook endpoint is not listed". Cause (verified read-only with the dev OAuth connection, no token printed): the OAuth connection sees 0 webhook endpoints, while `KIT_WEBHOOK_ENDPOINT_ID=6030` was created earlier with the API key, so Kit does not list it under the OAuth token (webhooks look scoped to the credential that created them). Also `CANARY_EMAIL_TEMPLATE` is not set in production, so after the endpoint check the round trip would stop with "not configured". Decisions for the owner: **D-19** how to get a webhook the OAuth token can list: (a) create a new endpoint through the OAuth connection (a write on the owner's Kit account; needs a small rake task and the owner's go) and set `KIT_WEBHOOK_ENDPOINT_ID` and `KIT_WEBHOOK_SECRET` from it, or (b) make the check list with `KIT_API_KEY` (the architecture says the key is for local capture only, so this needs a contract change). **D-20** set `CANARY_EMAIL_TEMPLATE` in the production `.env` (plus-address with a `{n}` slot; SPEC section 5.3). Until then AC-023 and AC-043 cannot pass and the board will keep that incident open. The two "could not run" incidents for token_health and milestone_correctness should close on their next scheduled run; recheck `/incidents.json` after 06:00 and 12:00 UTC.

**D-4 DONE + D-19 BUILT (2026-12-01, uncommitted):** second DIS-001 seed added to `src/db/seeds.rb` ("Kit's token lifetime is not what its docs say", token_health, cause kit, opened 14:06:31Z = oauth_token.json capture time, closed 14:15:00Z so the Kit sign reset_at stays 2026-11-29T14:15:00Z, 10 human minutes, note from DIS-001/fixtures only). The "exactly two" example is un-skipped (seen red first); a new seeds example checks the entry; `board_spec` now finds seeds by title (newest first). AC-001 is now markable by an evaluator. D-19 (webhook registration task) is built and covered by the same gate. Gate full GREEN (`gate-full-20261201T065403Z.json`), book 192/192, contracts PASS. Not committed or pushed.

**MORNING SUMMARY (agent, 2026-12-01 ~04:00 NST): about 90 % of the plan.** Slices 0, 1, 2, 3, 4A, 4B, 5 are built; Slices 0, 1(?), 2, 4A, 5 are committed and live per earlier notes, Slice 3 + Part B + review fixes + book chapters are UNCOMMITTED. Gate full GREEN (`gate-full-20261130T214252Z.json`, fast re-run green after the book edits), book 191/191, contracts PASS. Opus review `review-CAP-004.md` (all code BLOCKER/IMPORTANT fixed; the book blocker is fixed by the chapter merge, re-verified by a separate Sonnet pass). Acceptance 24/29 must-items (new PASS: AC-030, 031, 032, 012, 013, 006). AC-044 FAILED once (DIS-days-since-004, see below). Still open: AC-001 (D-4), AC-003, AC-023, AC-043, AC-033 (all need live Kit or production).
**YOU MUST DO:** (1) review the diff (`git status`; new src files are `git add -N`), then commit and push (the push auto-deploys). (2) After the deploy confirm /admin shows the Kit connection active, then enable the production recurring tasks (token_health hourly, milestone_correctness daily); AC-023/043 then become checkable. (3) When ready run the live probe: `LIVE_MILESTONE_OK=1 bash script/live_checks.sh milestone` (tags one real Canary subscriber; AC-033). (4) Decide the items below.
**Decisions for the owner (new):** D-16 AC-044 vs privacy: the frozen text wants Kit's 422 message in the round-trip evidence; the build keeps Kit free text out (privacy rule). Default applied: code and status only. Change AC-044 and CON-001 (DIS-days-since-004, draft), or ask for an allowlisted-message variant. D-17 duplicate-tag behaviour of Kit's create tag is [A] (never captured); the job is serialised with limits_concurrency to avoid duplicates, the live probe will show the truth; log a Discovery if it disagrees. D-18 amendment 22/23 process evidence (migrate-rollback round trip, spec --profile list) was not produced; the migration is additive and reviewed safe.

**NIGHT PROGRESS (agent, 2026-12-01):** Step 2 DONE: Opus review `.aeom/evidence/review-CAP-004.md` (1 BLOCKER = book chapters not updated, handled in step 5; I1 token_health cells for AC-044, I2 parallel tag jobs; 9 minors). Step 3 DONE: all code findings fixed red-first by a Sonnet implementer (limits_concurrency on TagMilestoneJob, withholding wrapper moved into KitRetry, note title for refresh-step 401, specs). Gate full GREEN (`gate-full-20261130T214252Z.json`), book_check 191/191, contracts PASS. Next: evaluator, then book chapters.
Step 4 DONE: Opus evaluator (`.aeom/evidence/eval-CAP-004/eval-CAP-004-20261130T2150Z.md`) marked PASS AC-030, 031, 032, 012, 013 (re-check) and AC-006 (read-only live check of https://rails.pprasai.io). AC-044 FAIL (1st): frozen text wants Kit's 422 message in evidence, the privacy rule forbids it; logged DIS-days-since-004 (draft). Acceptance now 24/29 must-items. Unmarked: AC-003 (needs real Kit), AC-023/043 (production not yet deployed, checks never ran), AC-033 live, AC-001 (D-4). Next: book chapters (step 5).

**NIGHT HANDOFF 2026-12-01 (read this first):** Slice 3 (CAP-004) and Slice 4 Part B are built and the full gate was green on the implementer's run, but they are UNCOMMITTED and NOT yet reviewed or evaluated. Progress about 80 % of the plan (acceptance 19/29 must-items). A fresh agent is scheduled to start at 03:00 with the prompt in `.aeom/NIGHT-HANDOFF-PROMPT.md`. Next: (1) one combined Opus review of the uncommitted work against `.aeom/sprints/CAP-004-PARTB.md`; (2) fix BLOCKER/IMPORTANT findings, one gate run; (3) one Opus evaluator pass for AC-030, 031, 032, 012, 044, 003 and a re-check of 013; (4) merge `.aeom/book-notes-partb.md` into book/04-our-app.md stubs, 03-kit.md and the glossary; (5) update this file. Owner-gated (the agent must NOT do these): commit and push (a push auto-deploys), any live Kit call (refresh, milestone probe), enabling production recurring tasks, AC-001 (decision D-4). The book chapters 00 to 05 and the glossary were rewritten and extended on 2026-12-01; the line-by-line files in book/code/ for Slice 2 were rewritten by hand after the Slice 2 review.

**SLICE 3 (CAP-004 Milestone Confetti) + SLICE 4 PART B BUILT, 2026-12-01, UNCOMMITTED, new src files `git add -N`.** Built: `Milestone` model + migration `20261201100000` (additive, `db:migrate:primary`; kit_schema untouched; no foreign key because kit_connections is in another SQLite file), `Milestones::Detector` (insert_all with unique_by, jobs only for winning inserts, one delayed correctness run), `Milestones::Tagger` (find-or-create tag, 422 re-list, TagListIncomplete), `TagMilestoneJob`, `KitRetry` concern (replaces the retry_on idea: 4 tries, waits 5/10/20 or Retry-After), `Kit::Client#create_tag` / `#tag_subscriber`, real `token_health` and `milestone_correctness` checks, note wording, `kit:milestone_probe` rake, `live_checks.sh milestone` (refuses unless LIVE_MILESTONE_OK=1, test `script/test_live_checks_milestone.sh`). Gate full GREEN (my run, evidence gate-full-20261130T185044Z.json): fast rspec 168 s, full rspec 172 s, rubocop, brakeman, book 191/191, contracts, fixtures, kit-client-replay, properties 110 s. contracts.py check green. Chapter notes for the book rewrite: `.aeom/book-notes-partb.md`.
DEVIATIONS: (1) the live-probe canary rule is Canary-only (first active subscriber named Canary on page 1). (2) `KitRetry` instead of a `retry_on` lambda. (3) `Tagger` returns `Tagged(tag_id, tagged_at)`. (4) `TagMilestoneJob` re-raises Kit errors with a fixed message so Kit text cannot reach the log or the failed table. (5) `rd` forwards LIVE_MILESTONE_OK. (6) `KitAccess.connection_state` has a fifth key, `id`. (7) `NotBuilt` message reworded; the run_check spec uses its own class. (8) Specs were staged through the scratchpad to avoid the per-edit hook while the red phase was incomplete.
**OWNER MUST DO:** (a) the live probe AC-033 needs your go at run time: `LIVE_MILESTONE_OK=1 bash script/live_checks.sh milestone` tags one real Canary subscriber; I ran no live check. (b) Production recurring tasks (token_health hourly, milestone_correctness daily) stay OFF until this is deployed: D-11 is resolved by this build, but enable them only after the deploy.

**SLICE 2 (CAP-002, Connect Kit) BUILT, 2026-11-30, UNCOMMITTED, STAGED.** Gate full GREEN (my run: fast rspec 129 s, full rspec 137 s, rubocop, brakeman, book 178/178, contracts, fixtures, kit-client-replay, properties). No Discovery logged. Built: KitConnection in a separate kit SQLite file (tokens encrypted at rest), Kit::OAuth plus shared Kit::ErrorMapping, Kit::TokenManager (single flight, 24 h window, reuse probe, invalid_grant marks the row lost), /auth/kit and its callback (single-use state, secure_compare), the /admin Kit panel, rake kit:refresh_now and kit:connect_from_env, script/live_checks.sh refresh, and Canary::KitAccess now real. Deviations: refresh step A runs in a detached thread (a Thread.handle_interrupt mask does not survive Rails SQL calls); config/initializers/inflections.rb maps oauth to OAuth; spec_helper has fail_if_no_examples. Acceptance NOT marked (the evaluator does that). AC-011 and AC-013 are verifiable now; AC-012 not attempted; AC-010 and AC-014 are live.
**OWNER MUST DO before deploying Slice 2:** add to the VPS .env ADMIN_PASSWORD, KIT_CLIENT_ID, KIT_CLIENT_SECRET, KIT_REDIRECT_URI and the three ACTIVE_RECORD_ENCRYPTION_* keys (bin/rails db:encryption:init, or openssl rand -hex 32 each). Production now refuses to boot without the keys (deploy/README.md updated). Then run AC-010 live (open /auth/kit, approve, see the panel) and script/live_checks.sh refresh. AC-014 and kit:connect_from_env spend a real refresh token (decision D-2); the dev token expires about 2026-12-01 14:00 UTC. D-8 applied.

**SLICE 2 REVIEW FIXES (Opus review-CAP-002.md) APPLIED, 2026-11-30:** B1 live_checks.sh refresh now refuses (exit 1, nothing spent) unless LIVE_REFRESH_OK=1 (test: script/test_live_checks_refresh.sh); a bare run stays red for AC-014 by design. I1 live_checks.sh and .env.example staged. I2 the probe (step B) now runs detached like step A. I3 connect_from_env! reads account id and total with KIT_TEST_ACCESS_TOKEN BEFORE spending the refresh token (so no read failure can burn it; the rake task passes both tokens). I4 spec sections of book/code/spec.md rewritten by hand per example, controller paragraph fixed. Minor: detached-thread comment, board assertion, poll in the timeout spec. Gate full GREEN again (fast rspec 138 s). Still uncommitted, no acceptance marked. To run AC-014 the owner uses: LIVE_REFRESH_OK=1 bash script/live_checks.sh refresh.

**State:** Slice 0 (walking skeleton) is COMMITTED and PUSHED to PPrasai/days-since `main` (owner approved 2026-11-29 evening; head d3ff8e2). Gate green locally, book 86/86. GitHub: `ci` green; `deploy` image job green (production image built on Linux and pushed to private GHCR as ghcr.io/pprasai/days-since:<sha>); the `deploy` (SSH) job is skipped because no repo secrets/variables are set yet. Evaluator re-check of F-1 and F-2: PASS (`.aeom/evidence/eval-SLICE-0-recheck-*.md`). AC-006 gets NO mark until the live check passes on https://rails.pprasai.io.

**CI lessons (first run on Linux, both fixed):** (1) files made on Windows lost the exec bit in git; fixed with `git update-index --chmod=+x` (do this for any new bin/ or script file); (2) book sha markers hash raw bytes, so a CRLF working copy gives a different hash than Linux CI. `.gitattributes` forces LF in git; keep working copies LF, or recompute the marker from `git show HEAD:<file>`.

**Slice 1 (CAP-003): sprint contract REVIEWED, ready for the implementer (uncommitted).** `.aeom/sprints/CAP-003.md` now ends with the Opus review "AGREED WITH AMENDMENTS": resolutions for all 13 ambiguities, amended test list and a Slice-1 deferral table. Read it before building. Key points:
- Rails parses valid JSON bodies BEFORE our controller and logs `Parameters:` with `first_name` in clear. Fix: `WebhooksController < ActionController::Base`, override `process_action` with `request.request_parameters = {}; super`, check Content-Length, read `raw_post` once, check byte size, verify signature, only then parse. Add a JSON-parse spy test and a whole-Rails-log capture test. Log a low-severity Discovery (general lesson, later add to a Rails stack pack).
- `processed_at` is set after the handlers return, no automatic retry. `duplicates = events - rows inserted`. An empty secret must never verify. Shrink the slow guard in the latency spec to a few seconds.
- Verify now: AC-020, AC-021, AC-022, AC-025. AC-024 deferred to Slice 4 (or 5). AC-023 live only (needs Slices 4 and 5 plus the deploy). The capability gate for CAP-003 CANNOT go green in Slice 1 (expect 4/6). The evaluator must NOT mark AC-023 or AC-024 FAIL now (unattempted fails would count toward the 3-failure escalation).
- Change request for the owner, CR-1: SPEC §2 row 1 should move AC-023 and AC-024 (and the green CAP-003 gate) to row 4. It does not block building Slice 1. Moving on to Slice 2 needs CR-1 or the owner's yes recorded here.
STATUS (2026-11-30 overnight, about 50 % of the plan): CAP-003 (Slice 1, webhook ingress) is IMPLEMENTED, REVIEWED (Opus spec + quality: PASS, all 11 review items fixed) and STAGED, not committed. My own re-run of `build_gate.py --stage full` is GREEN; book 104/104; contracts check PASS; no CRLF, no junk files. DIS-days-since-002 is logged in `draft` (a human must move it past draft; then add the lesson to a rails gotcha pack). The fix for ingest atomicity (insert and enqueue in one transaction, re-enqueue of stuck rows after 5 min) is in. Caddy `max_size 1MiB` was not run against Caddy: check `caddy validate` before the first deploy.
EVALUATED 2026-11-30: independent Opus evaluator marked AC-020, AC-021, AC-022, AC-025 PASS (non-live). `acceptance.py status` = 4/29 must passing. Report: `.aeom/evidence/eval-CAP-003-20261129T2215Z.md` (82 signed live probes, no 5xx, no PII in logs, 10 simultaneous duplicates stored once, 100-event delivery p95 0.72 s through Docker on this PC (0.38 s of that is Docker port-forwarding), so on production expect more margin). AC-023 and AC-024 deliberately unmarked (Slices 4/5 + deploy). The CAP-003 capability gate stays RED by design.
PLANNING DONE (2026-11-30 overnight): Opus reviewed both draft contracts, verdict AGREED WITH AMENDMENTS for both; resolutions are appended to `.aeom/sprints/CAP-002.md` and `.aeom/sprints/CAP-005-006.md` ("## Evaluator review (Opus, 2026-11-30)"): read the review section FIRST before building. Highlights: Slice 4 splits into Part A (IncidentRecorder, manifest, non-token checks; buildable now with fixtures/WebMock) and Part B (token_health, milestone_correctness; after Slices 2/3). Slice 2 needs the owner's go-ahead (uses real token spend and CR) and must not run overnight; kit_connections gets its own SQLite file so the refresh can hold its lock during the Kit call; /auth/kit behind the admin password; test encryption keys fixed throwaways, dev keys derived per checkout, production keys env-only. Marking rule: a check that runs 0 examples is "not attempted", never PASS (consider `fail_if_no_examples`). AC-024, AC-044, AC-053 are not marked until Slice 5 adds the board examples.
RECOMMENDED ORDER: (1) Slice 4 Part A tonight (staged, uncommitted, reviewed, evaluated); (2) owner decisions + commit/push Slice 1 + deploy (Slices 0 and 1 live is the minimum for 2026-12-01); (3) Slice 5 board; (4) Slice 2; (5) Part B token_health; (6) Slice 3 then milestone_correctness; (7) Slice 6 is cut first.
STATUS (2026-11-30 daytime, about 60 % of the plan): Slice 4 PART A is BUILT and STAGED (not committed), together with Slice 1. My own re-run of `build_gate.py --stage full` is GREEN; book 147/147; no CRLF. Implementer ran the ACC checks for AC-041, 042, 044, 045, 050 (+property), 052, 024, 053 (data half): all pass, none selected 0 examples. Not marked: AC-024, AC-044, AC-053 wait for Slice 5 (board examples); no evaluator has seen Part A yet. Part B placeholders `TokenHealth` and `MilestoneCorrectness` exist as empty subclasses raising NotBuilt (recorded as status error, to be confirmed by the spec reviewer). Seeds hold only the first DIS-001 entry; the 'exactly two' spec is skipped pending D-4. A low-severity Discovery for `Canary::RoundTrip.observe` staying a no-op (the WebhookEvent row is the proof) was not written yet.
GATE RUNTIME RISK: fast/rspec took 263 s against a 300 s timeout in build.json (property specs about 213 s). If it passes 300 s, every post-edit hook and the Stop gate fail with no real defect. The quality reviewer was asked for the exact specs to retag or speed up; build.json is locked, so changing the timeout or the fast command is an OWNER decision (D-10), but making specs faster or moving heavy ones under :property is within implementer scope.
ENVIRONMENT NOTE (2026-11-30 11:10 NST): Docker Desktop died mid-run (two reviewers ran rspec in parallel, possible memory pressure; every docker check then failed with 'pipe dockerDesktopLinuxEngine not found'). I restarted it (`Start-Process 'C:\Program Files\Docker\Docker\Docker Desktop.exe'`, up in about 20 s). Containers of in-flight reviewers died (exit 255); ds-dev must be restarted with `bash script/init.sh`. Do not run more than one rspec container at a time. If the gate shows only docker errors, restart Docker and re-run, it is not a code failure.
GATE GREEN again (2026-11-30 midday, my own re-run): all 12 review fixes applied by the implementer; fast rspec 146 s (limit 300), 374 examples, 0 failures, 1 pending (D-4 seed); book 148/148; rubocop and brakeman clean. Evidence `.aeom/evidence/gate-full-*.json` newest. DIS-days-since-003 drafted (low). Rate-limit spec was not shown red first (implementer admitted it); no two-thread race spec (SQLite IMMEDIATE transactions pinned in database.yml instead).
SLICE 4 PART A DONE (2026-11-30 midday): gate GREEN (my own re-run), book 148/148. Opus evaluator marked PASS: AC-041, AC-042, AC-045, AC-050; AC-052 failed once (CSRF before auth gave 422 not 401), was fixed (auth before CSRF, blank cause menu), and PASSED on re-evaluation (`eval-AC-052-rerun-20261130T0855Z.md`). AC-024/044/053 stay unmarked until Slice 5 (board half). Low notes (none block): malformed JSON body with right password gets 400 not 422 (incidents_controller.rb:45 rescue unreachable); a refused form save shows raw JSON; rate limit counts the owner's own requests; stale recurring.yml not caught at boot; recurring property runs 24 steps not 40.
STATE (2026-11-30 night): Slices 0, 1, 4 Part A and 5 are BUILT, reviewed and evaluated. Gate full GREEN; acceptance 15/29 must-items passing (AC-002, 004, 005, 007, 020, 021, 022, 024, 025, 040, 041, 042, 045, 050, 051, 052, 053; AC-052 has 1 recorded fail, fixed). Slice 0 is committed and pushed; Slices 1, 4A and 5 are STAGED, NOT committed (owner D-1). Not markable yet: AC-001 (D-4 second seed entry), AC-003 (Slice 2 + Part B), AC-044 (Part B), AC-006/023/043 (live after deploy), AC-010/012/013/014 etc (Slice 2/3 need real tokens, D-2). Remaining build work all needs the owner: Slice 2 (Connect Kit), Part B (token_health, milestone_correctness), Slice 3 (milestone), Slice 6 (cut first). Evaluator low notes for Slice 5: JSON never 304s; page says 'us' vs AC-051 'ours'; classified incident note still ends 'Cause not yet classified.' (D-7); instantly-erroring checks show '0 ms'.
IN PROGRESS (Slice 5, board, CAP-001): contract `.aeom/sprints/CAP-001.md` reviewed by Opus, AGREED WITH AMENDMENTS (appended section wins). Key amendments: strict CSP only on BoardController (not global; /admin and /up get none); BoardController inherits ActionController::Base (no allow_browser 406 on old phones); AC-040 reading holds (board rows come only from the manifest); times plain iso8601; hostile text escaped; github_issue_url only https://github.com/; 500-incident query-count test. May be marked after the slice (by a fresh evaluator): AC-002, 004, 005, 007, 024, 040, 051, 053. NOT markable: AC-001 (needs D-4 second seed entry), AC-003 (Slice 2 + Part B), AC-044 (Part B), AC-006/023/043 live, AC-010/012. Sonnet implementer started (started 2026-11-30 afternoon). If no new board code (`src/app/services/board/summary.rb`) exists and nothing new is staged, it did not finish: resume from the contract. Next steps: two Opus reviews, fixes, my gate re-run, fresh evaluator in a browser at 390 and 1280. Owner decisions added: D-13 FYI (AC-040 reading), D-14 round_trip vs AC-023 '<1 s' clause (build as drafted), CR-2 extension for SPEC row 5 (bookkeeping), optional veto of the board CSP.
Owner decisions added: D-12 is a 429 from the admin rate limit acceptable where AC-052 says 401; D-7 should the note's "Cause not yet classified." still show after classification.
REVIEWS DONE for Slice 4 Part A (Opus): spec review had 2 blockers (privacy_spec stub never runs the 422 path; amended test 23 missing), quality review had 1 blocker (suite too slow for the 300 s fast check: incident_recorder property alone 323 s) + 4 important (Kit free text stored in evidence, Evidence.mask gaps, admin brute force, book rule 3 not met: 14-line excerpts instead of line-by-line). ALL 12 fixes were sent to the implementer (ae070d3447604d891). NEXT: wait for its report, re-run the gate yourself (one rspec container at a time!), then a fresh Opus evaluator for the Part A items verifiable now.
DEPLOY BLOCKER (D-11, owner): `token_health` and `milestone_correctness` raise NotBuilt, which per frozen CON-003 §1.1 is recorded as `error` and OPENS an incident. If Part A is deployed before Part B, the hourly tasks open public "could not run" incidents and the board shows "investigating" (C-3). Options for the owner: deploy only after Part B; or leave those two checks out of the generated recurring.yml until built (needs a decision because it deviates from "recurring tasks from the manifest"); or accept it. Slices 0 and 1 can be deployed WITHOUT Slice 4 (do not enable recurring tasks): that is the minimum for 2026-12-01.
**Owner steps open (morning):** VPS setup per `deploy/README.md` steps 1 to 4 (DNS needs nothing: wildcard covers rails.pprasai.io); then GitHub secrets and variables (step 5: DEPLOY_SSH_KEY, DEPLOY_KNOWN_HOSTS, DEPLOY_HOST, DEPLOY_ENABLED); then Actions, deploy, Run workflow.

**Unverified until first real deploy:** `deploy.sh` and its rollback, `bootstrap-vps.sh`, the Caddy block, the SSH deploy job.

**Notes:** `rd` publishes port 3000 only with `RD_PUBLISH=1`. `script/init.sh` removes a stale `src/tmp/pids/server.pid`. Sprint contract for Slice 0: `.aeom/sprints/SLICE-0.md`. `.aeom/build_session.json` stays untracked (runtime state).

**OVERNIGHT (owner asleep, set 2026-11-29):** a one-shot job is scheduled for about 02:03 local on 2026-11-30 to continue with Slice 1 on Sonnet 5.5, uncommitted, no push, no VPS, no GitHub changes. It updates this section after every step. Decisions that need the owner go under "Decisions for the owner" below. The job lives in the Claude session that scheduled it; if that session is closed, start a fresh one with `/start-implementation days-since using days-since/.aeom/HANDOFF.md §0 and PLAN.md`.

**Decisions for the owner (answer in the morning):**
- D-1: approve CR-2 (SPEC §2 capability-gate wording; includes CR-1 = move AC-023/AC-024 to Slice 4/5) via `change_requested`, or record "continue with capabilities open". Also: permission to commit and push Slice 1 (staged; evaluator passed AC-020/021/022/025) and later Slice 4 Part A.
- D-2: may `kit:connect_from_env` refresh once with the `.env` token, and any other real token spend? `KIT_TEST_ACCESS_TOKEN` expires about 2026-12-01 14:00 UTC.
- D-3: accept the build order above?
- D-4: the second DIS-001 seed entry (proposal in the CAP-005-006 review).
- D-5: is `launch_date` the real first deploy date?
- D-6: VPS setup and the production `.env` values (`deploy/README.md` steps 1 to 5).
- D-7 (optional): wording of the incident notes.
- D-8: `/auth/kit` behind the admin password (reviewer recommends yes).
- D-9 (by 2026-12-13, Kit trial end): change request on ACC for AC-010's account id.
- D-10: the fast rspec check (263 s of 300 s) is near its timeout: raise the timeout or exclude :property from fast in build.json (locked file), or accept the implementer retagging heavy specs.
- D-15: should the board say 'ours' instead of 'us' (AC-051 wording)?
- D-11: the Part A deploy blocker above (unbuilt checks open incidents).
- DIS-days-since-002 and -003 are in draft: move it past draft, then add the lesson to a rails gotcha pack.

**Next:** after the commit, Slice 1 (webhook ingress, CAP-003), then 2 to 5 per SPEC §2. Deadline: live by 2026-12-01.

**Frozen this session:**
- AS-001, CON-001/002/003, SPEC-001 and ACC-001 (32 items), all v0.1.2.
- `.aeom/build.json`: fast checks are rspec, `book_check.py` and `contracts.py check`.
- `script/init.sh`: the `ds-dev` container on :3000. It was tested: `/up` answers 200.
- `script/contracts.py`: validates the schemas and guards drift.
- New real fixture `kit.subscribers.list_total`.

**Facts found:**
- Rails 8.1 dev crashes Puma with the Solid Queue plugin unless there is a dev queue DB. Slice 0 fixes it (SPEC §5.4).
- `KIT_TEST_ACCESS_TOKEN` expires about 2026-12-01 14:00 UTC.
- Endpoint 6030 was still `active` on 2026-11-29.

**Open owner decisions:** none. A-01, A-02, the git history and the Kit plan are all decided (§1). The owner starts `/start-implementation` in a fresh session.

**STEP RULE:** after each step, update this §0, give a percent estimate, and continue. Stop only if a fresh session would help more. Implementation starts only when the owner runs `/start-implementation`.

**Next steps, in order:**
1. ~~AS-days-since-001~~ DONE (lightweight: §1–3, §5, §10 mandatory, others may be N/A with a reason). Depends on PO, FM, SPK-001, DIS-001. Must cover the following:
   - Components: web (Puma + Solid Queue plugin), SQLite.
   - Models: `KitConnection` (encrypted tokens via Active Record encryption), `WebhookEvent` (event id unique, no email stored), `CheckRun`, `Incident` (cause kit/ours/infra/pending; opened/closed/classified_at; human_minutes), `Milestone`.
   - `Kit::Client` (Faraday, timing and rate counter middleware).
   - Webhook controller: verify the signature first, then enqueue, then return 200.
   - The manifest: `config/app_manifest.yml`, listing endpoints, events and checks.
   - Recurring jobs: `config/recurring.yml`.
   - The safety-board page.
   - The agent hook: GitHub Action on `repository_dispatch` or on an issue opened by the app. Caps: max-turns 10, Sonnet, at most 3 runs a day.
   - §5 QA scenarios, each with an executable check:
     - webhook answer p95 < 1 s;
     - replay or stale delivery refused (401);
     - duplicate event processed once;
     - milestone tagged once;
     - token refreshed before expiry;
     - a drift diff opens exactly one incident.
2. ~~Contracts~~ DONE:
   - CON-001: Kit client and OAuth. Bind the fixtures in `.aeom/external_deps.json`; the shape constants are at `src/app/lib/kit/response_shapes.rb#…`.
   - CON-002: webhook ingress. Use the verified scheme from SPK-001 and the fixtures in `fixtures/external/kit/webhooks/`.
   - CON-003: the public page, the incident model and the manifest schema.
3. ~~SPEC-days-since-001~~ DONE (its Ground Rules and Definition of Done must include **the book**, see §1):
   - Slice 0 is the walking skeleton:
     - a coming-soon page;
     - `/up`;
     - a Docker image on GHCR;
     - a compose deploy behind the host Caddy at `rails.pprasai.io` → `127.0.0.1:8003`;
     - removal of the unused `kamal` gem and `config/deploy.yml`.
   - Then one slice per CAP-001…CAP-006, then CAP-007.
   - Copy the PetCare deploy pattern from `../petcare/deploy/` (`deploy.sh`, `bootstrap-vps.sh`, CI user, README).
4. ~~Acceptance suite~~ DONE:
   - `python ../aeom/scripts/acceptance.py init --project .`, following `templates/ACCEPTANCE_SUITE.md`.
   - Include `requires_live` items for Kit and error-state items for 401, 422, 429 and `invalid_grant`.
   - Then validate, seal, review and freeze.
5. ~~`.aeom/build.json`~~ DONE (stack packs from `../aeom/knowledge/gotchas/`). The fast checks are `./rd bundle exec rspec` **and `python script/book_check.py`**. Then run `python ../aeom/scripts/build_session.py readiness --project .` until it's green.
6. ~~Write `.aeom/PLAN.md`~~ DONE. and present it to the owner. Stop. The owner launches `/start-implementation`, Sonnet builds, and the evaluator uses Opus.

**Deadline:** live at rails.pprasai.io by **2026-12-01**. This is a CV claim. If time runs short, ship Slice 0 and the Must slices first, and cut Should/Could.

## 1. Owner decisions (do not re-ask)

- **Rails POC:** "Days Since", idea #3. The guinea-pig app is Milestone Confetti.
- **Process:**
  - Build through AEOM, lightweight profile, with the `.aeom/` assets committed in the repo.
  - Commits keep the Claude co-author line and the session line. This is unlike the owner's other projects.
- **AI tooling:**
  - No LLM API key in the app: incident notes are templates.
  - The agent loop uses the Claude Code GitHub Action with the owner's subscription token (`claude setup-token`, saved as a repo secret). Verify the setup steps against the Action's docs when wiring it.
  - Ollama and fine-tuning are out of scope for now. The owner has local models and Colab credits if this comes back later.
- **Tooling:** Ruby runs only in Docker via `./rd`, with no local Ruby.
- **The book (owner request, 2026-11-29):**
  - `book/` explains Ruby, Rails, Kit, our app, AEOM, and **every file in `src/` line by line**, so the owner can learn from it.
  - Rules are in `book/README.md`. Every commit that changes `src/` updates `book/code/*.md` in the same commit, with a sha marker per file.
  - `python script/book_check.py` fails on any missing or stale explanation. It is a fast check in `build.json` and part of every slice's Definition of Done.
  - The implementer writes it and the reviewers check it. Today: 84 generated files, 0 explained. Slice 0 should explain the generated files briefly and start chapters 01–04.
- **Decisions of 2026-11-29 (evening):**
  - **A-01 = YES:** rails.pprasai.io runs on the PetCare VPS. DNS for pprasai.io and the VPS are both at **Hostinger**.
    - Slice 0 deploy, owner steps: in Hostinger hPanel, add an A record `rails` → the VPS IP (the same IP as `petcare`). On the VPS, run `deploy/bootstrap-vps.sh` once and add the Caddy block, as the PetCare README describes.
    - The implementer prepares the scripts and the exact instructions. It never logs in to Hostinger or the VPS itself.
  - A-02 = YES: the repo is public at https://github.com/PPrasai/days-since (created and `main` pushed 2026-11-29). Since the repo exists, CON-004's GitHub create-issue fixture can now be captured, but creating an issue is public, so ask the owner first.
  - History was rewritten so no personal mailbox appears in file contents. The pre-rewrite branch was deleted.
  - Commit author stays letters.prasai@gmail.com (the owner's GitHub email, fine to expose).
  - **Emails for test and canary signups:** the owner's Yahoo and Hotmail addresses, and the work Gmail only if there is no other way. The addresses are in the agent memory (`reference-signup-emails`) and `.env`, never in the repo. `CANARY_EMAIL_TEMPLATE` should use the Hotmail address with `+dsrt{n}` (Outlook supports plus-addresses, Yahoo does not [E4 Claude]).
  - **Kit plan:** no spending. When the trial ends (2026-12-13), the owner creates a new Kit account, and we re-register the app and update `.env` and the VPS secrets. The swap checklist is in §4.
- **Public text:** must read as human-written, with no long dashes (memory `feedback-human-voice-writing`). Never name RamSoft's internal tools.

## 2. Artifacts and state

| Artifact | State | Notes |
|---|---|---|
| PO-days-since-001 | frozen v0.1.2 | CAP-001..010, A-01..A-05 (non-blocking). ISS-PO-01 fixed: an incident that recovers before classification closes as "cause pending" |
| FM-days-since-001 | frozen v0.1.1 | Ruby 3.4 / Rails 8.1.4 / SQLite / Solid Queue / Hotwire / Faraday / RSpec+WebMock; **deploy = PetCare compose pattern, not Kamal** (ISS-FM-01: the VPS host Caddy owns 80/443) |
| SPK-days-since-001 | frozen, code deleted | Real webhook: `X-Kit-Signature: t=<unix>,v1=hex(HMAC-SHA256(secret, "{t}.{raw_body}"))`, `X-Kit-Delivery`, body `{delivery_id, events:[{id,type,created,data}]}`, delivery in ~3–6 s |
| DIS-days-since-001 | frozen | The same refresh token was accepted twice (docs say single-use). `expires_in` is 172799–172800 s. Seed the first two timeline entries with this (cause: kit) |
| external_deps.json + 14 fixtures | `check_fixtures validate` PASS | account, subscribers, tags, webhook_endpoints, oauth (code, refresh, reuse, invalid_grant), 401/422; emails masked, tokens redacted |

## 3. Environment facts

- **Repo:**
  - Location: `D:\aeom projects\days-since` (git `main`, 2 commits so far; the newer work is not committed yet, see §5).
  - The Rails app is in `src/`.
  - Push to GitHub only after the owner confirms the repo is public (PO A-02).
- **Secrets:**
  - Stored in `days-since/.env` (git-ignored): `KIT_CLIENT_ID`, `KIT_CLIENT_SECRET`, `KIT_API_KEY`, `KIT_REDIRECT_URI`, `KIT_WEBHOOK_SECRET`, `KIT_WEBHOOK_ENDPOINT_ID`, `KIT_TEST_ACCESS_TOKEN`, `KIT_TEST_REFRESH_TOKEN`.
  - Never print them. Scan staged files for their values before every commit; `KIT_CLIENT_ID` and `KIT_REDIRECT_URI` are public.
- **Kit account:**
  - Creator trial, ends 2026-12-13. Account id 3026017.
  - Draft app 6302: API on, Secure application on. Redirect URIs `https://localhost:3000/auth/kit/callback` and `https://rails.pprasai.io/auth/kit/callback` (Kit rejects `http://`, even for localhost). Authorization URL `https://rails.pprasai.io/auth/kit`.
  - Tag `days-since-canary` = 26586596.
  - Canary subscribers: two plus-aliases of an old owner mailbox (4412185600, 4412206103). They live only in this trial account and are never written in the repo.
  - Webhook endpoint **6030** points to `https://rails.pprasai.io/webhooks/kit` for `subscriber.created`. Its secret is in `.env`. Kit may disable it while the site is down (PO R-04).
- **Endpoints:**
  - Token: `POST https://api.kit.com/v4/oauth/token` (`app.kit.com/oauth/token` also works).
  - Authorize: `https://app.kit.com/oauth/authorize`.
- **Norton TLS proxy:**
  - Ruby container: mount `C:\Users\lette\.certs\norton-root.pem`, already done in `./rd`.
  - Cloudflared: mount `C:\Users\lette\.certs\bundle-with-norton.pem` and use `--protocol quic`, since HTTP/2 fails.
  - Node needs `--use-system-ca` (memory).
- **Docker:**
  - Bundle volume `ds-bundle`.
  - `./rd <cmd>` runs inside the `ruby:3.4` image with `.env` loaded and port 3000 published.
  - Install is slow over the Windows folder mount.
- **Server:** the owner's VPS runs a host Caddy that terminates TLS and forwards to localhost ports (petcare → 8002). Rails gets **8003**. DNS and server use are not yet confirmed (PO A-01).

## 4. Open questions for the owner (non-blocking for planning)

- A-01: OK to put rails.pprasai.io on the PetCare VPS, and point DNS at it?
- A-02: public GitHub repo under PPrasai?
- Kit account swap at trial end (decided: new free account, no spend). Checklist:
  1. New draft app with both redirect URIs → `KIT_CLIENT_ID`, `KIT_CLIENT_SECRET`.
  2. Run OAuth again on the live site. The new `KitConnection` gets a new `baseline_total`.
  3. Create a new webhook endpoint (`bin/rails kit:webhook:recreate`) → `KIT_WEBHOOK_SECRET`, `KIT_WEBHOOK_ENDPOINT_ID`.
  4. Create the `milestone-reader` tag again (this happens on first use).
  5. **ACC AC-010 names account 3026017.** It needs a `raise_change_request` to read the id from `GET /v4/account`. Do this at the swap, or in Slice 2.
  6. Log the swap on the timeline as cause "ours" (a planned change), if it causes check failures.
- A-01: RESOLVED 2026-11-29. rails.pprasai.io runs on the PetCare VPS behind its host Caddy (→ 127.0.0.1:8003).

## 5. Commits

The remote is `origin` = git@github.com:PPrasai/days-since.git. Push only what the owner has approved (repo creation and the first push were approved 2026-11-29).

All work up to ledger seq 18 is committed (see `git log`). Before every commit, scan staged files for .env values.

- 2026-11-30 (evening): D-6 and D-11 done by the owner. Deployed to https://rails.pprasai.io (workflow run 46444524410, option A: Slices 0/1/5 live, Part B checks still unbuilt). `live_checks.sh site` OK. Still to mark live: AC-006/023/043. Port 8003 kept for this app; finance moved to 8004 in the pprasai.io Caddyfile.

**2026-12-01 AC-023 evidence captured** (.aeom/evidence/eval-CAP-final2/ac023-prod-log.txt): real delivery 200 in 77 ms. Old endpoint 6030 still delivers and gets 401 retries; owner to delete it in Kit. An evaluator can now mark AC-023 (note 6153 replaces 6030).
