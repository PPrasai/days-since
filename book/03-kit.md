# 03. Kit's API as we found it

Kit (the email marketing service, formerly ConvertKit) is the outside system this app watches. This chapter says what Kit does for us, call by call, and what surprised us. Each fact has a source:

- **[E1]** a real capture or a real run, with the file named. Fixtures are in `fixtures/external/kit/`.
- **[E2]** Kit's documentation (developers.kit.com), which we read but did not prove.
- **[A]** an assumption. We have not seen it.

We do not guess shapes. If a fact has no tag, it is a statement about our own code, which you can read.

## What this app does with Kit

Days Since is a small real Kit app. It lets one owner connect their Kit account, reads and writes a few things, listens to events, and checks every day that Kit still behaves as recorded.

| What we do | Kit call | Fixture | Our code |
|---|---|---|---|
| Learn the account id and plan | `GET /v4/account` | `account_get.json` | `Kit::Client#account` |
| Count subscribers (the baseline, and the milestones) | `GET /v4/subscribers?include_total_count=true&per_page=1` | `subscribers_list.total_count.json` | `Kit::Client#subscriber_total` |
| Page through subscribers | `GET /v4/subscribers?after=<cursor>` | `subscribers_list.json` | `Kit::Client#subscribers` |
| List tags | `GET /v4/tags` | `tags_list.json` | `Kit::Client#tags` |
| Create a tag (the milestone tag) | `POST /v4/tags` | `tags_create.json` | `Kit::Client#create_tag` |
| Tag a subscriber (the milestone tag) | `POST /v4/tags/{tag_id}/subscribers/{id}` | `tags_tag_subscriber.json` | `Kit::Client#tag_subscriber` |
| Create a canary subscriber (the round trip check) | `POST /v4/subscribers` | `subscribers_create.json`, `subscribers_create.422.json` | `Kit::Client#create_subscriber` |
| Look at our webhook endpoint | `GET /v4/webhook_endpoints` | `webhook_endpoints_list.json`, `webhook_endpoints_create.json` | `Kit::Client#webhook_endpoints` |
| Get tokens | `POST /v4/oauth/token` (code) | `oauth_token.json`, `oauth_token.invalid_grant.json` | `Kit::OAuth#exchange_code` |
| Refresh tokens | `POST /v4/oauth/token` (refresh) | `oauth_token.refresh.json` | `Kit::OAuth#refresh` |
| Test token reuse | `POST /v4/oauth/token` (same refresh token again) | `oauth_token.refresh_reused.json` | `Kit::OAuth#refresh_again` |
| Receive events | Kit calls `POST /webhooks/kit` on us | `webhooks/subscriber_created.json`, `webhooks/subscriber_tag_added.json` | `WebhooksController` |

The endpoint ids (`kit.account.get` and so on) are in `src/config/contracts/endpoints.json`, and the manifest lists which ones the contract drift check calls.

Creating a webhook endpoint (`POST /v4/webhook_endpoints`) was made by hand and by a script to capture its fixture. The app code does not make that call. Every other call in the table is made by the app.

## How we call Kit

Base URL: `https://api.kit.com`. Version 4 of the API, so paths start with `/v4/`.

Authentication from the app: `Authorization: Bearer <access_token>`. Scripts that capture fixtures use an `X-Kit-Api-Key` header instead, and the app never does (rule I-09).

All bodies are JSON. The Ruby side is one class, `Kit::Client`, which uses Faraday. A middleware, `Kit::Timing`, writes one log line per call with the method, path, status and duration, and never anything else. Another, `Kit::RateCounter`, counts calls per minute. The client's timeouts are 5 s to connect and 10 s to read. It does not retry: a background job decides about retries.

Every answer is checked against a JSON Schema before the app uses it. A 2xx answer that does not match raises `Kit::ShapeDrift`, naming the failing JSON paths. A schema lists only the fields we read and lets extra fields through, so Kit adding a field is not drift. A missing or retyped field is drift. That is the whole idea of the `contract_drift` check.

## GET /v4/account

