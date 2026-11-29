# HANDOFF — Days Since (Kit app canary, Rails POC)

**Reader:** the next planning agent (Opus). Read this file, then `../aeom/CLAUDE.md`, then the frozen artifacts listed in §2. The ledger (`.aeom/ledger.json`) is the source of truth for state.

## 0. RESUME HERE — 2026-11-29 (ledger seq 38). Planning ≈ 70 % to implementation-ready.

**Done:**
- AS-days-since-001 frozen v0.1.2. New real fixture `kit.subscribers.list_total` (`pagination.total_count`) for milestones.
- CON-001 (Kit client + OAuth), CON-002 (webhook ingress), CON-003 (manifest, incidents, board JSON, counter table, milestone rule §2.4) frozen v0.1.2.
- Schemas live in the contract markdown. `python script/contracts.py validate` extracts them and runs 60 cases (real fixtures + seeded violations), PASS. A live re-fetch of 5 Kit GETs also PASSED. `contracts.py write` copies them to `src/config/contracts/` (+ `endpoints.json`). **`python script/contracts.py check` must be a fast check in build.json** (drift guard). `book_check.py` skips `src/config/contracts/`.
- Key contract rules: refresh at < 24 h, reuse probe only after a real refresh; 401 `stale` vs `bad_signature`; one open incident per check; signs reset at `closed_at`; `KitConnection.baseline_total` set at connect; `json_schemer` gem validates in Ruby.
- **CAP-007 needs CON-days-since-004** (GitHub create-issue) with a real fixture before its slice. It is blocked on A-02 (public repo). Until then `Agent::Notify` stays off behind `AGENT_NOTIFY_ENABLED`.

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
3. **SPEC-days-since-001** (its Ground Rules and Definition of Done must include **the book**, see §1):
   - Slice 0 is the walking skeleton:
     - a coming-soon page;
     - `/up`;
     - a Docker image on GHCR;
     - a compose deploy behind the host Caddy at `rails.pprasai.io` → `127.0.0.1:8003`;
     - removal of the unused `kamal` gem and `config/deploy.yml`.
   - Then one slice per CAP-001…CAP-006, then CAP-007.
   - Copy the PetCare deploy pattern from `../petcare/deploy/` (`deploy.sh`, `bootstrap-vps.sh`, CI user, README).
4. **Acceptance suite:**
   - `python ../aeom/scripts/acceptance.py init --project .`, following `templates/ACCEPTANCE_SUITE.md`.
   - Include `requires_live` items for Kit and error-state items for 401, 422, 429 and `invalid_grant`.
   - Then validate, seal, review and freeze.
5. **`.aeom/build.json`** (stack packs from `../aeom/knowledge/gotchas/`). The fast checks are `./rd bundle exec rspec` **and `python script/book_check.py`**. Then run `python ../aeom/scripts/build_session.py readiness --project .` until it's green.
6. Write `.aeom/PLAN.md` and present it to the owner. Stop. The owner launches `/start-implementation`, Sonnet builds, and the evaluator uses Opus.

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
  - Canary subscribers: `canary alias dscanary1` (4412185600) and `+dscanary2` (4412206103).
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
- Kit plan after the trial ends on 2026-12-13.

## 5. Commits

All work up to ledger seq 18 is committed (see `git log`). Before every commit, scan staged files for .env values.
