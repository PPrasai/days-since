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
<!-- sha: b726fe6518a3 -->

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
```

The top comments are Rails' notes. `default: &default` defines a block of shared settings with a YAML *anchor* (`&default`), and `<<: *default` later copies it in. Each database uses the sqlite3 adapter, a connection pool the size of `RAILS_MAX_THREADS` (5 if unset), and a 5 second wait if the file is locked.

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
```

**Our change.** Development now has two databases, named `primary` and `queue`. The queue lives in its own file, `storage/development_queue.sqlite3`, because Solid Queue writes to it all the time. `migrations_paths` says where its migrations would go. Before this change, Puma crashed in development with "Could not find table solid_queue_processes".

```yaml
# Warning: The database defined as "test" will be erased and
# re-generated from your development database when you run "rake".
# Do not set this db to the same as development or production.
test:
  <<: *default
  # TEST_DATABASE lets ./rd keep the test file in the container's /tmp, so a spec run never fights
  # another process (the post-edit hook, or ds-dev) over one file on the mounted folder.
  database: <%= ENV.fetch("TEST_DATABASE", "storage/test.sqlite3") %>
```

The test database. It is wiped by the test run, so it is a separate file. Tests use the `:test` job adapter and need no queue database.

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
```

Production has four databases: the app data, the cache, the queue and the cable messages. All are files in `storage/`, which is a Docker volume. We changed only the comment, which used to name Kamal; it now points to `deploy/compose.yaml`.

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
<!-- sha: 5b65faec8e7f -->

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
<!-- sha: f864bd67e7bd -->

Names of request parameters that Rails hides in the log, such as anything with `token`, `secret` or `email` in its name. It is one reason a token does not leak into our logs.

### src/config/initializers/inflections.rb
<!-- sha: e2c18b803625 -->

A place to teach Rails unusual plurals. It is all comments.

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
<!-- sha: 1b308d44c793 -->

Jobs that Solid Queue starts on a schedule. In production it clears finished job records every hour. The canary checks will be added through the manifest in Slice 4.

### src/config/routes.rb
<!-- sha: d97fa7f9f371 -->

The routes file maps a URL to a controller action. See [routes](../02-rails.md#routes).

```ruby
Rails.application.routes.draw do
  # Health check for the deploy script and the smoke test: 200 when the app boots, 500 when it does not.
  get "up" => "rails/health#show", as: :rails_health_check
```

`routes.draw do ... end` takes a block in which we list the routes. The first route is `GET /up`, handled by Rails' own health controller. It answers 200 when the app can boot and 500 when it cannot. The deploy script and `script/live_checks.sh` call it. `as: :rails_health_check` names the route.

```ruby
  # The public page. Slice 0 shows a coming-soon note; Slice 5 turns it into the safety board.
  root "board#show"
end
```

`root "board#show"` means `GET /` goes to the `show` action of `BoardController`. In Slice 5 this becomes the safety board.