The captured answer is [account_get.json](../fixtures/external/kit/account_get.json) [E1]. The part we read, `account`, has `id`, `name`, `plan_type` and a `plan` with `plan_type` and `on_trial`. The real answer has more fields: `user`, `primary_email_address`, `created_at`, sending addresses, a timezone, and in `plan` an `interval`, a `subscriber_limit`, `trial_lapse_date`, `renews_at` and `cancels_at`.

On 2026-11-29 the Kit account was on a trial (`on_trial: true`, lapse date 2026-12-13, `plan_type: "creator"`, `subscriber_limit: 1000`) [E1 account_get.json]. That date matters for the project (risk R-03). The account timezone was `America/New_York`, but every timestamp Kit sent was UTC with a `Z` ending, so we never convert.

**Proved with a real call.** `bin/rails kit:ping`, run on 2026-11-29 with the test access token, printed `HTTP 200, account id 3026017`. This is the walking skeleton's one real external call. The log line it produced was `kit GET /v4/account status=200 duration_ms=1429.3`. [E1]

## Subscribers

A subscriber is one person on the list. A real one looks like this [E1 subscribers_create.json, subscribers_list.total_count.json]:

```json
{ "id": 4412185600, "first_name": "Canary", "email_address": "canary@example.com",
  "state": "active", "created_at": "2026-11-29T13:58:44Z", "fields": {} }
```

- **Create:** `POST /v4/subscribers` with `{ "email_address": ..., "first_name": ... }` answers **201** with `{ "subscriber": {...} }` [E1 subscribers_create.json]. Without an email it answers **422** with `{ "errors": ["Email address can't be blank", "Email address is invalid"] }`, two messages at once [E1 subscribers_create.422.json]. That is why `Kit::Unprocessable` joins the messages with `; `.
- **List:** `GET /v4/subscribers` answers `{ "subscribers": [...], "pagination": {...} }`. An empty account gives an empty array [E1 subscribers_list.json].
- **Total count:** the list does not include the total unless you ask. `?include_total_count=true` adds `pagination.total_count`. We ask with `per_page=1` so that the answer is small and the total is all we read [E1 subscribers_list.total_count.json, where `total_count` was 2]. This number is the milestone clock: the app baselines it at connect time and counts from there.
- `state` was `"active"` for every subscriber we saw. Unknown values must be shown as they are and never dropped (contract rule), so we do not code against a fixed list.
- `email_address` and `first_name` are personal data. The app never stores or logs them. The fixtures have the email masked.

## Pagination (v4)

Kit's v4 uses **cursor** pagination. A list answer ends with a `pagination` object [E1 subscribers_list.total_count.json, tags_list.json]:

```json
{ "has_previous_page": false, "has_next_page": true,
  "start_cursor": "NDQxMjIwNjEwMw==", "end_cursor": "NDQxMjIwNjEwMw==",
  "per_page": 1, "total_count": 2 }
```

- `per_page` defaults to **500** [E1: it was 500 in every list capture where we sent none].
- To get the next page, send `?after=<end_cursor>`. `Kit::Client#subscribers(after:)` does that, and leaves the parameter out when the cursor is `nil`. [E2 for the parameter name. We did not make a two-page call, because our test account has two subscribers.]
- There is no page number and no offset. A cursor is opaque: treat it as a string you pass back. For the record, the cursors we captured are base64 of an id (`NDQxMjIwNjEwMw==` is `4412206103`, a subscriber id, and the tag one is `[26586596]`), but that is a detail of Kit's side and may change. [E1 by decoding. Do not depend on it.]
- `total_count` exists only when asked for, and `has_next_page` was `true` with `per_page=1` and two subscribers.

## Tags

