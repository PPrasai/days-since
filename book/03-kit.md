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

## The five calls the canary makes (Slice 4)

`Kit::Client` gained `subscriber_total`, `subscribers`, `tags`, `webhook_endpoints` and `create_subscriber`. Each has its own schema in `config/contracts/`, copied from the frozen contract. The four `GET` calls are the ones `contract_drift` compares with the real captures. When a field is missing, the error names the field itself, for example `/account/plan/on_trial`, and never reads a value. New fields from Kit are not drift: a schema is a lower bound. The real list of webhook endpoints was captured before our endpoint existed, so its list fixture is empty. Specs build the list entry from the create fixture, which holds endpoint 6030.

## OAuth: how the app gets its tokens (Slice 2)

Kit's API takes a Bearer access token. We get one with the OAuth authorization code flow [E1: `fixtures/external/kit/oauth_token.json`].

1. The owner opens `/auth/kit` (behind the admin password). We make a random **state**, keep it in the session, and redirect the browser to `https://app.kit.com/oauth/authorize` with our client id, `response_type=code`, the redirect URI and the state. This is a browser address, never a request we send, so only `app/lib/kit/` names it.
2. The owner approves on Kit's page. Kit sends the browser back to `/auth/kit/callback?code=...&state=...`.
3. We check the state first (see [02-rails](02-rails.md)), then send `POST https://api.kit.com/v4/oauth/token` with a JSON body: `client_id`, `client_secret`, `grant_type=authorization_code`, `code` and `redirect_uri`. No Authorization header.
4. The answer holds `access_token`, `refresh_token`, `expires_in` and `created_at`. We call `GET /v4/account` and the subscriber total with the new token, and only then store the row.

The **access token lasts about 48 hours**: `expires_in` was 172799 in one capture and 172800 in another [E1, DIS-001], and Kit's documentation shows 7200 [E2]. So the expiry is always `now + expires_in` from the answer, never a number in our code.

### Refreshing

When fewer than **24 hours** are left, we send the same URL with `grant_type=refresh_token` and the refresh token [E1: `oauth_token.refresh.json`]. Kit answers with a new access token and a new refresh token. The rule is strict: exactly 24 hours left is not refreshed, 23 hours 59 minutes is.

### The reuse probe

Kit rotates the refresh token, so the old one should be dead. We do not guess: right after a refresh we send the spent token once more [E1: `oauth_token.refresh_reused.json`]. If Kit answers 200 it accepted the reuse, and we store that answer's pair because it is the newest. If it answers `invalid_grant` it refused. The result is kept in `refresh_reuse_accepted` (true, false, or empty when not tested) and shown on `/admin`.

### invalid_grant

A 400 on the token URL with `"error": "invalid_grant"` [E1: `oauth_token.invalid_grant.json`] means the code or the refresh token is no longer good: used twice, expired or revoked. For a code, the callback shows "Kit said no". For a refresh, the connection is marked `lost`, the status is committed, and nothing more is sent to Kit until the owner connects again. Any other 400 is a plain error with no body text in it, so a Kit message can never carry a token into our logs.

### One refresh at a time

Two callers (two checks, a job and a page) can find the token due at the same moment. Spending the refresh token twice would kill the connection. `Kit::TokenManager` reads the row again inside a database transaction in its own small SQLite file, so the caller that waited for the lock sees the fresh pair and sends nothing. The spec runs two threads against a stubbed Kit 10 times in a row, and every round makes exactly one refresh and one probe. The same spec shows a naive version without the lock makes more than two token posts. Both the refresh and the probe run in their own thread, so a timeout that interrupts the caller (the checks have one) cannot lose the new pair Kit has just issued. One rare case is left alone: a manual `refresh!` that runs between another caller's refresh and its probe can have its pair overwritten by that probe's pair. It needs two refreshes at the same moment and the next refresh simply works from the stored pair.

## Rate limits [E2]

120 requests a minute per API key and 600 a minute per OAuth token. The app makes far fewer than 100 calls a day. No rate-limit headers were seen on 2xx responses [E1].

## Webhooks: how a delivery is signed (Slice 1)

Kit sends a `POST` to our endpoint with four headers: `User-Agent: Kit-Webhooks/2.0`, `Content-Type: application/json`, `X-Kit-Delivery: <number>` and `X-Kit-Signature: t=<unix seconds>,v1=<64 hex digits>`.

The signature is `v1 = hex(HMAC-SHA256(secret, "<t>.<raw body>"))`. HMAC is a keyed hash: only someone who knows the secret can produce a matching value for a given body. The spike tested two schemes on the two real deliveries: the one above matched 2 of 2, and a hash of the body alone (without `t.`) matched 0 of 2 [E1 SPK-days-since-001]. So we hash `t`, a dot and the exact bytes.

Our rules (CON-days-since-002), in the order the code applies them:

1. A body over 1 MiB is refused with 413 before anything else.
2. A missing or badly shaped signature header is 401 `bad_signature`.
3. If `t` is more than 300 seconds away from now, in either direction, it is 401 `stale`. This is the replay defence: an old copy of a good delivery is useless after five minutes. The window is checked before the hash, so a replay costs us no hashing.
4. Otherwise we compute the HMAC and compare it with `ActiveSupport::SecurityUtils.secure_compare`. A normal `==` stops at the first different character, and the time it takes can leak how much of a guess was right. A constant-time compare takes the same time either way.
5. Only then is the body parsed. Bad JSON or the wrong shape is 400 `malformed`.

The event id (`events[].id`, a UUID) is the key we de-duplicate on, not the `X-Kit-Delivery` number. Kit's retry behaviour is not documented (PO A-05), and a retried delivery might carry the same events under a new delivery number. The event id is the stable part. The first time we see an id we store a row and queue a job. Every later time it is a "duplicate": counted in the answer and ignored.

During a secret rotation Kit can show a previous secret. If `KIT_WEBHOOK_SECRET_PREVIOUS` is set, a signature that matches either secret is accepted. An empty secret is never used: an empty HMAC key would let anyone sign a delivery.

The real deliveries are `fixtures/external/kit/webhooks/subscriber_created.json` and `subscriber_tag_added.json`. In the stored copy the email is masked, so the captured `v1` no longer matches the body, and tests re-sign the body with the test secret `test_webhook_secret`. One fixed example in CON-days-since-002 section 5 (the "test vector") is checked by `spec/lib/webhooks/signature_spec.rb`: signing the 307-byte `subscriber_created` body at `t=1795961459` must give `5294329f...e334d`.

## Surprises so far

Nothing in Slice 0 behaved differently from the captures. Later slices will add the real ones (webhook signatures, token lifetimes and the refresh token rule are already recorded in the contracts and in `.aeom/discoveries/`).
