---
artifact_id: "DIS-days-since-005"
artifact_type: discovery
project: "days-since"
version: 0.1.0
state: draft
risk_tier: low
depends_on: ["CON-days-since-001", "CON-days-since-002"]
supersedes: null
owners: ["Parikshit Prasai"]
discovered_during: "implement:D-19 (kit:register_webhook, create through the OAuth connection)"
implementation_paused: false
root_cause: external_api_reality
found_by: planning
---

# Discovery: webhook endpoints are scoped to the credential that created them; the create call's success status is inferred

## 1. What Was Being Attempted

Fix for the production incident "Webhook endpoint is not listed": endpoint 6030 was made with the API key, so the OAuth token lists 0 endpoints and `webhook_round_trip` fails with `endpoint_missing`. The owner approved D-19 option (a): register a new endpoint through the OAuth connection (`Kit::Client#create_webhook_endpoint`, rake `kit:register_webhook`).

## 2. What Was Discovered (observed facts only, evidence-tagged)

- A read-only check with the dev OAuth connection listed 0 webhook endpoints while the API key sees endpoint 6030 [E1 HANDOFF section 0, 2026-12-01]. Kit therefore scopes webhook endpoints to the credential that created them. This is not written in CON-001 or CON-002 [E1].
- `fixtures/external/kit/webhook_endpoints_create.json` records the request (`{"url": ..., "events": ["subscriber.created"]}`) and the 201 body, but its `http_status_note` says the 2xx code "was not recorded by curl"; 201 is inferred from the list showing the endpoint. The create call was made with the API key, never with an OAuth token, so it is UNVERIFIED that an OAuth bearer token is allowed to create endpoints and that the response carries `secret` [A].
- The captured body holds a `secret` (redacted in the fixture), which the frozen schema WEBHOOK_ENDPOINTS_CREATE requires [E1 CON-001 section 2].
- The contract names the client method `create_webhook_endpoint(url:, events:)`. The owner's brief names `create_webhook_endpoint(target_url:, event_name:)`. The build follows the brief (one event per call); the wire body is the captured `{url, events: [event_name]}` [E1].

## 3. Impacted Knowledge

| Artifact ID | Section | Nature of impact (missing / wrong / incomplete) | Blocking? |
|---|---|---|---|
| CON-days-since-001 | section 1 method table, `create_webhook_endpoint` and `kit.webhook_endpoints.create` row | incomplete: says only `kit:webhook:recreate` uses it; scoping per credential unwritten | No |
| CON-days-since-002 | section 1 Secret | incomplete: a new endpoint has a new secret; `KIT_WEBHOOK_SECRET` must follow it | No |

## 4. Proposed Knowledge Update

Accept and document. If the first real run (owner-run) shows Kit answers 403/401 for OAuth creates, or returns no `secret`, log the result here and fall back to option (b). When CON-001 is next revised, record that endpoints are credential-scoped and rename the row's task to `kit:register_webhook`.

## 5. Governance Triage (Harness/authority completes)

| Field | Value |
|---|---|
| Risk tier assigned | low |
| Action (update artifact / spike / accept & document / reject) | accept & document |
| change_requested raised on | none |
| Implementation resume condition | none (nothing is paused) |

## 6. Lesson for the Harness (AIP-aeom-core-007)

When a capture is made with one credential and production uses another, capture the list call with the production credential too: a green fixture from the wrong credential hid this for two days. Candidate line for the `external-apis` stack pack.
