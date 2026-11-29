---
artifact_id: "CON-days-since-003"
artifact_type: contract
project: "days-since"
version: 0.1.2
state: frozen
risk_tier: medium
depends_on: ["AS-days-since-001", "PO-days-since-001"]
supersedes: null
owners: ["Parikshit Prasai"]
---

# Contract — Board, incident model and manifest (`Canary::*`, `Board::Summary` ↔ public readers, owner, agent workflow)

> Realizes AS-days-since-001 §7 row "CON-days-since-003 Board, incident model and manifest". **Machine-validatable:** the schemas in §2 (manifest, `/incidents.json`, incident record, admin classify input) are extracted by `python script/contracts.py validate` and run against the samples and seeded violations in §5. The counter rules in §2.3 are a decision table that `spec/services/board/summary_spec.rb` encodes row by row. Results are in §6 [E1].

Evidence classes: `[E1]` measured · `[E2]` primary source · `[E3]` prior project · `[E4]` expert judgement (named) · `[A]` assumption.

## 1. Scope & Representation Rules

- **Crosses this boundary:** `config/app_manifest.yml` (read at boot), `GET /` (HTML) and `GET /incidents.json` (public), `PATCH /admin/incidents/:id` (owner), and the incident fields the agent workflow reads from `/incidents.json`.
- **Times** are ISO-8601 UTC strings with a `Z` suffix; **days** on the signs are whole UTC days (`(today_utc − reset_date_utc).to_i`); minutes are integers.
- **Manifest format:** YAML, parsed with `YAML.safe_load` and validated as JSON against `APP_MANIFEST`. Schedules use Solid Queue's recurring syntax (Fugit natural language, e.g. `every day at 3am`) [E2 Solid Queue README].
- **Out of scope:** the GitHub "create issue" call made by `Agent::Notify`. Its response shape is not captured yet (AS A-AS-01), so it is bound by a separate CON-days-since-004 that must freeze, with a real fixture, before the CAP-007 slice starts. Until then `Agent::Notify` is a no-op behind `AGENT_NOTIFY_ENABLED` (default off).

### 1.1 Checks (normative list; the manifest must contain exactly these ids)

| id | Priority | Trigger | What pass means | Evidence on fail |
|---|---|---|---|---|
| `contract_drift` | must | schedule | every endpoint in `endpoints:` that is a GET returns a body that passes its CON-001 schema | endpoint id, status, failing JSON paths |
| `webhook_round_trip` | must | schedule | endpoint 6030 is `active` and a new canary subscriber's `subscriber.created` arrives within 120 s | endpoint status, subscriber id, wait time |
| `signature_replay` | must | schedule | our public `/webhooks/kit` returns 401 to a forged, a stale and a replayed delivery and 200 to a fresh signed one built from the real fixture | each status received |
| `token_health` | must | schedule | `GET /v4/account` = 200 with the current token; refresh done if < 24 h left; reuse behaviour unchanged | status, `expires_at`, `refresh_reuse_accepted` before/after |
| `milestone_correctness` | must | schedule + event | no `Milestone` has `tagged_at` null for more than 10 min; every threshold m with `baseline_total` < m ≤ `total_count` has a `Milestone` row (§2.4) | threshold, `total_count`, milestone row |
| `rate_budget` | should | schedule | peak calls in any minute over the last hour < 50 % of 600 | peak per-minute count |

Each check returns `{status: pass|fail|error, evidence: {...}, duration_ms}`. `error` means the check itself could not run (for example our own code raised). It opens an incident like `fail` does, with the exception class in the evidence.

## 2. Normative Content (authoritative)

