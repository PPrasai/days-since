---
artifact_id: "SPK-days-since-001"
artifact_type: spike_report
project: "days-since"
version: 0.1.0
state: frozen
risk_tier: low
depends_on: []
supersedes: null
owners: ["Parikshit Prasai"]
question: "Does a real Kit webhook delivery carry X-Kit-Signature with v1 = hex HMAC-SHA256(secret, t + '.' + raw_body), and what does the delivery body look like?"
time_box: "1 hour"
code_location: "session scratchpad spike-webhook/ (listener.py, deliveries/) — outside the repo, never merged"
---

# Spike Report — real Kit webhook delivery and signature

## 1. Question & Success Criteria

- **Question (from front-matter):** as above.
- **Decided in advance:** YES = at least one real delivery whose v1 matches HMAC-SHA256(secret, "{t}.{raw_body}"). NO = deliveries arrive but no candidate scheme matches. INCONCLUSIVE = no delivery within 5 minutes.

## 2. Method

2026-11-29, ~14:08–14:12 UTC. A throwaway Python HTTP listener on the owner's PC, exposed by a Cloudflare quick tunnel (cloudflared 2024.12.2 in Docker, QUIC; HTTP/2 failed under the Norton TLS proxy). A temporary webhook endpoint (id 6032) was created through `POST /v4/webhook_endpoints` for `subscriber.created` and `subscriber.tag_added`. Then a canary subscriber was created (`POST /v4/subscribers`) and tagged (`POST /v4/tags/26586596/subscribers/{id}`). Both HMAC candidates were computed with the secret returned at creation. The endpoint was deleted afterwards (`DELETE` → 204).

## 3. Results (raw, reproducible)

| Measurement | Value | Conditions |
|---|---|---|
| Deliveries received | 2 (`subscriber.created`, `subscriber.tag_added`) | one event per delivery |
| Time from API call to delivery | ~3–6 s | subscriber created 14:10:58Z, delivery 14:10:59Z event time; listener wrote both by 14:11:02 local check |
| Headers | `User-Agent: Kit-Webhooks/2.0`, `Content-Type: application/json`, `X-Kit-Delivery: <int>`, `X-Kit-Signature: t=<unix>,v1=<hex>` | through Cloudflare (adds X-Forwarded-*) |
| HMAC-SHA256(secret, "{t}.{raw_body}") == v1 | true, 2/2 | hex digest |
| HMAC-SHA256(secret, raw_body) == v1 | false, 2/2 | |
| Body shape | `{"delivery_id": int, "events": [{"id": uuid, "type": str, "created": iso8601, "data": {"subscriber": {...}, "tag"?: {...}}}]}` | fixtures/external/kit/webhooks/*.json |
| Invalid event name | 422 `"<name> is not a subscribable event type"` | creation-time validation |

## 4. Conclusion

- **Answer:** YES.
- **Confidence and limits:** two deliveries, one event each. Does not show batching (up to 100 events per delivery is documented [E2]), retry behaviour, or secret rotation (`previous_secret_expires_at` exists in the endpoint shape).
- **Recommendation:** verify `t.raw_body` with constant-time compare, use the raw request bytes, reject when |now − t| > 300 s, dedupe on `events[].id`, accept any number of events per delivery.

## 5. Knowledge Propagation (Harness completes)

| Field | Value |
|---|---|
| Evidence consumed by (artifact ID §) | FM-days-since-001 §5 U-01; AS-days-since-001 §5; CON-days-since-002 |
| Spike code deletion | Recorded post-freeze as a `spike_code_deleted` ledger event |

## 6. Review Log

| Date | Reviewer domain | Verdict | Issues raised (IDs) |
|---|---|---|---|
| 2026-11-29 | architecture | approve | none |
| 2026-11-29 | quality | approve | none; raw numbers present, limits stated |
