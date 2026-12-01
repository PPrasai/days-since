# Book notes for Slice 3 (Milestone Confetti) and Slice 4 Part B

For whoever rewrites chapters 00 to 05 and the glossary. I did not touch those files. The per-file explanations are already in book/code/*.md.

## What Milestone Confetti is and how it flows

A reader counts when the Kit subscriber total reaches 100, 1,000 or 1,337 (the manifest thresholds, `Canary::Manifest.milestones`). The app records that moment and tags the subscriber who crossed it with `milestone-reader` in Kit, so the owner can send that person a message.

1. Kit posts a signed `subscriber.created` webhook. `Webhooks::Ingest` stores the event, queues `ProcessDeliveryJob`.
2. `ProcessDeliveryJob` calls `Milestones::Detector.call(event)`. The detector works out, with no Kit call, which thresholds are above the connection's baseline and have no row. If none, it stops (no token, no Kit call).
3. Otherwise it reads the subscriber total (`Kit::Client#subscriber_total`) and inserts one `milestones` row for every pending threshold the total has reached, in one `insert_all` with `unique_by: (kit_connection_id, threshold)`. The unique index is the only guard against two events recording the same milestone. Only the rows that were really inserted get a `TagMilestoneJob`, and one `milestone_correctness` run is queued 11 minutes later.
4. `TagMilestoneJob` calls `Milestones::Tagger`, which lists the tags, finds `milestone-reader` (ignoring case and outer spaces, lowest id wins) or creates it, then tags the subscriber. It stores Kit's `tagged_at` on the row.
5. Rate limits and outages are retried by `KitRetry` (4 tries, waits 5, 10, 20 s or `Retry-After`, whichever is longer). Anything else raises and shows in Solid Queue's failed table.

A baseline of 100 never earns milestone 100 (I-10: the milestone must be crossed after connecting).

## How the two checks work

token_health (hourly): reads the connection state, asks `Kit::TokenManager.fresh_token` (never `refresh!`), calls `GET /v4/account`, and compares Kit's refresh-token-reuse flag with the one the previous run recorded. Fail: login lost, 401, or the flag flipped. Error: 429, 5xx, timeout, drift, no connection. Evidence has exactly eight keys and no token or Kit text.

milestone_correctness (daily and 11 minutes after a milestone): rule 1 needs no Kit call (an untagged row older than 10 minutes), rule 2 makes one Kit read (a threshold the total has passed with no row). A fail beats an error.

## Surprises worth a sidebar

- Rails 7 and later DO set `created_at`/`updated_at` in `insert_all` by default. The detector still passes them explicitly, so every row of one call has the same `Time.current`, and the correctness check reads `created_at`.
- Active Job writes an exception's message to the log. Kit's error messages can hold names or emails, so `TagMilestoneJob` re-raises Kit errors with a fixed message (`e.exception("...")` keeps the class and the extra fields).
- `retry_on` with a lambda cannot see the error (only the try number), and adds random jitter, so a shared `KitRetry` concern with `rescue_from` + `retry_job` is used. The amended Slice 1 spec pins `rescue_handlers` to exactly two classes.
- `let!` and `before` run in the order written, so the fake clock must be set before a `let!` that builds a connection with "30 hours left".
- The captured subscribers list is empty (the account has no subscribers), so the probe spec builds one subscriber by hand.
- After a refresh and its probe, the last stored `expires_in` is the probe's (172799), not the refresh's (172800).
- A `Struct` stand-in, not an `instance_double`, is needed when two threads share the fake client.

## New terms for the glossary

KitRetry, `rescue_from`, `retry_job`, `executions`, `insert_all` with `unique_by` and `returning`, Active Support concern (`included do`), `Data.define`, beginless range (`...x`), `exception(msg)`, `travel_to`, `perform_enqueued_jobs(only:)`, `have_been_enqueued`, `instance_double`, threshold, baseline, tagged_at, milestone.

## Re-running a stuck milestone

`bash rd bin/rails runner 'TagMilestoneJob.perform_later(<milestone id>)'`. A tagged or missing row is skipped, so it is safe to repeat. Find the id with `bash rd bin/rails runner 'p Milestone.untagged.pluck(:id, :threshold)'`.

## Measured spec time and cuts

The new and changed Slice 3 / Part B specs ran in about 30 s of example time (146 to 199 examples in one container, plus about 27 s of Rails load). No D10 cut was needed: the two-thread property stays at 15 cases, and the single-thread property at 200 cases.

## Live check

`script/live_checks.sh milestone` refuses unless `LIVE_MILESTONE_OK=1` (tested without Kit by `script/test_live_checks_milestone.sh`). With the opt-in it runs `rake kit:milestone_probe`, which tags the first active subscriber named Canary. `rd` now forwards `LIVE_MILESTONE_OK` into the container for that.
