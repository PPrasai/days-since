# HANDOFF — Days Since (Kit app canary, Rails POC)

**Reader:** the next planning agent (Opus). Read this file, then `../aeom/CLAUDE.md`, then the frozen artifacts listed in §2. The ledger (`.aeom/ledger.json`) is the source of truth for state.

## 0. RESUME HERE: 2026-11-29, BUILD SESSION #1 ACTIVE. Slice 0 built, gate green (about 25 % of the plan).

**State:** Slice 0 (walking skeleton) is COMMITTED and PUSHED to PPrasai/days-since `main` (owner approved 2026-11-29 evening; head d3ff8e2). Gate green locally, book 86/86. GitHub: `ci` green; `deploy` image job green (production image built on Linux and pushed to private GHCR as ghcr.io/pprasai/days-since:<sha>); the `deploy` (SSH) job is skipped because no repo secrets/variables are set yet. Evaluator re-check of F-1 and F-2: PASS (`.aeom/evidence/eval-SLICE-0-recheck-*.md`). AC-006 gets NO mark until the live check passes on https://rails.pprasai.io.

**CI lessons (first run on Linux, both fixed):** (1) files made on Windows lost the exec bit in git; fixed with `git update-index --chmod=+x` (do this for any new bin/ or script file); (2) book sha markers hash raw bytes, so a CRLF working copy gives a different hash than Linux CI. `.gitattributes` forces LF in git; keep working copies LF, or recompute the marker from `git show HEAD:<file>`.

**Slice 1 (CAP-003) in progress, uncommitted:** a draft sprint contract is at `.aeom/sprints/CAP-003.md` with 13 listed ambiguities (JSON parsing before signature check, 413 before signature, AC-024 needs CheckRun/Incident from Slice 4 so CAP-003 cannot fully go green alone, handler input, repeated event id inside a delivery, job retry vs exactly-once, etc.). NEXT: have a fresh Opus evaluator review it and resolve the ambiguities against CON-002/AS (raise a change request only if a frozen contract is truly wrong), then the implementer.

**Owner steps open (morning):** VPS setup per `deploy/README.md` steps 1 to 4 (DNS needs nothing: wildcard covers rails.pprasai.io); then GitHub secrets and variables (step 5: DEPLOY_SSH_KEY, DEPLOY_KNOWN_HOSTS, DEPLOY_HOST, DEPLOY_ENABLED); then Actions, deploy, Run workflow.

**Unverified until first real deploy:** `deploy.sh` and its rollback, `bootstrap-vps.sh`, the Caddy block, the SSH deploy job.

**Notes:** `rd` publishes port 3000 only with `RD_PUBLISH=1`. `script/init.sh` removes a stale `src/tmp/pids/server.pid`. Sprint contract for Slice 0: `.aeom/sprints/SLICE-0.md`. `.aeom/build_session.json` stays untracked (runtime state).

**OVERNIGHT (owner asleep, set 2026-11-29):** a one-shot job is scheduled for about 02:03 local on 2026-11-30 to continue with Slice 1 on Sonnet 5.5, uncommitted, no push, no VPS, no GitHub changes. It updates this section after every step. Decisions that need the owner go under "Decisions for the owner" below. The job lives in the Claude session that scheduled it; if that session is closed, start a fresh one with `/start-implementation days-since using days-since/.aeom/HANDOFF.md §0 and PLAN.md`.

**Decisions for the owner (answer in the morning):**
1. (resolved: Slice 0 committed and pushed.)
2. VPS and GitHub setup per `deploy/README.md` steps 1 to 5.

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