A tag is a label you put on subscribers. Our milestone feature (Slice 3) tags the subscriber who takes the list to 100, 1,000 or 1,337 with one tag, named in the manifest as `milestone_tag` (`milestone-reader`). The flow is in [04-our-app](04-our-app.md#milestone-confetti-slice-3).

- **List:** `GET /v4/tags` answers `{ "tags": [{ "id": 26586596, "name": "days-since-canary", "created_at": "..." }], "pagination": {...} }` [E1 tags_list.json].
- **Create:** `POST /v4/tags` with `{ "name": "days-since-canary" }` answers **201** with `{ "tag": {...} }` [E1 tags_create.json].
- **Tag a subscriber:** `POST /v4/tags/{tag_id}/subscribers/{subscriber_id}` with an empty JSON body `{}` answers **201** with `{ "subscriber": { "id": ..., "tagged_at": "...", ... } }` [E1 tags_tag_subscriber.json, captured 2026-11-29T13:59:02Z]. Note that the URL carries both ids and the body is empty. The answer is the subscriber, not the tag. The extra field `tagged_at` is how the app knows the tag landed: `Milestones::Tagger` reads it and `TagMilestoneJob` stores it on the `milestones` row. A row with no `tagged_at` is "untagged", and after 10 minutes `milestone_correctness` fails on it.

`Kit::Client#create_tag(name:)` and `Kit::Client#tag_subscriber(tag_id:, subscriber_id:)` make the last two calls. Both ids go through `Integer(value.to_s, 10)` before they enter the path, so a value like `"1/../x"` is refused and nothing is sent. The answers are checked against `TAGS_CREATE` and `TAGS_TAG_SUBSCRIBER` like every other answer.

What we know and what we do not, because the code is built around the gaps:

- The list holds up to 500 tags per page (`per_page` defaults to 500 [E1]). If a list says `has_next_page` and the milestone tag is not on it, the tag may be on page 2. `Milestones::Tagger` then raises `TagListIncomplete` and creates nothing, so it cannot make a duplicate.
- What Kit answers when you create a tag whose name already exists was **not captured** [A]. It may be 200 with the old tag, or 422. So the Tagger accepts any 2xx from the create. On a 422 it lists the tags again: if the tag is there now, a parallel job just made it, and the Tagger uses it. If it is still missing, the 422 is raised again.
- How Kit compares tag names (case, spaces) was **not captured** [A]. So the Tagger matches ignoring case and outer spaces, and takes the lowest id when several match.
- Jobs that tag at the same time could both list "no tag" and both create one. `TagMilestoneJob` runs one at a time (`limits_concurrency`), so the second finds the tag the first made.

## Webhooks

### Endpoints (the registration)

Kit calls us only after we register an endpoint: `POST /v4/webhook_endpoints` with `{ "url": ..., "events": ["subscriber.created"] }` [E1 webhook_endpoints_create.json]. The answer holds `id` (6030 for ours), `status` (`"active"`), the `events` list, and a `secret`, the key used to sign deliveries. The secret is in the create answer, and in `.env` as `KIT_WEBHOOK_SECRET`. In the stored fixture it is removed. The answer also has `previous_secret_expires_at`, which is `null` until the secret is rotated.

- Without events: **422** `"events must include at least one event type"` [E1 webhook_endpoints_create.422.json].
- With a made-up event name: **422** `"<name> is not a subscribable event type"` [E1 SPK-days-since-001 section 3].
- Event types we saw delivered: `subscriber.created` and `subscriber.tag_added`. Our endpoint subscribes to `subscriber.created` only.
- Deleting an endpoint answers 204 [E1 SPK-001, the spike endpoint 6032 was deleted that way].
- Kit's list `webhook_endpoints_list.json` was captured **before** our endpoint existed, so it is empty. Specs build a list entry from the create fixture instead.

### Deliveries (the calls to us)

Kit sends a `POST` to our endpoint with four headers: `User-Agent: Kit-Webhooks/2.0`, `Content-Type: application/json`, `X-Kit-Delivery: <number>` and `X-Kit-Signature: t=<unix seconds>,v1=<64 hex digits>`.

The body [E1 webhooks/subscriber_created.json]:

```json
{ "delivery_id": 19473722,
  "events": [ { "id": "80d693f3-e779-4867-9792-ebeed2dad527", "type": "subscriber.created",
                "created": "2026-11-29T14:10:59Z",
                "data": { "subscriber": { "id": 4412206103, "state": "active", "fields": {},
                                          "created_at": "...", "first_name": "...", "email_address": "..." } } } ] }
```

A `subscriber.tag_added` event also has `data.tag` [E1 webhooks/subscriber_tag_added.json]. A delivery may hold up to 100 events [E2]. Both real deliveries held one.

How fast: the delivery reached our listener within the same second as the event's `created` time. The `t` in the first capture, `1795961459`, is 2026-11-29 14:10:59 UTC, equal to the event `created` [E1 by converting the number]. The spike measured about 3 to 6 seconds from our API call to a delivery on the listener [E1 SPK-days-since-001].

The signature is `v1 = hex(HMAC-SHA256(secret, "<t>.<raw body>"))`. HMAC is a keyed hash: only someone who knows the secret can produce a matching value for a given body. The spike tested two schemes on the two real deliveries: the one above matched 2 of 2, and a hash of the body alone (without `t.`) matched 0 of 2 [E1 SPK-days-since-001]. So we hash `t`, a dot and the exact bytes.

Our rules (CON-days-since-002), in the order the code applies them:

1. A body over 1 MiB is refused with 413 before anything else.
2. A missing or badly shaped signature header is 401 `bad_signature`.
3. If `t` is more than 300 seconds away from now, in either direction, it is 401 `stale`. This is the replay defence: an old copy of a good delivery is useless after five minutes. The window is checked before the hash, so a replay costs us no hashing.
4. Otherwise we compute the HMAC and compare it with `ActiveSupport::SecurityUtils.secure_compare`. A normal `==` stops at the first different character, and the time it takes can leak how much of a guess was right. A constant-time compare takes the same time either way.
5. Only then is the body parsed. Bad JSON or the wrong shape is 400 `malformed`.

The answer to Kit is `200 {"received": n, "duplicates": m}`. Any other status tells Kit to treat the delivery as failed.

**Retries.** Kit's retry behaviour on a non-2xx answer is not documented, and we have not seen one [A, PO assumption A-05]. So the design does not depend on it: the event id (`events[].id`, a UUID) is the key we de-duplicate on, not the `X-Kit-Delivery` number. A retried delivery might carry the same events under a new delivery number. The event id is the stable part. The first time we see an id we store a row and queue a job. Every later time it is a "duplicate": counted in the answer and ignored. Idempotency makes retries safe whatever Kit does. If Kit ever retries, the `webhook_round_trip` check and the logs will tell us, and this paragraph gets an [E1].

**Rotation.** During a secret rotation Kit can show a previous secret (`previous_secret_expires_at`). If `KIT_WEBHOOK_SECRET_PREVIOUS` is set, a signature that matches either secret is accepted. An empty secret is never used: an empty HMAC key would let anyone sign a delivery. Rotation itself has not been exercised [E1 SPK says so].

**The fixtures are re-signed.** The real deliveries are `fixtures/external/kit/webhooks/subscriber_created.json` and `subscriber_tag_added.json`. In the stored copy the email is masked, so the captured `v1` no longer matches the body, and tests re-sign the body with the test secret `test_webhook_secret`. One fixed example in CON-days-since-002 section 5 (the "test vector") is checked by `spec/lib/webhooks/signature_spec.rb`: signing the 307-byte `subscriber_created` body at `t=1795961459` must give `5294329f...e334d`.

**Personal data arrives.** A delivery carries the subscriber's email and first name. That is why `WebhooksController` stops Rails from parsing and logging the body (see the DIS-002 surprise in [02-rails](02-rails.md)), and why `webhook_events` keeps only ids, the type and times.

## OAuth: how the app gets its tokens (Slice 2)

Kit's API takes a Bearer access token. We get one with the OAuth authorization code flow [E1: `fixtures/external/kit/oauth_token.json`]. OAuth is a way for the owner to let our app use their Kit account without giving us their password: Kit hands the app tokens after the owner approves on Kit's own page.

1. The owner opens `/auth/kit` (behind the admin password). We make a random **state**, keep it in the session, and redirect the browser to `https://app.kit.com/oauth/authorize` with `client_id`, `response_type=code`, `redirect_uri` and `state`. This is a browser address, never a request we send, so only `app/lib/kit/` names it. Note that the authorize page is on `app.kit.com`, but the token call goes to `api.kit.com`.
2. The owner approves on Kit's page. Kit sends the browser back to `/auth/kit/callback?code=...&state=...`.
3. We check the state first (see [02-rails](02-rails.md#the-oauth-callback-state-secure_compare-and-basic-auth-on-a-callback)), then send `POST https://api.kit.com/v4/oauth/token` with a JSON body: `client_id`, `client_secret`, `grant_type=authorization_code`, `code` and `redirect_uri`. No Authorization header. The `redirect_uri` must be the same as in step 1, and Kit says so in its error text.
4. The answer holds `access_token`, `token_type` (`"Bearer"`), `expires_in`, `refresh_token`, `scope` (`"public"` in our capture) and `created_at`. We call `GET /v4/account` and the subscriber total with the new token, and only then store the row.

Parts of the answer that are easy to trip on:

- `created_at` in the token answer is a **Unix number** (`1795961194`), while every other time in Kit's API is an ISO 8601 string [E1 oauth_token.json]. We do not use it. The expiry is `now + expires_in`.
- Every token in the stored fixtures is the same redacted placeholder, so a spec that must tell two pairs apart builds its response with `kit_oauth_body` and fake tokens. The fixtures only prove the shape.

The **access token lasts about 48 hours**: `expires_in` was 172799 in one capture and 172800 in another [E1, DIS-001], and Kit's documentation shows 7200 in one place [E2]. A live refresh on 2026-11-30 gave a token with 48.0 hours left [E1 `.aeom/evidence/eval-CAP-002-live/eval-CAP-002-live-20261130T1746Z.md`]. So the expiry is always `now + expires_in` from the answer, never a number in our code.

### Refreshing

When fewer than **24 hours** are left, we send the same URL with `grant_type=refresh_token` and the refresh token [E1: `oauth_token.refresh.json`]. Kit answers with a new access token and a new refresh token. The rule is strict: exactly 24 hours left is not refreshed, 23 hours 59 minutes is. Because tokens last 48 hours, a refresh happens about once a day, whenever any caller asks for a token.

### Rotation and the reuse probe

OAuth rotates refresh tokens: each refresh gives a new refresh token and, by the standard rule and by Kit's docs, spends the old one [E2]. The old one should be dead. We do not guess. Right after a refresh we send the spent token once more [E1: `oauth_token.refresh_reused.json`] and record the answer:

- 200: Kit **accepted the reuse**. We store the second answer's pair, because it is the newest. `refresh_reuse_accepted` becomes `true`.
- `invalid_grant`: Kit refused. `refresh_reuse_accepted` becomes `false`.
- anything else (a timeout, a 5xx): not observed. The flag is not changed.

**The result so far: Kit ACCEPTED the reuse.** Twice:

1. 2026-11-29, planning: the same refresh token exchanged twice in a row, both HTTP 200 with a new pair [E1 `oauth_token.refresh.json` and `oauth_token.refresh_reused.json`, DIS-days-since-001]. The access token from the first exchange still worked afterwards (`GET /v4/account` gave 200).
2. 2026-11-30, about 17:15 UTC, the app's own probe against the real Kit: `refresh: OK (hours_left=48.0 refresh_reuse_accepted=true account_status=200)`. The development database row showed `refresh_reuse_accepted = 1` [E1 `.aeom/evidence/eval-CAP-002-live/eval-CAP-002-live-20261130T1746Z.md`]. The evaluator did not see the terminal itself, and checked the database row and the code path instead.

So Kit's documentation says one thing and Kit does another. The app is built so that both are safe: it always stores the newest pair, in one write. If Kit starts refusing reuse one day, the flag flips to `false`. The flag is shown on `/admin`, and the `token_health` check treats a change as a Kit surprise (a failed run that opens an incident).

### invalid_grant

A 400 on the token URL with `"error": "invalid_grant"` [E1: `oauth_token.invalid_grant.json`] means the code or the refresh token is no longer good: used twice, expired or revoked. The body is OAuth-style, not Kit-style: `{ "error": "invalid_grant", "error_description": "The provided authorization grant is invalid, expired, revoked, does not match the redirection URI used in the authorization request, or was issued to another client." }`. For a code, the callback shows "Kit said no". For a refresh, the connection is marked `lost`, the status is committed, and nothing more is sent to Kit until the owner connects again. Any other 400 is a plain error with no body text in it, so a Kit message can never carry a token into our logs.

A 401 on the token URL (wrong client id or secret) is mapped to `Kit::Unauthorized` with a fixed message and the body is never read. We assume it is OAuth-shaped (RFC 6749) [A]. We have not captured one.

### One refresh at a time

Two callers (two checks, a job and a page) can find the token due at the same moment. Spending the refresh token twice would kill the connection. `Kit::TokenManager` reads the row again inside a database transaction in its own small SQLite file, so the caller that waited for the lock sees the fresh pair and sends nothing. The spec runs two threads against a stubbed Kit 10 times in a row, and every round makes exactly one refresh and one probe. The same spec shows a naive version without the lock makes more than two token posts. Both the refresh and the probe run in their own thread, so a timeout that interrupts the caller (the checks have one) cannot lose the new pair Kit has just issued. One rare case is left alone: a manual `refresh!` that runs between another caller's refresh and its probe can have its pair overwritten by that probe's pair. It needs two refreshes at the same moment and the next refresh simply works from the stored pair.

The app-side story, with diagrams, is in [04-our-app](04-our-app.md#connecting-to-kit-and-keeping-the-token-fresh-slice-2).

## Errors we map

From the contract (CON-001 section 2.1):

| Kit answers | Our error | Notes |
|---|---|---|
| 400 on the token URL, `invalid_grant` | `Kit::InvalidGrant` | Message is Kit's `error_description` only |
| 401 | `Kit::Unauthorized` | Body has `errors: [...]`. On the token URL the message is fixed |
| 422 | `Kit::Unprocessable` | Message is Kit's `errors` joined with `; ` |
| 429 | `Kit::RateLimited` | Wait time from the `Retry-After` header, or 60 s. It is clamped to 1..3600 s |
| 5xx, timeout, no connection, any other Faraday error (an SSL failure, say) | `Kit::Unavailable` | Jobs retry these. `kind` is `:timeout` or `:no_answer` when there was no status |
| 2xx but wrong shape | `Kit::ShapeDrift` | Carries the JSON paths that failed |
| any other status (including any other 400) | `Kit::Error` | Not in the contract. We raise the plain parent so nothing is hidden |

Plus two errors of ours, raised before any call: `Kit::NotConnected` (no connection row yet) and `Kit::ConnectionLost` (the row is marked lost).

**Two error shapes.** The normal API answers errors as `{ "errors": ["text", ...] }`, a list of strings (401 and 422) [E1 account_get.401.json, subscribers_create.422.json, webhook_endpoints_create.422.json]. The token URL answers `{ "error": "code", "error_description": "text" }`, the OAuth standard [E1 oauth_token.invalid_grant.json]. They are different, and the app has a schema for each (`kit_errors` and `oauth_error`).

The 401 capture is [account_get.401.json](../fixtures/external/kit/account_get.401.json) [E1]. Its text is "The API key is invalid", and it was captured with an API key. We have not yet seen the text Kit sends for a bad OAuth Bearer token, so the client does not depend on the wording.

The 429 body has never been captured, so the client looks only at the status and the header. If a real 429 shows up, we capture it and log a Discovery (assumption A-AS-02).

Kit's free text can contain values (an email in a 422 message, say). That is why a failed check keeps only the status, our own error class name and a short reason, never Kit's message (`Canary::Checks::Base#kit_failure`).

## Rate limits [E2]

The documentation says 120 requests a minute per API key and 600 a minute per OAuth token. No rate-limit headers were seen on any 2xx response [E1, every capture]. In none of our captures or live runs did Kit answer 429, so we have never seen one. The app makes far fewer than 100 calls a day. `Kit::RateCounter` counts every call per UTC minute in `Rails.cache`, and the `rate_budget` check fails if the busiest minute of the last hour reaches 300, well under the limit.

## The real captures we test against

Every spec that needs a Kit answer reads it from `fixtures/external/kit/` through `kit_body("account_get")` (the body) or `kit_fixture(...)` (the whole capture, with a `_capture` block that says URL, time and source). These files are locked and are never edited by hand. They were captured by `check_fixtures capture` or a script from the real API. Where a spec needs a broken answer, it copies the real body and removes one field, so the broken case is still based on reality.

| File | Shows |
|---|---|
| `account_get.json`, `account_get.401.json` | the account; a 401 with an invalid key |
| `subscribers_create.json`, `subscribers_create.422.json` | a 201 create; a 422 with two messages |
| `subscribers_list.json`, `subscribers_list.total_count.json` | an empty list; one page with `total_count` |
| `tags_create.json`, `tags_list.json`, `tags_tag_subscriber.json` | create (201), list, and tag a subscriber (201, `tagged_at`) |
| `webhook_endpoints_create.json`, `webhook_endpoints_create.422.json`, `webhook_endpoints_list.json` | endpoint 6030; its 422; an empty list captured before it existed |
| `oauth_token.json` | code exchange (200) |
| `oauth_token.refresh.json`, `oauth_token.refresh_reused.json` | first refresh; same refresh token again, also 200 |
| `oauth_token.invalid_grant.json` | the 400 for a bad code |
| `webhooks/subscriber_created.json`, `webhooks/subscriber_tag_added.json` | the two real deliveries, with `raw_body` and headers |

## Every surprise, in one list

1. **Refresh token reuse is accepted.** Docs say single-use. Kit answered 200 to the same token twice, on 2026-11-29 and again on 2026-11-30 [E1 DIS-days-since-001, `oauth_token.refresh_reused.json`, the live evidence file]. The app stores the newest pair and records the flag.
2. **The token lifetime is not what the docs say.** 172799 and 172800 seconds in captures, 7200 in one docs example [E1, E2, DIS-001]. Never hard-code it.
3. **Webhook signatures include the timestamp.** `HMAC(secret, "t.body")`, not `HMAC(secret, body)`. The second matched 0 of 2 [E1 SPK-001].
4. **Two different error body shapes** (`errors` list and OAuth `error` object) [E1].
5. **`created_at` on a token is a Unix integer**, every other time is an ISO string [E1 oauth_token.json].
6. **Cursors are opaque** and different in kind: one base64s an id, the other base64s a list `[id]` [E1]. Pass them back, never parse.
7. **`total_count` is opt-in** (`include_total_count=true`), and is absent otherwise [E1].
8. **Tagging answers with the subscriber, not the tag**, and `tagged_at` is the proof [E1].
9. **One capture lost its status code.** The curl capture of the endpoint create did not record the 2xx, so the fixture carries a note that creation was confirmed by listing (id 6030) [E1 `webhook_endpoints_create.json` `http_status_note`]. A capture tool must record the status, or the fixture is half a fact.
10. **A webhook delivery holds a person's data.** The first name and email are in the body. Rails would have logged the first name had we not blocked it [E1 DIS-days-since-002]. That is a Rails surprise, but Kit's payload made it matter.
11. **The delivery carries `t` equal to the event time, to the second** [E1 by conversion]. A 300 second window is very generous.
12. **Event `created` and the subscriber `created_at` differ by a second** (`14:10:59Z` against `14:10:58Z` for the same subscriber) [E1 subscriber_created.json]. Do not compare them for equality.
13. **The trial plan has `subscriber_limit: 1000`** [E1 account_get.json] while the milestones go to 1,337. What Kit does at the limit is unknown [A]. Check before relying on the 1,337 milestone on a free account.

The two Rails surprises that are not Kit's fault (DIS-days-since-002 and 003) are in [02-rails](02-rails.md) and [04-our-app](04-our-app.md).

## What we could not verify

- Retry policy of webhook deliveries (assumption A-05).
- The body of a 429, and any `Retry-After` header.
- What a bad Bearer token's 401 says.
- Behaviour at the plan's subscriber limit.
- A second page of results (no list in our test account is long enough).
- Secret rotation of a webhook endpoint.
- Why `expires_in` is 172800 in the first refresh answer and 172799 in the reused one, a second apart. We take it as Kit counting down to a fixed expiry [A].
