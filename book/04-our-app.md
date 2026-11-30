# 04. What Days Since does and how the parts fit

## What it is

A small real Kit app, watched by checks that run on their own, with a public page that counts the days since Kit surprised us. The page will show two signs, a row of checks, a timeline of every surprise, and this month's numbers. The full idea is in `PROJECT-INPUT.md`.

## Where we are: Slice 0, the walking skeleton

A walking skeleton is the thinnest path through every layer, run the way production will run it. Slice 0 has:

- a coming-soon page at `/` and a health check at `/up`;
- one real call to Kit (`bin/rails kit:ping`);
- the production image, the deploy files and the CI workflows;
- the test and check scripts the later slices will use.

It has no webhooks, no OAuth, no database tables of our own and no board yet. Those are Slices 1 to 5. Slice 1 (below) adds the webhook endpoint and the first table, `webhook_events`.

## The layers

```
browser -> Caddy (TLS) -> Thruster :80 -> Puma -> Rails
                                                  |- BoardController -> board/show.html.erb
                                                  '- Solid Queue (inside Puma, own SQLite file)

kit:ping -> Kit::Client -> Kit::Timing -> Faraday -> https://api.kit.com/v4/account
                |
                '- response checked by Kit::ResponseShapes against config/contracts/account_get.schema.json
```

One rule keeps this tidy: **only `app/lib/kit/` may talk to Kit.** No other file may name `api.kit.com`, Faraday or the `X-Kit-Api-Key` header. `spec/architecture/boundaries_spec.rb` fails the build if one does. The same spec fails if the words `anthropic` or `openai` appear anywhere in `src/`, because the app holds no LLM key.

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

The request never calls Kit and never sends email. The only table is `webhook_events`: Kit's event id (unique), the delivery number, the type, Kit's timestamp, the subscriber id and `processed_at`. It holds no email address, name or payload, and `spec/architecture/privacy_spec.rb` checks that for every table. The two handlers are stubs that do nothing. Slice 3 (milestones) and the canary slices fill them in.

The steps run in this fixed order on purpose. The size check comes first so a huge body is never read. The signature comes before parsing so that nobody who cannot sign can make us parse, store or log their data. `WebhooksController` is the one controller that does not inherit from `ApplicationController` (that one refuses old browsers with an HTML page, and this endpoint may only ever answer in JSON from the list above).

p95 latency in the container: 100-event deliveries were answered in about 50 ms at p95 on the build machine [E1 `spec/performance/webhook_latency_spec.rb`; this is the container, not the VPS]. The limit is 1 second.

## The canary: checks, results and incidents (Slice 4, part A)

The point of the app is to watch for Kit changing under us. Six checks are named in one file, `config/app_manifest.yml`. `Canary::Manifest` reads it when the app starts and refuses to start if it is wrong, naming the check or endpoint to fix. Part A builds four of the six checks: `contract_drift`, `webhook_round_trip`, `signature_replay` and `rate_budget`. `token_health` and `milestone_correctness` are Part B. They exist as placeholders that record an `error`.

How a run goes:

1. Solid Queue (production) or `bin/rails canary:run[id]` starts `RunCheckJob` with a check id.
2. The job builds the check from the manifest and runs it. A check answers `pass`, `fail` (it found a problem) or `error` (it could not judge). There are no retries inside a run. The next scheduled run is the retry.
3. The job saves a `CheckRun` with the status and the evidence: ids, statuses and paths, never an email, a token or a body. `Evidence.mask` cleans everything before it is saved.
4. `Canary::IncidentRecorder` applies one rule table. A failure with nothing open opens an incident. A failure with one open keeps it. A pass closes it, and an empty cause becomes `pending`. A closed incident is never reopened. The database allows one open incident per check, and the recorder survives losing a race for it.
5. The owner opens `/admin`, sees the incidents, and sets a cause (`kit`, `ours` or `infra`) and the human minutes.

Where the Kit connection will come from: `Canary::KitAccess` is the one place checks get a client. Until Slice 2 stores a connection it raises `Kit::NotConnected`, and the check records an error saying so.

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

`script/live_checks.sh freshness` reads `/incidents.json` and fails when a must-check never ran or is older than 26 hours. `round_trip` fails unless `webhook_round_trip` passed in the last 26 hours. `refresh` and `milestone` stay "not built yet" until Part B.

## Connecting to Kit and keeping the token fresh (Slice 2)

```
Connect (owner, once)
  /auth/kit  --admin password-->  AuthKit#authorize
     make state, keep in session ---> redirect to app.kit.com/oauth/authorize
  owner approves on Kit
  Kit ---> /auth/kit/callback?code&state  (no password, state is the guard)
     1. session.delete(state), secure_compare   (wrong: "expired" page, no Kit call)
     2. TokenManager.connect!(code)
          POST /v4/oauth/token          -> token pair
          GET  /v4/account              -> account id
          GET  /v4/subscribers (total)  -> baseline
          save row (tokens encrypted)   -> redirect /admin
```

```
Refresh (any caller of TokenManager.fresh_token)
  row not due (24 h or more left)? ---> return the access token, no Kit call
  due:
    Step A (own thread, one transaction in the kit file)
       read the row again   (a caller that waited sees a fresh row and stops here)
       POST refresh_token   -> new pair stored   (invalid_grant: row marked lost, committed, error raised)
    Step B (caller)
       POST the spent token again -> 200: reuse accepted, store newest pair
                                     invalid_grant: reuse refused
                                     other failure: not tested
```

`Canary::KitAccess.client` calls `fresh_token`, so every check gets a token that is valid for at least a day. `/admin` shows the connection (account, expiry, reuse flag) and never a token. The `kit:refresh_now` rake task and `script/live_checks.sh refresh` run one real refresh and read the five lines it prints; the owner runs them once the app has the real keys.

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

`script/live_checks.sh` defaults to production on purpose: a bare run can never pass against the dev server by accident. It prints the address it checked. It has four more subcommands (`refresh`, `round_trip`, `milestone`, `freshness`). They print "not built yet" and fail until their slice lands, so a green run of all of them means every check is real.
