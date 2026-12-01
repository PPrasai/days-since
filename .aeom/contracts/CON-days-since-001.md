---
artifact_id: "CON-days-since-001"
artifact_type: contract
project: "days-since"
version: 0.2.1
state: frozen
risk_tier: high
depends_on: ["AS-days-since-001", "DIS-days-since-001"]
supersedes: null
owners: ["Parikshit Prasai"]
---

# Contract — Kit client and OAuth (`Kit::Client`, `Kit::TokenManager` ↔ Kit API v4 / OAuth)

> Realizes AS-days-since-001 §7 row "CON-days-since-001 Kit client and OAuth". **Machine-validatable:** the JSON Schemas in §2 are extracted from this file by `python script/contracts.py validate`, which compiles them and runs every real fixture and seeded violation in §5; results are in §6 [E1]. `python script/contracts.py write` copies them to `src/config/contracts/`, where `Kit::ResponseShapes` loads them (gem `json_schemer`), and `script/contracts.py check` fails on drift.

Evidence classes: `[E1]` measured · `[E2]` primary source · `[E3]` prior project · `[E4]` expert judgement (named) · `[A]` assumption.

## 1. Scope & Representation Rules

- **Crosses this boundary:** every HTTP call from the app to `https://api.kit.com` (API v4 and `/v4/oauth/token`), and the browser redirect to `https://app.kit.com/oauth/authorize`.
- **Encoding:** request and response bodies are JSON (`Content-Type: application/json`) [E1 all 13 Kit fixtures]. Ids are integers, timestamps are ISO-8601 UTC strings, except `created_at` in token responses, which is a Unix integer [E1 oauth_token.json].
- **Auth headers:** the app sends `Authorization: Bearer <access_token>` from the one active `KitConnection`. `X-Kit-Api-Key` is used only by `script/` fixture capture, never by `app/` (checked by `boundaries_spec`, AS §3).
- **Schemas are lower bounds:** each schema lists only the fields the app reads, with `additionalProperties` allowed. A new field from Kit is not drift; a missing, renamed or retyped listed field is drift (QA-06).
- **Out of scope:** delivery history (PO CAP-010, Won't), subscriber deletion, custom fields, broadcasts.

### 1.1 Client interface (Ruby; enforced by `spec/lib/kit/client_spec.rb`)

| Method | HTTP | Endpoint id (`external_deps.json`) | Returns | Response schema |
|---|---|---|---|---|
| `account` | `GET /v4/account` | `kit.account.get` | Hash | `ACCOUNT_GET` |
| `subscriber_total` | `GET /v4/subscribers?include_total_count=true&per_page=1` | `kit.subscribers.list_total` | Integer (`pagination.total_count`) | `SUBSCRIBERS_LIST_TOTAL` |
| `subscribers(after: nil)` | `GET /v4/subscribers` | `kit.subscribers.list` | Hash | `SUBSCRIBERS_LIST` |
| `create_subscriber(email:, first_name:)` | `POST /v4/subscribers` | `kit.subscribers.create` | Hash | `SUBSCRIBERS_CREATE` |
| `tags` | `GET /v4/tags` | `kit.tags.list` | Hash | `TAGS_LIST` |
| `create_tag(name:)` | `POST /v4/tags` | `kit.tags.create` | Hash | `TAGS_CREATE` |
| `tag_subscriber(tag_id:, subscriber_id:)` | `POST /v4/tags/{tag_id}/subscribers/{id}` body `{}` | `kit.tags.tag_subscriber` | Hash | `TAGS_TAG_SUBSCRIBER` |
| `webhook_endpoints` | `GET /v4/webhook_endpoints` | `kit.webhook_endpoints.list` | Hash | `WEBHOOK_ENDPOINTS_LIST` |
| `create_webhook_endpoint(url:, events:)` | `POST /v4/webhook_endpoints` | `kit.webhook_endpoints.create` | Hash | `WEBHOOK_ENDPOINTS_CREATE` |

Every method validates the parsed body against its schema with `Kit::ResponseShapes.check!(NAME, body)`, which raises `Kit::ShapeDrift` with the failing JSON paths. The drift check (CON-003 `contract_drift`) calls the same function and records the paths as evidence.

### 1.2 OAuth (enforced by `spec/services/kit/token_manager_spec.rb`, `spec/requests/auth_kit_spec.rb`)

- **Authorize:** `GET /auth/kit` stores a random 32-byte `state` in the session and redirects to `https://app.kit.com/oauth/authorize?client_id=…&response_type=code&redirect_uri=…&state=…` [E2 developers.kit.com].
- **Callback:** `GET /auth/kit/callback?code=…&state=…`; a missing or different `state` → 422, no token request.
- **Code exchange:** `POST /v4/oauth/token` JSON `{client_id, client_secret, grant_type: "authorization_code", code, redirect_uri}` [E1 oauth_token.json `_capture.request_body`].
- **Refresh:** same URL, JSON `{client_id, client_secret, grant_type: "refresh_token", refresh_token}` [E1 oauth_token.refresh.json].
- **Expiry:** `expires_at = now + expires_in` from the live response; never a constant (seen 172799 and 172800 [E1 DIS-001]; docs also show 7200 [E2]).
- **When to refresh:** `TokenManager.fresh_token` refreshes when `expires_at − now < 24 h`, inside one DB transaction that re-reads the row first, so two jobs cannot both refresh from the same old pair.
- **Store newest:** after any 200, both `access_token` and `refresh_token` are replaced in the same `UPDATE` [DIS-001 §4].
- **Reuse watch:** only when a real refresh happens (about once every 24 h, since tokens last ~48 h [E1]), `TokenManager` then retries the refresh token it just spent, once, and records `refresh_reuse_accepted` (true on 200, false on `invalid_grant`). The pair from the last 200 is the one stored. The hourly `token_health` check never refreshes on its own when ≥ 24 h are left. A change from the last stored value opens an incident with cause pre-filled "kit" in the note (the owner still classifies) [DIS-001 §4].

## 2. Normative Content (authoritative)

<!-- schema: KIT_ERRORS -->
```json
{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "title": "Kit API error body (401, 422)",
  "type": "object",
  "required": ["errors"],
  "properties": {
    "errors": {"type": "array", "minItems": 1, "items": {"type": "string"}}
  }
}
```

<!-- schema: OAUTH_ERROR -->
```json
{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "title": "Kit OAuth error body (HTTP 400)",
  "type": "object",
  "required": ["error"],
  "properties": {
    "error": {"type": "string"},
    "error_description": {"type": "string"}
  }
}
```

<!-- schema: OAUTH_TOKEN -->
```json
{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "title": "POST /v4/oauth/token, grant_type=authorization_code",
  "type": "object",
  "required": ["access_token", "token_type", "expires_in", "refresh_token", "created_at"],
  "properties": {
    "access_token": {"type": "string", "minLength": 1},
    "token_type": {"const": "Bearer"},
    "expires_in": {"type": "integer", "minimum": 1},
    "refresh_token": {"type": "string", "minLength": 1},
    "scope": {"type": "string"},
    "created_at": {"type": "integer"}
  }
}
```

<!-- schema: OAUTH_REFRESH -->
```json
{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "title": "POST /v4/oauth/token, grant_type=refresh_token",
  "type": "object",
  "required": ["access_token", "token_type", "expires_in", "refresh_token", "created_at"],
  "properties": {
    "access_token": {"type": "string", "minLength": 1},
    "token_type": {"const": "Bearer"},
    "expires_in": {"type": "integer", "minimum": 1},
    "refresh_token": {"type": "string", "minLength": 1},
    "scope": {"type": "string"},
    "created_at": {"type": "integer"}
  }
}
```

<!-- schema: ACCOUNT_GET -->
```json
{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "title": "GET /v4/account",
  "type": "object",
  "required": ["account"],
  "properties": {
    "account": {
      "type": "object",
      "required": ["id", "name", "plan_type", "plan"],
      "properties": {
        "id": {"type": "integer"},
        "name": {"type": "string"},
        "plan_type": {"type": "string"},
        "plan": {
          "type": "object",
          "required": ["plan_type", "on_trial"],
          "properties": {
            "plan_type": {"type": "string"},
            "on_trial": {"type": "boolean"},
            "trial_lapse_date": {"type": ["string", "null"]},
            "subscriber_limit": {"type": ["integer", "null"]}
          }
        }
      }
    }
  }
}
```

<!-- schema: SUBSCRIBERS_LIST -->
```json
{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "title": "GET /v4/subscribers",
  "type": "object",
  "required": ["subscribers", "pagination"],
  "properties": {
    "subscribers": {"type": "array", "items": {"$ref": "#/$defs/subscriber"}},
    "pagination": {
      "type": "object",
      "required": ["has_next_page", "end_cursor", "per_page"],
      "properties": {
        "has_next_page": {"type": "boolean"},
        "end_cursor": {"type": ["string", "null"]},
        "per_page": {"type": "integer"}
      }
    }
  },
  "$defs": {
    "subscriber": {
      "type": "object",
      "required": ["id", "state", "created_at"],
      "properties": {
        "id": {"type": "integer"},
        "state": {"type": "string"},
        "first_name": {"type": ["string", "null"]},
        "created_at": {"type": "string"}
      }
    }
  }
}
```

<!-- schema: SUBSCRIBERS_LIST_TOTAL -->
```json
{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "title": "GET /v4/subscribers?include_total_count=true&per_page=1",
  "type": "object",
  "required": ["subscribers", "pagination"],
  "properties": {
    "subscribers": {"type": "array"},
    "pagination": {
      "type": "object",
      "required": ["total_count", "has_next_page"],
      "properties": {
        "total_count": {"type": "integer", "minimum": 0},
        "has_next_page": {"type": "boolean"}
      }
    }
  }
}
```

<!-- schema: SUBSCRIBERS_CREATE -->
```json
{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "title": "POST /v4/subscribers (201)",
  "type": "object",
  "required": ["subscriber"],
  "properties": {
    "subscriber": {
      "type": "object",
      "required": ["id", "state", "created_at"],
      "properties": {
        "id": {"type": "integer"},
        "state": {"type": "string"},
        "created_at": {"type": "string"}
      }
    }
  }
}
```

<!-- schema: TAGS_LIST -->
```json
{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "title": "GET /v4/tags",
  "type": "object",
  "required": ["tags", "pagination"],
  "properties": {
    "tags": {
      "type": "array",
      "items": {
        "type": "object",
        "required": ["id", "name"],
        "properties": {"id": {"type": "integer"}, "name": {"type": "string"}}
      }
    },
    "pagination": {"type": "object", "required": ["has_next_page"], "properties": {"has_next_page": {"type": "boolean"}}}
  }
}
```

<!-- schema: TAGS_CREATE -->
```json
{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "title": "POST /v4/tags (201)",
  "type": "object",
  "required": ["tag"],
  "properties": {
    "tag": {
      "type": "object",
      "required": ["id", "name"],
      "properties": {"id": {"type": "integer"}, "name": {"type": "string"}}
    }
  }
}
```

<!-- schema: TAGS_TAG_SUBSCRIBER -->
```json
{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "title": "POST /v4/tags/{tag_id}/subscribers/{id} (201)",
  "type": "object",
  "required": ["subscriber"],
  "properties": {
    "subscriber": {
      "type": "object",
      "required": ["id", "tagged_at"],
      "properties": {"id": {"type": "integer"}, "tagged_at": {"type": "string"}}
    }
  }
}
```

<!-- schema: WEBHOOK_ENDPOINTS_LIST -->
```json
{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "title": "GET /v4/webhook_endpoints",
  "type": "object",
  "required": ["webhook_endpoints", "pagination"],
  "properties": {
    "webhook_endpoints": {
      "type": "array",
      "items": {
        "type": "object",
        "required": ["id", "url", "events", "status"],
        "properties": {
          "id": {"type": "integer"},
          "url": {"type": "string"},
          "events": {"type": "array", "items": {"type": "string"}},
          "status": {"type": "string"}
        }
      }
    },
    "pagination": {"type": "object", "required": ["has_next_page"], "properties": {"has_next_page": {"type": "boolean"}}}
  }
}
```

<!-- schema: WEBHOOK_ENDPOINTS_CREATE -->
```json
{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "title": "POST /v4/webhook_endpoints (201)",
  "type": "object",
  "required": ["webhook_endpoint"],
  "properties": {
    "webhook_endpoint": {
      "type": "object",
      "required": ["id", "url", "events", "status", "secret"],
      "properties": {
        "id": {"type": "integer"},
        "url": {"type": "string"},
        "events": {"type": "array", "items": {"type": "string"}},
        "status": {"type": "string"},
        "secret": {"type": "string"},
        "previous_secret_expires_at": {"type": ["string", "null"]}
      }
    }
  }
}
```

### 2.1 Error mapping (normative; enforced by `spec/lib/kit/client_spec.rb`)

| Response | Raised | Body schema |
|---|---|---|
| 401 | `Kit::Unauthorized` | `KIT_ERRORS` |
| 400 with `error: "invalid_grant"` on `/v4/oauth/token` | `Kit::InvalidGrant` | `OAUTH_ERROR` |
| 422 | `Kit::Unprocessable` (message = `errors.join("; ")`) | `KIT_ERRORS` |
| 429 | `Kit::RateLimited` (`retry_after` from header, else 60) | none: status only [A-AS-02] |
| 5xx, `Faraday::TimeoutError`, `Faraday::ConnectionFailed` | `Kit::Unavailable` | none |
| 2xx whose body fails its schema | `Kit::ShapeDrift` (paths) | the method's schema |

Timeouts: open 5 s, read 10 s. No automatic retry inside the client; jobs own retries (AS §6).

## 3. Invariants (acceptance criteria — each names its deterministic check)

| ID | Invariant | Enforced by | Deterministic check |
|---|---|---|---|
| I-01 | Every real fixture body validates against its schema | §2 schemas | `python script/contracts.py validate` |
| I-02 | `src/config/contracts/*.schema.json` equals §2 byte for byte | `script/contracts.py write` | `python script/contracts.py check` (fast check) |
| I-03 | Each client method sends the method, path and body in §1.1 and parses with its schema | `Kit::Client` | `spec/lib/kit/client_spec.rb` (WebMock, bodies from `fixtures/external/kit/`) |
| I-04 | Each row of §2.1 raises its error class | `Kit::Client` | `spec/lib/kit/client_spec.rb` (error fixtures; 429 status-only stub) |
| I-05 | Token refreshed when < 24 h left; never when ≥ 24 h | `Kit::TokenManager` | `spec/services/kit/token_manager_spec.rb` (QA-05) |
| I-06 | After a refresh, both tokens are the new pair and `expires_at = now + expires_in` | `Kit::TokenManager` | same spec |
| I-07 | `invalid_grant` on refresh marks the connection `lost` and opens one incident on check `token_health` | `Kit::TokenManager`, `IncidentRecorder` | same spec |
| I-08 | Tokens are encrypted at rest (no plaintext token in the SQLite file) | `encrypts :access_token, :refresh_token` | `spec/models/kit_connection_spec.rb` (reads the raw column with `connection.select_value`) |
| I-09 | No `app/` file other than `app/lib/kit/` names `api.kit.com`, `Faraday` or `X-Kit-Api-Key` | layering | `spec/architecture/boundaries_spec.rb` |
| I-10 | Kit call logs carry method, path, status, duration and never a token | `Kit::Timing` | `spec/lib/kit/timing_spec.rb` |
| I-11 | OAuth callback with a wrong or missing `state` returns 422 and makes no token request | `Auth::KitController` | `spec/requests/auth_kit_spec.rb` |

## 4. Evolution & Compatibility

- Kit adding fields is compatible (schemas allow extra properties). Kit removing or retyping a listed field is a "Kit surprised us" incident, not a contract change.
- Changing a §2 schema needs `change_requested` on this contract, a real fixture that shows the new shape, and `script/contracts.py write`.
- Never changes: the store-newest rule (I-06), status-only 429 handling until a real 429 is captured, and Bearer-only auth in `app/`.

## 5. Sample Instances (validate against §2)

The real fixtures are the samples. The seeded violations show that each schema rejects what drift looks like.

<!-- cases -->
```json
[
  {"schema": "ACCOUNT_GET", "file": "fixtures/external/kit/account_get.json", "expect": "valid"},
  {"schema": "KIT_ERRORS", "file": "fixtures/external/kit/account_get.401.json", "expect": "valid"},
  {"schema": "KIT_ERRORS", "file": "fixtures/external/kit/subscribers_create.422.json", "expect": "valid"},
  {"schema": "KIT_ERRORS", "file": "fixtures/external/kit/webhook_endpoints_create.422.json", "expect": "valid"},
  {"schema": "SUBSCRIBERS_LIST", "file": "fixtures/external/kit/subscribers_list.json", "expect": "valid"},
  {"schema": "SUBSCRIBERS_LIST", "file": "fixtures/external/kit/subscribers_list.total_count.json", "expect": "valid"},
  {"schema": "SUBSCRIBERS_LIST_TOTAL", "file": "fixtures/external/kit/subscribers_list.total_count.json", "expect": "valid"},
  {"schema": "SUBSCRIBERS_CREATE", "file": "fixtures/external/kit/subscribers_create.json", "expect": "valid"},
  {"schema": "TAGS_LIST", "file": "fixtures/external/kit/tags_list.json", "expect": "valid"},
  {"schema": "TAGS_CREATE", "file": "fixtures/external/kit/tags_create.json", "expect": "valid"},
  {"schema": "TAGS_TAG_SUBSCRIBER", "file": "fixtures/external/kit/tags_tag_subscriber.json", "expect": "valid"},
  {"schema": "WEBHOOK_ENDPOINTS_LIST", "file": "fixtures/external/kit/webhook_endpoints_list.json", "expect": "valid"},
  {"schema": "WEBHOOK_ENDPOINTS_CREATE", "file": "fixtures/external/kit/webhook_endpoints_create.json", "expect": "valid"},
  {"schema": "OAUTH_TOKEN", "file": "fixtures/external/kit/oauth_token.json", "expect": "valid"},
  {"schema": "OAUTH_REFRESH", "file": "fixtures/external/kit/oauth_token.refresh.json", "expect": "valid"},
  {"schema": "OAUTH_TOKEN", "file": "fixtures/external/kit/oauth_token.refresh_reused.json", "expect": "valid"},
  {"schema": "OAUTH_ERROR", "file": "fixtures/external/kit/oauth_token.invalid_grant.json", "expect": "valid"},

  {"schema": "SUBSCRIBERS_LIST_TOTAL", "label": "seeded: total_count missing (Kit dropped include_total_count)", "expect": "invalid", "path": "$.pagination",
   "instance": {"subscribers": [], "pagination": {"has_next_page": false}}},
  {"schema": "SUBSCRIBERS_LIST", "file": "fixtures/external/kit/subscribers_list.json", "pointer": "/body/pagination", "label": "seeded: pagination object given as the whole body", "expect": "invalid", "path": "$"},
  {"schema": "OAUTH_REFRESH", "label": "seeded: expires_in as string", "expect": "invalid", "path": "$.expires_in",
   "instance": {"access_token": "a", "token_type": "Bearer", "expires_in": "172800", "refresh_token": "r", "created_at": 1}},
  {"schema": "OAUTH_TOKEN", "label": "seeded: refresh_token missing", "expect": "invalid", "path": "$",
   "instance": {"access_token": "a", "token_type": "Bearer", "expires_in": 7200, "created_at": 1}},
  {"schema": "ACCOUNT_GET", "label": "seeded: plan.on_trial renamed to trial", "expect": "invalid", "path": "$.account.plan",
   "instance": {"account": {"id": 1, "name": "n", "plan_type": "creator", "plan": {"plan_type": "creator", "trial": true}}}},
  {"schema": "TAGS_TAG_SUBSCRIBER", "label": "seeded: subscriber id as string", "expect": "invalid", "path": "$.subscriber.id",
   "instance": {"subscriber": {"id": "4412185600", "tagged_at": "2026-11-29T13:59:06Z"}}},
  {"schema": "WEBHOOK_ENDPOINTS_CREATE", "label": "seeded: secret missing", "expect": "invalid", "path": "$.webhook_endpoint",
   "instance": {"webhook_endpoint": {"id": 1, "url": "u", "events": ["subscriber.created"], "status": "active"}}},
  {"schema": "WEBHOOK_ENDPOINTS_LIST", "label": "seeded: events as string", "expect": "invalid", "path": "$.webhook_endpoints[0].events",
   "instance": {"webhook_endpoints": [{"id": 1, "url": "u", "events": "subscriber.created", "status": "active"}], "pagination": {"has_next_page": false}}},
  {"schema": "KIT_ERRORS", "label": "seeded: empty errors", "expect": "invalid", "path": "$.errors", "instance": {"errors": []}},
  {"schema": "OAUTH_ERROR", "label": "seeded: Kit error body on token URL", "expect": "invalid", "path": "$", "instance": {"errors": ["x"]}},
  {"schema": "SUBSCRIBERS_CREATE", "label": "seeded: subscriber null", "expect": "invalid", "path": "$.subscriber", "instance": {"subscriber": null}},
  {"schema": "TAGS_LIST", "label": "seeded: tag name null", "expect": "invalid", "path": "$.tags[0].name",
   "instance": {"tags": [{"id": 1, "name": null}], "pagination": {"has_next_page": false}}},
  {"schema": "TAGS_CREATE", "label": "seeded: tag id missing", "expect": "invalid", "path": "$.tag", "instance": {"tag": {"name": "x"}}}
]
```

## 6. Contract Validation (results — [E1], machine + date; recorded before submit_for_review)

| Run | What | Result |
|---|---|---|
| 1 | `python script/contracts.py validate` (Python 3.12.10, jsonschema 4.26.0, Draft 2020-12), owner's Windows PC, 2026-11-29: 13 schemas extracted from §2 compile; 17 real fixtures + 13 seeded violations from §5 | PASS: 17/17 valid, 13/13 rejected at the stated JSON path |
| 2 | Live: `GET /v4/account`, `/v4/subscribers?include_total_count=true&per_page=1`, `/v4/subscribers`, `/v4/tags`, `/v4/webhook_endpoints` fetched from api.kit.com on 2026-11-29 and validated against §2 in memory (nothing stored) | PASS 5/5, all HTTP 200; `total_count` = 2; endpoint 6030 `active` for `subscriber.created` |
| 3 | `python script/contracts.py write` then `check` | PASS: 21 files in `src/config/contracts/`, no drift |

Validation script: `script/contracts.py validate` (durable, not disposable: it also guards I-02 during the build).

## 7. External Reality Binding & Failure Semantics (AIP-aeom-core-008)

| Endpoint id (external_deps.json) | Captured fixture (real) | Error fixtures | Runtime schema | Visible behaviour on 401/403/429/5xx/timeout/empty |
|---|---|---|---|---|
| kit.account.get | account_get.json | account_get.401.json | ACCOUNT_GET | 401 → `token_health` fails → incident; others → check `error`, shown on the board's check row |
| kit.subscribers.list_total | subscribers_list.total_count.json | — | SUBSCRIBERS_LIST_TOTAL | any error → `ProcessDeliveryJob` retries 3×, then `milestone_correctness` reports the gap; missing `total_count` → `ShapeDrift` → drift incident |
| kit.subscribers.list | subscribers_list.json | — | SUBSCRIBERS_LIST | empty list is valid (seen [E1]); errors → drift check `error` |
| kit.subscribers.create | subscribers_create.json | subscribers_create.422.json | SUBSCRIBERS_CREATE | 422 → `webhook_round_trip` fails with evidence `http_status: 422` and `failure: rejected` (never Kit's message text); 429/5xx → check `error` |
| kit.tags.list | tags_list.json | — | TAGS_LIST | errors → `TagMilestoneJob` retries; tag missing → created once via `kit.tags.create` |
| kit.tags.create | tags_create.json | — | TAGS_CREATE | errors → job retries |
| kit.tags.tag_subscriber | tags_tag_subscriber.json | — | TAGS_TAG_SUBSCRIBER | errors → job retries 3×; `tagged_at` stays null → `milestone_correctness` fails → incident |
| kit.webhook_endpoints.list | webhook_endpoints_list.json | — | WEBHOOK_ENDPOINTS_LIST | endpoint 6030 missing or `status` ≠ "active" → `webhook_round_trip` fails with that evidence (PO R-04) |
| kit.webhook_endpoints.create | webhook_endpoints_create.json | webhook_endpoints_create.422.json | WEBHOOK_ENDPOINTS_CREATE | used only by `bin/rails kit:webhook:recreate` (owner-run); 422 printed |
| kit.oauth.token | oauth_token.json | oauth_token.invalid_grant.json | OAUTH_TOKEN / OAUTH_ERROR | `invalid_grant` on callback → page "Kit said no" + 422; nothing stored |
| kit.oauth.refresh | oauth_token.refresh.json | oauth_token.invalid_grant.json | OAUTH_REFRESH / OAUTH_ERROR | `invalid_grant` → connection `lost`, incident (I-07), board shows "Kit connection lost" |
| kit.oauth.refresh_reuse | oauth_token.refresh_reused.json | — | OAUTH_TOKEN | result recorded as `refresh_reuse_accepted`; a change opens an incident (§1.2) |

Unknown enum values (`state`, `status`, `plan_type`) are shown as-is and logged, never dropped. Rate limits: 600 req/min per OAuth token [E2 developers.kit.com]; the app makes well under 100 calls a day [E4 Claude], and `Kit::RateCounter` feeds the Should `rate_budget` check (CON-003).

## 8. Review Log

| Date | Reviewer domain | Verdict | Issues raised (IDs) |
|---|---|---|---|
| 2026-11-29 | architecture | revise | ISS-CON1-01: the §1.2 reuse probe ran on every hourly check, which would rotate the token pair hourly and burn refreshes |
| 2026-11-29 | quality | approve | none beyond ISS-CON1-01; every invariant names a check; §7 covers all 12 endpoint ids |
| 2026-11-29 | architecture | approve (v0.1.1) | ISS-CON1-01 resolved in §1.2: the probe runs only after a real refresh |
| 2026-12-01 | architecture + quality (combined, evaluator:claude-opus-5-5) | approve (v0.2.x, CR-days-since-001 / D-16) | none: §7 row `kit.subscribers.create` now says the 422 evidence is `http_status: 422` + `failure: rejected`, never Kit's message text; no schema, fixture or endpoint changed (contracts.py check re-run); matches `webhook_round_trip.rb` (rescue `Kit::Unprocessable`) and `error_states_spec.rb` (asserts no `message` key) |
