# 02. Rails the way this app uses it

This chapter grows with the code. Slice 0 introduces the pieces below.

## The shape of a request

A browser asks for `/`. Rails does four things:

1. **Routes** (`config/routes.rb`) match the URL to a controller action.
2. The **controller** (`app/controllers/board_controller.rb`) runs the action.
3. The action renders a **view** (`app/views/board/show.html.erb`) inside the **layout** (`app/views/layouts/application.html.erb`).
4. The HTML goes back to the browser.

## Routes

`root "board#show"` means: for `GET /`, make a `BoardController` and call `show`. `get "up" => "rails/health#show"` is Rails' built-in health check: 200 if the app boots, 500 if not. The deploy script and the live check use it. See [config/routes.rb](code/config.md).

## Controllers

A controller is a class that inherits from `ApplicationController`. Each public method is an action. If the action does not call `render`, Rails renders the template that has the same name, so an empty `show` action renders `board/show.html.erb`. This habit is called convention over configuration. See [BoardController](code/app-controllers.md).

## Views

A view is an ERB template: HTML with Ruby between `<% %>` (run it) and `<%= %>` (run it and print the result). `content_for :title, "Days Since"` stores a value that the layout reads. The layout holds the head, the stylesheet link and the importmap, and `yield` marks where the page goes. See [app/views](code/app-views.md).

## Autoloading and where code goes

You never write `require` for your own classes. A tool called Zeitwerk maps constant names to file paths: `Kit::Client` must live in `kit/client.rb` under some autoload root. Every folder under `app/` is a root, so `app/lib/kit/client.rb` works, and `app/lib/kit.rb` defines `Kit` itself. If a file does not define the constant its path promises, Rails fails at boot in production (eager loading). CI sets `CI=true`, which turns on eager loading in the test run, so that mistake is caught before it ships.

## Environments and configuration

Rails runs in one of three environments: `development` (what `script/init.sh` starts), `test` (rspec) and `production` (the Docker image). Each has a file in `config/environments/`. The database file `config/database.yml` has a section for each. Secrets come from environment variables, never from files in the repo.

## Solid Queue and the dev queue database

A background job is work that runs outside the request. Active Job is Rails' common interface for them, and Solid Queue is the engine we chose. It keeps the jobs in a SQLite table, so we need no Redis.

Solid Queue wants its own database file, because it writes all the time. Production had that from the start. In development it did not, and a plugin that ran Solid Queue inside Puma crashed on "Could not find table solid_queue_processes". Slice 0 fixed it in three places:

- `config/database.yml`: development now has a `primary` and a `queue` database;
- `config/environments/development.rb`: `queue_adapter = :solid_queue` and `solid_queue.connects_to` pointing at `queue`;
- `config/puma.rb`: the Solid Queue plugin starts when `SOLID_QUEUE_IN_PUMA` is set **or** the environment is development.

`bin/rails db:prepare`, run by `script/init.sh`, creates both files and loads `db/queue_schema.rb` into the queue one. Result, checked on the running container: a job enqueued from `rails runner` was picked up and finished 1.6 s later, and the container was still up 30 s after. Tests use the `:test` adapter, which records jobs and never runs them.

## Recurring jobs come from a file

Solid Queue starts a job on a schedule only if the job is listed in `config/recurring.yml`. There is no other way in version 1.7.2: no database table of schedules is read for static tasks, and no Ruby block. In this app the file is generated. Run `bin/rails canary:write_recurring` and it writes one task per scheduled check from `config/app_manifest.yml`, next to the cleanup task Rails ships. A spec compares the file with what the manifest would generate, and fails if you edit one without the other. The file has a `production:` block only, so a development server never calls Kit every hour. A job class added after Puma has started needs a restart of the dev server (`bash script/init.sh`).

## Basic auth and the admin pages

HTTP basic auth is the login box of the browser: the request carries a user name and a password in the `Authorization` header. Rails reads it with `authenticate_with_http_basic`. Everything under `/admin` uses it (`Admin::BaseController`). The password comes from `ADMIN_PASSWORD`. We compare with `ActiveSupport::SecurityUtils.secure_compare`, which takes the same time for a right and a wrong guess, so nobody can find the password one letter at a time. In production, an unset or blank password refuses everyone. In development and test the password is `dev`. CSRF protection stays on for the admin pages, because they inherit from `ApplicationController`. A form needs the hidden token that `form_with` adds. A plain `curl -u` PATCH has none, and gets 422 by design.

## Faraday middleware

