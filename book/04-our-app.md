# 04. What Days Since does and how the parts fit

## What it is

A small real Kit app, watched by checks that run on their own, with a public page that counts the days since Kit surprised us. The page shows two signs, a row of checks, a timeline of every surprise, and this month's numbers. The full idea is in `PROJECT-INPUT.md`.

## Where we are

The build goes in slices (see `.aeom/SPEC-days-since-001.md` section 2). Status as of 2026-11-30:

| Slice | What | Status |
|---|---|---|
| 0 | Walking skeleton: coming-soon page, `/up`, `kit:ping`, image, deploy files, CI | built |
| 1 | Webhook ingress: `/webhooks/kit`, signature, dedupe, `ProcessDeliveryJob` | built |
| 2 | Connect Kit: OAuth, encrypted tokens, refresh, `/admin` panel | built (the live approval at Kit and a real refresh were done by the owner) |
| 3 | Milestone Confetti: tag the subscriber at 100, 1,000 or 1,337 | built (the live tag check needs the owner's go, see the section below) |
| 4 Part A | Canary: manifest, 4 of 6 checks, incidents | built |
| 4 Part B | Canary: `token_health` and `milestone_correctness`, so all 6 checks are real | built |
| 5 | The public board and `/incidents.json` | built |
| 6 | An agent drafts the fix | conditional, not started |

A walking skeleton is the thinnest path through every layer, run the way production will run it. Slice 0 was that: a page, a health check, one real call to Kit, the production image, the deploy files and the CI workflows. Each later slice added one real piece. The sections below describe the code as it is now.

## The layers

```
browser -> Caddy (TLS) -> Thruster :80 -> Puma -> Rails
                                                  |- BoardController   -> board/show.html.erb      (public)
                                                  |- WebhooksController                           (Kit calls it)
                                                  |- Admin::IncidentsController, Auth::KitController   (password, except the callback)
                                                  '- Solid Queue (inside Puma, own SQLite file)
                                                        '- RunCheckJob, ProcessDeliveryJob, TagMilestoneJob

Kit::TokenManager -> Kit::OAuth  --RunCheckJob -> Canary::KitAccess -> Kit::Client --> Kit::RateCounter -> Kit::Timing -> Faraday -> https://api.kit.com
                                       '- response checked by Kit::ResponseShapes against config/contracts/*.schema.json
```

One rule keeps this tidy: **only `app/lib/kit/` may talk to Kit.** No other file may name `api.kit.com`, Faraday or the `X-Kit-Api-Key` header. `spec/architecture/boundaries_spec.rb` fails the build if one does. The same spec fails if the words `anthropic` or `openai` appear anywhere in `src/`, because the app holds no LLM key. Other rules in that spec: models never name services, and only named places may write `Incident` or `CheckRun`.

### The five SQLite files

```
storage/
  production.sqlite3        primary: webhook_events, milestones, check_runs, incidents  (ApplicationRecord)
  production_kit.sqlite3    kit: kit_connections, tokens encrypted               (KitRecord)
  production_queue.sqlite3  Solid Queue: jobs, schedules, failed jobs
  production_cache.sqlite3  Solid Cache: Rails.cache (rate counters)
  production_cable.sqlite3  Solid Cable: present, unused
```

They are separate files because SQLite has one writer at a time, and each file has a different kind of writer. The reason for the kit file is in [02-rails](02-rails.md#a-second-database-file-and-why-there-are-several).

## The flow of `kit:ping`

```
bin/rails kit:ping
  1. read KIT_TEST_ACCESS_TOKEN from the environment (stop with a message if empty)
  2. Kit::Client#account sends GET /v4/account with the Bearer header
  3. Kit::Timing logs one line: method, path, status, duration
  4. the client maps the status: 401, 422, 429, 5xx become typed errors
  5. a 2xx body must pass the ACCOUNT_GET schema, or Kit::ShapeDrift is raised
  6. print "HTTP <status>, account id <id>"   or   the error class, status and message
```

The token never appears in the output, in a log line or in an error message. Specs check all three.

## The flow of a Kit webhook (Slice 1)

```
Kit --POST /webhooks/kit--> Puma -> Rack middleware -> WebhooksController#create
                                                         |
  1 size       Content-Length header over 1 MiB?  -----> 413 too_large (body not read)
               then raw body read once; bytesize over 1 MiB? (chunked, no length) -> 413
  2 signature  Webhooks::Signature.verify (t window, then HMAC over raw bytes)
                 bad header or HMAC -------------------> 401 bad_signature
                 |t - now| over 300 s ------------------> 401 stale
  3 parse      JSON.parse + Webhooks::Shapes::DELIVERY
                 not JSON or wrong shape --------------> 400 malformed (log: delivery id only)
  4 insert     Webhooks::Ingest: insert_all, skip ids we already have   (4 and 5 share one
  5 enqueue    ProcessDeliveryJob.perform_later(new ids, plus seen ids   transaction: a failed
               still unprocessed after 5 minutes)                       enqueue rolls back, 500)
  6 answer     200 {"received": n_new, "duplicates": n_seen}

later, in Solid Queue:  ProcessDeliveryJob
  subscriber.created -> Milestones::Detector.call(row), then Canary::RoundTrip.observe(row)
  subscriber.tag_added, anything else -> recorded, no handler (an unknown type is logged once per run)
  after an event's handlers return -> processed_at is set
```

The request never calls Kit and never sends email. The only table is `webhook_events`: Kit's event id (unique), the delivery number, the type, Kit's timestamp, the subscriber id and `processed_at`. It holds no email address, name or payload, and `spec/architecture/privacy_spec.rb` checks that for every table. The Slice 3 handler is real now: `Milestones::Detector` (see [Milestone Confetti](#milestone-confetti-slice-3)). The other, `Canary::RoundTrip.observe`, is empty on purpose (DIS-days-since-003): the `webhook_round_trip` check reads the `webhook_events` row itself. The request still never calls Kit. Only the job does.

The steps run in this fixed order on purpose. The size check comes first so a huge body is never read. The signature comes before parsing so that nobody who cannot sign can make us parse, store or log their data. `WebhooksController` is the one controller that does not inherit from `ApplicationController` (that one refuses old browsers with an HTML page, and this endpoint may only ever answer in JSON from the list above).

p95 latency in the container: 100-event deliveries were answered in about 50 ms at p95 on the build machine [E1 `spec/performance/webhook_latency_spec.rb`; this is the container, not the VPS]. The limit is 1 second.

## The canary: checks, results and incidents (Slice 4, part A)

The point of the app is to watch for Kit changing under us. Six checks are named in one file, `config/app_manifest.yml`. `Canary::Manifest` reads it when the app starts and refuses to start if it is wrong, naming the check or endpoint to fix. Part A built four of the six checks: `contract_drift`, `webhook_round_trip`, `signature_replay` and `rate_budget`. Part B built the other two, `token_health` and `milestone_correctness` (their own section below), so all six are real.

How a run goes:

1. Solid Queue (production) or `bin/rails canary:run[id]` starts `RunCheckJob` with a check id.
2. The job builds the check from the manifest and runs it. A check answers `pass`, `fail` (it found a problem) or `error` (it could not judge). There are no retries inside a run. The next scheduled run is the retry.
3. The job saves a `CheckRun` with the status and the evidence: ids, statuses and paths, never an email, a token or a body. `Evidence.mask` cleans everything before it is saved.
4. `Canary::IncidentRecorder` applies one rule table. A failure with nothing open opens an incident. A failure with one open keeps it. A pass closes it, and an empty cause becomes `pending`. A closed incident is never reopened. The database allows one open incident per check, and the recorder survives losing a race for it.
5. The owner opens `/admin`, sees the incidents, and sets a cause (`kit`, `ours` or `infra`) and the human minutes.

Where the Kit connection will come from: `Canary::KitAccess` is the one place checks get a client. It asks `Kit::TokenManager.fresh_token` for a token with at least a day left. When nothing is connected it raises `Kit::NotConnected`, and the check records an error saying so.

To try it in development: `bash rd bin/rails canary:run_all` prints one line per check. Without `CANARY_EMAIL_TEMPLATE` the round trip says `not configured here` and creates nothing in Kit. `signature_replay` posts to `PUBLIC_BASE_URL`. From a one-off container, `http://localhost:3000` is not the dev server, so use `PUBLIC_BASE_URL=http://host.docker.internal:3000` or accept an `error` for that check. Calls are counted in `Rails.cache`, so the dev run sees only its own process.

## The public board (Slice 5)

`/` shows who last surprised whom, and `/incidents.json` carries the same facts for machines. Both come from one object, `Board::Summary`, so they cannot disagree.

```
browser or script --GET--> BoardController --> Board::Summary.build
                                                 |-- Incident rows (newest first)
                                                 |-- latest CheckRun per manifest check
                                                 |-- Kit connection state (status only)
              HTML page (board/show)  <---------+--------->  JSON (to_h)
```

The two signs follow the counter table of CON-003 section 2.3:

| Rule | What it says |
|---|---|
| C-1 | No classified incident: count from the launch date at 00:00 UTC. |
| C-2 | Otherwise count from the latest `closed_at` of a closed incident of that sign. Kit sign: cause `kit`. Ours sign: `ours` and `infra`. |
| C-3 | An open incident with no cause makes both signs "investigating". |
| C-4 | An open incident with a cause makes only its own sign "investigating". |
| C-5 | A closed `pending` incident changes nothing. |

The four QA-08 cases: no incident (both signs from launch), one open unclassified (both investigating), one closed Kit (Kit sign resets), one closed pending (no reset, listed as "cause pending"). Days are whole UTC days, never below zero, so the time zone of the server or reader does not matter. "This month" is the UTC month of `opened_at`; its median time to fix is the mean of the two middle values, rounded down, over closed incidents.

The page has no JavaScript, no inline style and no cookie, so its Content Security Policy is strict and set in `BoardController` only. It inherits `ActionController::Base` so old browsers are not turned away. Text from incidents is always escaped, and a GitHub link is printed only when the address starts with `https://github.com/`.

The page and the JSON show only the status of the Kit connection (not connected, lost or connected). The expiry, the baseline and the rest are never kept (privacy review R10).

`script/live_checks.sh freshness` reads `/incidents.json` and fails when a must-check never ran or is older than 26 hours. `round_trip` fails unless `webhook_round_trip` passed in the last 26 hours. `refresh` does one real token refresh and needs `LIVE_REFRESH_OK=1`, because it spends the real refresh token. `milestone` refuses to run unless `LIVE_MILESTONE_OK=1`, because it tags a real subscriber in Kit (it runs `rake kit:milestone_probe`, which tags the first active subscriber named Canary). `script/test_live_checks_milestone.sh` tests that refusal without calling Kit.

## Connecting to Kit and keeping the token fresh (Slice 2)

Slice 2 lets the owner connect their Kit account once, and keeps the access token fresh from then on. The pieces:

| Piece | File | Job |
|---|---|---|
| Routes | `config/routes.rb` | `GET /auth/kit` and `GET /auth/kit/callback` |
| Controller | `app/controllers/auth/kit_controller.rb` | start the flow, handle the callback |
| OAuth client | `app/lib/kit/oauth.rb` | the authorize URL, code exchange, refresh, reuse probe |
| Shared error mapping | `app/lib/kit/error_mapping.rb` | one status-to-error table for `Client` and `OAuth` |
| Token manager | `app/services/kit/token_manager.rb` | the one owner of the stored tokens |
| Model | `app/models/kit_connection.rb`, `kit_record.rb` | the row, in the kit database file |
| Migration | `db/kit_migrate/` | the `kit_connections` table |
| Key setup | `config/initializers/active_record_encryption.rb` | encryption keys per environment |
| Admin panel | `app/views/admin/_kit_connection.html.erb` | what the owner sees |
| Rake | `lib/tasks/kit.rake` | `kit:refresh_now`, `kit:connect_from_env` |

### Flow 1: the owner connects (once)

```mermaid
sequenceDiagram
    actor Owner
    participant App as Days Since
    participant Kit as Kit
    Owner->>App: GET /auth/kit (admin password)
    App->>App: make random state, keep it in the session
    App-->>Owner: redirect to app.kit.com/oauth/authorize
    Owner->>Kit: approve on Kit's page
    Kit-->>Owner: redirect to /auth/kit/callback with code and state
    Owner->>App: GET /auth/kit/callback (no password)
    App->>App: take state out of the session, compare in constant time
    App->>Kit: POST /v4/oauth/token (code) at api.kit.com
    Kit-->>App: access token, refresh token, expires_in
    App->>Kit: GET /v4/account and the subscriber total, new token
    App->>App: save the row (tokens encrypted), mark other rows lost
    App-->>Owner: redirect to /admin
```

Things to notice:

- The callback skips the password, because Kit's redirect cannot carry one. The state is the only guard. It is removed from the session on first look, so it works once.
- The order in the callback is fixed: state, then the `error` parameter (the owner pressed deny), then a blank `code`. Only after those does it call Kit.
- Nothing is stored unless the token call and both reads worked. A failure shows a page and stores nothing.
- `baseline_total` is the subscriber total at the first connect for an account. A later connect for the same account updates the tokens and keeps the baseline. A different account gets its own row, and every other active row is marked `lost` in the same transaction, so there is only ever one active connection.

### Flow 2: keeping the token fresh (about once a day)

Any caller asks `Canary::KitAccess.client`, which asks `Kit::TokenManager.fresh_token`.

```
fresh_token
  no row -> raise NotConnected      row lost -> raise ConnectionLost      (no Kit call)
  fewer than 24 h left?
     no  -> return the stored access token                              (no Kit call)
     yes -> refresh_cycle

refresh_cycle     (the caller waits for each step with Thread#value)
  Step A: own thread, ONE transaction on the kit file (takes the write lock)
     read the row again      a caller that waited sees a fresh row and stops here
     POST refresh_token      store BOTH new tokens and expires_at = now + expires_in
                             invalid_grant: status "lost", commit, then raise in the caller
  Step B: own thread, own transaction (only if step A sent something)
     POST the spent refresh token again
        200            -> store that newest pair, refresh_reuse_accepted = true
        invalid_grant  -> refresh_reuse_accepted = false
        anything else  -> not observed, flag left alone (logged by class name only)
```

```mermaid
sequenceDiagram
    participant C as Caller (a check)
    participant A as Thread A
    participant B as Thread B
    participant DB as kit SQLite file
    participant Kit as Kit
    C->>A: due, run step A and wait
    A->>DB: begin write transaction, read the row again
    A->>Kit: POST refresh_token (old refresh token)
    Kit-->>A: new pair
    A->>DB: save both tokens, commit
    A-->>C: connection and the spent token
    C->>B: run step B and wait
    B->>Kit: POST the spent token again
    Kit-->>B: 200 (reuse accepted)
    B->>DB: save newest pair and the flag, commit
    B-->>C: connection
```

Why two threads: Kit rotates the refresh token the moment it answers step A. From "request sent" to "new pair committed" the work must finish whatever happens to the caller. `RunCheckJob` wraps a check in `Timeout.timeout`, which raises into the calling thread. That interrupts only the wait, never the worker thread, so the pair is still stored. See [01-ruby](01-ruby.md#threads-mutex-and-queue).

Why one transaction in a separate file: two callers can both find the token due. The second waits for the write lock, reads the row again, sees the fresh pair and sends nothing. Kit accepting a reused token (see [03-kit](03-kit.md#rotation-and-the-reuse-probe)) does not make double spending safe to rely on.

Rule: never call `fresh_token` or `refresh!` inside a `KitRecord.transaction`. The detached thread uses its own connection and would wait for a write lock its own caller holds.

### Flow 3: what is stored, and how

```
KitConnection (table kit_connections, in the kit file)
  kit_account_id          unique                which Kit account
  access_token            ENCRYPTED text        Active Record encryption, not deterministic
  refresh_token           ENCRYPTED text
  expires_at              datetime              now + expires_in from Kit's answer
  status                  "active" | "lost"
  refresh_reuse_accepted  boolean or NULL       NULL means not tested yet
  baseline_total          integer               subscribers when first connected

write: connection.update!(access_token: "x")  --encrypts-->  JSON with a payload and an iv in the column
read:  connection.access_token                <--decrypts--  the plain token, in memory only
keys:  test = fixed throwaways | development = derived or from env | production = env vars only
```

`KitConnection.current` is the active row, else the row touched last (so `/admin` can say "lost"), else `nil`. Both tokens are also kept out of `inspect` and the logged attributes.

### Flow 4: the admin panel

```
owner --Basic auth--> GET /admin --> Admin::IncidentsController#index
   @connection = KitConnection.current       @incidents = newest first
   partial _kit_connection:
      no row  -> "Not connected to Kit"            [Connect to Kit]        -> /auth/kit
      lost    -> "Kit connection lost"             [Connect to Kit again]  -> /auth/kit
      active  -> account id, "Access token valid until <time> UTC",
                 "Refresh token reuse: accepted | refused | not tested yet"
   one form per incident: PATCH /admin/incidents/:id (cause, human minutes), CSRF token required
```

The panel never shows a token. The admin controllers inherit `Admin::BaseController`: Basic auth, a rate limit, `Cache-Control: no-store`, CSRF kept on. See [02-rails](02-rails.md) for the details.

### Rake tasks and the live check

- `bin/rails kit:refresh_now` forces a refresh and probe, reads `GET /v4/account`, then prints `key=value` lines: account id, expiry, hours left, the reuse flag and the account status. Never a token.
- `LIVE_REFRESH_OK=1 bash script/live_checks.sh refresh` runs that task and passes when the hours left are about 48, the account status is 200 and the flag is `true` or `false`. It spends the real refresh token, so the owner runs it. First live result, 2026-11-30: `refresh: OK (hours_left=48.0 refresh_reuse_accepted=true account_status=200)` [E1 `.aeom/evidence/eval-CAP-002-live/`].
- `bin/rails kit:connect_from_env` (development only) builds the connection from the test tokens in `.env`. It reads the account and total first, and only then spends the refresh token, so a failed read costs nothing. If a connection exists it sends nothing.

## Milestone Confetti (Slice 3)

A reader counts when the Kit subscriber total reaches 100, 1,000 or 1,337. Those numbers are the **thresholds**, listed under `milestones:` in `config/app_manifest.yml` and read through `Canary::Manifest.milestones`. The app records the moment and puts one tag, `milestone-reader` (`milestone_tag` in the manifest), on the subscriber whose signup took the total there. The owner can then send that person a message from Kit.

The rule is CON-days-since-003 section 2.4. The pieces:

| Piece | File | Job |
|---|---|---|
| Detector | `app/services/milestones/detector.rb` | decide which thresholds were reached, write the rows, queue the tag jobs |
| Tagger | `app/services/milestones/tagger.rb` | find or create the tag in Kit, tag one subscriber |
| Job | `app/jobs/tag_milestone_job.rb` | run the Tagger for one row and store `tagged_at` |
| Retry rule | `app/jobs/concerns/kit_retry.rb` | retry Kit's 429, 5xx and timeouts, hide Kit's text |
| Model | `app/models/milestone.rb` | the row, with the scope `untagged` |
| Client | `app/lib/kit/client.rb` | `create_tag` and `tag_subscriber`, next to `tags` and `subscriber_total` |

### The table

`milestones` lives in the primary SQLite file. Columns: `kit_connection_id`, `threshold`, `kit_subscriber_id`, `tagged_at` (empty until Kit says the tag landed), and the two Rails timestamps. A **unique index** on `(kit_connection_id, threshold)` means one account can have one row per threshold, ever. That index is the only guard against two events recording the same milestone. There is no `belongs_to` to the connection, because the connection is in another SQLite file and a foreign key cannot cross files (see [02-rails](02-rails.md#a-second-database-file-and-why-there-are-several)).

### From a webhook to a tagged subscriber

```mermaid
sequenceDiagram
    participant Kit as Kit
    participant W as WebhooksController
    participant P as ProcessDeliveryJob
    participant D as Milestones::Detector
    participant DB as milestones table
    participant T as TagMilestoneJob
    participant G as Milestones::Tagger
    Kit->>W: POST subscriber.created (signed)
    W->>P: store event, queue the job
    P->>D: Detector.call(event)
    D->>D: pending thresholds (above baseline, no row yet)
    Note over D: none pending: stop here, no token, no Kit call
    D->>Kit: GET subscribers total_count
    Kit-->>D: total
    D->>DB: one insert_all, unique_by connection and threshold
    DB-->>D: ids of the rows really inserted
    D->>T: perform_later(id), one per new row
    D->>D: if a row was inserted, queue RunCheckJob milestone_correctness in 11 min
    T->>G: Tagger.call(client, subscriber_id)
    G->>Kit: GET /v4/tags
    G->>Kit: POST /v4/tags (only if milestone-reader is missing)
    G->>Kit: POST /v4/tags/{tag}/subscribers/{id}
    Kit-->>G: subscriber with tagged_at
    T->>DB: update tagged_at
```

### The Detector, step by step

1. It loads the active connection (`KitConnection.current`). With none it raises `Kit::NotConnected`.
2. **Pending thresholds first, with no Kit call.** A threshold is pending when it is above the connection's `baseline_total` and has no row. A baseline of 100 never earns milestone 100: the milestone must be crossed after connecting (rule I-10). When nothing is pending it returns at once. So once all three are recorded, every later `subscriber.created` costs nothing: no token, no Kit call.
3. An event with no subscriber id has nobody to tag. It logs one line with the event id and stops. The gap would show in `milestone_correctness` (rule 2).
4. It asks Kit for the total (`Kit::Client#subscriber_total`, [03-kit](03-kit.md#subscribers)) with a fresh token.
5. It keeps the pending thresholds the total has reached and writes them in **one** `Milestone.insert_all(rows, unique_by: %i[kit_connection_id threshold], returning: %w[id])`. This is one SQL statement, with no wrapping transaction. If another event inserted the same threshold a moment earlier, the unique index skips that row, and its id is missing from the result. In SQL terms it is `INSERT ... ON CONFLICT DO NOTHING RETURNING id`.
6. Only the ids that came back get a `TagMilestoneJob`. So two events at the same moment tag once. The jobs are queued after the insert has committed.
7. When at least one row was really inserted, it queues `RunCheckJob` for every check that has the `event` trigger (only `milestone_correctness`), 11 minutes later. That is a little after the 10 minutes in which a row may stay untagged.

**The burst rule.** One read can pass several thresholds: a list of 1,400 imported at once, with a baseline of 0, reaches all three. The Detector records one row per threshold, and all rows carry the subscriber of this event. That is honest enough: this event was the one that noticed.

**Errors.** Kit errors are raised as they are and nothing is written. `ProcessDeliveryJob` includes `KitRetry`, so a 429, 5xx or timeout retries the whole event. `processed_at` is set only after the handlers return, so a retry is safe.

`insert_all` skips Active Record callbacks and validations, but in Rails 7 and later it does set `created_at` and `updated_at` for you. The Detector still passes both explicitly, with one `Time.current` for the whole call. Then every row of a burst has the same time, and `milestone_correctness` reads `created_at`.

### The Tagger and Kit's tag rules

`Milestones::Tagger.call(client:, subscriber_id:)` is shared by the job and the live probe, so both do exactly the same thing. It does three things.

1. **List** the tags (`Kit::Client#tags`) and look for `milestone-reader`. The match ignores case and outer spaces, and the lowest id wins when several match. Kit's own case rules for tag names were never captured, so the code does not guess them.
2. **Create** the tag (`Kit::Client#create_tag`) only if it is missing. It accepts any 2xx. What Kit does for a name that already exists (200 or 422) was never captured [A]. So on a `Kit::Unprocessable` (422) it lists the tags again: a parallel job may just have made the tag. If the second list has it, it uses it. If not, the 422 is real and is raised again.
3. **Tag** the subscriber (`Kit::Client#tag_subscriber`) and read `subscriber.tagged_at` from the answer. The result is a `Tagged` value, made with `Data.define(:tag_id, :tagged_at)`. A `tagged_at` that is not an ISO 8601 time becomes the current time, with one log line, so a tagging that worked is never repeated over a time format.

One more guard: `TagListIncomplete`. The first page of tags holds up to 500. If the page says `has_next_page` and the tag is not on it, the tag might exist on page 2, and creating it could make a duplicate. So the Tagger creates nothing and raises `TagListIncomplete`. It is not retried, because waiting does not change it. It shows in the failed table.

The fixtures for these calls are `tags_list.json`, `tags_create.json` and `tags_tag_subscriber.json`. The Kit side is in [03-kit](03-kit.md#tags).

### The job and its retries

`TagMilestoneJob.perform(milestone_id)`:

- It finds the row. A missing row or one with `tagged_at` already set returns at once with no Kit call. So running it twice is harmless.
- It asks `Kit::TokenManager.fresh_token`, runs the Tagger, and saves `tagged_at` on the row.
- `limits_concurrency to: 1, key: ...` lets only one of these run at a time. A burst queues up to three jobs and Solid Queue has three worker threads. Side by side, each could list no tag and create it. The key is the same text for every row, because the tag is one per account. A blocked job waits, and then finds the tag already made.
- `include KitRetry` retries Kit's 429, 5xx and timeouts, and withholds Kit's error text from the log. There are four tries in all. The waits are 5, 10 and 20 s, and never shorter than Kit's `Retry-After`. The rule is explained in [02-rails](02-rails.md#jobs-must-be-safe-to-run-twice). Any other error is not retried and shows in Solid Queue's failed table.
- It sets `enqueue_after_transaction_commit = false`, like `ProcessDeliveryJob`.

To run a stuck milestone again: find the id with `bash rd bin/rails runner 'p Milestone.untagged.pluck(:id, :threshold)'`, then `bash rd bin/rails runner 'TagMilestoneJob.perform_later(<id>)'`.

### Small surprises

- The captured subscribers list is empty (the test account had no subscribers when it was captured), so the probe spec builds one subscriber by hand.
- When a spec sets a fake clock and also builds a connection with "30 hours left", the clock must be set first. `let!` and `before` run in the order written.
- After a refresh and its probe, the stored `expires_in` is the probe's (172799), not the refresh's (172800).
- A plain `Struct` is used as a fake client when two threads share it, because `instance_double` is not made for that.
- The new and changed specs run in about 30 s of example time, so no spec had to be cut.

## Canary checks token_health and milestone_correctness (Part B)

Both checks are `must` checks in `config/app_manifest.yml`. They subclass `Canary::Checks::Base`, so each answers `pass`, `fail` or `error`, with evidence that holds ids, numbers and times, never a token or Kit's words (`Base#kit_failure` keeps only the status, our class name and a short reason). The old placeholders, which made `RunCheckJob` record `error`, are gone.

### token_health (every hour)

File: `app/services/canary/checks/token_health.rb`. It asks one question: is the login still good, and does Kit still treat refresh tokens the way we recorded?

```
no connection row ------------------------------------------> error  (reason not_connected)
read the flag the newest non-error run recorded (else the stored one)
Kit::TokenManager.fresh_token          never refresh!: it refreshes by itself only when under 24 h are left
  less than 15 s of the 60 s budget left ----------------------> error  (TimeBudget)
  InvalidGrant or ConnectionLost -----------------------------> fail
  401 at the refresh -----------------------------------------> fail
GET /v4/account with that token
  401 --------------------------------------------------------> fail
  429, 5xx, timeout, wrong shape ------------------------------> error
  200: flag before and flag after both known, and different? --> fail (Kit's reuse rule changed)
  otherwise --------------------------------------------------> pass
```

The flag is `refresh_reuse_accepted` from [Flow 3](#flow-3-what-is-stored-and-how). The "before" value is the one the previous finished run saw, not just this run's starting value. Another caller, such as the Detector, may have refreshed in between, and its probe could have flipped the flag. Any change counts, in either direction, because the thing we watch is Kit changing its rule. A refresh by this check is not forced: the check never calls `refresh!`.

The evidence has exactly eight keys: `http_status`, `step` (`refresh` or `account`), `status` of the connection, `expires_at`, `refreshed`, `refresh_reuse_accepted_before`, `refresh_reuse_accepted_after` and `on_trial`. `Canary::NoteTemplates` turns a failure into the incident title and note, for example "Kit's refresh token reuse changed from accepted to refused, probably Kit's change". A lost login says "Kit connection lost".

### milestone_correctness (daily at 3:30 and 11 minutes after a milestone)

File: `app/services/canary/checks/milestone_correctness.rb`. Two rules:

```
no connection ------------------------------------------------> error
rule 1 (database only): untagged rows older than 10 minutes   -> "overdue"
rule 2 (one Kit call):  total = Kit::Client#subscriber_total
   Kit fails and overdue is empty --------------------------------> error
   Kit fails and overdue is not empty ----------------------------> fail  (a fail beats an error)
   a threshold with baseline < threshold <= total and no row ---> "missing"
overdue and missing both empty ---------------------------------> pass
otherwise ------------------------------------------------------> fail
```

Rule 1 catches a milestone that was recorded but never tagged. Rule 2 catches one that was never recorded, for example when an event had no subscriber id. The evidence holds `baseline_total`, `total_count`, `overdue` (a list of `threshold` and `age_minutes`) and `missing` (a list of thresholds), plus `rule_2_error` when rule 1 failed and Kit could not be read. A 401 here is an `error`, not a fail: `token_health` owns that signal. The note reads, for example, "milestone 100 was reached 14 minutes ago and has no tag yet".

## The contracts and their schemas

The frozen contracts in `.aeom/contracts/` hold the JSON Schemas that describe Kit's answers and our own. `python script/contracts.py write` copies each schema, byte for byte, into `src/config/contracts/`, and `python script/contracts.py check` fails if a copy drifts. Because those files are generated, `book_check.py` skips them and this chapter explains them once. The Ruby side loads the ones it needs in `Kit::ResponseShapes`. A schema is a lower bound: it lists the fields we read and allows the rest.

## The deploy path

Push to `main`, CI runs, the deploy workflow builds `ghcr.io/pprasai/days-since:<sha>` and asks the VPS to run it. The container listens on `127.0.0.1:8003` and the host Caddy forwards `rails.pprasai.io` to it. Nothing in this repo logs in to the VPS: the steps are written down in [deploy/README.md](../deploy/README.md) for the owner to run.

Some safety rules in that path:

- The workflow can read the repo and nothing else. Only the job that pushes the image may write packages. A manual run deploys only from `main`.
- `deploy.sh` reads `compose.yaml` out of the image and refuses it if it asks for `privileged`, `cap_add`, `pid:`, host networking or a host folder mount. The named volume is fine.
- From the moment the new compose file is in place, any failing command rolls back to the last good version, and the script waits for `/up` again to confirm that the old version is healthy.
- In production Rails assumes HTTPS (Caddy ends it), redirects plain HTTP, and answers only for `rails.pprasai.io`. `/up` is exempt from both rules, so the health check works over plain HTTP.

## Checks you can run

| What | Command |
|---|---|
| All specs | `bash rd bundle exec rspec` |
| Style | `bash rd bin/rubocop` |
| Security scan | `bash rd bin/brakeman --no-pager` |
| Book is current | `python script/book_check.py` |
| Schemas match contracts | `python script/contracts.py check` |
| Start the app | `bash script/init.sh`, then open http://localhost:3000 |
| Is production live | `bash script/live_checks.sh site` (checks https://rails.pprasai.io) |
| Is the local app up | `PUBLIC_BASE_URL=http://localhost:3000 bash script/live_checks.sh site` |
| One real Kit call | `bash rd bin/rails kit:ping` |

`script/live_checks.sh` defaults to production on purpose: a bare run can never pass against the dev server by accident. It prints the address it checked. It has four more subcommands (`refresh`, `round_trip`, `milestone`, `freshness`). `milestone` fails unless the owner sets `LIVE_MILESTONE_OK=1`, so a bare run of all of them is never green by accident.
