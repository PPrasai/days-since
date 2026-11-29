---
artifact_id: "CON-days-since-002"
artifact_type: contract
project: "days-since"
version: 0.1.2
state: frozen
risk_tier: high
depends_on: ["AS-days-since-001", "SPK-days-since-001"]
supersedes: null
owners: ["Parikshit Prasai"]
---

# Contract — Webhook ingress (Kit → `WebhooksController`)

> Realizes AS-days-since-001 §7 row "CON-days-since-002 Webhook ingress". **Machine-validatable:** the delivery and header schemas in §2 are extracted by `python script/contracts.py validate` and run against both real deliveries captured in SPK-days-since-001 and seeded violations; the signature test vector in §5 was computed from the real `raw_body` and is asserted by `spec/lib/webhooks/signature_spec.rb`. Results are in §6 [E1].

Evidence classes: `[E1]` measured · `[E2]` primary source · `[E3]` prior project · `[E4]` expert judgement (named) · `[A]` assumption.

## 1. Scope & Representation Rules

- **Crosses this boundary:** `POST https://rails.pprasai.io/webhooks/kit` from Kit (`User-Agent: Kit-Webhooks/2.0`) [E1 SPK-001 §3].
- **Ported verbatim from SPK-days-since-001 §3–4 (the authority):**
  - Headers: `User-Agent: Kit-Webhooks/2.0`, `Content-Type: application/json`, `X-Kit-Delivery: <int>`, `X-Kit-Signature: t=<unix>,v1=<hex>`.
  - "HMAC-SHA256(secret, "{t}.{raw_body}") == v1 | true, 2/2 | hex digest"; "HMAC-SHA256(secret, raw_body) == v1 | false, 2/2".
  - Body: `{"delivery_id": int, "events": [{"id": uuid, "type": str, "created": iso8601, "data": {"subscriber": {...}, "tag"?: {...}}}]}`.
  - Recommendation: "verify `t.raw_body` with constant-time compare, use the raw request bytes, reject when |now − t| > 300 s, dedupe on `events[].id`, accept any number of events per delivery."
- **Raw bytes:** the HMAC is computed over `request.raw_post` exactly as received, before any JSON parsing. Rails param parsing is skipped for this controller (`wrap_parameters false`; the body is read once).
- **Secret:** `KIT_WEBHOOK_SECRET`. If `KIT_WEBHOOK_SECRET_PREVIOUS` is set, a v1 matching either secret is accepted. This covers rotation, since the endpoint shape has `previous_secret_expires_at` [E1 webhook_endpoints_create.json].
- **Batch size:** 1 to 100 events per delivery [E2 developers.kit.com]. Only 1 per delivery has been observed [E1 SPK-001].
- **Order of work in the request (normative):** (1) size check, (2) signature + timestamp, (3) JSON parse + schema, (4) insert-or-skip one `WebhookEvent` per event id, (5) enqueue one `ProcessDeliveryJob` with the new event ids, (6) respond. No Kit call and no email write happen in the request.
- **Stored per event:** `kit_event_id`, `delivery_id`, `event_type`, `kit_created_at`, `subscriber_id` (from `data.subscriber.id` when present). Never `email_address`, `first_name`, `fields` or the raw body (PO §5, AS QA-07).
- **Out of scope:** delivery-history reconciliation (PO CAP-010).

## 2. Normative Content (authoritative)

<!-- schema: WEBHOOK_SIGNATURE_HEADER -->
```json
{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "title": "X-Kit-Signature header value",
  "type": "string",
  "pattern": "^t=[0-9]{9,11},v1=[0-9a-f]{64}$"
}
```

<!-- schema: WEBHOOK_DELIVERY -->
```json
{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "title": "Kit webhook delivery body",
  "type": "object",
  "required": ["delivery_id", "events"],
  "properties": {
    "delivery_id": {"type": "integer"},
    "events": {
      "type": "array",
      "minItems": 1,
      "maxItems": 100,
      "items": {
        "type": "object",
        "required": ["id", "type", "created", "data"],
        "properties": {
          "id": {"type": "string", "pattern": "^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$"},
          "type": {"type": "string", "minLength": 1},
          "created": {"type": "string"},
          "data": {
            "type": "object",
            "properties": {
              "subscriber": {
                "type": "object",
                "required": ["id"],
                "properties": {"id": {"type": "integer"}}
              }
            }
          }
        }
      }
    }
  }
}
```

<!-- schema: WEBHOOK_RESPONSE -->
```json
{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "title": "Our response body to Kit",
  "oneOf": [
    {"type": "object", "required": ["received", "duplicates"], "additionalProperties": false,
     "properties": {"received": {"type": "integer", "minimum": 0}, "duplicates": {"type": "integer", "minimum": 0}}},
    {"type": "object", "required": ["error"], "additionalProperties": false,
     "properties": {"error": {"enum": ["bad_signature", "stale", "malformed", "too_large"]}}}
  ]
}
```

### 2.1 Responses (normative)

