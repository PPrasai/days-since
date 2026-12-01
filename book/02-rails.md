# 02. Rails the way this app uses it

This chapter teaches Rails by walking through the parts this app actually uses, in the order a request meets them. Each section says what the feature is, compares it with something you know (Express, Django, Spring), and points to the file here that uses it. Ruby words you do not know are explained in [01-ruby](01-ruby.md).

Try things with `bash rd bin/rails runner '...'` (see [00-start-here](00-start-here.md)).

## The shape of a request

A browser asks for `/`. Rails does four things:

1. **Routes** (`config/routes.rb`) match the URL to a controller action.
2. The **controller** (`app/controllers/board_controller.rb`) runs the action.
3. The action renders a **view** (`app/views/board/show.html.erb`) inside the **layout** (`app/views/layouts/board.html.erb`).
4. The HTML goes back to the browser.

Before step 1 the request passes through a stack of **Rack middleware**: small pieces that each see the request and the response (host check, HTTPS redirect, cookies, logging, and more). Rack is Ruby's version of the WSGI idea in Python or the servlet filter chain in Java. The last piece is the router. Run `bash rd bin/rails middleware` to see the whole list.

Rails is "convention over configuration". If you name things the usual way, you write very little glue. Two examples: an action that renders nothing explicit renders the template with its own name, and a model `Incident` reads the table `incidents`.

## How Rails starts

You can follow the boot in four files:

- `config.ru` is what Puma (the web server) loads. It requires `config/environment.rb` and runs the app.
- `config/application.rb` lists which Rails parts to load (`active_record/railtie`, `action_controller/railtie`, and so on, one per framework piece), then defines `Src::Application`. `config.load_defaults 8.1` turns on the defaults of Rails 8.1. `config.autoload_lib(ignore: %w[assets tasks])` adds `lib/` to the autoload roots.
- `config/environments/<env>.rb` is read for the current environment.
- `config/initializers/*.rb` run in alphabetical order, once at boot. Ours: `active_record_encryption`, `assets`, `canary_manifest`, `content_security_policy`, `filter_parameter_logging`, `inflections`.

