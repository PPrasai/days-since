---
artifact_id: "SPEC-days-since-001"
artifact_type: specification
project: "days-since"
version: 0.1.2
state: frozen
risk_tier: medium
depends_on: ["AS-days-since-001", "CON-days-since-001", "CON-days-since-002", "CON-days-since-003", "SPK-days-since-001", "DIS-days-since-001"]
supersedes: null
owners: ["Parikshit Prasai"]
---

# Specification — Implementation Strategy (Days Since)

> Realizes AS-days-since-001 §8. Sequences the build into verifiable slices, each ending green on named deterministic checks. Implementation is a **separate, user-initiated phase** (never begun here).

Evidence classes: `[E1]` measured · `[E2]` primary source · `[E3]` prior project · `[E4]` expert judgement (named) · `[A]` assumption.

## 1. Ground Rules (carried from frozen artifacts)

1. **Stack (FM-days-since-001 §6, not relitigated):** Ruby 3.4, Rails 8.1.4, SQLite, Solid Queue in Puma, Hotwire/Importmap/Propshaft, Faraday, RSpec + WebMock, plus the gem `json_schemer` for runtime schema checks (CON-001 header). Deploy uses the PetCare compose pattern behind the host Caddy, not Kamal.
2. **Ruby only in Docker.** Every Ruby command runs through `./rd` (`bash rd …` from a non-bash shell). The dev server is `bash script/init.sh` (container `ds-dev`, http://localhost:3000). There is no local Ruby [HANDOFF §1].
3. **Port, never re-derive.** Webhook signature semantics are CON-002 §1 (verbatim from SPK-001). Token rules are CON-001 §1.2 (from DIS-001). Counter rules are CON-003 §2.3. The milestone rule is CON-003 §2.4. The schemas in `src/config/contracts/` are generated: change them only by changing a contract through `change_requested`, then `python script/contracts.py write`.
4. **Layering from the first commit:** `spec/architecture/boundaries_spec.rb` (AS §3) lands in Slice 0 and stays green.
5. **The book (owner request, 2026-11-29; rules in `book/README.md`):** every commit that changes `src/` updates `book/code/*.md` in the same commit with a current sha marker. `python script/book_check.py` is a fast check, and each slice's DoD below includes it. The implementer writes the book; the spec and quality reviewers check it is accurate, not only present. Public text reads as human-written, with no long dashes.
6. **Nothing needs further spiking.** U-01 (signature) and U-02/U-03 (tokens) are settled [E1 SPK-001, DIS-001]. A-AS-03 (recurring tasks from code) has a stated fallback that meets QA-09 either way.
7. **Commits** keep the Claude co-author and session lines (owner decision, HANDOFF §1). Before every commit, scan the staged diff for every `.env` value.
8. **Secrets** only from env (AS §6). Never print them; never write them to fixtures, evidence, logs or the book.

## 2. Build Order (capability slices → Definition of Done)

Every slice DoD also includes: `python script/book_check.py` exit 0, `python script/contracts.py check` exit 0, and `python ../aeom/scripts/build_gate.py --project . --stage capability --capability <CAP>` green for its capabilities (Slice 0: `--stage full`).

| # | Slice | Capabilities (PO §4) | Acceptance items (ACC) | Contracts | Slice DoD (deterministic) |
|---|---|---|---|---|---|
| 0 | **Walking skeleton**: coming-soon page at `/` (title, one line on what this is, footer "independent, not made by Kit"); `/up`; dev queue DB so Solid Queue runs in Puma in dev (§5.4); remove the `kamal` gem and `config/deploy.yml`; add `json_schemer`; `Kit::Client#account` + `Kit::Timing` and `bin/rails kit:ping` making **one real call** to `GET /v4/account` with `KIT_TEST_ACCESS_TOKEN` (prints status and account id, or the typed error); production Dockerfile (Thruster on container port 80); `deploy/` (compose.yaml on `127.0.0.1:8003`, deploy.sh, bootstrap-vps.sh, Caddy block, README) copied from `../petcare/deploy/`; `.github/workflows/ci.yml` and `deploy.yml` (GHCR image `ghcr.io/pprasai/days-since:<sha>`); `script/live_checks.sh <name>` with subcommands `site`, `refresh`, `round_trip`, `milestone`, `freshness` (each exits non-zero on failure; the ones whose slice has not landed print 'not built yet' and exit 1; no argument runs all); `spec/architecture/boundaries_spec.rb`; book: short notes for all generated files, chapters 01–04 started | — (skeleton) | AC-006 | CON-001 (account only) | `build_gate.py --stage full` green; `bash script/init.sh` then `curl -fsS http://localhost:3000/up` green; `bash rd bin/rails kit:ping` prints a real HTTP status from api.kit.com [E1 at build time]; `docker build` of the production image succeeds; after the owner confirms A-01/A-02: deployed, and AC-006 passes live |
| 1 | **Webhook ingress**: `WebhooksController`, `Webhooks::Signature`, `Webhooks::Ingest`, `WebhookEvent`, `ProcessDeliveryJob` with type dispatch (handlers stubbed until Slice 3) | CAP-003 | AC-020, AC-021, AC-022, AC-023, AC-024, AC-025 | CON-002 | `build_gate.py --stage capability --capability CAP-003` green; QA-01, QA-02, QA-03, QA-07 specs green; deployed so endpoint 6030 gets 200s (PO R-04) |
| 2 | **Connect Kit**: `Auth::KitController`, `Kit::TokenManager`, `KitConnection` (encrypted tokens, `baseline_total`), error mapping (CON-001 §2.1), `bin/rails kit:refresh_now`, `bin/rails kit:connect_from_env` (development only: creates the `KitConnection` from `KIT_TEST_ACCESS_TOKEN`/`KIT_TEST_REFRESH_TOKEN`, because Kit rejects an `http://localhost` redirect; from then on the DB holds the newest pair), `/admin` basic auth shell showing the connection | CAP-002 | AC-010, AC-011, AC-012, AC-013, AC-014 | CON-001 | `--capability CAP-002` green; QA-05 spec green; I-08 (no plaintext tokens) green |
| 3 | **Milestone Confetti**: `Milestones::Detector`, `Milestone`, `TagMilestoneJob`, tag lookup/creation for `milestone-reader` | CAP-004 | AC-030, AC-031, AC-032, AC-033 | CON-001, CON-003 §2.4 | `--capability CAP-004` green; QA-04 spec green |
| 4 | **Canary checks and incidents**: `config/app_manifest.yml`, `Canary::Manifest` (recurring tasks from the manifest, ADR-04), the six `Canary::Checks::*`, `RunCheckJob`, `CheckRun`, `Canary::IncidentRecorder`, note templates, `Evidence.mask`, `/admin` classify + human minutes, `db/seeds.rb` with the two DIS-001 entries, `bin/rails canary:run_all` and `bin/rails canary:run[<check_id>]` | CAP-005, CAP-006 | AC-040, AC-041, AC-042, AC-043, AC-044, AC-045, AC-050, AC-051, AC-052, AC-053 | CON-003, CON-001 | `--capability CAP-005` and `--capability CAP-006` green; QA-06, QA-09 specs green |
| 5 | **Public safety board**: `Board::Summary`, the board page (signs, checks, timeline, month, "how this works", footer), `/incidents.json`, phone and desktop layouts | CAP-001 | AC-001, AC-002, AC-003, AC-004, AC-005, AC-006, AC-007 | CON-003 | `--capability CAP-001` green; QA-08, QA-12 green; evaluator renders `/` at 390 px and 1280 px |
| 6 | **Agent drafts the fix** (conditional) | CAP-007 | none yet: deferred in ACC-001 | CON-days-since-004 (not yet written) | Starts only after (a) the owner confirms A-02, (b) a real GitHub create-issue fixture is captured, (c) CON-004 is frozen, and (d) `raise_change_request` on ACC-001 adds CAP-007 items. Then QA-10 green |

**Cut order if 2026-12-01 is at risk (PO R-01):** first Slice 6, then the `should` items (AC-007, AC-033, AC-045), then Slice 5's polish (keep AC-001, AC-002, AC-005, AC-006). Slice 0 deploy and Slice 1 go first: the site must answer, and endpoint 6030 must stop failing.

## 3. Definition of Done — `implemented → verified` (whole project)

- `python ../aeom/scripts/build_gate.py --project . --stage done` green. That covers fast, full, contract, property and live checks from `.aeom/build.json`.
- `python ../aeom/scripts/acceptance.py status --project . --require-live` shows every `must` item PASS, and every `requires_live` item passed once against the real Kit / rails.pprasai.io.
- QA-01…QA-09, QA-11 and QA-12 specs or commands green both through `./rd` and in CI on Linux (`ci.yml`), and the production image builds from the same commit. The production image ships without test gems (`BUNDLE_WITHOUT=development:test`), so specs never run inside it. QA-10 is required only if Slice 6 ran.
- `python script/contracts.py validate` and `check` green; `python ../aeom/scripts/check_fixtures.py validate --project .` PASS.
- `python script/book_check.py` exit 0.
- Evidence links (gate output, evaluator reports in `.aeom/evidence/`) recorded on the SPEC's `implementation_complete` / `verification_passed` transitions.

## 4. Risks Carried Into Implementation (with owners and tripwires)

| Risk | Source | Tripwire during build |
|---|---|---|
| Not live by 2026-12-01 | PO R-01 | Slice 0 not deployed by 2026-11-30 20:00 UTC → apply the cut order in §2 and tell the owner |
| Server/DNS or public repo not confirmed | PO A-01, A-02 | Slice 0 reaches its deploy step without the owner's yes → stop and ask; never push or touch the VPS unasked |
| `KIT_TEST_ACCESS_TOKEN` expires about 2026-12-01 14:00 UTC (issued 2026-11-29 ~14:00 with `expires_in` 172800 [E1]) | DIS-001 | `kit:ping` returns 401 → refresh once with `KIT_TEST_REFRESH_TOKEN` (CON-001 §1.2), store the new pair in `.env` by hand (owner), and log nothing |
| Kit trial ends 2026-12-13 | PO R-03 | `GET /v4/account` shows `on_trial` false or a plan change → `token_health` evidence; owner decides the plan |
| Endpoint 6030 disabled while the site is down | PO R-04 | `webhook_endpoints` shows a status other than `active` → the owner re-creates it with `bin/rails kit:webhook:recreate` and updates `.env` |
| Batching never seen live (only 1 event/delivery observed) | SPK-001 §4 limits | QA-01 uses 100-event deliveries; a real multi-event delivery seen in logs is recorded as [E1] in the book |
| Kit's 429 body unknown | AS A-AS-02 | A real 429 seen → capture it with `check_fixtures capture --error` and log a Discovery |
| Solid Queue dev setup: Puma crashed on "Could not find table 'solid_queue_processes'" when the plugin ran without a dev queue DB [E1 2026-11-29, init.sh trial] | §5.4 | Slice 0 must make `bash script/init.sh` keep `ds-dev` running with jobs working; any recurrence → Discovery |
| Same check failing 3 fix attempts, a Discovery, a Trade-off, or a high-tier change | `governance_rules.json#model_tiering` | escalate to the knowledge-phase model or the owner |

## 5. Implementation Binding (repo, toolchain, and every named-but-undefined knob)

### 5.1 Repository and layout

`D:\aeom projects\days-since` (git `main`). The Rails app is in `src/`; the specs are in `src/spec/` with the paths named in AS §5 and the contracts' §3. `script/` holds the Python and bash tooling (`book_check.py`, `contracts.py`, `init.sh`, `live_checks.sh`). `deploy/` and `.github/workflows/` are at the repo root. `book/` is at the repo root. `fixtures/external/` holds the real captures (locked).

### 5.2 Toolchain

- Docker image `ruby:3.4`, bundle volume `ds-bundle`, Norton CA mounted (both already in `./rd`).
- Gems: as in `src/Gemfile`, plus `json_schemer`, minus `kamal`. Add no other gem without a line in the book saying why.
- Python 3.12 with `jsonschema` (for `script/contracts.py`) on the host.
- "CI" means GitHub Actions `ci.yml`: `bundle exec rspec`, `bin/rubocop`, `bin/brakeman --no-pager`, `python script/book_check.py`, `python script/contracts.py check`. It runs on push and pull requests, once the repo exists (A-02).

### 5.3 Settings registry (every knob named anywhere, with its default)

| Key | Where | Default / value | Named in |
|---|---|---|---|
| `KIT_CLIENT_ID`, `KIT_CLIENT_SECRET`, `KIT_REDIRECT_URI` | env | from `.env`; prod redirect `https://rails.pprasai.io/auth/kit/callback` | CON-001 §1.2 |
| `KIT_WEBHOOK_SECRET`, `KIT_WEBHOOK_SECRET_PREVIOUS` | env | from `.env`; previous unset | CON-002 §1 |
| `KIT_WEBHOOK_ENDPOINT_ID` | env | `6030` | CON-003 §1.1 `webhook_round_trip` |
| `KIT_TEST_ACCESS_TOKEN`, `KIT_TEST_REFRESH_TOKEN` | env (dev only) | from `.env`; used by `kit:ping` and live specs, never in production | Slice 0 |
| `KIT_API_KEY` | env (script/ only) | from `.env`; never read under `app/` | CON-001 §1 |
| `CANARY_EMAIL_TEMPLATE` | env | production: a plus-address of the owner's mailbox with a `{n}` slot (`{n}` = Unix time), set only in the VPS `.env`, never written in the repo. Development: unset, so `webhook_round_trip` records `error` with "not configured here" and creates no real subscriber during local evaluator runs. | CON-003 §1.1, AS A-AS-04 |
| `PUBLIC_BASE_URL` | env | `https://rails.pprasai.io` in production, `http://localhost:3000` in development; `signature_replay` posts its four probes here | CON-003 §1.1 |
| `ADMIN_PASSWORD` | env | required in production; dev default `dev` | AS §6 |
| `SECRET_KEY_BASE`, `ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY`, `…_DETERMINISTIC_KEY`, `…_KEY_DERIVATION_SALT` | env | generated with `bin/rails db:encryption:init` / `secret`, kept in the VPS `.env` | AS §6, CON-001 I-08 |
| `AGENT_NOTIFY_ENABLED` | env | `false` | CON-003 §1 |
| `GITHUB_ISSUES_TOKEN`, `GITHUB_REPO` | env | unset until Slice 6 | AS §3 |
| `SOLID_QUEUE_IN_PUMA` | env | `1` in production compose; see §5.4 for dev | AS §3 |
| Refresh window | code constant | 24 h | CON-001 §1.2 |
| Webhook timestamp window | code constant | 300 s | CON-002 §2.1 |
| Webhook max body | code constant | 1 MiB | CON-002 §2.1 |
| Round-trip wait | manifest `timeout_s` | 180 s (waits up to 120 s for the event) | CON-003 §5 |
| Tag-call retries | job | 3, exponential backoff starting at 5 s | AS §4 |
| Kit timeouts | `Kit::Client` | open 5 s, read 10 s | CON-001 §2.1 |
| 429 fallback wait | `Kit::Client` | 60 s if no `Retry-After` | CON-001 §2.1 |
| `CheckRun` retention | nightly job | 90 days | AS §4 |
| `launch_date` | manifest | the UTC date Slice 0 first deploys | CON-003 §2.3 |
| Milestones / tag | manifest | `[100, 1000, 1337]`, `milestone-reader` | CON-003 §5 |
| Host port | `deploy/compose.yaml` | `127.0.0.1:8003` → container 80 | FM §4 |
| SQLite volume | compose | named volume `days-since-storage` → `/rails/storage` | AS §3 |
| Deploy user and command | VPS | `days-since-ci`, `/usr/local/bin/days-since-deploy <sha>` | Slice 0, PetCare pattern [E3] |

### 5.4 Conventions a fresh implementer would otherwise guess

- **Dev queue DB:** `config/database.yml` development gets a `queue` database (`storage/development_queue.sqlite3`, `migrations_paths: db/queue_migrate`). `config/environments/development.rb` sets `config.active_job.queue_adapter = :solid_queue` and `config.solid_queue.connects_to = { database: { writing: :queue } }`. `config/puma.rb` enables the plugin when `SOLID_QUEUE_IN_PUMA` is set **or** in development. Tests use the `:test` adapter.
- **Signing deliveries in specs:** a helper `sign_delivery(raw_body, secret: "test_webhook_secret", t: Time.now.to_i)` builds the header by the CON-002 scheme. Its spec asserts the CON-002 §5 vector.
- **Fixtures in specs:** read `fixtures/external/kit/*.json` from the repo root, mounted at `/fixtures` by adding `-v …/fixtures:/fixtures:ro` to `./rd` and `script/init.sh` in Slice 0. Use `body` for Kit responses and `raw_body` for deliveries. Never edit them; they are locked.
- **Live specs** are tagged `:live`, are excluded by default (`--tag ~live`), and run only from `script/live_checks.sh`.
- **Property specs** are tagged `:property` and use plain RSpec loops over generated inputs (at least 200 cases, seeded with `srand(1)`), not a new gem.
- **Times:** store UTC, render as "29 Nov 2026" and "3 days" on the page.
- **Masking:** `Evidence.mask` replaces emails with `x@example.com`, and `Bearer …`, `api_key=…` and `secret` values with `<redacted>`.

### 5.5 `.aeom/build.json`

It mirrors this section exactly: `init` = `bash script/init.sh`, `smoke` = `curl -fsS http://localhost:3000/up`, fast = rspec (non-live) + book check + contracts check, full = rspec + rubocop + brakeman, contract = `contracts.py validate` + Kit client specs, property = `rspec --tag property`, live = `bash script/live_checks.sh`, mutation = none (N/A: no maintained free Ruby mutation tool fits the deadline [E4 Claude]; property specs cover the invariants instead). Locked paths: `.aeom/acceptance/**`, `.aeom/contracts/**`, `.aeom/architecture/**`, `.aeom/spikes/**`, `.aeom/discoveries/DIS-days-since-001.md`, `.aeom/PO-*.md`, `.aeom/FM-*.md`, `.aeom/SPEC-*.md` (frozen knowledge; `HANDOFF.md` and `.aeom/evidence/` stay writable), `fixtures/external/**`, `src/config/contracts/**`, `script/contracts.py`, `script/book_check.py`, `book/README.md`. Stack pack: `external-apis`. There is no Rails pack yet; the first frozen Rails Discovery with a general lesson starts `knowledge/gotchas/rails.md`.

## 6. What Implementation Must NOT Do (governance boundary)

| Prohibition | Deterministic check |
|---|---|
| Edit acceptance items, fixtures, contract schemas or the book rules | `build.json#locked_paths` (hook denies the edit) |
| Call Kit or GitHub from anywhere but `app/lib/kit/` and `Agent::Notify` | `spec/architecture/boundaries_spec.rb` |
| Store emails, names, fields or raw bodies | `spec/architecture/privacy_spec.rb` (QA-07) |
| Process a webhook before verifying it, or call Kit in the request | CON-002 I-03, I-06 specs |
| Change `src/` without the book | `python script/book_check.py` (fast check) |
| Let `src/config/contracts/` drift from the contracts | `python script/contracts.py check` (fast check) |
| Push to GitHub, create the repo, or touch the VPS/DNS without the owner's yes (A-01, A-02) | owner gate; there is no automated check, so the evaluator records the owner's yes in `.aeom/evidence/` |
| Give the agent merge rights, or let it change thresholds or the manifest | QA-10 `agent_workflow_spec` (Slice 6) |
| Put an LLM API key in the app | `spec/architecture/boundaries_spec.rb` also fails on `anthropic`, `openai` or `ANTHROPIC_API_KEY` under `src/` |
| Commit a secret | pre-commit scan of the staged diff for `.env` values (Ground Rule 7) |

## 7. Review Log

| Date | Reviewer domain | Verdict | Issues raised (IDs) |
|---|---|---|---|
| 2026-11-29 | architecture | revise | ISS-SPEC-01: §3 asked for rspec inside the production image, which ships without test gems; ISS-SPEC-03: `signature_replay` posts to "our public URL", but no knob bound it |
| 2026-11-29 | quality | revise | ISS-SPEC-02: `canary:run_all` in local evaluator runs would create real canary subscribers in the owner's Kit account each time |
| 2026-11-29 | product | approve | trace checked: CAP-001…006 each land in exactly one slice; CAP-007 conditional (Slice 6); CAP-008/009/010 deferred with reasons that match ACC-001 §3 |
| 2026-11-29 | architecture | approve (v0.1.1) | ISS-SPEC-01 resolved in §3 (CI on Linux + image build); ISS-SPEC-03 resolved: `PUBLIC_BASE_URL` in §5.3 |
| 2026-11-29 | quality | approve (v0.1.1) | ISS-SPEC-02 resolved: `CANARY_EMAIL_TEMPLATE` unset in development, so the check reports `error` visibly; every slice DoD names its gate and ACC ids; build.json mirrors §5.5 |
