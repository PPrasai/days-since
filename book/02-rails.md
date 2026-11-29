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

## The production image

`src/Dockerfile` builds the image. Thruster listens on port 80 inside the container and forwards to Puma. Test and development gems are left out (`BUNDLE_WITHOUT="development:test"`). `bin/docker-entrypoint` runs `db:prepare` before the server starts, so a fresh volume gets its SQLite files. Everything about the server is in [deploy/README.md](../deploy/README.md).

## Surprises so far (Rails)

- **Stale pid file.** After a container is killed, `src/tmp/pids/server.pid` stays behind. In a fresh container pid 1 is always alive, so Rails thinks a server is already running and refuses to start. `script/init.sh` now deletes the file first.
- **Dev queue database.** See above. [E1: the init.sh trial on 2026-11-29 crashed Puma without it.]
- **Two spec runs, one test database.** The edit hook runs rspec while you run it by hand, and both used the same SQLite file, so one run failed with "table already exists". `rd` now sets `TEST_DATABASE=/tmp/test.sqlite3`, a file inside each container, and `config/database.yml` reads it. The schema loads itself there, so nothing else changed for you.
- **A build behind a TLS-inspecting proxy.** `bundle install` inside `docker build` fails on the certificate. The Dockerfile accepts an optional build secret with one extra root certificate, used only for that step.
- **A job class added while the server runs is not seen.** Solid Queue's worker is forked when Puma boots, so a brand new job class made afterwards ends in `Job class could not be resolved`. Restart the container after adding a job. [E1: seen while probing the queue on 2026-11-29.]
