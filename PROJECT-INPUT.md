# Days Since: Kit app canary (Rails POC) — source overview

Mirror of the owner's Claude Doc https://claude.ai/artifact/2qqqoM3eNsFT8kzsgMcHpg (rev 13, 2026-11-29). The doc is the source of truth; this copy keeps the repo self-contained.

## The idea
A small real Kit app in Rails, wrapped in a system that keeps it healthy with almost no human time, and a public page that shows how well that works. The page leads with a big factory-style sign: **"Days since Kit surprised us: 0"**.

- **The app (the guinea pig):** Milestone Confetti. When a creator's list hits 100, 1,000 or 1,337 subscribers, it tags that subscriber as the milestone reader so the creator can thank them.
- **The canary:** checks that run every night and on every webhook, and that catch it when Kit's API, our code, or the internet does something unexpected.
- **The agent:** when a check fails, it writes the incident note, finds the likely cause and drafts a fix PR. Human reviews and merges.
- **The page:** the counter, every surprise so far, time to fix, and how many human minutes each one took.

Why Kit will care: the posting asks the Apps squad to drive each app's maintenance toward zero human time, to build shared pieces every app can use (load tests, app manifests, runbooks), and to measure reliability, time to fix and maintenance cost. The checks are generated from an app manifest, so the same canary could watch any app in the catalog.

## What the canary checks
| Check | How it runs | What it catches |
|---|---|---|
| Contract drift | Nightly: call every endpoint in the manifest and compare the response shape with the recorded real fixture | Kit renames, removes or retypes a field |
| Webhook round trip | Nightly: create a canary subscriber through the API, wait for `subscriber.created`, record the delay, then clean up | Webhooks late, missing, or our endpoint down |
| Signature and replay | Every delivery: check `X-Kit-Signature`, reject anything older than 5 minutes, skip event ids already seen | Secret rotation mistakes, replayed or forged calls, double processing |
| Delivery reconciliation | Hourly: compare Kit's delivery history with what we processed | Silent drops, our errors, slow replies |
| Token health | Refresh before expiry and store the new refresh token; alert on `invalid_grant` | Creators quietly disconnected |
| Rate budget | Count calls per minute against the 600/min OAuth limit; log every 429 | A sync burst about to get throttled |
| Milestone correctness | Nightly: compare our subscriber count with Kit's and check each milestone was tagged exactly once | Missed or doubled milestone tags |
| Load test (shared) | On demand: replay 1,000 recorded webhook events in deliveries of 100 | An endpoint that can't keep up |

## The agent loop
1. A check fails and saves its evidence: request, response, diff against the fixture, logs.
2. The agent reads that evidence with the manifest, the runbook and recent commits, then writes an incident note: what broke, likely cause (Kit changed, our bug, or infrastructure), who is affected.
3. If confident, it opens a draft PR with the code change, the test and, if needed, a re-recorded fixture (always labelled).
4. A human reviews, merges or closes, and confirms the cause. Human minutes come from GitHub review timestamps.
5. The agent adds what it learned to the runbook.

Guardrails: the agent can't merge, can't change check thresholds or the manifest, never sees secrets, gets payloads with emails masked. Evals: planted failures (renamed field, dead token, bad signature, slow endpoint).

## The public page
Two signs: **Days since Kit surprised us: N** and **Days since we surprised ourselves: M**. Below: a row of checks (green/red, last run), a timeline of every surprise (date, what happened, cause, time to fix, human minutes, links), this month's numbers (uptime, median webhook delay, median time to fix, human minutes), and "How this works". The counter starts at 0 on launch day; surprises found while building are logged honestly. Footer: independent project, not made by Kit.

## Plan and decisions since the doc
- Live by 2026-12-01, built through AEOM (lightweight).
- Owner decisions 2026-11-29: no LLM API key in the app (template notes); agent loop via the Claude Code GitHub Action on the owner's subscription, capped; Ollama/fine-tuning out of scope for now; Ruby runs in Docker.