| Condition (checked in this order) | Status | Body (`WEBHOOK_RESPONSE`) | Side effects |
|---|---|---|---|
| Body > 1 MiB | 413 | `{"error":"too_large"}` | none |
| `X-Kit-Signature` missing or not matching `WEBHOOK_SIGNATURE_HEADER` | 401 | `{"error":"bad_signature"}` | none |
| `\|now − t\| > 300 s` | 401 | `{"error":"stale"}` | none |
| v1 ≠ hex HMAC-SHA256(secret, "{t}.{raw_body}") under constant-time compare | 401 | `{"error":"bad_signature"}` | none |
| Signed, but the body is not JSON or fails `WEBHOOK_DELIVERY` | 400 | `{"error":"malformed"}` | log line with `X-Kit-Delivery` only |
| Valid | 200 | `{"received": n_new, "duplicates": n_seen}` | n_new rows, 1 job if n_new > 0 |

The timestamp is checked before the HMAC so that a stale replay costs no hash. Both give 401: the replay case (an old valid delivery) gets `stale` and a forged one gets `bad_signature` (AS QA-02).

### 2.2 Event dispatch (normative; `ProcessDeliveryJob`)

| `type` | Handler | Notes |
|---|---|---|
| `subscriber.created` | `Milestones::Detector.call(event)`, then `Canary::RoundTrip.observe(event)` | RoundTrip marks a pending round-trip run as seen when `subscriber_id` matches |
| `subscriber.tag_added` | none (recorded) | seen in SPK-001, not subscribed on endpoint 6030 |
| any other | none (recorded as-is, logged once per type) | unknown types are never dropped silently |

## 3. Invariants (acceptance criteria — each names its deterministic check)

| ID | Invariant | Enforced by | Deterministic check |
|---|---|---|---|
| I-01 | Both real deliveries validate; seeded bad headers and bodies are rejected | §2 schemas | `python script/contracts.py validate` |
| I-02 | Signature vector in §5 verifies; a 1-byte change to body, t or secret fails | `Webhooks::Signature` | `spec/lib/webhooks/signature_spec.rb` |
| I-03 | Each row of §2.1 gives its status, body and side effects | `WebhooksController` | `spec/requests/webhooks_signature_spec.rb` (QA-02) |
| I-04 | A replay of a valid delivery 301 s later → 401 `stale`; within 300 s → 200 with `duplicates` = n | timestamp window + unique index | same spec, with `travel` |
| I-05 | One event id → one `WebhookEvent`, across retries and different deliveries | unique index `webhook_events.kit_event_id` | `spec/jobs/process_delivery_job_spec.rb` (QA-03) |
| I-06 | No Kit HTTP call happens during the request | order of work §1 | request spec with `WebMock.disable_net_connect!` and `assert_not_requested` |
| I-07 | No email, name, fields or raw body stored | column list | `spec/architecture/privacy_spec.rb` (QA-07) |
| I-08 | p95 < 1 s for 100-event deliveries | ingest path | `spec/performance/webhook_latency_spec.rb` (QA-01) |
| I-09 | CSRF is skipped only on this action | controller | `spec/requests/csrf_spec.rb` (turns `allow_forgery_protection` on for the example, since the test env turns it off; a token-less POST to `/webhooks/kit` with a valid signature succeeds, and one to `/admin/incidents/:id` is rejected) |

## 4. Evolution & Compatibility

- Kit adding event fields or new event types is compatible (§2.2 "any other").
- A change to the header format, the HMAC input or the body envelope is a "Kit surprised us" event: the `signature_replay` and `webhook_round_trip` checks fail and open an incident. Changing this contract then needs `change_requested`, a new real delivery captured the SPK-001 way, and an updated §5 vector.
- Never changes: verify-before-parse, the 300 s window, dedupe on event id.

## 5. Sample Instances (validate against §2)

**Signature test vector** (normative for I-02). It was computed on 2026-11-29 from `fixtures/external/kit/webhooks/subscriber_created.json` `raw_body` (307 bytes, email already masked) with the SPK-001 scheme [E1]:

```text
secret    = "test_webhook_secret"
t         = 1795961459
message   = "1795961459." + raw_body
v1        = 5294329f72824611230578634b0c77b35fa66d62019c3afbb67fd715c41e334d
header    = "t=1795961459,v1=5294329f72824611230578634b0c77b35fa66d62019c3afbb67fd715c41e334d"
```

