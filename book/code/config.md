# config/

Settings for the app, one file per concern.

### src/config/application.rb
<!-- sha: f5235a4127fa -->

The main settings file. It picks which parts of Rails to load (Active Record, Active Job, controllers, views, mailers, cable), names the app's module (`Src`, because the folder is called `src`), and sets `config.autoload_lib` so files in `lib/` load automatically. We have not changed it.

### src/config/boot.rb
<!-- sha: bb5a9499136e -->

Sets up Bundler and Bootsnap, a cache that makes the app start faster. Generated. We do not edit it.

### src/config/bundler-audit.yml
<!-- sha: cf66f718f2c8 -->

A list of known gem problems that `bin/bundler-audit` should ignore. It is empty.

### src/config/cable.yml
<!-- sha: 7995ddd0c1e0 -->

Settings for Action Cable, Rails' websocket feature. We do not use websockets, but Solid Cable is installed and this file picks its database in production.

### src/config/cache.yml
<!-- sha: 1eeacb19bab1 -->

Settings for Solid Cache, the database-backed cache. It sets how big the cache may grow in production.

### src/config/ci.rb
<!-- sha: ee24e9c93939 -->

The step list that `bin/ci` runs: setup, rubocop, the gem audit, the importmap audit and brakeman. Generated. We do not use it, because CI is defined in `.github/workflows/ci.yml`.

### src/config/credentials.yml.enc
<!-- sha: e2014a319f7d -->

Rails' encrypted secrets file. We do not use it: all secrets come from environment variables instead (see AS section 6), so there is no master key to ship. It stays as Rails made it.

### src/config/database.yml
<!-- sha: 0f200d390c2c -->

