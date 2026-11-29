# Sprint contract: Slice 0, walking skeleton

Source of truth: SPEC-days-since-001 §2 row 0, §5.3, §5.4; CON-001 (account only); AS §3 layering.
Acceptance items carried: **AC-006** (public page answers; live; verified after deploy, so it stays open until the owner confirms A-01 and DNS).
The slice DoD is `build_gate.py --stage full` green, not capability-scoped.

## Scope (everything below is required, nothing else is)

1. `/` coming-soon page: title, one line on what this is, footer "independent, not made by Kit". `/up` answers 200.
2. Dev queue DB so Solid Queue runs inside Puma in development (SPEC §5.4). `bash script/init.sh` keeps `ds-dev` alive and a job can run.
3. Remove the `kamal` gem and `config/deploy.yml`. Add `json_schemer`. No other gem without a one-line reason in the book.
4. `Kit::Client#account`, `Kit::Timing`, and `bin/rails kit:ping` making one real `GET /v4/account` with `KIT_TEST_ACCESS_TOKEN`; prints status and account id, or the typed error. Response checked through the runtime schema from `src/config/contracts/` (never a cast).
5. Production Dockerfile (Thruster on container port 80, `BUNDLE_WITHOUT=development:test`); `docker build` succeeds.
6. `deploy/` (compose.yaml on `127.0.0.1:8003`, deploy.sh, bootstrap-vps.sh, Caddy block, README) adapted from `../petcare/deploy/`. Scripts and instructions only. Never log in to the VPS or Hostinger.
7. `.github/workflows/ci.yml` (steps: rspec, rubocop, brakeman --no-pager, `python script/book_check.py`, `python script/contracts.py check`; on push and PR) and `deploy.yml` (GHCR image `ghcr.io/pprasai/days-since:<sha>`).
8. `script/live_checks.sh <name>` with subcommands `site`, `refresh`, `round_trip`, `milestone`, `freshness`; unbuilt ones print "not built yet" and exit 1; no argument runs all; `site` is real (GET `PUBLIC_BASE_URL/` and `/up`).
9. `spec/architecture/boundaries_spec.rb` (AS §3) green.
10. `-v …/fixtures:/fixtures:ro` added to `./rd` and `script/init.sh` (SPEC §5.4). `rd` is already done by the harness session. `script/init.sh` is editable: add the fixtures mount, and make it delete a stale `src/tmp/pids/server.pid` before starting (pid 1 is always alive in a fresh container, so Rails refuses to boot).
11. Book: short notes for every generated file under `src/` and chapters 01 to 04 started; `python script/book_check.py` exit 0.

## Tests written first (red, then green)

- Fixture paths: specs read `/fixtures/external/kit/account_get.json` and `account_get.401.json` (use `body`). In CI there is no `/fixtures` mount, so a spec helper resolves `ENV["FIXTURES_DIR"]`, else `/fixtures`, else `../fixtures` relative to `src/`; `ci.yml` checks out the whole repo.
- `Kit::Client#account` covers every CON-001 �2.1 row (I-03, I-04) with typed classes `Kit::Unauthorized` (401), `Kit::Unavailable` (5xx, `Faraday::ConnectionFailed`, timeout; and 429 maps to `Kit::RateLimited` per CON-001 §2.1, with `retry_after` from the header, else 60), `Kit::ShapeDrift` (body fails the schema, never a cast). Asserts open timeout 5 s and read timeout 10 s.
- `Kit::Timing` log line carries method, path, status and duration and never a token (I-10); the `kit:ping` spec asserts the token value is absent from its output.
- `boundaries_spec` also fails when any `app/` file outside `app/lib/kit/` names `api.kit.com`, `Faraday` or `X-Kit-Api-Key` (I-09).
- `spec/lib/kit/` and `spec/lib/webhooks/` exist (the latter may hold only `.keep`) so the contract-stage `kit-client-replay` check loads. The `webhooks` directory fills in Slice 1.
- request spec: `GET /` 200 with title text and footer text; `GET /up` 200.
- rake task spec for `kit:ping` output format with a stubbed client.
- queue: a spec that `config.active_job.queue_adapter` is `:solid_queue` in development config, and the queue DB entry exists.

## Verification per item

| Item | How |
|---|---|
| AC-006 | No mark in this slice. Supporting evidence only: `PUBLIC_BASE_URL=http://localhost:3000 bash script/live_checks.sh site` exits 0 (greps `not made by Kit`, never `curl -k`), and exits non-zero against a stopped server. Evaluator also drives `/` at 390 and 1280 px (extra, not an AC-006 step). The live pass on rails.pprasai.io waits for the owner (A-01 DNS + VPS bootstrap). |
| Queue works | Enqueue a trivial job on ds-dev and see it complete within 30 s (probe via `rails runner` in the container); `ds-dev` still running after ~30 s; a spec covers the dev branch of the Puma plugin condition (�5.4). |
| Production image | `docker build` succeeds, then `docker run` it with dummy env and `curl /up` on container port 80 returns 200 (proves Thruster starts under production env). |
| Slice DoD | `build_gate.py --stage full` and `--stage contract` green; `python script/contracts.py check` exit 0; `init.sh` then `/up`; `bash rd bin/rails kit:ping` prints a real HTTP status from api.kit.com; `docker build` of the production image. |

## Out of scope

Webhooks, OAuth, models beyond what Solid Queue needs, the board, any deploy action. Pushing to GitHub and touching the VPS need the owner.