<!-- cases -->
```json
[
  {"schema": "WEBHOOK_DELIVERY", "file": "fixtures/external/kit/webhooks/subscriber_created.json", "pointer": "/raw_body", "parse_json": true, "expect": "valid"},
  {"schema": "WEBHOOK_DELIVERY", "file": "fixtures/external/kit/webhooks/subscriber_tag_added.json", "pointer": "/raw_body", "parse_json": true, "expect": "valid"},
  {"schema": "WEBHOOK_SIGNATURE_HEADER", "label": "test vector header", "expect": "valid",
   "instance": "t=1795961459,v1=5294329f72824611230578634b0c77b35fa66d62019c3afbb67fd715c41e334d"},
  {"schema": "WEBHOOK_RESPONSE", "label": "200 body", "expect": "valid", "instance": {"received": 1, "duplicates": 0}},
  {"schema": "WEBHOOK_RESPONSE", "label": "401 stale body", "expect": "valid", "instance": {"error": "stale"}},

  {"schema": "WEBHOOK_SIGNATURE_HEADER", "label": "seeded: captured header with redacted v1", "file": "fixtures/external/kit/webhooks/subscriber_created.json", "pointer": "/_capture/headers/x-kit-signature", "expect": "invalid", "path": "$"},
  {"schema": "WEBHOOK_SIGNATURE_HEADER", "label": "seeded: v0 scheme", "expect": "invalid", "path": "$",
   "instance": "t=1795961459,v0=5294329f72824611230578634b0c77b35fa66d62019c3afbb67fd715c41e334d"},
  {"schema": "WEBHOOK_SIGNATURE_HEADER", "label": "seeded: uppercase hex", "expect": "invalid", "path": "$",
   "instance": "t=1795961459,v1=5294329F72824611230578634B0C77B35FA66D62019C3AFBB67FD715C41E334D"},
  {"schema": "WEBHOOK_DELIVERY", "label": "seeded: empty events", "expect": "invalid", "path": "$.events",
   "instance": {"delivery_id": 1, "events": []}},
  {"schema": "WEBHOOK_DELIVERY", "label": "seeded: event id not a uuid", "expect": "invalid", "path": "$.events[0].id",
   "instance": {"delivery_id": 1, "events": [{"id": "123", "type": "subscriber.created", "created": "2026-11-29T14:10:59Z", "data": {}}]}},
  {"schema": "WEBHOOK_DELIVERY", "label": "seeded: subscriber id as string", "expect": "invalid", "path": "$.events[0].data.subscriber.id",
   "instance": {"delivery_id": 1, "events": [{"id": "80d693f3-e779-4867-9792-ebeed2dad527", "type": "subscriber.created", "created": "2026-11-29T14:10:59Z", "data": {"subscriber": {"id": "4412206103"}}}]}},
  {"schema": "WEBHOOK_DELIVERY", "label": "seeded: delivery_id missing", "expect": "invalid", "path": "$",
   "instance": {"events": [{"id": "80d693f3-e779-4867-9792-ebeed2dad527", "type": "subscriber.created", "created": "2026-11-29T14:10:59Z", "data": {}}]}},
  {"schema": "WEBHOOK_RESPONSE", "label": "seeded: leaking detail in error body", "expect": "invalid", "path": "$",
   "instance": {"error": "bad_signature", "expected": "abc"}}
]
```

## 6. Contract Validation (results — [E1], machine + date; recorded before submit_for_review)

| Run | What | Result |
|---|---|---|
| 1 | `python script/contracts.py validate` (Python 3.12.10, jsonschema 4.26.0), 2026-11-29: 3 schemas compile; both real SPK-001 deliveries (`raw_body` parsed) + 3 samples valid; 8 seeded violations | PASS: 5/5 valid, 8/8 rejected at the stated path |
| 2 | §5 vector: Python `hmac.new(b"test_webhook_secret", b"1795961459." + raw_body, sha256)` over the fixture's 307-byte `raw_body`, 2026-11-29 | `5294329f…e334d` (full value in §5) |

Validation script: `script/contracts.py validate` (extracts §2/§5 from this file).

## 7. External Reality Binding & Failure Semantics (AIP-aeom-core-008)

| Endpoint id (external_deps.json) | Captured fixture (real) | Error fixtures | Runtime schema | Visible behaviour on 401/403/429/5xx/timeout/empty |
|---|---|---|---|---|
| inbound: Kit webhook delivery (not an outbound call; no `external_deps.json` row) | `fixtures/external/kit/webhooks/subscriber_created.json`, `subscriber_tag_added.json` (SPK-001, real) | n/a (we produce the errors, §2.1) | `WEBHOOK_DELIVERY` via `src/config/contracts/webhook_delivery.schema.json` | Our 401/400/413 are logged with `X-Kit-Delivery` only. Kit's retry behaviour is unknown [PO A-05]; idempotency (I-05) makes retries safe. Silence (no deliveries) is detected by `webhook_round_trip` (CON-003), not here. |

## 8. Review Log

| Date | Reviewer domain | Verdict | Issues raised (IDs) |
|---|---|---|---|
| 2026-11-29 | security | revise | ISS-CON2-01: I-09 assumed CSRF answers 422 in specs, but the test env disables forgery protection, so the check would pass vacuously |
| 2026-11-29 | architecture | approve | none; §1 ports SPK-001 verbatim, verify-before-parse order is normative |
| 2026-11-29 | security | approve (v0.1.1) | ISS-CON2-01 resolved: I-09 now enables forgery protection in the example |
