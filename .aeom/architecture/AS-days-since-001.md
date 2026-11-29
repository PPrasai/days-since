---
artifact_id: "AS-days-since-001"
artifact_type: architecture_spec
project: "days-since"
version: 0.1.2
state: frozen
risk_tier: high
depends_on: ["PO-days-since-001", "FM-days-since-001", "SPK-days-since-001", "DIS-days-since-001"]
supersedes: null
owners: ["Parikshit Prasai"]
---

# Architecture Specification — Days Since

Lightweight profile: §1–3, §5 and §10 are mandatory; the rest is filled where it drives the contracts and N/A only with a reason.

Evidence classes: `[E1]` measured · `[E2]` primary source · `[E3]` prior project · `[E4]` expert judgement (named) · `[A]` assumption (§10).

## 1. Context & Scope

**System context (C4 level 1):**

```mermaid
flowchart LR
  reader([Reader: Kit team, public]) -->|HTTPS GET /| caddy
  owner([Owner]) -->|HTTPS /admin, basic auth| caddy
  owner -->|reviews and merges PRs| gh
  kit[Kit API v4 + OAuth] -->|webhook POST /webhooks/kit| caddy
  caddy[Host Caddy on VPS, TLS] -->|127.0.0.1:8003| app[Days Since: Rails 8.1 + Solid Queue in Puma + SQLite]
  app -->|REST, Bearer token| kit
  app -->|create issue, label incident| gh[GitHub repo]
  gh -->|issues.opened| action[Claude Code GitHub Action]
  action -->|draft PR / issue comment| gh
```

