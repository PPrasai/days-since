# 03. Kit's API as we found it

This chapter grows with every slice. Each fact has a source: a real capture in `fixtures/external/kit/` (marked [E1]) or Kit's documentation (marked [E2]). We do not guess shapes.

## How we call Kit

Base URL: `https://api.kit.com`. Version 4 of the API, so paths start with `/v4/`.

Authentication from the app: `Authorization: Bearer <access_token>`. Scripts that capture fixtures use an `X-Kit-Api-Key` header instead, and the app never does (rule I-09).

All bodies are JSON. The Ruby side is one class, `Kit::Client`, which uses Faraday. A middleware, `Kit::Timing`, writes one log line per call with the method, path, status and duration, and never anything else. The client's timeouts are 5 s to connect and 10 s to read. It does not retry: a background job decides about retries.

## GET /v4/account

The only endpoint Slice 0 uses. The captured answer is [account_get.json](../fixtures/external/kit/account_get.json) [E1]. The part we read, `account`, has `id`, `name`, `plan_type` and a `plan` with `plan_type` and `on_trial`. The real answer has more fields (sending addresses, dates, and a `user` block). The schema lists only the fields we use, and extra fields are allowed, so a field Kit adds is not drift. A missing or retyped listed field is drift.

On 2026-11-29 the Kit account was on a trial (`on_trial: true`, lapse date 2026-12-13) [E1 account_get.json]. That date matters for the project (risk R-03).

**Proved with a real call.** `bin/rails kit:ping`, run on 2026-11-29 with the test access token, printed `HTTP 200, account id 3026017`. This is the walking skeleton's one real external call. The log line it produced was `kit GET /v4/account status=200 duration_ms=1429.3`. [E1]

## Errors we map

From the contract (CON-001 section 2.1):

| Kit answers | Our error | Notes |
|---|---|---|
| 401 | `Kit::Unauthorized` | Body has `errors: [...]` |
| 422 | `Kit::Unprocessable` | Message is Kit's `errors` joined with `; ` |
| 429 | `Kit::RateLimited` | Wait time from the `Retry-After` header, or 60 s. It is clamped to 1..3600 s |
| 5xx, timeout, no connection, any other Faraday error (an SSL failure, say) | `Kit::Unavailable` | Jobs retry these |
| 2xx but wrong shape | `Kit::ShapeDrift` | Carries the JSON paths that failed |
| any other status | `Kit::Error` | Not in the contract. We raise the plain parent so nothing is hidden |

The 401 capture is [account_get.401.json](../fixtures/external/kit/account_get.401.json) [E1]. Its text is "The API key is invalid". We have not yet seen the text Kit sends for a bad OAuth Bearer token, so the client does not depend on the wording.

The 429 body has never been captured, so the client looks only at the status and the header. If a real 429 shows up, we capture it and log a Discovery (assumption A-AS-02).

## The real captures we test against

Every spec that needs a Kit answer reads it from `fixtures/external/kit/` through `kit_body("account_get")`. These files are locked and are never edited by hand. They were captured by `check_fixtures capture` from the real API. Where a spec needs a broken answer, it copies the real body and removes one field, so the broken case is still based on reality.

## Rate limits [E2]

120 requests a minute per API key and 600 a minute per OAuth token. The app makes far fewer than 100 calls a day. No rate-limit headers were seen on 2xx responses [E1].

## Surprises so far

Nothing in Slice 0 behaved differently from the captures. Later slices will add the real ones (webhook signatures, token lifetimes and the refresh token rule are already recorded in the contracts and in `.aeom/discoveries/`).