A Faraday connection is a stack: each piece of middleware sees the request on the way out and the response on the way back. `Kit::Timing` logs how long a call took. `Kit::RateCounter` counts the call in `Rails.cache`, one counter per UTC minute, before it passes the request on. Counting before sending means a call that fails or times out is still counted. The `rate_budget` check reads these counters.

## Rake tasks

A rake task is a command you run with `bin/rails name`. Ours is `kit:ping` in `lib/tasks/kit.rake`. `task ping: :environment` loads the Rails app first so the task can use our classes. `exit 1` ends it with a failure code, which a script can test.

## RSpec

RSpec is the test framework. `describe` groups, `it` is one example, `expect(x).to eq(y)` is a check, and `let(:name) { ... }` defines a value built on first use.

How we write specs here:

- **Red first.** Write the spec, run it, see it fail for the reason you expect, then write the smallest code that passes it.
- **Real data.** Specs read Kit's real answers from `fixtures/external/kit/` through `spec/support/fixtures.rb`. They never invent a Kit response.
- **WebMock** blocks all real network calls in specs. `stub_request(:get, url).to_return(status: 401, body: ...)` plays Kit's part. The code under test is the real code. Only the network is stubbed.
- **Request specs** (`type: :request`) go through routing, controller and view, like a browser would.
- **Architecture specs** read our source as text to enforce layering. `spec/architecture/boundaries_spec.rb` proves that nothing outside `app/lib/kit/` names `api.kit.com` or Faraday.

## Raw body or parsed params (Slice 1)

Normally Rails reads the body of a request for you. A JSON body becomes the `params` hash, and your action reads `params[:name]`. That is handy for a form. It is wrong for a webhook, because the signature is a hash of the exact bytes Kit sent. If you parse first and re-encode, the bytes change (spaces, key order, number formats) and the check fails. So `WebhooksController` reads `request.raw_post`, the untouched string, exactly once, and verifies that. Only after the signature is accepted does it call `JSON.parse` itself. In TypeScript terms it is the difference between `req.text()` and `req.json()`.

`wrap_parameters false` is the setting the contract names. It only stops Rails from copying parsed JSON under a key such as `webhook`. It does not stop the parsing. See the first surprise below.

## Skipping CSRF for one action

Rails protects every form-style POST with a hidden token (CSRF protection). Kit cannot send that token, because it is a server and not a browser with our page open. The webhook is protected by its signature instead. `skip_forgery_protection only: :create` in `WebhooksController` turns the token check off for that one action, and nothing else in the app. `WebhooksController` inherits `ActionController::Base`, which has the protection. It does not inherit `ActionController::API`, because an API controller has no protection at all, and then a test of "only this action is skipped" would pass for no reason. The test environment turns the protection off globally, so `spec/requests/csrf_spec.rb` turns it back on for each example.

## insert_all and unique indexes

A unique index is a rule inside the database: two rows may not have the same value in that column. `WebhookEvent.insert_all(rows, unique_by: :kit_event_id)` sends one `INSERT ... ON CONFLICT DO NOTHING` for all rows. A row whose `kit_event_id` already exists is skipped by the database, not by our code, so two requests at the same moment cannot both insert it. `returning: %w[kit_event_id]` asks SQLite (3.35 and newer) to give back only the rows it did insert. That is how we count `received` and `duplicates` without a second query. `insert_all` skips model validations and callbacks, which is fine here because the rows are simple and the schema decides what is allowed.

## Jobs must be safe to run twice

A job can run more than once: a person can re-run a failed one, or the same id can arrive again. `ProcessDeliveryJob` is safe because it only touches rows with `processed_at` still empty, and it sets `processed_at` after an event's handlers return. If a handler raises, the job fails visibly (it lands in Solid Queue's failed table), that event stays unprocessed, and a re-run picks it up. This is "at least once, and the handlers must tolerate a repeat". The other choice, marking first, would lose an event whenever the process died halfway.

The enqueue itself can fail too. The queue is a separate SQLite file, so one database transaction cannot cover both the rows and the job. `Webhooks::Ingest` puts the insert and the enqueue in one `transaction` block (with `requires_new: true`). If the enqueue raises, the rows roll back and the request answers 500, so Kit's retry starts clean. Rails can delay an enqueue until after a commit (`enqueue_after_transaction_commit`), which would defeat that, so the job turns it off. If a job is lost anyway, a later delivery that repeats an id still unprocessed after 5 minutes queues it again.

## Time travel in specs