<!-- schema: APP_MANIFEST -->
```json
{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "title": "config/app_manifest.yml",
  "type": "object",
  "required": ["version", "app", "endpoints", "events", "milestones", "checks"],
  "additionalProperties": false,
  "properties": {
    "version": {"const": 1},
    "app": {
      "type": "object",
      "required": ["name", "launch_date", "milestone_tag"],
      "additionalProperties": false,
      "properties": {
        "name": {"type": "string", "minLength": 1},
        "launch_date": {"type": "string", "pattern": "^20[0-9]{2}-[01][0-9]-[0-3][0-9]$"},
        "milestone_tag": {"type": "string", "minLength": 1}
      }
    },
    "endpoints": {"type": "array", "minItems": 1, "uniqueItems": true, "items": {"type": "string", "pattern": "^kit\\.[a-z_]+\\.[a-z_]+$"}},
    "events": {"type": "array", "minItems": 1, "uniqueItems": true, "items": {"type": "string", "pattern": "^[a-z_]+\\.[a-z_]+$"}},
    "milestones": {"type": "array", "minItems": 1, "uniqueItems": true, "items": {"type": "integer", "minimum": 1}},
    "checks": {
      "type": "array",
      "minItems": 1,
      "items": {
        "type": "object",
        "required": ["id", "class", "priority", "triggers", "timeout_s"],
        "additionalProperties": false,
        "properties": {
          "id": {"enum": ["contract_drift", "webhook_round_trip", "signature_replay", "token_health", "milestone_correctness", "rate_budget"]},
          "class": {"type": "string", "pattern": "^Canary::Checks::[A-Z][A-Za-z]+$"},
          "priority": {"enum": ["must", "should", "could"]},
          "triggers": {"type": "array", "minItems": 1, "uniqueItems": true, "items": {"enum": ["schedule", "event"]}},
          "schedule": {"type": "string", "minLength": 3},
          "timeout_s": {"type": "integer", "minimum": 1, "maximum": 300}
        },
        "if": {"properties": {"triggers": {"contains": {"const": "schedule"}}}},
        "then": {"required": ["schedule"]}
      }
    }
  }
}
```

<!-- schema: INCIDENT -->
```json
{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "title": "Incident as published in /incidents.json",
  "type": "object",
  "required": ["id", "check_id", "title", "state", "cause", "opened_at", "closed_at", "ttf_minutes", "human_minutes", "found_while_building", "note"],
  "additionalProperties": false,
  "properties": {
    "id": {"type": "integer"},
    "check_id": {"type": "string"},
    "title": {"type": "string", "minLength": 1},
    "state": {"enum": ["open", "closed"]},
    "cause": {"enum": ["kit", "ours", "infra", "pending", null]},
    "opened_at": {"type": "string"},
    "closed_at": {"type": ["string", "null"]},
    "ttf_minutes": {"type": ["integer", "null"], "minimum": 0},
    "human_minutes": {"type": ["integer", "null"], "minimum": 0},
    "found_while_building": {"type": "boolean"},
    "note": {"type": "string"},
    "github_issue_url": {"type": ["string", "null"]}
  },
  "allOf": [
    {"if": {"properties": {"state": {"const": "open"}}},
     "then": {"properties": {"closed_at": {"const": null}, "ttf_minutes": {"const": null}, "cause": {"enum": ["kit", "ours", "infra", null]}}}},
    {"if": {"properties": {"state": {"const": "closed"}}},
     "then": {"properties": {"closed_at": {"type": "string"}, "ttf_minutes": {"type": "integer"}, "cause": {"enum": ["kit", "ours", "infra", "pending"]}}}}
  ]
}
```

<!-- schema: BOARD_JSON -->
```json
{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "title": "GET /incidents.json",
  "type": "object",
  "required": ["generated_at", "launch_date", "signs", "checks", "month", "incidents"],
  "additionalProperties": false,
  "properties": {
    "generated_at": {"type": "string"},
    "launch_date": {"type": "string"},
    "signs": {
      "type": "object",
      "required": ["kit", "ours"],
      "additionalProperties": false,
      "properties": {
        "kit": {"$ref": "#/$defs/sign"},
        "ours": {"$ref": "#/$defs/sign"}
      }
    },
    "checks": {
      "type": "array",
      "items": {
        "type": "object",
        "required": ["id", "priority", "status", "ran_at", "duration_ms"],
        "additionalProperties": false,
        "properties": {
          "id": {"type": "string"},
          "priority": {"enum": ["must", "should", "could"]},
          "status": {"enum": ["pass", "fail", "error", "never_run"]},
          "ran_at": {"type": ["string", "null"]},
          "duration_ms": {"type": ["integer", "null"]}
        }
      }
    },
    "month": {
      "type": "object",
      "required": ["label", "incidents", "median_ttf_minutes", "human_minutes"],
      "additionalProperties": false,
      "properties": {
        "label": {"type": "string", "pattern": "^20[0-9]{2}-[01][0-9]$"},
        "incidents": {"type": "integer", "minimum": 0},
        "median_ttf_minutes": {"type": ["integer", "null"]},
        "human_minutes": {"type": "integer", "minimum": 0}
      }
    },
    "incidents": {"type": "array", "items": {"type": "object"}}
  },
  "$defs": {
    "sign": {
      "type": "object",
      "required": ["days", "state", "reset_at"],
      "additionalProperties": false,
      "properties": {
        "days": {"type": "integer", "minimum": 0},
        "state": {"enum": ["ok", "investigating"]},
        "reset_at": {"type": "string"}
      }
    }
  }
}
```

