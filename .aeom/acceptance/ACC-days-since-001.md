---
artifact_id: "ACC-days-since-001"
artifact_type: acceptance_suite
project: "days-since"
version: 0.2.1
state: frozen
risk_tier: high
depends_on: ["PO-days-since-001", "CON-days-since-001", "CON-days-since-002", "CON-days-since-003"]
supersedes: null
owners: ["Parikshit Prasai"]
suite_file: acceptance.json
suite_hash: "36392e311853abfd2902817e87ed90718d3871dee8741b511574e45c95271864"
---

# Acceptance Suite — Days Since

> Realizes PO-days-since-001 §4 capabilities as executable acceptance. **Machine-validatable:** `python ../aeom/scripts/acceptance.py validate --project .` (run from `days-since/`). Risk tier is high because CAP-002 handles OAuth tokens and CAP-003 is the signature boundary.

Evidence classes: `[E1]` measured · `[E2]` primary source · `[E3]` prior project · `[E4]` expert judgement (named) · `[A]` assumption.

## 1. Scope & Coverage Summary

| Capability | Must items | Should items | Error/empty items | Live items | Deferred? |
|---|---|---|---|---|---|
| CAP-001 Public safety board | AC-001, 002, 003, 004, 005, 006 | AC-007 | AC-002 (empty) | AC-006 | — |
| CAP-002 Connect Kit | AC-010, 011, 012, 013, 014 | — | AC-012 (kit-oauth invalid_grant) | AC-010, AC-014 | — |
| CAP-003 Receive Kit events safely | AC-020, 021, 022, 023, 024, 025 | — | AC-024 (endpoint disabled), AC-025 (malformed/oversized) | AC-023 | — |
| CAP-004 Milestone Confetti | AC-030, 031, 032 | AC-033 | AC-032 (kit-api-v4 429 on tag) | AC-033 | — |
| CAP-005 Canary checks from one manifest | AC-040, 041, 042, 043, 044 | AC-045 | AC-041 (drift), AC-042 (bad manifest), AC-044 (429/5xx/timeout) | AC-043 | — |
| CAP-006 Incidents with evidence | AC-050, 051, 052, 053 | — | — | — | — |
| CAP-007 Agent drafts the fix | — | — | — | — | Yes (§3) |
| CAP-008 Planted-failure evals | — | — | — | — | Yes (§3) |
| CAP-009 Shared load test | — | — | — | — | Yes (§3) |
| CAP-010 Delivery reconciliation | — | — | — | — | Yes (§3) |

Kit error states covered: 401 (AC-003, through token_health), 422 (AC-044, on the round trip's subscriber create), 429 (AC-032, AC-044), 5xx and timeout (AC-044), `invalid_grant` (AC-012). Every invariant in the contracts' §3 that holds for all inputs is a `property_test`: idempotency (AC-021), milestones (AC-030), the incident lifecycle (AC-050) and the refresh window (AC-013).

## 2. Evaluation Protocol (how the evaluator runs these)

- **Local app:** `bash script/init.sh` (container `ds-dev`, `base_url` http://localhost:3000; see `.aeom/build.json`). Seeds load on start. For items needing a Kit connection in dev, run `bash rd bin/rails kit:connect_from_env` first (SPEC Slice 2).
- **Browser items** (`evaluator_browser`): Playwright or Chrome DevTools MCP at 1280×800 unless the item says otherwise. Budgets from `build.json#e2e_budgets`: 0 console errors, 0 failed requests. A screenshot and the console log for each verdict go to `.aeom/evidence/AC-xxx/`.
- **Command items** (`e2e_test`, `contract_test`, `property_test`, `measurement`, `live_check`): run the item's `check` from `days-since/`. The full output goes to `.aeom/evidence/AC-xxx/output.txt`. An exit code other than 0 is a FAIL.
- **Live items** (`requires_live: true`): AC-006, AC-010, AC-014, AC-023 and AC-043 need rails.pprasai.io deployed (owner gates A-01/A-02 first). AC-010 needs the owner at the keyboard to approve on Kit. AC-014 and AC-033 call the real Kit API with the owner's account. AC-043 needs one night of uptime. Never print tokens into evidence.
- **Marks:** only the evaluator records verdicts, with `python ../aeom/scripts/acceptance.py mark --project . --item AC-xxx --pass|--fail --evidence <file> --actor evaluator [--live]`.

## 3. Deferred Capabilities (reason each)

| Capability | Reason | Owner / evidence |
|---|---|---|
| CAP-007 (Should) | Blocked on PO A-02 (public repo) and on a real GitHub create-issue fixture (AS A-AS-01) that CON-days-since-004 must bind. Items are added by `raise_change_request` when SPEC Slice 6 starts. | Parikshit Prasai; AS §10, SPEC §2 Slice 6 |
| CAP-008 (Could) | Cut for the 2026-12-01 deadline (SPEC §2 cut order). | Parikshit Prasai; PO R-01 |
| CAP-009 (Could) | Cut for the deadline; AC-022 already measures 100-event deliveries. | Parikshit Prasai; PO R-01 |
| CAP-010 (Won't) | No delivery-history API in the captured Kit surface. | PO A-04 |

## 4. Validation (results — [E1], machine + date; recorded before submit_for_review)

| Run | What | Result |
|---|---|---|
| 1 | `acceptance.py validate --project .`, 2026-11-29, owner's Windows PC | PASS: 32 items valid; coverage 6/10 by must items, 4 deferred with reasons; error/empty and live items present |
| 2 | `acceptance.py seal --project .`, 2026-11-29 | sealed, suite_hash 7cb33806fc99… |

## 5. Review Log

| Date | Reviewer domain | Verdict | Issues raised (IDs) |
|---|---|---|---|
| 2026-11-29 | quality | revise | ISS-ACC-01: the §1 summary claimed 422 coverage through AC-044, but no item exercised a Kit 422; ISS-ACC-02: AC-003 steps changed `KIT_TEST_ACCESS_TOKEN`, which `token_health` never reads (it uses the stored `KitConnection`) |
| 2026-11-29 | product | approve | every user outcome in PO §4 CAP-001…006 has a must item written as an outcome; the 4 deferrals match PO priorities and SPEC §2 |
| 2026-11-29 | quality | approve (v0.1.1) | ISS-ACC-01 resolved: AC-044 covers the round trip's 422 (fixture `subscribers_create.422.json`); ISS-ACC-02 resolved: AC-003 uses `kit:connect_from_env` and corrupts the stored token |
| 2026-12-01 | product + quality (combined, evaluator:claude-opus-5-5) | approve (v0.2.x, CR-days-since-001 / D-16) | none: AC-044 `then` changed only for the 422 (HTTP status 422 + error class `rejected`, never Kit's message text), matching the owner's decision ('Regarding AC-044 I accept.'), the privacy rule, `webhook_round_trip.rb` and `error_states_spec.rb`; the user outcome (shown as fail/error, never pass or blank, one incident) is unchanged |
