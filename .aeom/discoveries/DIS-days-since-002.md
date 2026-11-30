---
artifact_id: "DIS-days-since-002"
artifact_type: discovery
project: "days-since"
version: 0.1.0
state: draft
risk_tier: low
depends_on: ["CON-days-since-002"]
supersedes: null
owners: ["Parikshit Prasai"]
discovered_during: "implement:CAP-003 (sprint contract review, Slice 1)"
implementation_paused: false
root_cause: spec_error
found_by: evaluator
---

# Discovery: Rails 8 parses a JSON body before the webhook controller runs

## 1. What Was Being Attempted

Building `WebhooksController` so that the signature is verified over the raw bytes before the body is parsed, and so that the body is read once and never logged (CON-days-since-002 section 1 and 2.1, AC-025).

## 2. What Was Discovered (observed facts only, evidence-tagged)

- CON-002 section 1 names `wrap_parameters false` as the way "Rails param parsing is skipped for this controller". That setting only stops parameter wrapping. It does not stop parsing [E1 actionpack 8.1.4.1, `ParamsWrapper#_wrapper_enabled?`, read in the `./rd` container by the Slice 1 evaluator review].
- `ActionController::Instrumentation#process_action` builds its payload with `request.filtered_parameters` before any `before_action` runs. That call parses a valid JSON body with the JSON param parser. A body that is not valid JSON is rescued and gives `{}`, so Rails does not answer 400 itself [E1 same source].
- Result without a fix: an unsigned but valid JSON body is parsed before our code, and the Rails log gets a `Parameters:` line with `first_name` and the subscriber id in clear (the `email_address` value is masked by the `:email` parameter filter). This breaks "verify before parse", "read once", AC-025 "log the X-Kit-Delivery id only" and the intent of QA-07 [E1].
- Reproduced while building: with the fix removed, 9 request-spec examples fail, and the log line reads `Parameters: {"delivery_id" => 19473722, "events" => [{... "first_name" => "Canary2", "email_address" => "[FILTERED]"}}` [E1 spec run 2026-11-29, `bash rd bundle exec rspec spec/requests/webhooks_signature_spec.rb`].
- `ActionDispatch::Request#request_parameters=` is public. Setting it to `{}` in a `process_action` override on the controller, before `super`, makes Rails skip parsing and logging the body. With that override the same 9 examples pass [E1].

## 3. Impacted Knowledge

| Artifact ID | Section | Nature of impact (missing / wrong / incomplete) | Blocking? |
|---|---|---|---|
| CON-days-since-002 | section 1 "Raw bytes" | incomplete: names `wrap_parameters false` as the mechanism, which is necessary but not sufficient | No |

## 4. Proposed Knowledge Update

Implementation detail only; the contract rule (verify before parse, body read once, delivery id only in the log) is unchanged. `WebhooksController` uses `wrap_parameters false` plus a `process_action` override that sets `request.request_parameters = {}`. Specs enforce it: the JSON parse spy, the whole-log capture, and the text rule in `spec/architecture/boundaries_spec.rb`. If CON-002 is revised for another reason, section 1 can name the override instead of `wrap_parameters false`.

## 5. Governance Triage (Harness/authority completes)

| Field | Value |
|---|---|
| Risk tier assigned | low |
| Action (update artifact / spike / accept & document / reject) | accept & document; implementation detail, contract rule unchanged |
| change_requested raised on | none |
| Implementation resume condition | n/a (not paused) |

## 6. Lesson for the Harness (AIP-aeom-core-007)

| Field | Value |
|---|---|
| Generalizable lesson (one line, imperative) | When a body must be verified before it is parsed, stop the framework from parsing and logging it first; check the request log for the body after a spec run. |
| Gotcha pack it belongs to (`aeom/knowledge/gotchas/<pack>.md`), or `project-only` | rails (new pack, SPEC section 5.5) |
| Acceptance item class that would have caught it earlier | a request spec that captures the whole Rails log and a JSON.parse spy (tests 31 and 32 of the CAP-003 sprint contract) |
| Appended to pack on (date) | pending (when this discovery freezes) |

## 7. Review Log

| Date | Reviewer domain | Verdict | Issues raised (IDs) |
|---|---|---|---|
| 2026-11-29 | evaluator (Opus review of the CAP-003 sprint contract) | found | none |