<!-- schema: ADMIN_CLASSIFY -->
```json
{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "title": "PATCH /admin/incidents/:id body",
  "type": "object",
  "required": ["cause"],
  "additionalProperties": false,
  "properties": {
    "cause": {"enum": ["kit", "ours", "infra"]},
    "human_minutes": {"type": "integer", "minimum": 0, "maximum": 10000}
  }
}
```

### 2.1 Incident lifecycle (normative; `Canary::IncidentRecorder`, `Admin::IncidentsController`)

| From | Event | To | Rule |
|---|---|---|---|
| (none) | check result `fail` or `error`, no open incident for `check_id` | open, cause null | evidence and note copied from that run; partial unique index guarantees one open per `check_id` |
| open | check result `fail`/`error` again | open | no new row; `last_failed_at` updated |
| open, cause null | check result `pass` | closed, cause `pending` | `closed_at` = pass time; `ttf_minutes` = closed − opened |
| open, cause set | check result `pass` | closed, cause kept | same |
| open or closed | owner PATCH with `ADMIN_CLASSIFY` | same state, cause set | `classified_at` = now; `pending` becomes the given cause |
| closed | check result `fail` | (a new) open | a closed incident is never reopened |

Ordering: incidents in `/incidents.json` are newest `opened_at` first. A `pending` incident stays listed with the label "cause pending" until classified.

### 2.2 Note template (normative; no LLM)

`"{check_id} failed at {opened_at}: {summary}. Evidence below. Cause not yet classified."`, where `summary` comes from a per-check template (for example `contract_drift`: "Kit's {endpoint} response is missing or changed {paths}"). Emails in the evidence are masked (AS §4).

### 2.3 Counter rules (normative decision table; resolves PO A-03 as frozen in AS QA-08)

For sign S ∈ {kit, ours}, where S = kit covers cause `kit` and S = ours covers causes `ours` and `infra`:

| # | Situation | `signs.S.reset_at` | `signs.S.state` |
|---|---|---|---|
| C-1 | No incident ever classified to S | `launch_date` (start of that UTC day) | ok, unless C-3 or C-4 |
| C-2 | Closed incidents classified to S exist | the latest `closed_at` among them | ok, unless C-3 or C-4 |
| C-3 | Any open incident with cause null | unchanged | investigating (both signs) |
| C-4 | Any open incident classified to S | unchanged | investigating (S only) |
| C-5 | Closed incident with cause `pending` | no effect on either sign | no effect |

`days = (today_utc − reset_at.to_date).to_i`, never negative.

### 2.4 Milestone rule (normative; `Milestones::Detector`)

- **Baseline:** at OAuth connect, `KitConnection.baseline_total` is set to `subscriber_total`. Thresholds at or below it were crossed before the app existed and are never tagged. This field refines the AS §4 entity list.
- **Per `subscriber.created` event:** read T = `subscriber_total`. For each manifest threshold m with `baseline_total` < m ≤ T and no `Milestone` row, insert `Milestone(m, this event's subscriber_id)`. Only the insert that wins the unique index enqueues `TagMilestoneJob`.
- **Bursts:** when one count read covers several new subscribers (a batch delivery), the subscriber of the first processed event whose read reaches m is the milestone reader. This is an approximation [E4 Claude], stated on the page's "how this works" section. Kit does not report which subscriber was the m-th [E1 SUBSCRIBERS_LIST_TOTAL has only a count]. The two DIS-001 seed incidents are closed, cause kit, `found_while_building: true`, so on launch the Kit sign counts from their `closed_at` (2026-11-29) and the ours sign from `launch_date`.

## 3. Invariants (acceptance criteria — each names its deterministic check)

