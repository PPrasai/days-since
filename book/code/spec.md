# spec/

The RSpec tests. See the [Rails chapter](../02-rails.md) for how RSpec works.

### src/spec/architecture/boundaries_spec.rb
<!-- sha: 89a680237d4d -->

The layering rules from AS section 3 and the "must not" list in SPEC section 6, as a test. It reads files as plain text on purpose, so the check does not depend on the code it guards. This covers invariant I-09.

```ruby
require "rails_helper"
require "tmpdir"
require "fileutils"

# AS section 3 (layering) and SPEC section 6: the rules that keep outside services behind their own folders.
# Each rule is a pattern plus the places allowed to use it. The scan is a plain text search, on purpose:
# it must not depend on the code it is guarding.
RSpec.describe "Architecture boundaries" do
```

Loads Rails plus `tmpdir` and `fileutils`, which the self-test uses. The comment explains the idea: each rule is a pattern plus the places that may use it.

```ruby
  let(:kit_only) do
    {
      "api.kit.com" => /api\.kit\.com/,
      "Faraday" => /Faraday/,
      "X-Kit-Api-Key" => /X-Kit-Api-Key/i
    }
  end
```

The three Kit-only patterns, as a `let` so they are not a global constant, in a hash from a label to a regular expression: `api.kit.com`, `Faraday` and `X-Kit-Api-Key` (in any letter case).

```ruby
  # Returns "path: rule" strings for every app/ file that names a Kit-only thing outside app/lib/kit/ (I-09),
  # or api.github.com outside Agent::Notify.
  def violations_under(app_dir)
    found = []
    Dir.glob(File.join(app_dir, "**", "*")).select { |path| File.file?(path) }.each do |path|
      relative = path.delete_prefix("#{app_dir}/")
      text = File.read(path, encoding: "UTF-8", invalid: :replace, undef: :replace)
      unless relative.start_with?("lib/kit/") || relative == "lib/kit.rb"
        kit_only.each { |label, pattern| found << "app/#{relative}: names #{label}" if text.match?(pattern) }
      end
      unless relative.match?(%r{(\A|/)agent/notify\.rb\z})
        found << "app/#{relative}: names api.github.com" if text.include?("api.github.com")
      end
    end
    found
  end
```

`violations_under` walks every file below a folder and reads it as text. A file under `lib/kit/` (or `lib/kit.rb`) may use the Kit patterns. Any other file that does is reported as `path: names X`. A file other than `agent/notify.rb` that names `api.github.com` is reported too. It returns the list of reports.

```ruby
  it "keeps api.kit.com, Faraday and X-Kit-Api-Key inside app/lib/kit/ (CON-001 I-09)" do
    expect(violations_under(Rails.root.join("app").to_s)).to eq([])
  end
```

The real check: scanning the real `app/` folder must return an empty list.

```ruby
  it "notices a violation (the check itself works)" do
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "controllers"))
      FileUtils.mkdir_p(File.join(dir, "lib/kit"))
      File.write(File.join(dir, "controllers/bad_controller.rb"), "Faraday.get('https://api.kit.com/v4/account')\n")
      File.write(File.join(dir, "controllers/bad_header.rb"), "headers['x-kit-api-key'] = 'k'\n")
      File.write(File.join(dir, "controllers/bad_github.rb"), "url = 'https://api.github.com/repos'\n")
      File.write(File.join(dir, "lib/kit/fine.rb"), "Faraday.get('https://api.kit.com/v4/account')\n")

      expect(violations_under(dir)).to contain_exactly(
        "app/controllers/bad_controller.rb: names api.kit.com",
        "app/controllers/bad_controller.rb: names Faraday",
        "app/controllers/bad_header.rb: names X-Kit-Api-Key",
        "app/controllers/bad_github.rb: names api.github.com"
      )
    end
  end
```

A check that can never fail proves nothing. So this example builds a temporary folder with three bad files and one fine file under `lib/kit/`, and expects exactly the four right reports. The fine file must not be reported.