Where the SQLite files are. YAML file with a little ERB inside. Rails made it. In Slice 0 we gave development a second database, `queue`, so Solid Queue can run in development. See [Solid Queue](../02-rails.md#solid-queue-and-the-dev-queue-database).

```yaml
# SQLite. Versions 3.8.0 and up are supported.
#   gem install sqlite3
#
#   Ensure the SQLite 3 gem is defined in your Gemfile
#   gem "sqlite3"
#
default: &default
  adapter: sqlite3
  max_connections: <%= ENV.fetch("RAILS_MAX_THREADS") { 5 } %>
  timeout: 5000
  # Write transactions take the write lock when they begin (Rails 8 does this by default; written here so it stays).
  # Canary::IncidentRecorder relies on it: its "is one open?" lookup and its insert then cannot interleave with
  # another writer.
  default_transaction_mode: immediate
```

The shared defaults. Each environment now has two databases, so each has a `primary` entry and a `kit` entry.

```yaml
# The kit database: a waiting refresher must not give up before two Kit calls of 15 s each have finished.
kit: &kit
  <<: *default
  timeout: 45000
  migrations_paths: db/kit_migrate
```

The kit database defaults: a 45 s lock timeout so a waiting refresher outlasts two Kit calls of 15 s, and its own migrations folder `db/kit_migrate`.

```yaml
# Development has a queue database too, so Solid Queue can run inside Puma (SPEC section 5.4).
# It is a separate file because Solid Queue writes to it all the time.
development:
  primary:
    <<: *default
    database: storage/development.sqlite3
  queue:
    <<: *default
    database: storage/development_queue.sqlite3
    migrations_paths: db/queue_migrate
  # The Kit connection (access and refresh token) has its own file, so a token refresh can hold the write lock
  # across the Kit call without ever making a webhook insert wait (sprint CAP-002, resolution 17).
  kit:
    <<: *kit
    database: storage/development_kit.sqlite3
```

Development: the main file plus `storage/development_kit.sqlite3` for the connection.

```yaml
# Warning: The database defined as "test" will be erased and
# re-generated from your development database when you run "rake".
# Do not set this db to the same as development or production.
test:
  primary:
    <<: *default
    # TEST_DATABASE lets ./rd keep the test file in the container's /tmp, so a spec run never fights
    # another process (the post-edit hook, or ds-dev) over one file on the mounted folder.
    database: <%= ENV.fetch("TEST_DATABASE", "storage/test.sqlite3") %>
  kit:
    <<: *kit
    database: <%= ENV.fetch("TEST_DATABASE", "storage/test.sqlite3").sub(/\.sqlite3\z/, "_kit.sqlite3") %>
```

Test: `primary` as before, and a kit file derived from `TEST_DATABASE` so `./rd` keeps both files in the container's `/tmp`.

```yaml
# Store production database in the storage/ directory, which by default
# is mounted as a persistent Docker volume (named days-since-storage in deploy/compose.yaml).
production:
  primary:
    <<: *default
    database: storage/production.sqlite3
  cache:
    <<: *default
    database: storage/production_cache.sqlite3
    migrations_paths: db/cache_migrate
  queue:
    <<: *default
    database: storage/production_queue.sqlite3
    migrations_paths: db/queue_migrate
  cable:
    <<: *default
    database: storage/production_cable.sqlite3
    migrations_paths: db/cable_migrate
  kit:
    <<: *kit
    database: storage/production_kit.sqlite3
```

Production: the main file, the queue, cache and cable files, and `storage/production_kit.sqlite3`.

### src/config/environment.rb
<!-- sha: 73b2e731e02c -->

Loads `application.rb` and then starts the app. Generated. We do not edit it.

### src/config/environments/development.rb
<!-- sha: cca99198ea3f -->

Settings for development, the mode `script/init.sh` runs. Rails generated it, and its own comments explain most lines. We added the Solid Queue lines.

```ruby
require "active_support/core_ext/integer/time"

Rails.application.configure do
  # Settings specified here will take precedence over those in config/application.rb.
```

Loads a small Rails helper, then `Rails.application.configure do ... end` opens a block where each `config.xxx = value` line sets one option.

```ruby
  # Make code changes take effect immediately without server restart.
  config.enable_reloading = true

  # Do not eager load code on boot.
  config.eager_load = false

  # Show full error reports.
  config.consider_all_requests_local = true

  # Enable server timing.
  config.server_timing = true
```

Code reloading on: change a file and the next request uses it. No eager loading, so starts are fast. Full error pages and server timing are switched on for debugging.

```ruby
  # Enable/disable Action Controller caching. By default Action Controller caching is disabled.
  # Run rails dev:cache to toggle Action Controller caching.
  if Rails.root.join("tmp/caching-dev.txt").exist?
    config.action_controller.perform_caching = true
    config.action_controller.enable_fragment_cache_logging = true
    config.public_file_server.headers = { "cache-control" => "public, max-age=#{2.days.to_i}" }
  else
    config.action_controller.perform_caching = false
  end

  # Change to :null_store to avoid any caching.
  config.cache_store = :memory_store
```

Caching is off unless the file `tmp/caching-dev.txt` exists (`rails dev:cache` toggles it). The memory store is used for the cache.

```ruby
  # Don't care if the mailer can't send.
  config.action_mailer.raise_delivery_errors = false

  # Make template changes take effect immediately.
  config.action_mailer.perform_caching = false

  # Set localhost to be used by links generated in mailer templates.
  config.action_mailer.default_url_options = { host: "localhost", port: 3000 }
```

Mailer settings. We send no mail, so these are only here because Rails writes them.

```ruby
  # Print deprecation notices to the Rails logger.
  config.active_support.deprecation = :log

  # Raise an error on page load if there are pending migrations.
  config.active_record.migration_error = :page_load

  # Highlight code that triggered database queries in logs.
  config.active_record.verbose_query_logs = true

  # Append comments with runtime information tags to SQL queries in logs.
  config.active_record.query_log_tags_enabled = true

  # Highlight code that enqueued background job in logs.
  config.active_job.verbose_enqueue_logs = true
```

Deprecation notices go to the log. A page load fails if a migration is pending, which catches a forgotten `db:prepare`. Queries and jobs are logged with the line of code that started them.

```ruby
  # Jobs run in Solid Queue inside Puma (config/puma.rb), on the queue database from database.yml.
  config.active_job.queue_adapter = :solid_queue
  config.solid_queue.connects_to = { database: { writing: :queue } }
```

**Our change.** `queue_adapter = :solid_queue` makes Active Job put jobs in Solid Queue. `solid_queue.connects_to` says to use the `queue` database from `database.yml`. Puma runs the worker (see `config/puma.rb`), so a job enqueued in development really runs.

```ruby
  # Highlight code that triggered redirect in logs.
  config.action_dispatch.verbose_redirect_logs = true

  # Suppress logger output for asset requests.
  config.assets.quiet = true

  # Raises error for missing translations.
  # config.i18n.raise_on_missing_translations = true

  # Annotate rendered view with file names.
  config.action_view.annotate_rendered_view_with_filenames = true

  # Uncomment if you wish to allow Action Cable access from any origin.
  # config.action_cable.disable_request_forgery_protection = true

  # Raise error when a before_action's only/except options reference missing actions.
  config.action_controller.raise_on_missing_callback_actions = true

  # Apply autocorrection by RuboCop to files generated by `bin/rails generate`.
  # config.generators.apply_rubocop_autocorrect_after_generate!
end
```

The rest are Rails' development defaults: log where redirects came from, keep asset logs quiet, annotate rendered views with file names, and raise an error for a `before_action` that names a missing action.

### src/config/environments/production.rb
<!-- sha: 4c349bd550c2 -->

Settings for production. Among them: cache all code (`eager_load`), log to standard output so Docker collects it, hide the `/up` line from the log, use Solid Cache, and run jobs with Solid Queue on the `queue` database. The SSL lines are commented out because Caddy on the server handles HTTPS. We have not changed this file.

### src/config/environments/test.rb
<!-- sha: 8e9c57e5acf3 -->

Settings for the test run. We added one line: the job adapter.

```ruby
# The test environment is used exclusively to run your application's
# test suite. You never need to work with it otherwise. Remember that
# your test database is "scratch space" for the test suite and is wiped
# and recreated between test runs. Don't rely on the data there!

Rails.application.configure do
  # Settings specified here will take precedence over those in config/application.rb.

  # While tests run files are not watched, reloading is not necessary.
  config.enable_reloading = false

  # Eager loading loads your entire application. When running a single test locally,
  # this is usually not necessary, and can slow down your test suite. However, it's
  # recommended that you enable it in continuous integration systems to ensure eager
  # loading is working properly before deploying your code.
  config.eager_load = ENV["CI"].present?
```

The header comment and `Rails.application.configure do`. Reloading is off, because files do not change during a run. `eager_load` is on only when the `CI` environment variable is set, so CI loads the whole app and finds load errors that a local run would miss.

```ruby
  # Configure public file server for tests with cache-control for performance.
  config.public_file_server.headers = { "cache-control" => "public, max-age=3600" }

  # Show full error reports.
  config.consider_all_requests_local = true
  config.cache_store = :null_store

  # Render exception templates for rescuable exceptions and raise for other exceptions.
  config.action_dispatch.show_exceptions = :rescuable

  # Disable request forgery protection in test environment.
  config.action_controller.allow_forgery_protection = false

  # Tell Action Mailer not to deliver emails to the real world.
  # The :test delivery method accumulates sent emails in the
  # ActionMailer::Base.deliveries array.
  config.action_mailer.delivery_method = :test
```

Cache headers, full error reports, no real cache, and exceptions rendered normally. Forgery protection is off so request specs need no form token. The mailer stores mail in memory, never sends it.

```ruby
  # Specs never run a real queue: jobs are recorded, not performed.
  config.active_job.queue_adapter = :test
```

**Our change.** `queue_adapter = :test` records enqueued jobs but never runs them, so a spec can check that a job was enqueued without Solid Queue or a queue database. SPEC section 5.4 asks for it.

```ruby
  # Set host to be used by links generated in mailer templates.
  config.action_mailer.default_url_options = { host: "example.com" }

  # Print deprecation notices to the stderr.
  config.active_support.deprecation = :stderr

  # Raises error for missing translations.
  # config.i18n.raise_on_missing_translations = true

  # Annotate rendered view with file names.
  # config.action_view.annotate_rendered_view_with_filenames = true

  # Raise error when a before_action's only/except options reference missing actions.
  config.action_controller.raise_on_missing_callback_actions = true
end
```

Remaining Rails defaults: mailer host, deprecation warnings printed to stderr, and the missing-action check.

Review fix 6 change: one more line, `config.action_controller.cache_store = :memory_store`. Rails 8 `rate_limit` counts requests in the controller cache store, and the test default is a null store that keeps nothing, so no limit could ever trigger. `Rails.cache` stays a null store, so the Kit call counter specs still choose their own store. `rails_helper` empties this store before each example.

### src/config/importmap.rb
<!-- sha: 148fdf21d156 -->

Lists the JavaScript files the browser may import and where they live. It pins Turbo, Stimulus and our own controllers. No build tool is needed.

### src/config/initializers/assets.rb
<!-- sha: f55d4ce66ec2 -->

Settings for Propshaft, the asset pipeline. It is empty apart from comments.

### src/config/initializers/content_security_policy.rb
<!-- sha: ce826e17b3fb -->

Where a Content Security Policy would be set. It is all comments for now. We may turn a policy on when the board page is built.

### src/config/initializers/filter_parameter_logging.rb
<!-- sha: 0d83a5b1a8eb -->

Names of request parameters that Rails hides in the log, such as anything with `token`, `secret` or `email` in its name. It is one reason a token does not leak into our logs. Slice 1 added `:first_name` and `:fields`, so Kit subscriber data stays out of the log even if a body is parsed by mistake. This is defence in depth: the real protection is that the controller stops Rails from parsing the body.

```ruby
# Be sure to restart your server when you modify this file.

# Configure parameters to be partially matched (e.g. passw matches password) and filtered from the log file.
# Use this to limit dissemination of sensitive information.
# See the ActiveSupport::ParameterFilter documentation for supported notations and behaviors.
Rails.application.config.filter_parameters += [
  :passw, :email, :secret, :token, :_key, :crypt, :salt, :certificate, :otp, :ssn, :cvv, :cvc,
  # Kit subscriber data (Slice 1): never in the log, even if a body is parsed by mistake.
  :first_name, :fields,
  # Kit's OAuth callback carries a one-time code and the state nonce in the query string (Slice 2). Anchored, so a
  # bare :state would not also hide the Incident column of that name from the logged attributes.
  /\Acode\z/, /\Astate\z/
]
# The authorize redirect carries the state in its URL, so the "Redirected to" log line must not print it.
Rails.application.config.filter_redirect << %r{/oauth/authorize}
```

The list of parameter names hidden in logs. Slice 2 adds `/\Acode\z/` and `/\Astate\z/` for Kit's callback, anchored so they match only those exact names. The last line hides the authorize redirect's URL in the "Redirected to" log line.

### src/config/initializers/inflections.rb
<!-- sha: d1d2dcf61754 -->

A place to teach Rails unusual plurals. It is all comments.

```ruby
# Be sure to restart your server when you modify this file.

# Add new inflection rules using the following format. Inflections
# are locale specific, and you may define rules for as many different
# locales as you wish. All of these examples are active by default:
# ActiveSupport::Inflector.inflections(:en) do |inflect|
#   inflect.plural /^(ox)$/i, "\\1en"
#   inflect.singular /^(ox)en/i, "\\1"
#   inflect.irregular "person", "people"
#   inflect.uncountable %w( fish sheep )
# end

# These inflection rules are supported but not enabled by default:
# ActiveSupport::Inflector.inflections(:en) do |inflect|
#   inflect.acronym "RESTful"
# end

# app/lib/kit/oauth.rb defines Kit::OAuth, but Zeitwerk would look for Kit::Oauth from that file name. This tells the
# autoloaders the one exception, without changing how any other word is spelled.
Rails.autoloaders.each { |autoloader| autoloader.inflector.inflect("oauth" => "OAuth") }
```

Tells both autoloaders that the file name `oauth` means the constant `OAuth`, so `app/lib/kit/oauth.rb` defines `Kit::OAuth`.

### src/config/locales/en.yml
<!-- sha: ad72af216ad0 -->

The English text file for translations. We write our words straight into the templates, so it is unused.

### src/config/puma.rb
<!-- sha: cbf967ba4b7f -->

Settings for Puma, the web server. Rails made the file. We changed one condition.

```ruby
# This configuration file will be evaluated by Puma. The top-level methods that
# are invoked here are part of Puma's configuration DSL. For more information
# about methods provided by the DSL, see https://puma.io/puma/Puma/DSL.html.
#
# Puma starts a configurable number of processes (workers) and each process
# serves each request in a thread from an internal thread pool.
#
# You can control the number of workers using ENV["WEB_CONCURRENCY"]. You
# should only set this value when you want to run 2 or more workers. The
# default is already 1. You can set it to `auto` to automatically start a worker
# for each available processor.
#
# The ideal number of threads per worker depends both on how much time the
# application spends waiting for IO operations and on how much you wish to
# prioritize throughput over latency.
#
# As a rule of thumb, increasing the number of threads will increase how much
# traffic a given process can handle (throughput), but due to CRuby's
# Global VM Lock (GVL) it has diminishing returns and will degrade the
# response time (latency) of the application.
#
# The default is set to 3 threads as it's deemed a decent compromise between
# throughput and latency for the average Rails application.
#
# Any libraries that use a connection pool or another resource pool should
# be configured to provide at least as many connections as the number of
# threads. This includes Active Record's `pool` parameter in `database.yml`.
threads_count = ENV.fetch("RAILS_MAX_THREADS", 3)
threads threads_count, threads_count

# Specifies the `port` that Puma will listen on to receive requests; default is 3000.
port ENV.fetch("PORT", 3000)
```

A long comment about threads. The code: `threads_count` reads `RAILS_MAX_THREADS`, defaulting to 3, and `threads` sets Puma's minimum and maximum to that. `port` reads `PORT`, defaulting to 3000.

```ruby
# Allow puma to be restarted by `bin/rails restart` command.
plugin :tmp_restart
```

`plugin :tmp_restart` lets `bin/rails restart` restart the server.

```ruby
# Run the Solid Queue supervisor inside of Puma for single-server deployments.
plugin :solid_queue if ENV["SOLID_QUEUE_IN_PUMA"] == "1" || ENV.fetch("RAILS_ENV", "development") == "development"
```

**Our change.** A Puma *plugin* starts Solid Queue inside the web server, so one process does the web and the jobs. It used to be `if ENV["SOLID_QUEUE_IN_PUMA"]`, which is only set in production. Now it is also on in development: `ENV.fetch("RAILS_ENV", "development") == "development"` is true when `RAILS_ENV` says development, or when it is not set at all (the Rails default). A spec runs this real file against four settings to prove it. `if` at the end of a line is Ruby's "do this only when" form.

```ruby
# Specify the PID file. Defaults to tmp/pids/server.pid in development.
# In other environments, only set the PID file if requested.
pidfile ENV["PIDFILE"] if ENV["PIDFILE"]
```

Writes a pid file only when `PIDFILE` is set. In development Rails writes `tmp/pids/server.pid`, and `script/init.sh` deletes a stale one before it starts.

### src/config/queue.yml
<!-- sha: 7372ec01386a -->

Settings for Solid Queue: how many workers and threads, and how often it checks for work. The values are the Rails defaults. Solid Queue runs inside Puma here.

### src/config/recurring.yml
<!-- sha: 79ab347d57bf -->

Jobs that Solid Queue starts on a schedule. In production it clears finished job records every hour. The canary checks will be added through the manifest in Slice 4.

Slice 4 change: Slice 4: this file is now generated by `bin/rails canary:write_recurring` from the manifest. It keeps the Rails cleanup task and adds one task per scheduled check, production only. Solid Queue 1.7.2 reads recurring tasks only from this file. A spec fails when the file and the manifest disagree.

### src/config/routes.rb
<!-- sha: f0394f1ddd79 -->

The route table: which URL goes to which controller action. See [routes](../02-rails.md#routes).

```ruby
Rails.application.routes.draw do
```

`Rails.application.routes.draw do ... end` is the block that holds every route. The `up` route is Rails' health check. It answers 200 when the app boots.

```ruby
  # Health check for the deploy script and the smoke test: 200 when the app boots, 500 when it does not.
  get "up" => "rails/health#show", as: :rails_health_check

  # The public safety board (Slice 5): the page, and the same facts as JSON. The page always answers HTML, even to a
  # client that asks for JSON, and the JSON route has no other format.
  root "board#show", defaults: { format: "html" }
  get "incidents.json" => "board#incidents", as: :incidents_json, format: false, defaults: { format: "json" }
```

The Rails health check, unchanged.

```ruby
  # Kit sends its events here. Signature-authenticated, so CSRF is skipped for this one action only.
  post "webhooks/kit" => "webhooks#create"
```

Kit's webhook door. `post` limits it to POST. Signature-authenticated, so CSRF is skipped for this one action in the controller.

```ruby
  # Connect the app to Kit with OAuth (Slice 2). /auth/kit needs the admin password; the callback is guarded by the
  # state nonce only. GET only: there is no route that changes anything on a POST.
  get "auth/kit" => "auth/kit#authorize", as: :auth_kit
  get "auth/kit/callback" => "auth/kit#callback", as: :auth_kit_callback
```

The two OAuth routes: `/auth/kit` starts the flow and `/auth/kit/callback` is where Kit sends the browser back. Both are GET only; nothing changes on a POST.

```ruby
  # The owner's incident list and classify form (CON-days-since-003 section 3). Basic auth, CSRF on.
  get "admin" => "admin/incidents#index", as: :admin
  patch "admin/incidents/:id" => "admin/incidents#update", as: :admin_incident
end
```

The owner's two routes: a list (GET) and a classify action (PATCH). Both live under basic auth in `Admin::BaseController`. The `as:` option names the route so code can say `admin_incident_path(incident)`.

### src/config/app_manifest.yml
<!-- sha: 68b3ff5a95fd -->

The one list of what Days Since watches (CON-days-since-003 section 5): the app name, launch date and milestone tag, the five Kit endpoints, the event, the milestones and the six checks with their class, priority, triggers, schedule and time limit. YAML uses indentation for structure and `-` for list items.

```yaml
# The one list of what Days Since watches (CON-days-since-003 section 5). Canary::Manifest reads it at boot
# and refuses to start the app if it is wrong. Every check below is also a Solid Queue recurring task:
# run `bin/rails canary:write_recurring` after changing a schedule, and config/recurring.yml follows.
# Times are UTC. launch_date is the UTC day the site first went live (SPEC section 5.3).
```

A comment. `Canary::Manifest` reads this file at boot and refuses to start the app if it is wrong. Every scheduled check is also a Solid Queue recurring task, so after a schedule change you run `bin/rails canary:write_recurring`. Times are UTC.

```yaml
version: 1
```

`version: 1` is the format version of the manifest.

```yaml
app:
  name: Milestone Confetti
  launch_date: "2026-11-30"
  milestone_tag: milestone-reader
```

The app block: its name, the day it first went live (quoted so YAML keeps it as text) and the Kit tag the app reads.

```yaml
endpoints:
  - kit.account.get
  - kit.subscribers.list
  - kit.subscribers.list_total
  - kit.tags.list
  - kit.webhook_endpoints.list
```

The five Kit endpoints the canary knows. Each id must exist in `endpoints.json`, and each GET one needs a call in `ContractDrift`.

```yaml
events:
  - subscriber.created
```

The one event we watch.

```yaml
milestones: [100, 1000, 1337]
```

The milestone numbers, as a flow-style list in square brackets.

```yaml
checks:
```

`checks:` starts the list of the six checks.

```yaml
  - id: contract_drift
    class: Canary::Checks::ContractDrift
    priority: must
    triggers: [schedule]
    schedule: every day at 3am
    timeout_s: 60
```

`contract_drift`: class, how important it is (`must`), what starts it (`schedule`), when (`every day at 3am`, in a form Solid Queue's schedule reader accepts) and a 60 second limit.

```yaml
  - id: webhook_round_trip
    class: Canary::Checks::WebhookRoundTrip
    priority: must
    triggers: [schedule]
    schedule: every day at 3:10am
    timeout_s: 180
```

`webhook_round_trip` runs ten minutes later and may take 180 seconds, because it waits up to two minutes for Kit's event.

```yaml
  - id: signature_replay
    class: Canary::Checks::SignatureReplay
    priority: must
    triggers: [schedule]
    schedule: every day at 3:20am
    timeout_s: 60
```

`signature_replay` runs at 3:20.

```yaml
  - id: token_health
    class: Canary::Checks::TokenHealth
    priority: must
    triggers: [schedule]
    schedule: every hour
    timeout_s: 60
```

`token_health` runs every hour (its real code is Part B).

```yaml
  - id: milestone_correctness
    class: Canary::Checks::MilestoneCorrectness
    priority: must
    triggers: [schedule, event]
    schedule: every day at 3:30am
    timeout_s: 60
```

`milestone_correctness` runs at 3:30 and also on the event trigger. Real code is Part B.

```yaml
  - id: rate_budget
    class: Canary::Checks::RateBudget
    priority: should
    triggers: [schedule]
    schedule: every hour at minute 40
    timeout_s: 30
```

`rate_budget` is only `should`, runs at minute 40 of every hour and needs 30 seconds.

### src/config/canary/subscriber_created.raw.json
<!-- sha: 5e8826e5353a -->

A byte-for-byte copy of the `raw_body` of the real captured `subscriber.created` delivery, kept here because the fixtures folder is not in the app image. `SignatureReplay` signs and posts it. A spec fails when the copy differs from the fixture, so "built from the real fixture" stays true.

```json
{"delivery_id":19473722,"events":[{"id":"80d693f3-e779-4867-9792-ebeed2dad527","data":{"subscriber":{"id":4412206103,"state":"active","fields":{},"created_at":"2026-11-29T14:10:58Z","first_name":"Canary2","email_address":"canary@example.com"}},"type":"subscriber.created","created":"2026-11-29T14:10:59Z"}]}
```

The whole file is one line of JSON on purpose: the signature is computed over exact bytes, so even a newline would change it. It holds `delivery_id` and an `events` list with one `subscriber.created` event: the event id, the subscriber (id, state, fields, created time, first name and email address of the canary subscriber) and the `type` and `created` time. The email is the canary's own `canary@example.com`, not a person. Do not edit, reformat or add a newline.

### src/config/initializers/canary_manifest.rb
<!-- sha: 9923c92fc11f -->

Loads and checks the manifest once, after the app is ready, so a wrong manifest stops the app from starting and the message names what to fix.

```ruby
# Loads and checks config/app_manifest.yml once, after the app and its autoloaded classes are ready, so a wrong
# manifest stops the app from starting and the message names the check or endpoint to fix (AC-042, QA-09).
# There is no environment variable that points at another file.
```

A comment. It names the checks (AC-042, QA-09) and says there is no environment variable that points at another manifest file: one file, no surprises.

```ruby
Rails.application.config.after_initialize do
  Canary::Manifest.boot!
end
```

`after_initialize` runs the block once the app and its autoloaded classes exist. `Canary::Manifest.boot!` loads `config/app_manifest.yml`, checks it, and raises with every problem if it is wrong. An exception during boot stops Puma, so a bad manifest never serves a request.

### src/config/initializers/active_record_encryption.rb
<!-- sha: 749f1c686beb -->

Chooses the three Active Record encryption keys for each environment and sets them before models load. Test uses fixed throwaway keys. Development uses the environment variables when all three are set, else keys derived from this checkout's own secret. Production needs the three variables and refuses to start without them. See [encryption at rest](../02-rails.md).

```ruby
# Active Record encryption keys (SPEC section 5.3, sprint CAP-002 resolution 11). KitConnection stores the Kit
# access and refresh token encrypted with these. The rules, one per environment:
#   test         fixed throwaway keys below. The test database only ever holds fake tokens.
#   development  the three ACTIVE_RECORD_ENCRYPTION_* variables when all are set, otherwise three keys derived from
#                this checkout's own secret_key_base (Rails keeps it in the git-ignored tmp/local_secret.txt).
#                No key is ever written in a file that is committed: this repository is public.
#   production   the three variables only. A blank one stops the boot and names the variable. There is no default.
module ActiveRecordEncryptionKeys
  VARIABLES = {
    primary_key: "ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY",
    deterministic_key: "ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY",
    key_derivation_salt: "ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT"
  }.freeze

  # Test only. Not secret: they protect nothing but fake tokens in a throwaway database.
  TEST_KEYS = {
    primary_key: "test-only-primary-key-0123456789abcdef",
    deterministic_key: "test-only-deterministic-key-0123456789",
    key_derivation_salt: "test-only-key-derivation-salt-0123456789"
  }.freeze
```

The module holds the variable names, the throwaway test keys, and three pure methods, so a spec can try every environment without booting one. `resolve` picks the keys; `required!` raises, naming every blank variable; `derived` makes 32-byte keys from the key generator with a fixed purpose string per key.

```ruby
  # Pure: it reads nothing global, so a spec can feed it any environment. key_generator answers
  # generate_key(purpose, length) like Rails.application.key_generator. build is true while the Docker image is
  # built (SECRET_KEY_BASE_DUMMY), when production has no keys yet and none are used.
  def self.resolve(env:, rails_env:, key_generator:, build: false)
    from_env = VARIABLES.transform_values { |name| env[name].to_s.strip }
    case rails_env.to_s
    when "test" then TEST_KEYS
    when "production" then build ? derived(key_generator) : required!(from_env)
    else from_env.values.all?(&:present?) ? from_env : derived(key_generator)
    end
  end
```

`resolve` is a `case` on the environment name. While the Docker image builds (`SECRET_KEY_BASE_DUMMY` set) production has no keys, so it derives them just to boot.

```ruby
  def self.required!(from_env)
    blank = VARIABLES.select { |key, _name| from_env[key].blank? }.values
    raise "Set #{blank.join(', ')} (bin/rails db:encryption:init makes them). Production never starts without them." if blank.any?

    from_env
  end
```

Collects the names of blank variables and raises one message naming them all.

```ruby
  def self.derived(key_generator)
    VARIABLES.keys.to_h { |key| [ key, key_generator.generate_key("days-since/active-record-encryption/#{key}", 32).unpack1("H*") ] }
  end
end

keys = ActiveRecordEncryptionKeys.resolve(
  env: ENV, rails_env: Rails.env, key_generator: Rails.application.key_generator, build: ENV["SECRET_KEY_BASE_DUMMY"].present?
)
Rails.application.config.active_record.encryption.primary_key = keys[:primary_key]
Rails.application.config.active_record.encryption.deterministic_key = keys[:deterministic_key]
Rails.application.config.active_record.encryption.key_derivation_salt = keys[:key_derivation_salt]
# A column that is not encrypted yet is an error, never silently read as plain text (I-08).
Rails.application.config.active_record.encryption.support_unencrypted_data = false
```

Derives one hex key per name from the app secret.