| ID | Invariant | Enforced by | Deterministic check |
|---|---|---|---|
| I-01 | Samples validate; seeded violations are rejected at the stated paths | §2 schemas | `python script/contracts.py validate` |
| I-02 | `config/app_manifest.yml` passes `APP_MANIFEST`, lists exactly the §1.1 ids, every `class` exists, and every scheduled check is in Solid Queue's recurring tasks | `Canary::Manifest` (boot) | `spec/canary/manifest_spec.rb` (QA-09) |
| I-03 | Every `endpoints:` id exists in `.aeom/external_deps.json` and has a CON-001 schema | manifest + contracts | `spec/canary/manifest_spec.rb` (reads `src/config/contracts/endpoints.json`, which `script/contracts.py write` generates from `external_deps.json` and `check` keeps in sync) |
| I-04 | `/incidents.json` passes `BOARD_JSON`, and each item passes `INCIDENT` | `Board::Summary` | `spec/requests/board_json_spec.rb` (validates with `json_schemer` against `src/config/contracts/`) |
| I-05 | Each §2.1 row behaves as written; a check failing three runs in a row opens exactly one incident | `IncidentRecorder` | `spec/canary/incident_recorder_spec.rb` (QA-06) |
| I-06 | Each §2.3 row C-1…C-5 gives the stated sign values | `Board::Summary` | `spec/services/board/summary_spec.rb` (QA-08) |
| I-07 | `/admin/*` without the right basic-auth password → 401; a body failing `ADMIN_CLASSIFY` → 422 | `Admin::IncidentsController` | `spec/requests/admin_incidents_spec.rb` |
| I-08 | The board HTML shows both signs, every check row, the timeline, the month block, "how this works" and the footer "independent, not made by Kit" | views | `spec/requests/board_spec.rb` |
| I-09 | Seeds create the two DIS-001 incidents once (running seeds twice leaves two) | `db/seeds.rb` | `spec/db/seeds_spec.rb` |
| I-10 | §2.4: a baseline of 150 never tags 100; two events that both read T ≥ 1000 make one row and one tag call | `Milestones::Detector` | `spec/services/milestones/detector_spec.rb` (QA-04) |

## 4. Evolution & Compatibility

- `/incidents.json` is public and read by the agent workflow. New fields need a version bump of this contract, because `additionalProperties: false` makes the schema exact. Renaming or removing a field needs `change_requested`.
- The manifest `version` is 1. Adding a check id changes the §1.1 table and the `id` enum together, through `change_requested` here (medium tier: owner self-freeze with a ledger entry).
- Never changes: one open incident per check, closed incidents never reopen, C-5 (pending never resets a sign).

## 5. Sample Instances (validate against §2)

