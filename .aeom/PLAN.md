# Days Since: the plan (implementation-ready, 2026-11-29)

`python ../aeom/scripts/build_session.py readiness --project .` → **PASS** (ledger seq 48).

## What gets built

A small real Kit app, **Milestone Confetti**: it tags the subscriber who takes the list to 100, 1,000 or 1,337. Around it runs a canary. Six checks, declared in one manifest, run nightly or hourly. Any failure opens one incident with its evidence. A public page shaped like a factory safety board shows "Days since Kit surprised us" next to "Days since we surprised ourselves", with an honest timeline. The first two timeline entries are the real surprises found while planning: the refresh token Kit accepted twice, and the token lifetime that contradicts the docs.

## Frozen knowledge

| Artifact | What it fixes |
|---|---|
| PO-001 v0.1.2 | CAP-001…010, counter rules (A-03) |
| FM-001 v0.1.1 | Rails 8.1 / SQLite / Solid Queue / Faraday / RSpec; PetCare compose deploy behind the host Caddy |
| SPK-001, DIS-001 | the real webhook signature scheme; refresh-token reuse and `expires_in` |
| AS-001 v0.1.2 | components, data ownership, QA-01…QA-12 each with a named check |
| CON-001 v0.1.2 | Kit client and OAuth: 13 schemas, error mapping, refresh rules |
| CON-002 v0.1.2 | webhook ingress: verify-before-parse, 401 `stale`/`bad_signature`, dedupe on event id, a signature test vector |
| CON-003 v0.1.2 | manifest schema, incident lifecycle, `/incidents.json`, the counter decision table, the milestone rule |
| SPEC-001 v0.1.2 | slices 0–6, settings registry, prohibitions |
| ACC-001 v0.1.2 | 32 acceptance items (28 must), 4 capabilities deferred with reasons |

`python script/contracts.py validate` runs 60 cases (real fixtures and seeded violations) against the published schemas, and all pass. A live re-fetch of 5 Kit endpoints also passed.

## Build order

0. **Walking skeleton:** a coming-soon page, `/up`, one real Kit call (`kit:ping`), the production image, `deploy/` (port 8003 behind Caddy), CI, and the book's notes on the generated files. **Deploy first.**
1. Webhook ingress (CAP-003). This also stops endpoint 6030 failing.
2. Connect Kit (CAP-002).
3. Milestone Confetti (CAP-004).
4. Canary checks and incidents (CAP-005, CAP-006).
5. The public safety board (CAP-001).
6. *(Conditional)* the agent drafts the fix (CAP-007). It needs a public repo, a real GitHub fixture and CON-004 first.

If 2026-12-01 gets tight, cut in this order: Slice 6, then the should items, then board polish.

## What the owner needs to decide before or during the build

1. **A-01:** OK to run rails.pprasai.io on the PetCare VPS, with DNS pointed there? Slice 0's deploy step waits for this.
2. **A-02:** a public GitHub repo under PPrasai? CI, GHCR and Slice 6 wait for this.
3. **Your email in git history:** `.aeom/HANDOFF.md` held your canary plus-addresses. They are masked now, but earlier commits still contain them. Before the repo goes public, either accept that, or let me rewrite those commits (the repo is local only, so this is safe now).
4. **Kit plan after the trial ends on 2026-12-13.**

## How to start

Run `/start-implementation` in a fresh session. A cost-efficient model builds it, and reviewers and the evaluator run on the planning model. Each build session starts with `build_session.py start`. The fast checks are rspec, the book check and the contract-sync check.