```ruby
  it "has no LLM provider or key anywhere under src/ (SPEC section 6)" do
    skipped_dirs = %w[log tmp storage vendor node_modules]
    self_path = "spec/architecture/boundaries_spec.rb"
    pattern = /anthropic|openai|ANTHROPIC_API_KEY/i
    top = Dir.children(Rails.root).reject { |name| skipped_dirs.include?(name) }
    files = top.flat_map { |name| Dir.glob(Rails.root.join(name, "**", "*").to_s, File::FNM_DOTMATCH).push(Rails.root.join(name).to_s) }

    hits = files.select { |path| File.file?(path) }
      .map { |path| path.delete_prefix("#{Rails.root}/") }
      .reject { |relative| relative == self_path || relative.start_with?("public/assets/") }
      .select { |relative| File.read(Rails.root.join(relative), encoding: "BINARY").match?(pattern) }

    expect(hits).to eq([])
  end
end
```

The rule that no LLM provider or key appears anywhere under `src/` (the owner decided the app has no LLM key). It scans every file except logs, temp files, storage, vendored code and this spec itself (which has to contain the words) for `anthropic`, `openai` or `ANTHROPIC_API_KEY`.

### src/spec/config/queue_spec.rb
<!-- sha: c6819f751d1c -->

Specs for the development queue setup from SPEC section 5.4, and for the Puma plugin condition. See [Solid Queue](../02-rails.md#solid-queue-and-the-dev-queue-database).

```ruby
require "rails_helper"
require "open3"
require "json"

# SPEC section 5.4: Solid Queue runs inside Puma in development, on its own SQLite file, so jobs work under init.sh.
RSpec.describe "Development queue setup" do
  it "gives development its own queue database with the queue migrations path" do
    queue = ActiveRecord::Base.configurations.configs_for(env_name: "development", name: "queue")

    expect(queue).not_to be_nil
    expect(queue.database).to eq("storage/development_queue.sqlite3")
    expect(queue.migrations_paths).to eq("db/queue_migrate")
  end
```

Loads Rails, `open3` (to run a command and capture its output) and `json`. The first example asks Active Record for the development `queue` database settings: it must exist, with the right file name and migrations path.

```ruby
  it "uses the Solid Queue adapter and its queue database in development" do
    code = "puts({ adapter: Rails.application.config.active_job.queue_adapter, connects_to: Rails.application.config.solid_queue.connects_to }.to_json)"
    out, err, status = Open3.capture3({ "RAILS_ENV" => "development" }, "bin/rails", "runner", code, chdir: Rails.root.to_s)

    expect(status).to be_success, err
    settings = JSON.parse(out.lines.last)
    expect(settings["adapter"]).to eq("solid_queue")
    expect(settings["connects_to"]).to eq({ "database" => { "writing" => "queue" } })
  end
```

The second example starts a real `bin/rails runner` in development mode, because the spec itself runs in test mode and cannot see development settings. The runner prints the adapter and the `connects_to` setting as JSON. We check that they are `solid_queue` and the `queue` database. `capture3` gives the output, the error output and the exit status.

```ruby
  it "uses the :test adapter under test, so specs never run a real queue" do
    expect(Rails.application.config.active_job.queue_adapter).to eq(:test)
  end
```

Under test, the adapter is `:test`, so specs never run a real queue.

```ruby
  describe "config/puma.rb plugin condition" do
    # Records the DSL calls puma.rb makes, so we run the real file without starting Puma.
    let(:recorder_class) do
      Class.new do
        attr_reader :calls

        def initialize = @calls = []

        def method_missing(name, *args) = @calls << [ name, *args ]

        def respond_to_missing?(*) = true
      end
    end

    def plugins_for(env)
      saved = ENV.to_h.slice("RAILS_ENV", "SOLID_QUEUE_IN_PUMA")
      %w[RAILS_ENV SOLID_QUEUE_IN_PUMA].each { |key| ENV.delete(key) }
      env.each { |key, value| ENV[key] = value }
      recorder = recorder_class.new
      recorder.instance_eval(Rails.root.join("config/puma.rb").read, "config/puma.rb")
      recorder.calls.select { |name, *| name == :plugin }.map { |_, plugin| plugin }
    ensure
      %w[RAILS_ENV SOLID_QUEUE_IN_PUMA].each { |key| ENV.delete(key) }
      saved.each { |key, value| ENV[key] = value }
    end
```

`recorder_class` (a `let`, so it exists only inside these examples) builds a tiny class that records every method called on it. `method_missing` catches any call and stores it. We run the real `config/puma.rb` text through `instance_eval` on a recorder, so no Puma starts, and then look at which `plugin` calls were made. `plugins_for` sets `RAILS_ENV` and `SOLID_QUEUE_IN_PUMA` first, and in `ensure` puts the old values back, so one example cannot leak into the next.

```ruby
    it "loads the solid_queue plugin in development without any flag" do
      expect(plugins_for("RAILS_ENV" => "development")).to include(:solid_queue)
    end

    it "loads the solid_queue plugin when RAILS_ENV is not set at all (the Rails default is development)" do
      expect(plugins_for({})).to include(:solid_queue)
    end

    it "loads the solid_queue plugin in production when SOLID_QUEUE_IN_PUMA is set" do
      expect(plugins_for("RAILS_ENV" => "production", "SOLID_QUEUE_IN_PUMA" => "1")).to include(:solid_queue)
    end

    it "does not load it in production when the flag is anything but 1" do
      expect(plugins_for("RAILS_ENV" => "production", "SOLID_QUEUE_IN_PUMA" => "0")).not_to include(:solid_queue)
      expect(plugins_for("RAILS_ENV" => "production", "SOLID_QUEUE_IN_PUMA" => "")).not_to include(:solid_queue)
    end

    it "does not load it in production without the flag" do
      expect(plugins_for("RAILS_ENV" => "production")).not_to include(:solid_queue)
    end
  end
end
```

Five examples cover the condition: development without the flag loads the plugin; no `RAILS_ENV` at all (the Rails default) loads it; production with the flag set to `1` loads it; production with the flag set to `0` or to an empty string does not; production without the flag does not.

### src/spec/lib/kit/client_spec.rb
<!-- sha: bc77707d56fa -->

The spec for `Kit::Client#account`. It covers every row of the CON-001 section 2.1 error table that the account call can meet (invariants I-03 and I-04). It uses WebMock to stub the network, with response bodies taken from the real captures. See [WebMock](../02-rails.md#rspec).

```ruby
require "rails_helper"

# CON-001 section 1.1 (the request) and section 2.1 (the error mapping), for the one method Slice 0 needs.
RSpec.describe Kit::Client do
  let(:token) { "tok_SPEC_ONLY_not_a_real_token" }
  let(:client) { described_class.new(access_token: token) }
  let(:url) { "https://api.kit.com/v4/account" }
```

Loads Rails. The comment says what the spec checks. `let` defines a value that is built when first used: a fake token that only exists in specs, a client built from it, and the URL.

```ruby
  describe "#account" do
    it "sends GET /v4/account with the Bearer token and returns the real body" do
      stub = stub_request(:get, url)
        .with(headers: { "Authorization" => "Bearer #{token}", "Accept" => "application/json" })
        .to_return(status: 200, body: kit_body("account_get").to_json, headers: { "Content-Type" => "application/json" })

      account = client.account

      expect(stub).to have_been_requested.once
      expect(account.dig("account", "id")).to eq(kit_body("account_get").dig("account", "id"))
      expect(client.last_status).to eq(200)
    end
```

`describe "#account"` groups the examples for that method. This first example stubs `GET /v4/account` and demands that the request has the Bearer header and `Accept` header. It returns the real `account_get` body and checks that the client gives back the real account id, that the request happened exactly once, and that `last_status` is 200.

```ruby
    it "logs every call through Kit::Timing: method, path, status, duration, and no token" do
      log = StringIO.new
      logged_client = described_class.new(access_token: token, logger: Logger.new(log))
      stub_request(:get, url).to_return(status: 200, body: kit_body("account_get").to_json)

      logged_client.account

      expect(log.string).to include("kit GET /v4/account status=200")
      expect(log.string).to match(/duration_ms=\d+(\.\d+)?/)
      expect(log.string).not_to include(token)
      expect(log.string).not_to include("Authorization")
    end
```

Builds a client with its own logger, makes a call, and reads the log back. The line must say `kit GET /v4/account status=200`, have a `duration_ms=` number, and contain neither the token nor `Authorization`. This proves the client really has `Kit::Timing` in its chain: take `f.use Kit::Timing` out of `client.rb` and the example fails.

```ruby
    it "raises Kit::Unavailable for any other Faraday failure, such as an SSL error" do
      stub_request(:get, url).to_raise(Faraday::SSLError.new("certificate verify failed"))
      expect { client.account }.to raise_error(Kit::Unavailable, /SSLError/)
    end
```

A `Faraday::SSLError` (a bad certificate) is not a timeout or a refused connection, but it still raises `Unavailable`, with the error class in the message.

```ruby
    it "never puts the token in an error message, for any failure" do
      cases = {
        401 => { body: { errors: [ "bad" ] }.to_json }, 403 => { body: "{}" }, 422 => { body: { errors: [ "x" ] }.to_json },
        429 => { body: "" }, 500 => { body: "" }, 200 => { body: "<html>" }
      }
      cases.each do |status, response|
        stub_request(:get, url).to_return(status: status, **response)
        expect { client.account }.to raise_error(Kit::Error) { |e| expect(e.message).not_to include(token) }
      end
      stub_request(:get, url).to_raise(Faraday::SSLError.new("boom"))
      expect { client.account }.to raise_error(Kit::Error) { |e| expect(e.message).not_to include(token) }
    end
```

Runs the call against a 401, 403, 422, 429, 500, a 200 with an HTML body and an SSL error. Each raises a `Kit::Error`, and none of the messages contains the token.

```ruby
    it "clamps retry_after to 1..3600 seconds" do
      { "0" => 1, "-5" => 1, "99999" => 3600, "30" => 30 }.each do |header, expected|
        stub_request(:get, url).to_return(status: 429, body: "", headers: { "Retry-After" => header })
        expect { client.account }.to raise_error(Kit::RateLimited) { |e| expect(e.retry_after).to eq(expected) }
      end
    end
```

A `Retry-After` of 0 or -5 becomes 1, 99999 becomes 3600, and 30 stays 30.

```ruby
    it "uses an open timeout of 5 s and a read timeout of 10 s" do
      expect(client.connection.options.open_timeout).to eq(5)
      expect(client.connection.options.read_timeout).to eq(10)
    end
```

Checks the timeouts on the real Faraday connection: 5 seconds to connect, 10 seconds to read.

```ruby
    it "raises Kit::Unauthorized on 401 with Kit's message" do
      stub_request(:get, url).to_return(status: 401, body: kit_body("account_get.401").to_json)
      expect { client.account }.to raise_error(Kit::Unauthorized, /The API key is invalid/) { |e| expect(e.status).to eq(401) }
    end
```

A 401 with the real error body raises `Kit::Unauthorized`, with Kit's message and status 401.

```ruby
    it "raises Kit::Unprocessable on 422 with the messages joined by '; '" do
      stub_request(:get, url).to_return(status: 422, body: { errors: [ "one", "two" ] }.to_json)
      expect { client.account }.to raise_error(Kit::Unprocessable, "one; two")
    end
```

A 422 raises `Kit::Unprocessable`, and the two messages are joined with a semicolon.

```ruby
    it "raises Kit::RateLimited on 429 with retry_after from the header" do
      stub_request(:get, url).to_return(status: 429, body: "", headers: { "Retry-After" => "17" })
      expect { client.account }.to raise_error(Kit::RateLimited) { |e| expect(e.retry_after).to eq(17) }
    end
```

A 429 with `Retry-After: 17` gives a `RateLimited` error that says to wait 17 seconds.

```ruby
    it "uses 60 s as retry_after on 429 without the header (status only, body never read)" do
      stub_request(:get, url).to_return(status: 429, body: "<html>not json</html>")
      expect { client.account }.to raise_error(Kit::RateLimited) { |e| expect(e.retry_after).to eq(60) }
    end
```

A 429 with no header and an HTML body gives 60. This also proves the client never reads a 429 body.

```ruby
    it "raises Kit::Unavailable on 5xx" do
      [ 500, 502, 503 ].each do |status|
        stub_request(:get, url).to_return(status: status, body: "")
        expect { client.account }.to raise_error(Kit::Unavailable, /#{status}/)
      end
    end
```

A 500, 502 and 503 each raise `Unavailable`.

```ruby
    it "raises Kit::Unavailable on an open timeout and on a read timeout" do
      [ Net::OpenTimeout, Net::ReadTimeout ].each do |timeout|
        stub_request(:get, url).to_raise(timeout)
        expect { client.account }.to raise_error(Kit::Unavailable)
      end
    end
```

Both an open timeout and a read timeout raise `Unavailable`.

```ruby
    it "raises Kit::Unavailable when the connection fails" do
      stub_request(:get, url).to_raise(Faraday::ConnectionFailed.new("refused"))
      expect { client.account }.to raise_error(Kit::Unavailable)
    end
```

A refused connection raises `Unavailable` too.

```ruby
    it "raises plain Kit::Error for a status the contract does not list (403, 404), never ShapeDrift" do
      stub_request(:get, url).to_return(status: 403, body: { errors: [ "forbidden" ] }.to_json)
      expect { client.account }.to raise_error(Kit::Error) { |e|
        expect(e.class).to eq(Kit::Error)
        expect(e.status).to eq(403)
        expect(e.message).to include("403")
      }
    end
```

A 403 is not in the contract, so it raises the plain parent `Kit::Error` with its status, and never `ShapeDrift`. The check `e.class` equals `Kit::Error` makes sure it is not a subclass.

```ruby
    it "raises Kit::ShapeDrift with the failing paths when a 200 body misses a listed field" do
      drifted = kit_body("account_get").deep_dup
      drifted["account"].delete("plan_type")
      stub_request(:get, url).to_return(status: 200, body: drifted.to_json)

      expect { client.account }.to raise_error(Kit::ShapeDrift) { |e|
        expect(e.paths).to include("/account")
        expect(e.message).to include("/account")
      }
    end
```

Takes the real body, deletes `plan_type` from it, and returns it with a 200. The client must raise `ShapeDrift` and name `/account` as the path that failed. `deep_dup` copies the hash so the original is not changed.

```ruby
    it "raises Kit::ShapeDrift when the 200 body is not JSON" do
      stub_request(:get, url).to_return(status: 200, body: "<html>maintenance</html>")
      expect { client.account }.to raise_error(Kit::ShapeDrift)
    end
```

An HTML page with a 200 is also drift.

```ruby
    it "accepts new fields Kit adds (schemas are lower bounds)" do
      richer = kit_body("account_get").deep_dup
      richer["account"]["brand_new_field"] = 1
      stub_request(:get, url).to_return(status: 200, body: richer.to_json)
      expect { client.account }.not_to raise_error
    end
  end
end
```

Adds a field Kit never sent. This must not raise: schemas are lower bounds, so only a missing or retyped field is drift.

### src/spec/lib/kit/timing_spec.rb
<!-- sha: 608840429b3a -->

The spec for `Kit::Timing` (invariant I-10: a log line has method, path, status and duration, and never a token). It builds a real Faraday connection with our middleware and a `StringIO` as the log, so it can read back exactly what was written.

```ruby
require "rails_helper"

# CON-001 invariant I-10: a Kit call log has method, path, status and duration, and never a token.
RSpec.describe Kit::Timing do
  let(:token) { "tok_SPEC_ONLY_do_not_log_me" }
  let(:log) { StringIO.new }
  let(:logger) { Logger.new(log) }

  def build_connection
    Faraday.new(url: "https://api.kit.com", headers: { "Authorization" => "Bearer #{token}" }) do |f|
      f.use described_class, logger: logger
      f.adapter :net_http
    end
  end
```

`let(:log)` is an in-memory string that the logger writes to. `build_connection` makes a Faraday connection that sends an `Authorization` header with the fake token, uses `Kit::Timing`, and talks through the normal HTTP adapter (WebMock catches it).

```ruby
  it "logs method, path, status and duration_ms for a successful call" do
    stub_request(:get, "https://api.kit.com/v4/account?secret_looking=1").to_return(status: 200, body: "{}")
    build_connection.get("/v4/account?secret_looking=1")

    line = log.string
    expect(line).to include("GET", "/v4/account", "status=200")
    expect(line).to match(/duration_ms=\d+(\.\d+)?/)
  end
```

A call with a query string. The log must contain `GET`, the path, `status=200` and a `duration_ms=` number (a regular expression checks the number).

```ruby
  it "never writes the token, the Authorization header or the query string" do
    stub_request(:get, "https://api.kit.com/v4/account?secret_looking=1").to_return(status: 200, body: "{}")
    build_connection.get("/v4/account?secret_looking=1")

    expect(log.string).not_to include(token)
    expect(log.string).not_to include("Authorization")
    expect(log.string).not_to include("secret_looking")
  end
```

The log must not contain the token, the word `Authorization` or the query string. This is the privacy rule, tested directly.

```ruby
  it "logs the failure class when the call raises, and lets the error through" do
    stub_request(:get, "https://api.kit.com/v4/account").to_raise(Net::ReadTimeout)
    expect { build_connection.get("/v4/account") }.to raise_error(Faraday::TimeoutError)

    expect(log.string).to include("GET", "/v4/account", "status=error", "TimeoutError")
    expect(log.string).not_to include(token)
  end
```

When the call raises a read timeout, the error still reaches the caller, and the log says `status=error` with the error class. The token is again absent.

```ruby
  it "logs a 4xx the same way as a 2xx" do
    stub_request(:get, "https://api.kit.com/v4/account").to_return(status: 401, body: "{}")
    build_connection.get("/v4/account")
    expect(log.string).to include("status=401")
  end
end
```

A 401 is logged like any other response, with `status=401`.

### src/spec/rails_helper.rb
<!-- sha: 3e87049174a1 -->

The setup file every Rails spec loads. The RSpec generator made it, and we changed two lines. See [RSpec](../02-rails.md#rspec).

```ruby
# This file is copied to spec/ when you run 'rails generate rspec:install'
require 'spec_helper'
ENV['RAILS_ENV'] ||= 'test'
require_relative '../config/environment'
# Prevent database truncation if the environment is production
abort("The Rails environment is running in production mode!") if Rails.env.production?
# Uncomment the line below in case you have `--require rails_helper` in the `.rspec` file
# that will avoid rails generators crashing because migrations haven't been run yet
# return unless Rails.env.test?
require 'rspec/rails'
```

The first lines load RSpec's settings, set `RAILS_ENV` to `test` when it is not set, load the Rails app, and refuse to run if the app is in production, so a test can never wipe real data.

```ruby
# Add additional requires below this line. Rails is not loaded until this point!
require 'webmock/rspec'
```

**Our change.** Loads WebMock. From here on, any real network call from a spec fails, unless a test stubs it. That keeps specs from talking to Kit by accident.

```ruby
# Requires supporting ruby files with custom matchers and macros, etc, in
```

Rails' comment about `spec/support`.

```ruby
# spec/support/ and its subdirectories. Files matching `spec/**/*_spec.rb` are
# run as spec files by default. This means that files in spec/support that end
# in _spec.rb will both be required and run as specs, causing the specs to be
# run twice. It is recommended that you do not name files matching this glob to
# end with _spec.rb. You can configure this pattern with the --pattern
# option on the command line or in ~/.rspec, .rspec or `.rspec-local`.
#
# The following line is provided for convenience purposes. It has the downside
# of increasing the boot-up time by auto-requiring all files in the support
# directory. Alternatively, in the individual `*_spec.rb` files, manually
# require only the support files necessary.
#
Rails.root.glob('spec/support/**/*.rb').sort_by(&:to_s).each { |f| require f }
```

**Our change.** The line was commented out. It now loads every file in `spec/support/`, which is how `FixtureHelpers` becomes available.

```ruby
# Ensures that the test database schema matches the current schema file.
# If there are pending migrations it will invoke `db:test:prepare` to
# recreate the test database by loading the schema.
# If you are not using ActiveRecord, you can remove these lines.
begin
  ActiveRecord::Migration.maintain_test_schema!
rescue ActiveRecord::PendingMigrationError => e
  abort e.to_s.strip
end
```

Makes sure the test database matches the schema, and stops with a message if a migration is pending.

```ruby
RSpec.configure do |config|
  # Remove this line if you're not using ActiveRecord or ActiveRecord fixtures
  config.fixture_paths = [
    Rails.root.join('spec/fixtures')
  ]

  # If you're not using ActiveRecord, or you'd prefer not to run each of your
  # examples within a transaction, remove the following line or assign false
  # instead of true.
  config.use_transactional_fixtures = true

  # You can uncomment this line to turn off ActiveRecord support entirely.
  # config.use_active_record = false

  # RSpec Rails uses metadata to mix in different behaviours to your tests,
  # for example enabling you to call `get` and `post` in request specs. e.g.:
  #
  #     RSpec.describe UsersController, type: :request do
  #       # ...
  #     end
  #
  # The different available types are documented in the features, such as in
  # https://rspec.info/features/8-0/rspec-rails
  #
  # You can also infer these behaviours automatically by location, e.g.
  # /spec/models would pull in the same behaviour as `type: :model` but this
  # behaviour is considered legacy and will be removed in a future version.
  #
  # To enable this behaviour uncomment the line below.
  # config.infer_spec_type_from_file_location!

  # Filter lines from Rails gems in backtraces.
  config.filter_rails_from_backtrace!
  # arbitrary gems may also be filtered via:
  # config.filter_gems_from_backtrace("gem name")
end
```

RSpec settings: where fixtures live, whether each example runs inside a database transaction that is rolled back, and a cleaner backtrace. The remaining lines are comments.

### src/spec/requests/board_spec.rb
<!-- sha: ca9fc419f4dc -->

A *request spec*: it sends a real request through the whole Rails stack, as a browser would, and checks the answer. It covers the coming-soon page and the health check.

```ruby
require "rails_helper"
```

Loads the Rails test setup.

```ruby
RSpec.describe "Coming-soon page", type: :request do
  it "answers GET / with 200, the title and the footer" do
    get "/"
    expect(response).to have_http_status(:ok)
    expect(response.body).to include('<html lang="en"')
    expect(response.body).to include("<title>Days Since</title>")
    expect(response.body).to include("Days since Kit surprised us")
    expect(response.body).to include("independent, not made by Kit")
  end
```

`describe` names the group; `type: :request` tells rspec-rails to give us `get` and `response`. `it` is one example. The first checks `GET /` returns 200 and the page has `<html lang="en">`, the title, the sign wording and the footer text that the contract demands.

```ruby
  it "answers GET /up with 200" do
    get "/up"
    expect(response).to have_http_status(:ok)
  end
end
```

The second checks `GET /up` returns 200. That is the address the deploy script and the live check use.

### src/spec/spec_helper.rb
<!-- sha: 734a8f544fc8 -->

RSpec's own settings file, as generated. It sets how `expect` and mocks behave. Most of its options are commented out. We have not changed it.

### src/spec/support/fixtures.rb
<!-- sha: d645d5205dba -->

A helper that reads the real Kit captures from `fixtures/external/kit/`. Those files are locked: we never edit them, and specs never invent a Kit response. A module of methods can be added to every spec with `config.include`. See [fixtures](../03-kit.md#the-real-captures-we-test-against).

```ruby
# Reads the real Kit captures from fixtures/external/kit/ (locked; never edit them).
```

The comment explains where the folder is looked for, in this order: the `FIXTURES_DIR` variable (CI sets it), `/fixtures` (the folder `./rd` mounts into Docker) and `../fixtures` relative to `src/` (a plain checkout).

```ruby
# Where the folder is: FIXTURES_DIR, else /fixtures (the Docker mount), else ../fixtures from src/.
module FixtureHelpers
  def fixtures_dir
    candidates = [ ENV["FIXTURES_DIR"], "/fixtures", Rails.root.join("../fixtures").to_s ].compact_blank
    dir = candidates.find { |path| File.directory?(File.join(path, "external", "kit")) }
    dir or raise "No fixtures folder found. Tried: #{candidates.join(', ')}"
  end
```

`fixtures_dir` lists the candidates, drops empty ones with `compact_blank`, and picks the first that has `external/kit` inside. `dir or raise "..."` returns `dir` when it is set and raises a clear error that lists what was tried when it is not.

```ruby
  # The whole capture: { "_capture" => {...}, "body" => {...} }
  def kit_fixture(name)
    JSON.parse(File.read(File.join(fixtures_dir, "external", "kit", "#{name}.json")))
  end
```

`kit_fixture(name)` reads one JSON file and parses it. A capture has a `_capture` part (when and how it was captured) and a `body` part (what Kit sent).

```ruby
  # Just the response body Kit sent.
  def kit_body(name)
    kit_fixture(name).fetch("body")
  end
end
```

`kit_body(name)` gives only the `body`. `fetch("body")` raises if it is missing, where `["body"]` would quietly give `nil`.

```ruby
RSpec.configure { |config| config.include FixtureHelpers }
```

Adds these methods to every spec file.

### src/spec/tasks/kit_ping_spec.rb
<!-- sha: b7e326d40c1e -->

The spec for `bin/rails kit:ping`. The client is replaced by a stand-in here, because the spec is about what the task prints, not about Kit. Most examples use that stand-in; the one about the token also runs the real client against WebMock. The real call is checked by running the task by hand.

```ruby
require "rails_helper"
require "rake"

# `bin/rails kit:ping` makes one real GET /v4/account. Here the client is stubbed, so we test only the output.
RSpec.describe "kit:ping" do
  let(:token) { "tok_SPEC_ONLY_must_never_be_printed" }
  let(:task) { Rake::Task["kit:ping"] }
  let(:account_id) { kit_body("account_get").dig("account", "id") }

  before(:all) do
    Rails.application.load_tasks unless Rake::Task.task_defined?("kit:ping")
  end

  before do
    task.reenable
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with("KIT_TEST_ACCESS_TOKEN").and_return(token)
  end
```

Loads Rails and Rake. `let` values: a fake token that must never be printed, the task object, and the account id from the real capture. `before(:all)` loads the app's rake tasks once. The plain `before` allows the task to run again (`reenable`) and fakes `KIT_TEST_ACCESS_TOKEN` in the environment.

```ruby
  # Runs the task and returns [what it printed, its exit status (nil when it did not exit)].
  def run_task
    output = StringIO.new
    original = $stdout
    $stdout = output
    status = nil
    begin
      task.invoke
    rescue SystemExit => e
      status = e.status
    ensure
      $stdout = original
    end
    [ output.string, status ]
  end
```

A helper that runs the task with standard output swapped for a string, catches `SystemExit` (what `exit 1` raises) and returns both what was printed and the exit status. It always puts standard output back in the `ensure` part.

```ruby
  it "prints the HTTP status and the account id" do
    client = instance_double(Kit::Client, account: kit_body("account_get"), last_status: 200)
    expect(Kit::Client).to receive(:new).with(hash_including(access_token: token)).and_return(client)

    out, status = run_task
    expect(out).to eq("kit:ping GET /v4/account: HTTP 200, account id #{account_id}\n")
    expect(status).to be_nil
  end
```

With a stand-in client that returns the real account body and status 200, the task must print exactly one line with the status and the real account id, and must not exit.

```ruby
  it "never prints the token" do
    client = instance_double(Kit::Client, account: kit_body("account_get"), last_status: 200)
    allow(Kit::Client).to receive(:new).and_return(client)
    out, = run_task
    expect(out).not_to include(token)
  end
```

The output must not contain the token.

```ruby
  it "prints the typed error and exits 1 on 401, still without the token" do
    client = instance_double(Kit::Client)
    allow(client).to receive(:account).and_raise(Kit::Unauthorized.new("The API key is invalid", status: 401))
    allow(Kit::Client).to receive(:new).and_return(client)

    out, status = run_task
    expect(out).to eq("kit:ping GET /v4/account: Kit::Unauthorized (HTTP 401): The API key is invalid\n")
    expect(out).not_to include(token)
    expect(status).to eq(1)
  end
```

A client that raises `Kit::Unauthorized` makes the task print the class, status and message, exit with code 1, and still not show the token.

```ruby
  it "never prints the token through the real client either (WebMock 401, 500 and a timeout)" do
    stubs = [
      ->(stub) { stub.to_return(status: 401, body: { errors: [ "The API key is invalid" ] }.to_json) },
      ->(stub) { stub.to_return(status: 500, body: "") },
      ->(stub) { stub.to_raise(Net::ReadTimeout) }
    ]
    stubs.each do |respond|
      respond.call(stub_request(:get, "https://api.kit.com/v4/account"))
      task.reenable
      out, status = run_task
      expect(out).to start_with("kit:ping GET /v4/account: Kit::")
      expect(out).not_to include(token)
      expect(status).to eq(1)
    end
  end
```

This time the real `Kit::Client` runs, with WebMock answering 401, then 500, then a read timeout. In each case the output starts with `kit:ping GET /v4/account: Kit::`, exits 1 and never contains the token.

```ruby
  it "prints the typed error without a status when there was none (timeout)" do
    client = instance_double(Kit::Client)
    allow(client).to receive(:account).and_raise(Kit::Unavailable, "Kit did not answer: TimeoutError")
    allow(Kit::Client).to receive(:new).and_return(client)

    out, status = run_task
    expect(out).to eq("kit:ping GET /v4/account: Kit::Unavailable: Kit did not answer: TimeoutError\n")
    expect(status).to eq(1)
  end
```

An error with no status (a timeout) prints without the "HTTP" part.

```ruby
  it "says what is missing when KIT_TEST_ACCESS_TOKEN is not set, and exits 1" do
    allow(ENV).to receive(:[]).with("KIT_TEST_ACCESS_TOKEN").and_return(nil)
    expect(Kit::Client).not_to receive(:new)

    out, status = run_task
    expect(out).to eq("kit:ping needs KIT_TEST_ACCESS_TOKEN in the environment (see .env.example)\n")
    expect(status).to eq(1)
  end
end
```

With no token in the environment, the task explains what is needed, never builds a client, and exits 1.