<!-- cases -->
```json
[
  {"schema": "APP_MANIFEST", "label": "the manifest the build ships", "expect": "valid", "instance": {
    "version": 1,
    "app": {"name": "Milestone Confetti", "launch_date": "2026-11-30", "milestone_tag": "milestone-reader"},
    "endpoints": ["kit.account.get", "kit.subscribers.list", "kit.subscribers.list_total", "kit.tags.list", "kit.webhook_endpoints.list"],
    "events": ["subscriber.created"],
    "milestones": [100, 1000, 1337],
    "checks": [
      {"id": "contract_drift", "class": "Canary::Checks::ContractDrift", "priority": "must", "triggers": ["schedule"], "schedule": "every day at 3am", "timeout_s": 60},
      {"id": "webhook_round_trip", "class": "Canary::Checks::WebhookRoundTrip", "priority": "must", "triggers": ["schedule"], "schedule": "every day at 3:10am", "timeout_s": 180},
      {"id": "signature_replay", "class": "Canary::Checks::SignatureReplay", "priority": "must", "triggers": ["schedule"], "schedule": "every day at 3:20am", "timeout_s": 60},
      {"id": "token_health", "class": "Canary::Checks::TokenHealth", "priority": "must", "triggers": ["schedule"], "schedule": "every hour", "timeout_s": 60},
      {"id": "milestone_correctness", "class": "Canary::Checks::MilestoneCorrectness", "priority": "must", "triggers": ["schedule", "event"], "schedule": "every day at 3:30am", "timeout_s": 60},
      {"id": "rate_budget", "class": "Canary::Checks::RateBudget", "priority": "should", "triggers": ["schedule"], "schedule": "every hour at minute 40", "timeout_s": 30}
    ]}},
  {"schema": "INCIDENT", "label": "DIS-001 seed entry", "expect": "valid", "instance": {
    "id": 1, "check_id": "token_health", "title": "Kit accepted the same refresh token twice", "state": "closed", "cause": "kit",
    "opened_at": "2026-11-29T14:00:00Z", "closed_at": "2026-11-29T14:15:00Z", "ttf_minutes": 15, "human_minutes": 15,
    "found_while_building": true, "note": "Kit's docs say refresh tokens are single-use; a reused one returned 200.", "github_issue_url": null}},
  {"schema": "INCIDENT", "label": "open, unclassified", "expect": "valid", "instance": {
    "id": 3, "check_id": "contract_drift", "title": "kit.account.get changed", "state": "open", "cause": null,
    "opened_at": "2026-12-02T03:00:04Z", "closed_at": null, "ttf_minutes": null, "human_minutes": null,
    "found_while_building": false, "note": "contract_drift failed at 2026-12-02T03:00:04Z: ...", "github_issue_url": null}},
  {"schema": "INCIDENT", "label": "closed before classification", "expect": "valid", "instance": {
    "id": 4, "check_id": "webhook_round_trip", "title": "No webhook within 120 s", "state": "closed", "cause": "pending",
    "opened_at": "2026-12-03T03:10:00Z", "closed_at": "2026-12-04T03:10:00Z", "ttf_minutes": 1440, "human_minutes": null,
    "found_while_building": false, "note": "webhook_round_trip failed ...", "github_issue_url": null}},
  {"schema": "BOARD_JSON", "label": "board on launch day", "expect": "valid", "instance": {
    "generated_at": "2026-11-30T12:00:00Z", "launch_date": "2026-11-30",
    "signs": {"kit": {"days": 1, "state": "ok", "reset_at": "2026-11-29T14:15:00Z"}, "ours": {"days": 0, "state": "ok", "reset_at": "2026-11-30T00:00:00Z"}},
    "checks": [{"id": "contract_drift", "priority": "must", "status": "never_run", "ran_at": null, "duration_ms": null}],
    "month": {"label": "2026-11", "incidents": 2, "median_ttf_minutes": 15, "human_minutes": 30},
    "incidents": []}},
  {"schema": "ADMIN_CLASSIFY", "label": "classify as kit with minutes", "expect": "valid", "instance": {"cause": "kit", "human_minutes": 12}},

  {"schema": "APP_MANIFEST", "label": "seeded: unknown check id", "expect": "invalid", "path": "$.checks[0].id", "instance": {
    "version": 1, "app": {"name": "x", "launch_date": "2026-11-30", "milestone_tag": "t"}, "endpoints": ["kit.account.get"], "events": ["subscriber.created"], "milestones": [100],
    "checks": [{"id": "delivery_reconciliation", "class": "Canary::Checks::Recon", "priority": "must", "triggers": ["schedule"], "schedule": "every day", "timeout_s": 10}]}},
  {"schema": "APP_MANIFEST", "label": "seeded: scheduled check without schedule", "expect": "invalid", "path": "$.checks[0]", "instance": {
    "version": 1, "app": {"name": "x", "launch_date": "2026-11-30", "milestone_tag": "t"}, "endpoints": ["kit.account.get"], "events": ["subscriber.created"], "milestones": [100],
    "checks": [{"id": "token_health", "class": "Canary::Checks::TokenHealth", "priority": "must", "triggers": ["schedule"], "timeout_s": 10}]}},
  {"schema": "APP_MANIFEST", "label": "seeded: class outside Canary::Checks", "expect": "invalid", "path": "$.checks[0].class", "instance": {
    "version": 1, "app": {"name": "x", "launch_date": "2026-11-30", "milestone_tag": "t"}, "endpoints": ["kit.account.get"], "events": ["subscriber.created"], "milestones": [100],
    "checks": [{"id": "token_health", "class": "Kernel", "priority": "must", "triggers": ["event"], "timeout_s": 10}]}},
  {"schema": "APP_MANIFEST", "label": "seeded: endpoint not a kit id", "expect": "invalid", "path": "$.endpoints[0]", "instance": {
    "version": 1, "app": {"name": "x", "launch_date": "2026-11-30", "milestone_tag": "t"}, "endpoints": ["https://api.kit.com/v4/account"], "events": ["subscriber.created"], "milestones": [100],
    "checks": [{"id": "token_health", "class": "Canary::Checks::TokenHealth", "priority": "must", "triggers": ["event"], "timeout_s": 10}]}},
  {"schema": "INCIDENT", "label": "seeded: open incident with cause pending", "expect": "invalid", "path": "$.cause", "instance": {
    "id": 5, "check_id": "token_health", "title": "t", "state": "open", "cause": "pending",
    "opened_at": "2026-12-02T03:00:04Z", "closed_at": null, "ttf_minutes": null, "human_minutes": null,
    "found_while_building": false, "note": "n", "github_issue_url": null}},
  {"schema": "INCIDENT", "label": "seeded: closed incident with cause null", "expect": "invalid", "path": "$.cause", "instance": {
    "id": 6, "check_id": "token_health", "title": "t", "state": "closed", "cause": null,
    "opened_at": "2026-12-02T03:00:04Z", "closed_at": "2026-12-02T04:00:04Z", "ttf_minutes": 60, "human_minutes": null,
    "found_while_building": false, "note": "n", "github_issue_url": null}},
  {"schema": "INCIDENT", "label": "seeded: email leaked as extra field", "expect": "invalid", "path": "$", "instance": {
    "id": 7, "check_id": "token_health", "title": "t", "state": "open", "cause": null,
    "opened_at": "2026-12-02T03:00:04Z", "closed_at": null, "ttf_minutes": null, "human_minutes": null,
    "found_while_building": false, "note": "n", "github_issue_url": null, "email_address": "x@example.com"}},
  {"schema": "BOARD_JSON", "label": "seeded: negative days", "expect": "invalid", "path": "$.signs.kit.days", "instance": {
    "generated_at": "2026-11-30T12:00:00Z", "launch_date": "2026-11-30",
    "signs": {"kit": {"days": -1, "state": "ok", "reset_at": "2026-12-01T00:00:00Z"}, "ours": {"days": 0, "state": "ok", "reset_at": "2026-11-30T00:00:00Z"}},
    "checks": [], "month": {"label": "2026-11", "incidents": 0, "median_ttf_minutes": null, "human_minutes": 0}, "incidents": []}},
  {"schema": "BOARD_JSON", "label": "seeded: check status unknown", "expect": "invalid", "path": "$.checks[0].status", "instance": {
    "generated_at": "2026-11-30T12:00:00Z", "launch_date": "2026-11-30",
    "signs": {"kit": {"days": 0, "state": "ok", "reset_at": "2026-11-30T00:00:00Z"}, "ours": {"days": 0, "state": "ok", "reset_at": "2026-11-30T00:00:00Z"}},
    "checks": [{"id": "token_health", "priority": "must", "status": "green", "ran_at": null, "duration_ms": null}],
    "month": {"label": "2026-11", "incidents": 0, "median_ttf_minutes": null, "human_minutes": 0}, "incidents": []}},
  {"schema": "ADMIN_CLASSIFY", "label": "seeded: owner cannot set pending", "expect": "invalid", "path": "$.cause", "instance": {"cause": "pending"}},
  {"schema": "ADMIN_CLASSIFY", "label": "seeded: negative minutes", "expect": "invalid", "path": "$.human_minutes", "instance": {"cause": "ours", "human_minutes": -5}}
]
```

