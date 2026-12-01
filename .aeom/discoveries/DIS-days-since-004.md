---
artifact_id: "DIS-days-since-004"
artifact_type: discovery
project: "days-since"
version: 0.1.0
state: draft
risk_tier: low
depends_on: ["CON-days-since-001", "ACC-days-since-001"]
supersedes: null
owners: ["Parikshit Prasai"]
discovered_during: "evaluate:CAP-004 (AC-044, 2026-12-01)"
implementation_paused: false
root_cause: spec_error
found_by: evaluator
---

# Discovery: AC-044 asks for Kit's 422 message in evidence, the privacy rule forbids Kit free text in evidence

## 1. What Was Being Attempted

Evaluating AC-044. Its `then` says the round trip's 422 on subscriber create records "Kit's 422 message in the evidence". CON-001 section 2 row kit.subscribers.create says the same.

## 2. What Was Discovered (observed facts only, evidence-tagged)

- `webhook_round_trip.rb:46` records only `failure: rejected` and `http_status: 422`. The spec asserts the evidence has no `message` key [E1, evaluator report eval-CAP-004-20261130T2150Z.md].
- This was a deliberate Part A review decision: Kit free text (which can echo the email address or names) must not reach evidence, notes, logs or the public board (Evidence.mask) [E1 review-CAP-002.md and the Part A review, HANDOFF section 0].
- The fixture message is "Email address can't be blank; Email address is invalid" [E1 fixture subscribers_create.422.json]. It is a validation text, but nothing guarantees Kit never echoes the submitted value.

## 3. Impacted Knowledge

| Artifact ID | Section | Nature of impact | Blocking? |
|---|---|---|---|
| ACC-days-since-001 | AC-044 then | wrong: demands Kit free text in public evidence | Yes for AC-044 only |
| CON-days-since-001 | section 2 row kit.subscribers.create | wrong: same | No |

## 4. Proposed Knowledge Update

Change AC-044 and CON-001 to say: record the reason code and the HTTP status 422 in the evidence, never Kit's message text. Alternative (owner choice): record the message only after a fixed allowlist mask of known validation phrases. Lowest-risk default applied by the build: keep the privacy rule, record the code and status. AC-044 stays failed (fail_count 1) until the owner decides.