`travel_to(time) { ... }` from `ActiveSupport::Testing::TimeHelpers` makes `Time.now` return a chosen time inside the block. The replay specs sign a delivery, then travel 300 and 301 seconds ahead to prove the window. `spec/support/time_helpers.rb` includes the helpers and calls `travel_back` after each example.

## The production image

`src/Dockerfile` builds the image. Thruster listens on port 80 inside the container and forwards to Puma. Test and development gems are left out (`BUNDLE_WITHOUT="development:test"`). `bin/docker-entrypoint` runs `db:prepare` before the server starts, so a fresh volume gets its SQLite files. Everything about the server is in [deploy/README.md](../deploy/README.md).

## Services and the board object

A *service object* is a plain Ruby class in `app/services/` that holds one piece of logic, so controllers stay thin and models stay about one table. `Board::Summary` is one: `Summary.build` reads the database, `Summary.new` takes plain values. Keeping the pure part separate lets a spec run it thousands of times in memory. In TypeScript you would call it a pure function or a view model.

## Helpers

A module in `app/helpers/` whose methods every template can call, for text formats such as dates. `BoardHelper` writes dates in UTC. A helper can be tested by itself with a helper spec, and `format("%.1f s", x)` is Ruby's `sprintf`.

## Layouts per controller

A layout is the frame around a view, with `yield` where the view goes. `layout "board"` in a controller picks `layouts/board.html.erb`. The board layout leaves out `csrf_meta_tags`, which would write a session cookie, and the JavaScript tags, because the page needs no script.

## ERB templates

ERB is HTML with Ruby inside. `<% code %>` runs Ruby and `<%= value %>` prints it with HTML escaping, so `<script>` in an incident title prints as text. Never call `raw` or `html_safe` on text a user or Kit can write.

## `render json:` and the format

`render json: hash` writes the hash as a JSON body. A route can fix the format: `defaults: { format: "html" }` keeps `/` as HTML even when a client sends `Accept: application/json`, and `format: false` stops Rails reading `.json` as a suffix, so `/incidents.json` is matched as one literal path.

## Cache-Control and ETag

`expires_in 0, public: true, must_revalidate: true` sends `Cache-Control: max-age=0, public, must-revalidate`: a cache may keep the page but must ask again each time. Rails adds an `ETag` (a fingerprint of the body). The browser repeats it in `If-None-Match`, and if the body is the same, Rails answers `304 Not Modified` with no body. Only the HTML page benefits: `/incidents.json` carries `generated_at`, which changes every second, so it practically never gets a 304. The page shows the date and not the clock time, so its bytes stay the same all day when nothing changes. Timestamps are written with `getutc.iso8601`, whole seconds and `Z`, because Rails' default JSON time has `.000` and the contract does not.

## Content Security Policy per controller

A CSP is a response header that tells the browser what the page may load. `content_security_policy do |policy| ... end` inside one controller sets it for that controller only. The board says `default-src 'none'` and then lists only its own stylesheet, images and fonts, so no script can run even if text were not escaped. We use no nonce and no session id because the page has no inline code at all. `/admin`, `/up` and the error pages keep Rails' defaults.

## Asset pipeline (Propshaft)

Propshaft serves files from `app/assets` with a fingerprint in the name. The one stylesheet uses CSS custom properties (`--ink`, `--paper`) for colours and a `prefers-color-scheme: dark` block for dark mode. There is no build step.

## Encryption at rest (Slice 2)

`encrypts :access_token, :refresh_token` in `KitConnection` makes Active Record encrypt the two columns when it writes and decrypt when it reads. The SQLite file then holds a small JSON payload, not the token. The encryption is not deterministic: the same token gives a different payload every time, which is safer and means we cannot search by token. `support_unencrypted_data = false` makes a plain value in an encrypted column an error. The keys come from three environment variables (`bin/rails db:encryption:init` makes them). Test uses fixed throwaway keys, development derives keys from the checkout's own secret, and production refuses to start without the variables, naming the blank one. The Docker image build has no keys, so the check is skipped while `SECRET_KEY_BASE_DUMMY` is set.

## A second database file

`database.yml` lists a `kit` database next to the main one, and `KitRecord` calls `connects_to` to use it. A token refresh holds the write lock for the whole time it waits for Kit. In its own file that lock can never make a webhook insert wait. Migrations for it live in `db/kit_migrate/`, and `db/kit_schema.rb` is its schema.

## State, secure_compare and Basic auth on a callback