## 6. Contract Validation (results — [E1], machine + date; recorded before submit_for_review)

| Run | What | Result |
|---|---|---|
| 1 | `python script/contracts.py validate` (Python 3.12.10, jsonschema 4.26.0), 2026-11-29: 4 schemas compile; 6 samples valid (incl. the shipped manifest and the DIS-001 seed); 11 seeded violations | PASS: 6/6 valid, 11/11 rejected at the stated path |

Validation script: `script/contracts.py validate` (extracts §2/§5 from this file).

## 7. External Reality Binding & Failure Semantics (AIP-aeom-core-008)

N/A: this contract makes no external call of its own. Its checks call Kit only through `Kit::Client`, which is bound in CON-days-since-001 §7. `signature_replay` posts to our own public URL, and the expected statuses are CON-002 §2.1. The GitHub issue call is out of scope here (§1) and goes to CON-days-since-004. Unknown check statuses cannot occur because the enum is closed in `BOARD_JSON`. An unknown `cause` from the DB raises in `Board::Summary` and fails I-04.

## 8. Review Log

| Date | Reviewer domain | Verdict | Issues raised (IDs) |
|---|---|---|---|
| 2026-11-29 | quality | revise | ISS-CON3-01: I-03 relied on an endpoint-id copy that `contracts.py write` did not produce; ISS-CON3-02: `milestone_correctness` would flag thresholds crossed before connect, and the reader for a batch was undefined |
| 2026-11-29 | architecture | approve | none beyond ISS-CON3-01/02; §2.3 matches AS QA-08 (reset at `closed_at`) |
| 2026-11-29 | quality | approve (v0.1.1) | ISS-CON3-01 resolved: `write` emits `endpoints.json`, `check` guards it; ISS-CON3-02 resolved by §2.4 (baseline, burst rule) and I-10 |