**In scope (this version):** CAP-001…CAP-007 from PO-days-since-001 v0.1.2, the deploy path (Slice 0) and the book check. CAP-008 and CAP-009 (Could) get a seam (§3 `Canary::Plant`, `script/replay_load.rb`) but no committed slice. CAP-010 is out (Won't).

**Upstream frozen inputs:** PO-days-since-001 v0.1.2, FM-days-since-001 v0.1.1, SPK-days-since-001 v0.1.0, DIS-days-since-001 v0.1.0, `.aeom/external_deps.json` (12 endpoints, `check_fixtures validate` PASS on 2026-11-29 [E1]).

## 2. Architectural Drivers

| Driver | Source (artifact ID §) | Architectural consequence |
|---|---|---|
| Answer Kit within 10 s; connect within 5 s | PO §6, FM D4 | Webhook controller only verifies, dedupes the delivery and enqueues; all Kit calls happen in jobs. Always-on container, no cold start. |
| Forged, stale (>300 s) or replayed deliveries refused | PO CAP-003, SPK §4 | Signature check is the first thing the controller does, on raw bytes, constant-time; 401 before any parse or write. |
| Every event processed once; Kit retries unknown | PO CAP-003, A-05 | Unique index on `webhook_events.kit_event_id`; insert-or-skip is the dedupe, not an in-memory check. |
| Milestone tagged exactly once | PO CAP-004, §7 | Unique index on `milestones(kit_connection_id, threshold)`; the tag call runs only after the insert wins. |
| Access survives token expiry; reuse behaviour unreliable | PO CAP-002, DIS-001 | One `Kit::TokenManager` refreshes before expiry inside a DB transaction and always stores the newest pair. |
| Checks declared in one manifest | PO CAP-005 | `config/app_manifest.yml` is the single list of endpoints, events and checks; recurring schedules are generated from it, not hand-copied. |
| One incident per failure, not per run | PO CAP-006 | Partial unique index: one open incident per `check_id`. |
| No subscriber emails or full payloads at rest | PO §5, §6 | `WebhookEvent` stores ids, type and timestamps only; schema check enforces it (QA-07). |
| Zero new spend, existing VPS, host Caddy owns 80/443 | PO §6, FM §4 | One container (Puma + Solid Queue plugin), SQLite on a volume, port 8003 on localhost. No Redis, no separate worker. |
| Agent never merges, never sees secrets, capped | PO CAP-007, R-05 | Agent runs in GitHub Actions, not on the server; the app only opens an issue; caps live in the workflow file. |
| Live by 2026-12-01 | PO R-01 | Slice 0 deploys a coming-soon page before any feature (§8). |
| Owner learns from the code | HANDOFF §1 (owner request 2026-11-29) | `book/code/*.md` per source file with a sha marker; `script/book_check.py` is a fast check. |

## 3. Component Model (C4 level 2–3)

One deployable: a Docker image running Puma with `SOLID_QUEUE_IN_PUMA=1`, SQLite files on a mounted volume (`/rails/storage`).

| Component | Responsibility (one sentence) | Owns data? | Depends on | Rejected alternative & why |
|---|---|---|---|---|
| `BoardController` + views (`/`, `/incidents.json`) | Renders the public safety board and a read-only JSON of incidents and checks. | No (reads) | `Board::Summary` | SPA + JSON API: more moving parts, no reader benefit; Hotwire is the target stack [E2 FM §3]. |
| `Board::Summary` | Computes both counters, last result per check, monthly numbers and the timeline from the DB. | No | `Incident`, `CheckRun`, `Canary::Manifest` | Cached counters on a row: can drift from the incidents; the query is tiny at this scale [E4 Claude]. |
| `Admin::IncidentsController` (`/admin`) | Lets the owner classify an incident's cause and enter human minutes. | No (writes `Incident`) | `Incident` | GitHub-issue labels as the classification source: the page would depend on GitHub at render time [E4 Claude]. |
| `Auth::KitController` (`/auth/kit`, `/auth/kit/callback`) | Runs the OAuth authorize redirect and code exchange, with a `state` nonce in the session. | No (writes `KitConnection` via TokenManager) | `Kit::TokenManager` | OmniAuth strategy: no maintained Kit strategy found; the flow is two requests [E4 Claude]. |
| `WebhooksController` (`POST /webhooks/kit`) | Verifies the signature, records the delivery, enqueues `ProcessDeliveryJob`, returns 200. | No (writes via `Webhooks::Ingest`) | `Webhooks::Signature`, `Webhooks::Ingest` | Process inline in the request: Kit calls inside the request risk the 10 s limit [E2 developers.kit.com]. |
| `Webhooks::Signature` | Parses `X-Kit-Signature: t=…,v1=…`, checks `\|now − t\| ≤ 300 s` and HMAC-SHA256(secret, "{t}.{raw_body}") with `ActiveSupport::SecurityUtils.secure_compare`. | No | `KIT_WEBHOOK_SECRET` | `body`-only HMAC: does not match real deliveries [E1 SPK-001, 0/2]. |
| `Webhooks::Ingest` + `ProcessDeliveryJob` | Inserts one `WebhookEvent` per `events[].id` (insert-or-skip) and dispatches new ones by type. | **Yes: `WebhookEvent`** | `Milestones::Detector` | Dedupe on `X-Kit-Delivery`: a retried delivery may carry the same events under a new delivery id [A-05]; event id is the stable key [E1 SPK-001 body shape]. |
| `Milestones::Detector` + `TagMilestoneJob` | On `subscriber.created`, reads the list total and, when it crosses 100 / 1,000 / 1,337, records the milestone and tags that subscriber once. | **Yes: `Milestone`** | `Kit::Client` | Counting creates locally: drifts on deletes and on events we missed; Kit's `pagination.total_count` is the truth [E1 fixtures/external/kit/subscribers_list.total_count.json]. |
| `Kit::Client` | The only code that talks to Kit: Faraday with `Kit::Timing` (duration per call) and `Kit::RateCounter` (calls per minute) middleware, mapping 401/422/429/`invalid_grant` to typed errors. | No | Faraday, `Kit::TokenManager` | Net::HTTP direct: no middleware chain for timing and rate counts [E2 FM §4]. |
| `Kit::TokenManager` | Exchanges codes, refreshes when `expires_at − now < 24 h`, stores the newest token pair atomically, marks the connection `lost` on `invalid_grant`. | **Yes: `KitConnection`** | `kit.oauth.*` endpoints | Refresh lazily on first 401: the hourly check would then be the first caller to fail [E4 Claude]. |
| `Canary::Manifest` | Loads and validates `config/app_manifest.yml` (CON-003 schema) at boot; boot fails on an invalid manifest. | No (file) | — | Checks as plain classes with schedules in `recurring.yml`: two lists to keep in sync, which is exactly what CAP-005 forbids [E2 PO CAP-005]. |
| `Canary::Checks::*` + `RunCheckJob` | Each check returns pass/fail with evidence (the webhook round trip creates one new canary subscriber through the API and waits up to 120 s for its `subscriber.created` event, which SPK-001 measured at ~3–6 s [E1]); `RunCheckJob(check_id)` runs one and hands the result to the recorder. | **Yes: `CheckRun`** | `Kit::Client`, `Canary::Manifest` | One big nightly job: one failure hides the others' results [E4 Claude]. |
| `Canary::IncidentRecorder` | Opens one incident per failing check, attaches evidence, closes it on the next pass ("cause pending" if unclassified), and fires `Agent::Notify` on open. | **Yes: `Incident`** | `Incident`, `Agent::Notify` | Incident per failed run: violates CAP-006 [E2 PO]. |
| `Agent::Notify` | Opens a GitHub issue (label `incident`) with the incident id, check, evidence and template note; never sends secrets. | No | GitHub REST (`GITHUB_ISSUES_TOKEN`, fine-grained, issues:write on this repo only) | `repository_dispatch`: needs a token with contents write [E2 GitHub docs]; polling `/incidents.json` from a cron Action: up to an hour of delay and no visible audit trail [E4 Claude]. |
| `.github/workflows/agent.yml` | On `issues.opened` with label `incident`, runs the Claude Code Action (model Sonnet, `--max-turns 10`) to comment findings and, when confident, open a draft PR. | No | GitHub, owner's `CLAUDE_CODE_OAUTH_TOKEN` secret | Agent on the VPS: would need repo write and secrets on the server [E4 Claude]. |
| `script/book_check.py` | Fails when any `src/` file lacks a current `book/code/*.md` explanation. | No | git | Manual review only: drifts [E2 owner request]. |

**Dependency direction rules:** controllers → services (`Webhooks::*`, `Milestones::*`, `Board::*`, `Kit::TokenManager`) → `Kit::Client` / models. Only `app/lib/kit/` may require Faraday or name `api.kit.com`; only `Agent::Notify` may name `api.github.com`; models never call services. Enforced by `spec/architecture/boundaries_spec.rb`, which greps `app/` for `Faraday`, `api.kit.com` and `api.github.com` outside their allowed folders and fails on a match.

## 4. Data Architecture

- **Ownership map (one owner each):** `KitConnection` → `Kit::TokenManager`; `WebhookEvent` → `Webhooks::Ingest`; `Milestone` → `Milestones::Detector`; `CheckRun` → `RunCheckJob`; `Incident` → `Canary::IncidentRecorder` (cause and human minutes → `Admin::IncidentsController`). Solid Queue/Cache/Cable tables are owned by Rails.
- **Entities:**
  - `KitConnection`: `kit_account_id` (unique), `access_token`, `refresh_token` (both `encrypts` via Active Record encryption, keys from env), `expires_at`, `status` (active/lost), `refresh_reuse_accepted` (bool, last observed), timestamps.
  - `WebhookEvent`: `kit_event_id` (unique), `delivery_id`, `event_type`, `kit_created_at`, `subscriber_id`, `processed_at`. No email, no payload.
  - `CheckRun`: `check_id`, `status` (pass/fail/error), `duration_ms`, `evidence` (JSON: request line, status, response excerpt with emails masked, fixture diff), `ran_at`.
  - `Incident`: `check_id`, `title`, `evidence` (JSON, copied from the first failing run), `note` (template), `cause` (kit/ours/infra/pending, null while open and unclassified), `opened_at`, `closed_at`, `classified_at`, `human_minutes`, `github_issue_url`, `found_while_building` (bool, for the two DIS-001 seed entries). Partial unique index `(check_id) WHERE closed_at IS NULL`.
  - `Milestone`: `kit_connection_id`, `threshold`, `kit_subscriber_id`, `tagged_at`; unique `(kit_connection_id, threshold)`.
- **Consistency:** single SQLite writer, strong consistency inside a transaction. Job side effects on Kit are made safe by "insert the guard row, then call Kit" (milestones) and "dedupe on event id" (events). If the Kit tag call fails after the insert, `TagMilestoneJob` retries (3×, backoff) and leaves `tagged_at` null; the milestone-correctness check reports a null `tagged_at` older than 10 min as a failure.
- **Schema evolution:** Rails migrations only; `db/schema.rb` committed; the container runs `db:prepare` on start (PetCare pattern runs migrations on deploy [E3]).
- **Seeds:** `db/seeds.rb` creates the two DIS-001 timeline entries (cause kit, `found_while_building: true`, opened and closed 2026-11-29) idempotently.
- **Retention & privacy (PO §6):** `CheckRun` rows older than 90 days are deleted nightly; incidents are kept (they are the product). Evidence strings pass through `Evidence.mask` (email regex → `x@example.com`, `Bearer …` and `api_key` values → `<redacted>`) before saving.

## 5. Quality Attribute Scenarios  ⚠ VERIFICATION CONTRACT

All `spec/…` checks run with `./rd bundle exec rspec <path>` and WebMock blocking real HTTP. Live items run against `https://rails.pprasai.io` after deploy and are marked `requires_live` in the acceptance suite.

| ID | Attribute | Scenario (stimulus → response → measure) | Target | Verified by (deterministic check) |
|---|---|---|---|---|
| QA-01 | Latency | A validly signed delivery of 100 events arrives → controller verifies, ingests, enqueues → time to 200 | p95 < 1 s, max < 10 s over 50 deliveries | `spec/performance/webhook_latency_spec.rb` (50 signed deliveries of 100 events built from `fixtures/external/kit/webhooks/subscriber_created.json`, jobs not performed, asserts p95 and max); live: `script/live_webhook_timing.rb` reads the request log for `/webhooks/kit` |
| QA-02 | Security | A delivery with a bad v1, a missing header, `t` 301 s old, `t` 301 s in the future, or a replay of a valid delivery after 300 s → refused | 401 in every case; 0 `WebhookEvent` rows; 0 jobs enqueued | `spec/requests/webhooks_signature_spec.rb` (signs with a test secret by the SPK-001 scheme; time travel for stale/future) |
| QA-03 | Correctness (idempotency) | The same delivery is posted twice, and one event id appears in two different deliveries → processed | 1 `WebhookEvent` per event id; downstream handler called once | `spec/jobs/process_delivery_job_spec.rb` |
| QA-04 | Correctness | Two `subscriber.created` events both see `total_count ≥ 100` (run twice, then concurrently in two threads) → milestone handling | 1 `Milestone` row; tag endpoint requested exactly once (`assert_requested … times: 1`) | `spec/services/milestones/detector_spec.rb` |
| QA-05 | Reliability | Token with `expires_at` 23 h ahead when the hourly token check runs → refresh | refresh requested once; newest access and refresh tokens stored; `expires_at` = now + live `expires_in`; on `invalid_grant` the connection becomes `lost` and one incident opens | `spec/services/kit/token_manager_spec.rb` (fixtures `oauth_token.refresh.json`, `oauth_token.invalid_grant.json`); live: `requires_live` acceptance item runs `bin/rails kit:refresh_now` once |
| QA-06 | Correctness | The drift check sees a response missing a field from `Kit::ResponseShapes` three nights in a row, then a good response → incidents | exactly 1 incident opened, evidence contains the field diff, closed on the 4th run with cause pending | `spec/canary/checks/contract_drift_spec.rb` |
| QA-07 | Privacy | Schema and stored evidence are inspected | no column named `*email*`, `payload` or `raw_body`; no stored evidence string matches an email regex | `spec/architecture/privacy_spec.rb` (reads `ActiveRecord::Base.connection.columns` for every table; runs a check with an email in the stubbed response and scans `CheckRun.evidence`) |
| QA-08 | Correctness | Board rendered with (a) no incidents, (b) one open unclassified, (c) one closed kit, (d) one closed pending → counters | (a) both signs = days since `launch_date` from the manifest; (b) both show "investigating", neither resets; (c) Kit sign resets to days since `closed_at`; (d) neither resets, row listed as "cause pending" | `spec/services/board/summary_spec.rb` + `spec/requests/board_spec.rb` (renders 200, footer text "independent, not made by Kit") |
| QA-09 | Operability | Manifest lists a check with an unknown class or bad schedule → boot | boot raises with the check id; every manifest check has a recurring entry | `spec/canary/manifest_spec.rb` |
| QA-10 | Safety (agent) | An incident opens → `Agent::Notify` request body; workflow file parsed | issue body has no value of any env var named `*SECRET*`, `*TOKEN*`, `*KEY*`; workflow has `--max-turns 10`, a Sonnet model, an `incident` label filter, and a daily cap step (≤ 3 runs per UTC day); permissions are exactly `contents: write`, `pull-requests: write`, `issues: write`; the Action's prompt forbids merging and editing `config/app_manifest.yml`; `main` branch protection requires the owner's review, so a merge cannot happen without the owner | `spec/services/agent/notify_spec.rb` + `spec/architecture/agent_workflow_spec.rb` (YAML-parses `.github/workflows/agent.yml`) |
| QA-11 | Maintainability | Any commit that changes `src/` | every `src/` file has a current explanation | `python script/book_check.py` (exit 0) |
| QA-12 | Availability | Deployed container | `GET /up` = 200 and `GET /` = 200 over HTTPS | live acceptance item: `curl -fsS https://rails.pprasai.io/up` and `/` |

## 6. Cross-Cutting Concerns

- **Authentication & authorization:** public pages need none. `/admin/*` uses HTTP basic auth against `ADMIN_PASSWORD` (env), compared with `secure_compare`, and is only reachable over HTTPS through Caddy. `/webhooks/kit` is authenticated by signature only. OAuth callback requires the `state` nonce from the session. CSRF stays on for everything except the webhook endpoint.
- **Observability:** Rails request log with duration per request (QA-01 live). Every Kit call logs method, path, status and `duration_ms` from `Kit::Timing` (no tokens). Every `CheckRun` is a row and is shown on the page. Job failures go to the Solid Queue failed table and are surfaced by a `jobs:failed` count on `/admin`.
- **Failure handling:** Kit 401 → token check fails → incident; 429 → `Kit::RateLimited`, the job retries after `Retry-After` if present, else 60 s, at most 3 times. The 429 body shape is not captured [A-AS-02], so the client keys on status only. 5xx and timeouts (Faraday open 5 s, read 10 s) → retry 3× then fail the check. A failed GitHub issue call is logged and retried by the job; the incident exists regardless (the template note is always there).
- **Configuration & secrets:** all secrets from env (`.env` on the VPS, mode 600, read by compose; GitHub repo secrets for CI). Names: `KIT_CLIENT_ID`, `KIT_CLIENT_SECRET`, `KIT_REDIRECT_URI`, `KIT_WEBHOOK_SECRET`, `KIT_WEBHOOK_ENDPOINT_ID`, `SECRET_KEY_BASE`, `ACTIVE_RECORD_ENCRYPTION_*` (3), `ADMIN_PASSWORD`, `GITHUB_ISSUES_TOKEN`, `GITHUB_REPO`. No Rails credentials file is used in production (avoids shipping `master.key`). `KIT_API_KEY` is used only by local fixture capture and the live canary helper, never by the app at runtime.

## 7. Contracts Plan

| Contract | Type | Between | Risk tier |
|---|---|---|---|
| CON-days-since-001 Kit client and OAuth | HTTP client contract: endpoints from `external_deps.json`, response shape constants in `src/app/lib/kit/response_shapes.rb`, error mapping, refresh rules | App ↔ Kit API v4 / OAuth | high |
| CON-days-since-002 Webhook ingress | Event contract: headers, signature scheme, body schema, responses (200/401/400), dedupe rule | Kit → App | high |
| CON-days-since-003 Board, incident model and manifest | JSON Schema for `config/app_manifest.yml` and `/incidents.json`; incident state machine (open → closed, cause pending → classified); counter rules from PO A-03 | App internal + public readers + agent workflow | medium |

## 8. Implementation Strategy Seed

- **Build order:** Slice 0 walking skeleton (coming-soon page, `/up`, image on GHCR, compose behind host Caddy on 8003, remove `kamal` and `config/deploy.yml`, book chapters 01–04 and generated-file notes) → CAP-003 webhooks (endpoint 6030 is live and Kit may disable it while the site is down [PO R-04]) → CAP-002 OAuth → CAP-004 milestones → CAP-005/006 manifest, checks and incidents → CAP-001 full board → CAP-007 agent. The page goes live first because the deadline is a public claim (PO R-01).
- **Spikes before implementation:** none open. SPK-days-since-001 settled the signature scheme.
- **Architecture-level Definition of Done:** every QA check in §5 green; `boundaries_spec` green; `python script/book_check.py` exit 0; live items QA-05 (live part), QA-12 and one real webhook round trip pass against rails.pprasai.io.

## 9. Architecture Decision Log

| ADR ID | Decision | Alternatives rejected | Evidence class | Trade-off Record? |
|---|---|---|---|---|
| ADR-01 | Dedupe on `events[].id` with a unique index | `X-Kit-Delivery` id; in-memory set | [E1 SPK-001] [A-05] | No |
| ADR-02 | Milestone count from `pagination.total_count` | local counter | [E1 subscribers_list.total_count.json, captured 2026-11-29] | No |
| ADR-03 | Refresh at < 24 h remaining, store newest pair | refresh on 401 | [E1 DIS-001 expires_in 172800] | No |
| ADR-04 | Manifest generates the recurring schedule at boot (`Canary::Manifest.recurring_tasks` merged into Solid Queue's config) | separate `recurring.yml` entries | [E2 PO CAP-005] | No |
| ADR-05 | Agent triggered by an app-opened GitHub issue | `repository_dispatch`; cron polling | [E4 Claude] | No |
| ADR-06 | Env-only secrets, no credentials file in production | Rails credentials + `RAILS_MASTER_KEY` | [E4 Claude] | No |

## 10. Assumptions & Open Questions  ⚠ FREEZE GATE

| ID | Assumption / Question | Blocking? | Resolution path | Owner | Status |
|---|---|---|---|---|---|
| A-AS-01 | The GitHub "create issue" response shape is needed for `Agent::Notify`; it is not captured yet because the repo is not public (PO A-02) | No (blocks only the CAP-007 slice) | Capture with `check_fixtures capture` when the repo exists, before the CAP-007 slice starts | Parikshit Prasai | Open |
| A-AS-02 | Kit's 429 body shape is unknown; the client keys on status and `Retry-After` only | No | Error-state acceptance item uses a status-only stub; a real 429, if ever seen, is captured as a fixture | Parikshit Prasai | Accepted |
| A-AS-03 | Solid Queue recurring tasks can be supplied from code at boot (ADR-04); if not, a generated `config/recurring.yml` plus `manifest_spec` keeping them equal is the fallback | No | Verified in the CAP-005 slice; either path meets QA-09 | Parikshit Prasai | Accepted |
| A-AS-04 | The daily round-trip check adds one canary subscriber per run, so the canary list grows by one a day and will itself cross 100 around early March 2027 | No | Accepted and stated on the page's "how this works" section; a milestone caused by a canary is a real, honest milestone | Parikshit Prasai | Accepted |
| A-01 / A-02 | From PO §9 (server/DNS, public repo) | No | Owner confirms before deploy and CAP-007 | Parikshit Prasai | Open |

## 11. Review Log

| Date | Reviewer domain | Verdict | Issues raised (IDs) |
|---|---|---|---|
| 2026-11-29 | architecture | revise | ISS-AS-01: QA-10 agent permissions were contradictory ("no merge permission" next to `contents: write`); ISS-AS-02: round-trip check had no defined stimulus |
| 2026-11-29 | quality | revise | ISS-AS-03: QA-08 case (a) used an undefined "first deploy date" |
| 2026-11-29 | architecture | approve (v0.1.1) | ISS-AS-01 resolved in QA-10; ISS-AS-02 resolved in §3 RunCheckJob row and A-AS-04 |
| 2026-11-29 | quality | approve (v0.1.1) | ISS-AS-03 resolved: `launch_date` comes from the manifest (CON-003); every QA row names a runnable check |