The OAuth state is a random value kept in the session. On the callback we take it out of the session first (`session.delete`), so it works once even if the check fails, then compare with `ActiveSupport::SecurityUtils.secure_compare`. That compares in constant time, so an attacker cannot learn it byte by byte from how long the answer takes. Basic auth guards `/auth/kit`, but Kit's redirect cannot carry a password, so the callback skips it with `skip_before_action` and relies on the state alone. A wrong, missing or reused state shows one page, with no Kit call.

## Filtering what is logged

`config.filter_parameters` hides values by name in logs. We add `/\Acode\z/` and `/\Astate\z/`: the `\A` and `\z` anchors mean the whole name, so a longer name that contains "state" is not hidden by accident. The URL of the redirect to Kit holds the state, so `filter_redirect` hides it in the "Redirected to" line.

## Rake task guards

`kit:connect_from_env` spends a real refresh token, so it checks `Rails.env.development?` first and exits with a message in any other environment. It names every blank variable. `kit:refresh_now` prints fixed `key=value` lines and never a token, so a script can read them.

## Threads and transactional tests

Specs normally run each example inside a transaction that is rolled back. A thread has its own database connection and cannot see that transaction. The single-flight specs therefore turn transactional tests off for their group, create real rows, and delete them in an `after` block. The thread itself runs inside `Rails.application.executor.wrap` so it gets and returns a connection correctly. A mask like `Thread.handle_interrupt` on the caller did not work: Rails turns async exceptions back on around every SQL call, so we use a detached thread instead.

## Surprises so far (Rails)

- **Stale pid file.** After a container is killed, `src/tmp/pids/server.pid` stays behind. In a fresh container pid 1 is always alive, so Rails thinks a server is already running and refuses to start. `script/init.sh` now deletes the file first.
- **Dev queue database.** See above. [E1: the init.sh trial on 2026-11-29 crashed Puma without it.]
- **Two spec runs, one test database.** The edit hook runs rspec while you run it by hand, and both used the same SQLite file, so one run failed with "table already exists". `rd` now sets `TEST_DATABASE=/tmp/test.sqlite3`, a file inside each container, and `config/database.yml` reads it. The schema loads itself there, so nothing else changed for you.
- **A build behind a TLS-inspecting proxy.** `bundle install` inside `docker build` fails on the certificate. The Dockerfile accepts an optional build secret with one extra root certificate, used only for that step.
- **A job class added while the server runs is not seen.** Solid Queue's worker is forked when Puma boots, so a brand new job class made afterwards ends in `Job class could not be resolved`. Restart the container after adding a job. [E1: seen while probing the queue on 2026-11-29.]
- **Rails parses a JSON body before your controller runs (Slice 1).** [E1: actionpack 8.1.4.1, read in the `./rd` container, and a spec run on 2026-11-29.] `ActionController::Instrumentation#process_action` builds the log payload with `request.filtered_parameters` before any `before_action`. That call parses a valid JSON body. A body that is not JSON is rescued and gives `{}`, so Rails does not answer 400 itself. Without a fix, an unsigned but valid delivery was parsed and the Rails log got a `Parameters:` line with `"first_name" => "Canary2"` (the email was masked by the `:email` filter, but the name and subscriber id were not). The fix is in `WebhooksController`: a `process_action` override that sets `request.request_parameters = {}` before `super`, so Rails finds nothing to parse or log. Specs prove it three ways: a `JSON.parse` spy (never called for an unsigned, stale or wrong-signature body), a capture of the whole Rails log (no `Canary2`, `first_name` or `"events"`), and a text rule in `boundaries_spec.rb`. With the override taken out, 9 request examples fail. Recorded as DIS-days-since-002 (low severity: the contract rule is unchanged, only its mechanism is).
- **A test-environment trap: `rack-test` always sets `Content-Length`.** To test a body sent with `Transfer-Encoding: chunked` and no length, the spec builds a Rack env with `Rack::MockRequest.env_for`, removes `CONTENT_LENGTH`, and calls `Rails.application.call(env)` directly.
- **Ruby `$` is not the end of the string.** In a regular expression `^` and `$` match at every line break. A header like `t=...,v1=...` plus a newline would pass the schema's pattern in Ruby. `Webhooks::Signature` uses `\A` and `\z` instead.
- **A migration rewrites the queue schema file.** Running `bin/rails db:migrate` in development also dumped `db/queue_schema.rb` in a newer format. We restored it with `git checkout`, because changing a Solid Queue file is not part of this slice.