`Rails.application.configure do ... end` is just a block (see [01-ruby](01-ruby.md#blocks-procs-and-lambdas)) that sets `config.something = value`.

`config/initializers/canary_manifest.rb` shows a boot hook: `config.after_initialize { Canary::Manifest.boot! }` runs once the app and its autoloaded classes are ready, and raises if the manifest is wrong, so a bad manifest stops the app from starting.

## Routes

`root "board#show"` means: for `GET /`, make a `BoardController` and call `show`. `get "up" => "rails/health#show"` is Rails' built-in health check: 200 if the app boots, 500 if not. The deploy script and the live check use it.

Read `config/routes.rb` as a table of verb, path and `controller#action`. In Express it would be `app.get("/", handler)`. In Spring, `@GetMapping`. The extra options we use:

- `defaults: { format: "html" }` keeps `/` as HTML even when a client sends `Accept: application/json`.
- `format: false` stops Rails reading `.json` as a suffix, so `/incidents.json` is matched as one literal path.
- `as: :admin` gives the route a name, so `admin_path` is `/admin` in a view or a controller.
- A `:id` segment lands in `params[:id]`.

`bash rd bin/rails routes` prints them all. See [config/routes.rb](code/config.md).

## Controllers

A controller is a class that inherits from `ApplicationController` (or straight from `ActionController::Base`). Each public method is an action. If the action does not call `render`, Rails renders the template that has the same name, so an empty `show` action renders `board/show.html.erb`. See [BoardController](code/app-controllers.md).

What you do inside an action:

| Need | Rails | Where here |
|---|---|---|
| Read a URL or form value | `params[:id]` | `Admin::IncidentsController#update` |
| Read a header | `request.headers["X-Kit-Signature"]` | `WebhooksController#create` |
| Read the raw body | `request.raw_post` | `WebhooksController#create` |
| Answer JSON | `render json: { ... }, status: 401` | `WebhooksController`, `BoardController#incidents` |
| Answer HTML | an implicit or explicit `render :expired, status: 422` | `Auth::KitController` |
| Redirect | `redirect_to admin_path` | `Auth::KitController#callback` |
| Redirect to another site | `redirect_to url, allow_other_host: true` (otherwise Rails refuses) | `Auth::KitController#authorize` |
| Answer with no body | `head :not_found` | `Admin::IncidentsController#update` |
| Run code before an action | `before_action :name` | `Admin::BaseController` |
| Only allow named form fields | `params.permit(:cause, :human_minutes)` | `Admin::IncidentsController#classify_body` |

A symbol like `:unprocessable_content` is a name for the number 422. Rails knows the whole list.

**Base or API?** `ActionController::Base` has everything (views, cookies, sessions, CSRF protection). `ActionController::API` is a smaller class with none of those. Every controller here inherits from `Base`, directly or through `ApplicationController`. The reason is spelled out in "Skipping CSRF for one action" below.

**Callback order matters.** `before_action` callbacks run in the order they were added, and a parent's come first. `Admin::BaseController` uses this: it removes Rails' CSRF check, adds the password check, then adds the CSRF check back, so a stranger always gets 401 (not 422).

## Views and layouts

A view is an ERB template: HTML with Ruby between `<% %>` (run it) and `<%= %>` (run it and print the result, with HTML escaping). `<%# ... %>` is a comment.

`content_for :title, "Days Since"` stores a value that the layout reads. The layout holds the head and the stylesheet link, and `yield` marks where the page goes. `app/views/layouts/application.html.erb` is the default frame. `layout "board"` in a controller picks `layouts/board.html.erb` instead. The board layout leaves out `csrf_meta_tags`, which would write a session cookie, and the JavaScript tags, because the page needs no script.

Partials start with an underscore. `render "admin/kit_connection", connection: @connection` loads `app/views/admin/_kit_connection.html.erb`. Values you pass become local variables inside it.

Escaping: `<%= value %>` turns `<script>` into text. Never call `raw` or `html_safe` on text a user or Kit can write.

Helpers are modules in `app/helpers/` whose methods every template can call, for formatting such as dates. `BoardHelper` writes dates in UTC. A helper can be tested alone with a helper spec.

See [app/views](code/app-views.md).

## Autoloading and where code goes

You never write `require` for your own classes. A tool called **Zeitwerk** maps constant names to file paths: `Kit::Client` must live in `kit/client.rb` under some autoload root. Every folder under `app/` is a root, so `app/lib/kit/client.rb` works and `app/lib/kit.rb` defines `Kit` itself. If a file does not define the constant its path promises, Rails fails at boot in production (eager loading). CI sets `CI=true`, which turns on eager loading in the test run, so that mistake is caught before it ships.

Java developers: it is like package and class names having to match folders. Python developers: it is as if every `import` happened for you.

**Inflections.** Zeitwerk turns a file name into a constant name by "camelizing" it: `oauth` becomes `Oauth`. Our class is `Kit::OAuth`. So `config/initializers/inflections.rb` says `autoloader.inflector.inflect("oauth" => "OAuth")`. Without that line, boot would fail with `expected file .../kit/oauth.rb to define constant Kit::Oauth`. Any acronym in a class name needs the same treatment.

Where code lives in this repo:

| Folder | What goes there | Example |
|---|---|---|
| `app/controllers` | one class per URL area | `WebhooksController` |
| `app/models` | classes tied to a table | `Incident`, `KitConnection` |
| `app/jobs` | background work | `RunCheckJob` |
| `app/services` | plain classes for one piece of logic | `Kit::TokenManager`, `Canary::IncidentRecorder` |
| `app/lib` | code that talks to the outside or has no Rails parts | `Kit::Client`, `Evidence` |
| `app/helpers` | view formatting | `BoardHelper` |
| `config/` | settings and boot code | `config/database.yml` |
| `db/` | migrations and schema files | `db/migrate/` |
| `lib/tasks` | rake tasks | `kit.rake` |
| `spec/` | tests | `spec/requests/` |

## Environments and configuration

Rails runs in one of three environments: `development` (what `script/init.sh` starts), `test` (rspec) and `production` (the Docker image). Each has a file in `config/environments/`. The database file `config/database.yml` has a section for each. `Rails.env.production?` asks which one is active.

Secrets come from environment variables, never from files in the repo. Rails also has an encrypted `config/credentials.yml.enc` with a `config/master.key`. This app does not use them. Both are git-ignored, and production gets `SECRET_KEY_BASE` from `.env` (see [deploy/README.md](../deploy/README.md)). In development, `dotenv-rails` loads `.env` into `ENV`.

Things that differ per environment, and that you will meet:

| Setting | development | test | production |
|---|---|---|---|
| `eager_load` | off | on only when `CI` is set | on |
| `cache_store` | `:memory_store` | `:null_store` | `:solid_cache_store` |
| `active_job.queue_adapter` | `:solid_queue` | `:test` | `:solid_queue` |
| CSRF protection | on | **off** (the specs turn it on) | on |
| `force_ssl` and `config.hosts` | off | off | on, only `rails.pprasai.io` |

In production `assume_ssl = true` tells Rails the request was HTTPS even though Caddy ends the TLS and talks plain HTTP to the container. `force_ssl` redirects plain HTTP, and `config.hosts` refuses a `Host:` header for any other name. `/up` is exempt from both with a lambda, so the health check works over plain HTTP.

## Active Record: models and queries

Active Record is Rails' ORM. A class that inherits from `ApplicationRecord` is a table: `Incident` is the table `incidents`, and each column is a method. It is the pattern called "Active Record" (the object saves itself), unlike SQLAlchemy's session or Hibernate's entity manager.

What our models do:

```ruby
# from src/app/models/incident.rb
CAUSES = %w[kit ours infra pending].freeze
validates :check_id, :title, :opened_at, :last_failed_at, presence: true
validates :cause, inclusion: { in: CAUSES }, allow_nil: true
scope :open_now, -> { where(closed_at: nil) }
before_save { self.evidence = Evidence.mask(evidence) }
```

- `validates` declares rules. `save` returns `false` and fills `errors` when a rule fails. `save!`, `create!` and `update!` raise `ActiveRecord::RecordInvalid` instead.
- `validate :cause_fits_state` registers a method for rules that need code.
- `scope :open_now, -> { ... }` is a named, chainable query: `Incident.open_now.find_by(check_id: "x")`. It takes a lambda so it runs lazily.
- `before_save` is a **callback**: a block that runs on every save. `Incident` and `CheckRun` mask their evidence there, so no way of saving can skip it.
- `self.evidence = ...` assigns through the setter. Inside a method, a bare `evidence = x` would only make a local variable.

Queries are built by chaining and run when you read the result:

```ruby
Incident.where(closed_at: nil).order(opened_at: :desc, id: :desc).first
CheckRun.where(check_id: id).order(ran_at: :desc).first
WebhookEvent.where(kit_event_id: ids, processed_at: nil).index_by(&:kit_event_id)
WebhookEvent.where(created_at: ..5.minutes.ago).pluck(:kit_event_id)
KitConnection.where.not(id: connection.id).where(status: "active").update_all(status: "lost")
KitConnection.find_or_initialize_by(kit_account_id: account_id)
```

| Method | Meaning | Like |
|---|---|---|
| `where(a: 1)` | rows with a = 1. An array value means `IN`. `nil` means `IS NULL` | `WHERE` |
| `where.not(...)` | the opposite | `WHERE NOT` |
| `order(a: :desc)` | sort | `ORDER BY` |
| `first`, `last`, `find_by(a: 1)` | one row or `nil` | `LIMIT 1` |
| `find(id)` | one row, raises `RecordNotFound` | |
| `pluck(:col)` | only that column, as an array of plain values | `SELECT col` |
| `find_or_initialize_by(...)` | the row if found, else a new unsaved one | upsert, in two steps |
| `update_all(a: 1)` | one SQL `UPDATE`, **skips validations and callbacks** | |
| `insert_all(rows, unique_by:)` | one SQL `INSERT`, also skips them | |
| `count`, `exists?` | | |

A query is lazy: `Incident.where(...)` builds an object and sends SQL only when you iterate it, call `to_a`, `first`, `count` and similar. That is how scopes chain without hitting the database each time.

**Transactions.** `Incident.transaction do ... end` runs the block in one database transaction and rolls back if an error leaves it. `transaction(requires_new: true)` inside another one makes a **savepoint**, a mini-transaction that can roll back alone. We use it in `Webhooks::Ingest` and `Canary::IncidentRecorder.open_new` so that one failed step does not spoil the outer work.

**Unique indexes** are the true guard against duplicates. `Canary::IncidentRecorder.open_new` catches `ActiveRecord::RecordNotUnique`, which is Rails turning the database's refusal into an error. A validation like `validates :kit_account_id, uniqueness: true` is only a polite pre-check, because two requests can both pass it before either saves.

See [app/models](code/app-other.md).

## Migrations and the schema on SQLite

A migration is a Ruby file that changes the schema and can be undone. The number in the name (`20261130100100_create_incidents.rb`) is a timestamp that fixes the order. `Migration[8.1]` says which Rails version's behaviour to use.

```ruby
# from src/db/migrate/20261130100100_create_incidents.rb
create_table :incidents do |t|
  t.string :check_id, null: false
  t.json :evidence, null: false, default: {}
  t.datetime :opened_at, null: false
  t.timestamps
end
add_index :incidents, :check_id, unique: true, where: "closed_at IS NULL", name: "index_incidents_one_open_per_check"
```

- `change` is one method that Rails can run forward and backward.
- `t.json` makes a JSON column. SQLite stores it as text, and Active Record turns it into a Ruby hash for you.
- `t.timestamps` adds `created_at` and `updated_at`, which Active Record fills in by itself.
- `where: "closed_at IS NULL"` makes a **partial index**: only open incidents count for uniqueness. So a check can have many closed incidents but only one open one. SQLite supports this.

`bin/rails db:migrate` applies new migrations and rewrites `db/schema.rb`, the current shape of the database in Ruby. Rails loads the schema file to make a fresh database (`db:prepare`), so you do not replay history. Each database has its own: `db/schema.rb` (primary), `db/kit_schema.rb`, `db/queue_schema.rb`, `db/cache_schema.rb`, `db/cable_schema.rb`. In test, `ActiveRecord::Migration.maintain_test_schema!` in `rails_helper.rb` loads the schema if it changed.

Migrations in Flyway, Alembic or Prisma work the same way. The difference is that you write them in Ruby, not SQL.

SQLite notes you will want:

- It is one file. There is no server. `storage/production.sqlite3` is on a Docker volume.
- It has **one writer at a time**. A second writer waits (`timeout: 5000` in `database.yml` is how many milliseconds it waits before giving up with `SQLite3::BusyException`).
- Rails 8 sets SQLite to WAL mode (write-ahead log) and `synchronous=normal` by default, so readers do not block the writer. [E1: `DEFAULT_PRAGMAS` in `activerecord` 8.x `sqlite3_adapter.rb`, read in the `./rd` container.] We did not add it. It is why you will see `-wal` and `-shm` files next to a database file.
- `default_transaction_mode: immediate` (written in `database.yml`) makes a transaction take the write lock when it starts, not on the first write. `Canary::IncidentRecorder` depends on it: its "is one open?" lookup and its insert then cannot interleave with another writer.
- SQLite can change a table's columns only in a few ways. Rails rebuilds the table behind the scenes when you remove or retype a column.

Single-writer is why this app has **five database files** and not one. See the next section.

## A second database file (and why there are several)

`config/database.yml` lists several databases for each environment:

| Name | File (production) | Holds | Used by |
|---|---|---|---|
| `primary` | `production.sqlite3` | webhook events, check runs, incidents | `ApplicationRecord` |
| `queue` | `production_queue.sqlite3` | Solid Queue jobs | Solid Queue |
| `cache` | `production_cache.sqlite3` | `Rails.cache` entries | Solid Cache (production only) |
| `cable` | `production_cable.sqlite3` | Action Cable messages (unused) | Solid Cable |
| `kit` | `production_kit.sqlite3` | the stored Kit connection and tokens | `KitRecord` |

Development has `primary`, `queue` and `kit`. Test has `primary` and `kit`.

A model picks its database with `connects_to`. `KitRecord` (an abstract base class, `self.abstract_class = true`) says `connects_to database: { writing: :kit, reading: :kit }`, and `KitConnection < KitRecord` follows. Migrations for it live in `db/kit_migrate/` (`migrations_paths` in `database.yml`).

Why separate? A token refresh holds the write lock for the whole time it waits for Kit (up to two calls of 15 s each). In its own file that lock can never make a webhook insert wait. The kit database also has `timeout: 45000`, so a second caller that is waiting for the refresh does not give up first. And it means a transaction on `KitRecord` cannot also include a row from `Incident`. Two databases means two connections and no shared transaction.

## Solid Queue and the dev queue database

A background job is work that runs outside the request. Active Job is Rails' common interface for them (like Celery's `delay`, or Spring's `@Async`), and Solid Queue is the engine we chose. It keeps the jobs in a SQLite table, so we need no Redis.

A job is a class with `perform`:

```ruby
# from src/app/jobs/run_check_job.rb
class RunCheckJob < ApplicationJob
  queue_as :default
  def perform(check_id) = ...
end
RunCheckJob.perform_later("contract_drift")  # put it on the queue
RunCheckJob.perform_now("contract_drift")    # run it here, right now
```

Arguments must be simple (strings, numbers, arrays, hashes) because they are stored as JSON. `ProcessDeliveryJob.perform_later(event_ids)` passes a list of ids.

Solid Queue wants its own database file, because it writes all the time. Production had that from the start. In development it did not, and a plugin that ran Solid Queue inside Puma crashed on "Could not find table solid_queue_processes". Slice 0 fixed it in three places:

- `config/database.yml`: development now has a `primary` and a `queue` database;
- `config/environments/development.rb`: `queue_adapter = :solid_queue` and `solid_queue.connects_to` pointing at `queue`;
- `config/puma.rb`: the Solid Queue plugin starts when `SOLID_QUEUE_IN_PUMA` is set **or** the environment is development.

`bin/rails db:prepare`, run by `script/init.sh`, creates the files and loads `db/queue_schema.rb` into the queue one. Result, checked on the running container: a job enqueued from `rails runner` was picked up and finished 1.6 s later, and the container was still up 30 s after. Tests use the `:test` adapter, which records jobs and never runs them (a spec says `perform_enqueued_jobs` to run them).

Solid Queue has **dispatchers** (move due jobs to ready) and **workers** (run them). `config/queue.yml` says one worker process with three threads, polling every second. In production they all live inside the Puma process (`SOLID_QUEUE_IN_PUMA=1`, set in `deploy/compose.yaml`), so one container does web and jobs.

Inside a job that starts its own thread, wrap the thread's work in `Rails.application.executor.wrap { ... }`. The executor is Rails' scope for "one unit of work": it checks a database connection out of the pool and gives it back. `Kit::TokenManager.detached` does that.

## Recurring jobs come from a file

Solid Queue starts a job on a schedule only if the job is listed in `config/recurring.yml`. There is no other way in version 1.7.2: no database table of schedules is read for static tasks, and no Ruby block. In this app the file is generated. Run `bin/rails canary:write_recurring` and it writes one task per scheduled check from `config/app_manifest.yml`, next to the cleanup task Rails ships. A spec compares the file with what the manifest would generate, and fails if you edit one without the other. The file has a `production:` block only, so a development server never calls Kit every hour. A job class added after Puma has started needs a restart of the dev server (`bash script/init.sh`).

A schedule is a phrase such as `every day at 3am` or `every hour at minute 40`. A library called **Fugit** reads it. `Canary::Manifest` asks Fugit to parse each phrase at boot, so a bad schedule stops the app from starting.

## Jobs must be safe to run twice

A job can run more than once: a person can re-run a failed one, or the same id can arrive again. `ProcessDeliveryJob` is safe because it only touches rows with `processed_at` still empty, and it sets `processed_at` after an event's handlers return. If a handler raises, the job fails visibly (it lands in Solid Queue's failed table), that event stays unprocessed, and a re-run picks it up. This is "at least once, and the handlers must tolerate a repeat". The other choice, marking first, would lose an event whenever the process died halfway.

Two jobs do retry, but only for Kit's two temporary failures: `ProcessDeliveryJob` (the Detector calls Kit) and `TagMilestoneJob`. They share one rule, the concern `KitRetry` in `src/app/jobs/concerns/kit_retry.rb`. A concern is a module with an `included do ... end` block. The block runs in the class that includes it, a bit like a Python mixin or a TypeScript decorator that adds behaviour to a class. It does two things.

- **`rescue_from` plus `retry_job`.** `rescue_from(Kit::RateLimited, Kit::Unavailable)` catches a 429 or a 5xx or timeout. It then calls `retry_job(wait: ..., error: ...)`, which puts the same job back on the queue. `executions` is how many times the job has run, this run included. There are 4 tries in all. The waits are 5, 10 and 20 seconds, or the `Retry-After` Kit sent when that is longer (a 429 with no header waits the client default, 60 s). After the fourth try the error is raised, and the job lands in the failed table. Any other Kit error is not retried, because waiting cannot fix it.
- **`around_perform` withholds Kit's text.** Active Job writes an error's message to the log, and Solid Queue stores it in the failed table. Kit's 401 or 422 text can hold a name or an email. So any `Kit::Error` that leaves `perform` is raised again with a fixed message such as "Kit::Unprocessable, Kit's text withheld". `error.exception(message)` makes a copy with a new message, so the class and fields (`status`, `retry_after`) stay.

Why not Rails' own `retry_on`? Its `wait:` lambda is given only the try number, not the error, so it cannot read `Retry-After`, and it adds random jitter that a spec cannot pin. The Slice 1 spec also fixes the job's `rescue_handlers` to exactly these two classes.

`TagMilestoneJob` adds `limits_concurrency to: 1, key: ...`, a Solid Queue setting. Only one job with the same key runs at a time. The others wait until it is done. Here the key is the same text for every row, so the milestone tags are made one by one. Without it, three jobs could each find the tag missing and each create it.

`RunCheckJob` has no retry at all (below).

The enqueue itself can fail too. The queue is a separate SQLite file, so one database transaction cannot cover both the rows and the job. `Webhooks::Ingest` puts the insert and the enqueue in one `transaction` block (with `requires_new: true`). If the enqueue raises, the rows roll back and the request answers 500, so Kit's retry starts clean. Rails can delay an enqueue until after a commit (`enqueue_after_transaction_commit`), which would defeat that, so the job turns it off. If a job is lost anyway, a later delivery that repeats an id still unprocessed after 5 minutes queues it again.

`RunCheckJob` is the other pattern. It never retries, because a failed check is a result worth recording. The next schedule tick is the retry.

## Basic auth and the admin pages

HTTP basic auth is the login box of the browser: the request carries a user name and a password in the `Authorization` header, base64 encoded (so it is only safe over HTTPS, which production forces). Rails reads it with `authenticate_with_http_basic`. Everything under `/admin` uses it (`Admin::BaseController`). The password comes from `ADMIN_PASSWORD`. We compare with `ActiveSupport::SecurityUtils.secure_compare`, which takes the same time for a right and a wrong guess, so nobody can find the password one letter at a time. In production, an unset or blank password refuses everyone. In development and test the password is `dev`. A failed check calls `request_http_basic_authentication`, which answers 401 with a `WWW-Authenticate` header, and the browser shows its box.

CSRF protection stays on for the admin pages, because they inherit from `ApplicationController`. A form needs the hidden token that `form_with` adds. A plain `curl -u` PATCH has none, and gets 422 by design.

### rate_limit

`rate_limit to: 10, within: 1.minute` in `Admin::BaseController` is a Rails 8 feature. It is a `before_action` that counts requests per client address in the cache and answers 429 after the tenth in a minute. The count key includes the controller path, so `/admin` and `/auth/kit` count separately. It is added first, so it runs before the password check, and a flood of wrong guesses is slowed down. [E1: `rate_limiting.rb` in `actionpack` 8.x, read in the `./rd` container.] In production the cache is Solid Cache. In test it is the controller's own memory store, which `rails_helper.rb` clears before each example. The Python world calls this a throttle, and the Java world a rate limit filter (bucket4j).

## Sessions, cookies and CSRF

A **session** is data the server remembers about one browser between requests. Rails keeps it in a cookie by default: the data is encrypted and signed with the app's `secret_key_base`, so the browser holds it but cannot read or change it. `session[:kit_oauth_state] = state` writes. `session.delete(:kit_oauth_state)` reads and removes in one step. There is no server-side session table here. Express would use `express-session`, Django has a sessions app, and Spring has `HttpSession`.

**CSRF** (cross-site request forgery) is an attack where another website makes your browser send a request to ours with your cookies. Rails defends by putting a secret token in each form (`form_with` adds it) and in the `<meta name="csrf-token">` tag from `csrf_meta_tags`, and by refusing a POST, PATCH or DELETE without it. `protect_from_forgery with: :exception` raises `ActionController::InvalidAuthenticityToken`, which shows as 422.

The test environment turns the protection off globally (`allow_forgery_protection = false`), so `spec/requests/csrf_spec.rb` turns it back on for each example.

## The OAuth callback: state, secure_compare and Basic auth on a callback

The OAuth state is a random value kept in the session. On the callback we take it out of the session first (`session.delete`), so it works once even if the check fails, then compare with `ActiveSupport::SecurityUtils.secure_compare`. That compares in constant time, so an attacker cannot learn it byte by byte from how long the answer takes. Basic auth guards `/auth/kit`, but Kit's redirect cannot carry a password, so the callback skips it with `skip_before_action :authenticate, only: :callback` and relies on the state alone. A wrong, missing or reused state shows one page, with no Kit call. The full flow is in [04-our-app](04-our-app.md#connecting-to-kit-and-keeping-the-token-fresh-slice-2), and the OAuth rules are in [03-kit](03-kit.md#oauth-how-the-app-gets-its-tokens-slice-2).

## Filtering what is logged

`config.filter_parameters` hides values by name in logs. We add `/\Acode\z/` and `/\Astate\z/`: the `\A` and `\z` anchors mean the whole name, so a longer name that contains "state" is not hidden by accident. The URL of the redirect to Kit holds the state, so `filter_redirect` hides it in the "Redirected to" line.

`KitConnection` also does `self.filter_attributes += [ :access_token, :refresh_token ]`, so the tokens stay out of `inspect`, and production sets `attributes_for_inspect = [ :id ]`, so an `inspect` of any model shows only the id.

## Encryption at rest (Slice 2)

`encrypts :access_token, :refresh_token` in `KitConnection` makes Active Record encrypt the two columns when it writes and decrypt when it reads. The SQLite file then holds a small JSON payload, not the token. In code you still write `connection.access_token` and get the plain text, so the rest of the app does not know. It is the same idea as Django's `EncryptedField` or JPA's `AttributeConverter`.

The encryption is not deterministic: the same token gives a different payload every time, which is safer and means we cannot search by token. `support_unencrypted_data = false` makes a plain value in an encrypted column an error. The keys come from three environment variables (`bin/rails db:encryption:init` makes them). Test uses fixed throwaway keys, development derives keys from the checkout's own secret, and production refuses to start without the variables, naming the blank one. The Docker image build has no keys, so the check is skipped while `SECRET_KEY_BASE_DUMMY` is set. The logic is a pure method, `ActiveRecordEncryptionKeys.resolve`, that takes the environment as an argument so a spec can test every case. See `spec/config/active_record_encryption_spec.rb`.

If you lose the keys, the tokens cannot be read, and the owner must connect again at `/auth/kit`.

## Faraday middleware

**Faraday** is the Ruby HTTP client library. A Faraday connection is a stack: each piece of middleware sees the request on the way out and the response on the way back. It is the same idea as axios interceptors, Python `requests` hooks or OkHttp interceptors.

```ruby
# from src/app/lib/kit/client.rb
Faraday.new(url: BASE_URL, headers: {...}, request: { open_timeout: 5, read_timeout: 10 }) do |f|
  f.use Kit::RateCounter       # first: counts the call before anything else happens
  f.use Kit::Timing, logger: logger
  f.request :json              # turns a Hash body into JSON
  f.adapter Faraday.default_adapter   # last: the piece that really sends it (Net::HTTP)
end
```

A middleware is a class with `initialize(app)` and `call(env)`. `@app.call(env)` passes the request on and returns the response. `response.on_complete { ... }` runs when the answer is ready.

`Kit::Timing` logs how long a call took. `Kit::RateCounter` counts the call in `Rails.cache`, one counter per UTC minute, before it passes the request on. Counting before sending means a call that fails or times out is still counted. The `rate_budget` check reads these counters. Failures arrive as `Faraday::TimeoutError` or `Faraday::ConnectionFailed`, and `Kit::ErrorMapping#call` turns them into `Kit::Unavailable`.

## Validating with JSON Schema

A JSON Schema is a document that says what shape a JSON value must have (required keys, types, patterns). `json_schemer` runs it: `JSONSchemer.schema(path).validate(body)` returns the list of errors. We load the schema files in `config/contracts/` once, at class-load time, into constants. Zod in TypeScript and pydantic in Python do the same job, with the schema written in code instead of in a file. The files come from the frozen contracts, byte for byte (`python script/contracts.py write`). See [04-our-app](04-our-app.md#the-contracts-and-their-schemas).

## Rake tasks

A rake task is a command you run with `bin/rails name`. Ours: `kit:ping`, `kit:refresh_now`, `kit:connect_from_env` (in `lib/tasks/kit.rake`) and `canary:run_all`, `canary:run[id]`, `canary:write_recurring` (in `lib/tasks/canary.rake`). `task ping: :environment` loads the Rails app first so the task can use our classes. `exit 1` ends it with a failure code, which a script can test. `abort("message")` prints and exits 1. `task :run, [ :id ] => :environment do |_task, args|` takes an argument, called as `bin/rails "canary:run[contract_drift]"`.

## Rake task guards

`kit:connect_from_env` spends a real refresh token, so it checks `Rails.env.development?` first and exits with a message in any other environment. It names every blank variable. `kit:refresh_now` prints fixed `key=value` lines and never a token, so a script can read them (`script/live_checks.sh refresh` does).

## What Active Support adds

Rails ships a library, Active Support, that adds methods to plain Ruby classes. You will think they are Ruby. They are not, so they only work inside a Rails process.

| Method | Meaning | Where used |
|---|---|---|
| `x.blank?`, `x.present?`, `x.presence` | empty or only spaces, `nil`, `false` | `Kit::OAuth.configured?`, `Evidence`, `Auth::KitController` |
| `24.hours`, `5.minutes`, `2.hours` | a duration | `Kit::TokenManager::REFRESH_WINDOW`, `Kit::RateCounter::KEEP_FOR` |
| `5.minutes.ago`, `n.hours.from_now` | a time relative to now | `Webhooks::Ingest`, specs |
| `Time.current` | now in the Rails zone | `Kit::TokenManager`, `RunCheckJob` |
| `list.index_by(&:id)` | a hash from key to item | `ProcessDeliveryJob` |
| `"A::B".constantize`, `safe_constantize` | class from a string | `Canary::Manifest` |
| `"Foo::Bar".demodulize`, `"foo_bar".camelize`, `"FooBar".underscore` | name conversion | `Canary::Checks::Base.check_id` |
| `delegate :a, to: :b` | forward methods | `Canary::Manifest` |
| `hash.stringify_keys`, `compact_blank` | | specs |
| `ActiveSupport::SecurityUtils.secure_compare` | constant time compare | admin, state, signature |

## Time travel in specs

`travel_to(time) { ... }` from `ActiveSupport::Testing::TimeHelpers` makes `Time.now` return a chosen time inside the block. The replay specs sign a delivery, then travel 300 and 301 seconds ahead to prove the window. `spec/support/time_helpers.rb` includes the helpers and calls `travel_back` after each example.

## Raw body or parsed params (Slice 1)

Normally Rails reads the body of a request for you. A JSON body becomes the `params` hash, and your action reads `params[:name]`. That is handy for a form. It is wrong for a webhook, because the signature is a hash of the exact bytes Kit sent. If you parse first and re-encode, the bytes change (spaces, key order, number formats) and the check fails. So `WebhooksController` reads `request.raw_post`, the untouched string, exactly once, and verifies that. Only after the signature is accepted does it call `JSON.parse` itself. In TypeScript terms it is the difference between `req.text()` and `req.json()`.

`wrap_parameters false` is the setting the contract names. It only stops Rails from copying parsed JSON under a key such as `webhook`. It does not stop the parsing. See the first surprise below.

## Skipping CSRF for one action

Rails protects every form-style POST with a hidden token (CSRF protection). Kit cannot send that token, because it is a server and not a browser with our page open. The webhook is protected by its signature instead. `skip_forgery_protection only: :create` in `WebhooksController` turns the token check off for that one action, and nothing else in the app. `WebhooksController` inherits `ActionController::Base`, which has the protection. It does not inherit `ActionController::API`, because an API controller has no protection at all, and then a test of "only this action is skipped" would pass for no reason. The test environment turns the protection off globally, so `spec/requests/csrf_spec.rb` turns it back on for each example.

## insert_all and unique indexes

A unique index is a rule inside the database: two rows may not have the same value in that column. `WebhookEvent.insert_all(rows, unique_by: :kit_event_id)` sends one `INSERT ... ON CONFLICT DO NOTHING` for all rows. A row whose `kit_event_id` already exists is skipped by the database, not by our code, so two requests at the same moment cannot both insert it. `returning: %w[kit_event_id]` asks SQLite (3.35 and newer) to give back only the rows it did insert. That is how we count `received` and `duplicates` without a second query. `insert_all` skips model validations and callbacks, which is fine here because the rows are simple and the schema decides what is allowed.

## Services and the board object

A *service object* is a plain Ruby class in `app/services/` that holds one piece of logic, so controllers stay thin and models stay about one table. `Board::Summary` is one: `Summary.build` reads the database, `Summary.new` takes plain values. Keeping the pure part separate lets a spec run it thousands of times in memory. In TypeScript you would call it a pure function or a view model.

Rule here: **models never name services** (`spec/architecture/boundaries_spec.rb` checks it), and only the places listed in that spec may write `Incident` or `CheckRun`.

## Helpers

A module in `app/helpers/` whose methods every template can call, for text formats such as dates. `BoardHelper` writes dates in UTC. A helper can be tested by itself with a helper spec, and `format("%.1f s", x)` is Ruby's `sprintf`.

## `render json:` and the format

`render json: hash` writes the hash as a JSON body. A route can fix the format: `defaults: { format: "html" }` keeps `/` as HTML even when a client sends `Accept: application/json`, and `format: false` stops Rails reading `.json` as a suffix, so `/incidents.json` is matched as one literal path.

## Cache-Control and ETag

`expires_in 0, public: true, must_revalidate: true` sends `Cache-Control: max-age=0, public, must-revalidate`: a cache may keep the page but must ask again each time. Rails adds an `ETag` (a fingerprint of the body). The browser repeats it in `If-None-Match`, and if the body is the same, Rails answers `304 Not Modified` with no body. Only the HTML page benefits: `/incidents.json` carries `generated_at`, which changes every second, so it practically never gets a 304. The page shows the date and not the clock time, so its bytes stay the same all day when nothing changes. Timestamps are written with `getutc.iso8601`, whole seconds and `Z`, because Rails' default JSON time has `.000` and the contract does not.

## Content Security Policy per controller

A CSP is a response header that tells the browser what the page may load. `content_security_policy do |policy| ... end` inside one controller sets it for that controller only. The board says `default-src 'none'` and then lists only its own stylesheet, images and fonts, so no script can run even if text were not escaped. We use no nonce and no session id because the page has no inline code at all. `/admin`, `/up` and the error pages keep Rails' defaults.

## allow_browser

`allow_browser versions: :modern` in `ApplicationController` answers an old browser with a 406 page. The board and the webhook controller skip it on purpose by inheriting from `ActionController::Base`, because a phone that is too old must still see the board, and Kit's server has a User-Agent of `Kit-Webhooks/2.0`, which is no browser at all.

## Asset pipeline, importmap and Hotwire

Propshaft serves files from `app/assets` with a fingerprint in the name. The one stylesheet uses CSS custom properties (`--ink`, `--paper`) for colours and a `prefers-color-scheme: dark` block for dark mode. There is no build step.

`config/importmap.rb` lists JavaScript modules for the browser without a bundler (like an HTML import map). `turbo-rails` and `stimulus-rails` are the Hotwire libraries that Rails installs: Turbo makes link clicks and forms fast without a page reload, and Stimulus attaches small controllers to HTML. They are in the Gemfile and `app/javascript/` holds the generated `hello_controller.js`, but no page of ours depends on them. The board has no JavaScript at all.

## The production image

`src/Dockerfile` builds the image. Thruster listens on port 80 inside the container and forwards to Puma. Test and development gems are left out (`BUNDLE_WITHOUT="development:test"`). `bin/docker-entrypoint` runs `db:prepare` before the server starts, so a fresh volume gets its SQLite files. The container runs as a user that is not root, with `cap_drop: [ALL]` in `deploy/compose.yaml`. **Docker Compose** is a file (`deploy/compose.yaml`) that describes the container, its environment, its volume and its health check. **Caddy** on the VPS ends HTTPS and forwards to the container's port 8003 (`deploy/Caddyfile`). **GitHub Actions** (`.github/workflows/ci.yml` and `deploy.yml`) run style, security and spec checks, then build and push the image. Everything about the server is in [deploy/README.md](../deploy/README.md), and the path is summarised in [04-our-app](04-our-app.md#the-deploy-path).

## RSpec

RSpec is the test framework. It reads like a spec sheet. `describe` groups, `context` is a sub-group, `it` is one example, `expect(x).to eq(y)` is a check, and `let(:name) { ... }` defines a value built on first use in each example (`let!` builds it before the example). Compare it with Jest (`describe`, `it`, `expect`), pytest fixtures (`let`), or JUnit (`@Test`).

```ruby
# a tiny spec, in the style of spec/models/incident_spec.rb
RSpec.describe Incident do
  let(:incident) { described_class.new(check_id: "x", title: "t", opened_at: Time.current, last_failed_at: Time.current) }

  it "is open until closed_at is set" do
    expect(incident.state).to eq("open")
  end
end
```

`described_class` is the class named in `describe`. Run one file or one example with `bash rd bundle exec rspec spec/models/incident_spec.rb` or `...:12` (the line).

Hooks:

- `before { ... }` runs before each example in its group. `after` and `around do |example| ... example.run ... end` do the rest. `spec/support/kit_oauth.rb` uses `around` to set fake environment variables for one example.
- `shared_context "fake kit env"` is a bundle of hooks and helpers that groups pull in with `include_context "fake kit env"`.
- Tags: `it "...", :property do` marks an example. `config.filter_run_excluding :live` in `spec_helper.rb` skips examples tagged `:live`. The build gate runs `--tag ~live` for everything else and `--tag property` for the property specs.
- Types: `type: :request` sends a request through the whole stack. `type: :helper` and `type: :model` pull in the matching Rails helpers. The type is also guessed from the folder only when `infer_spec_type_from_file_location!` is on, which it is not here, so we write it.

**Test doubles.** `allow(Canary::Manifest).to receive(:check).and_return(x)` replaces a method for one example. `stub_const("SpecChecks::Subject", klass)` swaps a constant. `verify_partial_doubles = true` (in `spec_helper.rb`) makes RSpec refuse to stub a method that does not exist. This repo prefers a real object with a fake dependency (a client handed in by keyword) over doubles.

**Property-style specs.** A property spec checks a rule over many generated cases instead of a few chosen ones. Ours use 200 or more cases made with `Random.new(1)` passed in by hand, so a failure repeats, and they compare each case with a separately written oracle. Look at `spec/canary/incident_recorder_spec.rb`, `spec/services/board/summary_spec.rb`, `spec/lib/evidence_spec.rb` and the refresh-window property in `spec/services/kit/token_manager_spec.rb`. They are tagged `:property`. Hypothesis (Python) and fast-check (TypeScript) are the well-known tools for this idea. We do it by hand with a seeded generator.

How we write specs here:

- **Red first.** Write the spec, run it, see it fail for the reason you expect, then write the smallest code that passes it.
- **Real data.** Specs read Kit's real answers from `fixtures/external/kit/` through `spec/support/fixtures.rb`. They never invent a Kit response. Where a spec needs a token it uses a short fake string and `kit_oauth_body`, because every token in the real fixtures is the same redacted placeholder.
- **WebMock** blocks all real network calls in specs. `stub_request(:get, url).to_return(status: 401, body: ...)` plays Kit's part. `to_return { |request| ... }` with a block can compute an answer, and `stub_token_url` in `spec/support/kit_oauth.rb` uses it to hand out a queue of answers. The code under test is the real code. Only the network is stubbed.
- **Request specs** (`type: :request`) go through routing, controller and view, like a browser would.
- **Architecture specs** read our source as text to enforce layering. `spec/architecture/boundaries_spec.rb` proves that nothing outside `app/lib/kit/` names `api.kit.com` or Faraday. `privacy_spec.rb` proves no table has a column that can hold an email, a name or a payload.
- **`fail_if_no_examples`** makes a run that selects zero examples fail, so a mistyped path cannot pass as green.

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
- **Zeitwerk and `OAuth` (Slice 2).** A file `oauth.rb` is expected to define `Oauth`. Our class is `OAuth`, so `config/initializers/inflections.rb` registers the exception. Without it the app fails to boot in production.
- **`Thread.handle_interrupt` does not hold across SQL (Slice 2).** Rails turns async exceptions back on around every SQL call, so a "mask" on the caller thread cannot protect a token refresh from a `Timeout`. A detached thread does. [E1: found while building Slice 2, recorded in the comment above `refresh_cycle`.]
- **A CSRF check ahead of the password check gives the wrong answer.** Rails adds the CSRF check first, so a stranger with no password got 422, not 401. `Admin::BaseController` skips the check and adds it back after `authenticate`. [E1: AC-052 failed once and passed after the fix, `.aeom/evidence/eval-AC-052-rerun-20261130T0855Z.md`.]
- **`filter_parameters` with a bare `:state` would also hide a column called `state`.** The anchored regex `/\Astate\z/` hides only a parameter with exactly that name. See the initializer's comment.
- **Rails 8 SQLite defaults to WAL.** You will see `-wal` and `-shm` files next to each database file. They are normal.
