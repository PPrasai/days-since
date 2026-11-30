---
artifact_id: "DIS-days-since-003"
artifact_type: discovery
project: "days-since"
version: 0.1.0
state: draft
risk_tier: low
depends_on: ["CON-days-since-002", "CON-days-since-003"]
supersedes: null
owners: ["Parikshit Prasai"]
discovered_during: "implement:CAP-005-006 (sprint contract review, Slice 4 Part A, resolution 8)"
implementation_paused: false
root_cause: spec_error
found_by: planning
---

# Discovery: Canary::RoundTrip.observe stays a no-op, the WebhookEvent row is the proof

## 1. What Was Being Attempted

Building the `webhook_round_trip` check (CON-days-since-003 section 1.1). The Slice 1 stub `Canary::RoundTrip.observe(event)` was written as the place where "a pending round-trip run is marked as seen when the event's subscriber_id matches" (comment in `app/services/canary/round_trip.rb`, CON-days-since-002 section 2.2 dispatch).

## 2. What Was Discovered (observed facts only, evidence-tagged)

- The check and the webhook job can run in different processes (the check in a Solid Queue worker, the delivery in Puma). Any in-memory "pending run" that `observe` could mark is not visible to the other process [E1 sprint review resolution 8, read in `.aeom/sprints/CAP-005-006.md`].
- The `WebhookEvent` row that `ProcessDeliveryJob` stores is already shared state and already carries the two facts the check needs: `event_type` and `subscriber_id`, plus `created_at` [E1 `db/schema.rb`].
- So the check polls `WebhookEvent` (every 2 s, up to 120 s, only rows created after the run started) and needs nothing from `observe` [E1 `spec/canary/checks/webhook_round_trip_spec.rb`, happy path and late-event examples].
- The job still calls `observe` once per `subscriber.created` (CON-002 section 2.2 dispatch order is unchanged and covered by `process_delivery_job_spec.rb`), so removing the call would change a frozen contract for no gain [E1].

## 3. Impacted Knowledge

| Artifact ID | Section | Nature of impact (missing / wrong / incomplete) | Blocking? |
|---|---|---|---|
| CON-days-since-002 | section 2.2 dispatch ("Canary::RoundTrip.observe") | incomplete: names a hook that stays empty; the proof is the WebhookEvent row | No |
| CON-days-since-003 | section 1.1 webhook_round_trip | none: already describes polling WebhookEvent | No |

## 4. Proposed Knowledge Update

Accept and document. `Canary::RoundTrip.observe` stays a no-op on purpose, and its comment says so. No contract text has to change. If CON-002 is revised for another reason, section 2.2 can say the hook is kept for a future in-process signal and that the canary reads the WebhookEvent row. Revisit only if the check ever needs to be faster than a 2 s poll.

## 5. Governance Triage (Harness/authority completes)

| Field | Value |
|---|---|
| Risk tier assigned | low |
| Action (update artifact / spike / accept & document / reject) | accept & document |
| change_requested raised on | none |
| Implementation resume condition | none (nothing is paused) |

## 6. Lesson for the Harness (AIP-aeom-core-007)

| Field | Value |
|---|---|
| Generalizable lesson (one line, imperative) | Prove a cross-process event by reading the shared row, never by marking a flag in memory. |
| Gotcha pack it belongs to (`aeom/knowledge/gotchas/<pack>.md`), or `project-only` | project-only |
| Acceptance item class that would have caught it earlier | none needed: caught in sprint contract review |
| Appended to pack on (date) | |

## 7. Review Log

| Date | Reviewer domain | Verdict | Issues raised (IDs) |
|---|---|---|---|
