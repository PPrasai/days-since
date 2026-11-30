# lib/

Our rake tasks.

### src/lib/tasks/kit.rake
<!-- sha: d7cc505e8c65 -->

Our rake task, run as `bin/rails kit:ping`. It makes one real call to Kit and prints the result. It exists so we can see, at any time, that the client works against the real API, and to prove Slice 0's "one real external call". See [rake tasks](../02-rails.md#rake-tasks).

```ruby
namespace :kit do
  desc "Make one real GET /v4/account with KIT_TEST_ACCESS_TOKEN and print the HTTP status and account id"
  task ping: :environment do
    token = ENV["KIT_TEST_ACCESS_TOKEN"]
    if token.blank?
      puts "kit:ping needs KIT_TEST_ACCESS_TOKEN in the environment (see .env.example)"
      exit 1
    end

    client = Kit::Client.new(access_token: token)
    begin
      account = client.account
      puts "kit:ping GET /v4/account: HTTP #{client.last_status}, account id #{account.dig('account', 'id')}"
    rescue Kit::Error => e
      detail = e.status ? "#{e.class} (HTTP #{e.status}): #{e.message}" : "#{e.class}: #{e.message}"
      puts "kit:ping GET /v4/account: #{detail}"
      exit 1
    end
  end
end
```

The `kit` tasks. `ping` makes one real GET with a token from the environment; `refresh_now` and `connect_from_env` below are Slice 2.

```ruby
namespace :kit do
  desc "Refresh the stored Kit token now (this spends the real refresh token), then call GET /v4/account. Prints key=value lines, never a token"
  task refresh_now: :environment do
    begin
      connection = Kit::TokenManager.refresh!
      client = Kit::Client.new(access_token: connection.access_token)
      client.account
      puts "account_id=#{connection.kit_account_id}"
      puts "expires_at=#{connection.expires_at.utc.iso8601}"
      puts "hours_left=#{((connection.expires_at - Time.current) / 3600).round(1)}"
      puts "refresh_reuse_accepted=#{connection.refresh_reuse_accepted.nil? ? 'nil' : connection.refresh_reuse_accepted}"
      puts "account_status=#{client.last_status}"
    rescue Kit::NotConnected
      puts "kit:refresh_now: not connected, run kit:connect_from_env or open /auth/kit"
      exit 1
    rescue Kit::Error => e
      puts "kit:refresh_now: #{e.class}#{" (HTTP #{e.status})" if e.status}: #{e.message}"
      exit 1
    end
  end
```

The `kit` tasks. `ping` makes one real GET with a token from the environment; `refresh_now` and `connect_from_env` below are Slice 2.

```ruby
  desc "Development only: build the Kit connection from KIT_TEST_ACCESS_TOKEN and KIT_TEST_REFRESH_TOKEN (spends the refresh token once)"
  task connect_from_env: :environment do
    unless Rails.env.development?
      puts "kit:connect_from_env only runs in development (this is #{Rails.env}); connect through /auth/kit instead"
      exit 1
    end
    missing = %w[KIT_TEST_ACCESS_TOKEN KIT_TEST_REFRESH_TOKEN].select { |name| ENV[name].to_s.strip.empty? }
    if missing.any?
      puts "kit:connect_from_env needs #{missing.join(' and ')} in the environment (see .env.example)"
      exit 1
    end

    begin
      connection, created = Kit::TokenManager.connect_from_env!(refresh_token: ENV["KIT_TEST_REFRESH_TOKEN"], access_token: ENV["KIT_TEST_ACCESS_TOKEN"])
      puts created ? "kit:connect_from_env: connected account #{connection.kit_account_id}" : "kit:connect_from_env: already connected (account #{connection.kit_account_id}), nothing changed"
    rescue Kit::InvalidGrant
      puts "kit:connect_from_env: the refresh token in .env is no longer valid; connect through /auth/kit on the deployed site"
      exit 1
    rescue Kit::Error => e
      puts "kit:connect_from_env: #{e.class}#{" (HTTP #{e.status})" if e.status}: #{e.message}"
      exit 1
    end
  end
end
```

`connect_from_env` runs in development only. It names any blank `KIT_TEST_*` variable, then calls `connect_from_env!`; a second run with a row present sends nothing. A dead refresh token prints a hint to connect through `/auth/kit`.

### src/lib/tasks/canary.rake
<!-- sha: c094e0f8e224 -->

The canary tasks: run every check now, run one check, and write `config/recurring.yml` from the manifest. A rake task is a command run as `bin/rails <name>`. See [rake tasks](../02-rails.md).

```ruby
# Canary tasks (CON-days-since-003 sections 1.2 and 5).
#
#   bin/rails canary:run_all              run every check once now, print one line per check (id, status, duration, incident)
#   bin/rails "canary:run[contract_drift]" run one check
#   bin/rails canary:write_recurring      write config/recurring.yml from config/app_manifest.yml
#
# Solid Queue 1.7.2 reads recurring tasks only from config/recurring.yml, so that file is generated from the
# manifest and a spec fails when the two disagree.
```

A comment block listing the three tasks and the reason for the third: Solid Queue 1.7.2 reads recurring tasks only from `config/recurring.yml`, so that file is generated from the manifest, and a spec fails when the two disagree.

```ruby
namespace :canary do
```

`namespace :canary do` makes the task names start with `canary:`.

```ruby
  desc "Run every check in the manifest once, now"
  task run_all: :environment do
    # Exit 0 whatever the statuses: a failing check is a result, not a task failure.
    Canary::Manifest.checks.each { |check| print_canary_run(RunCheckJob.perform_now(check.id)) }
  end
```

`run_all` runs every manifest check once, in manifest order, with `RunCheckJob.perform_now` (inline, not queued). `desc` is the text shown by `rake -T`. `=> :environment` loads the whole Rails app first. The task always exits 0: a failing check is a result, not a task failure.

```ruby
  desc "Run one check now: bin/rails canary:run[contract_drift]"
  task :run, [ :id ] => :environment do |_task, args|
    id = args[:id].to_s
    abort("canary:run: unknown check #{id.inspect}. Known: #{Canary::Manifest.checks.map(&:id).join(', ')}") unless Canary::Manifest.checks.map(&:id).include?(id)
    print_canary_run(RunCheckJob.perform_now(id))
  end
```

`run[id]` takes one argument. An unknown id makes `abort` print the list of known ids and exit with status 1. `"#{...}"` puts a value inside a string.

```ruby
  desc "Write config/recurring.yml from config/app_manifest.yml"
  task write_recurring: :environment do
    path = Rails.root.join("config/recurring.yml")
    File.binwrite(path, Canary::Manifest.recurring_yaml)
    puts "wrote #{path.relative_path_from(Rails.root)} (#{Canary::Manifest.scheduled_checks.size} scheduled checks)"
  end
```

`write_recurring` writes the generated text with `File.binwrite` (exact bytes, so no CRLF) and prints how many scheduled checks it wrote.

```ruby
  # One line: id, status, duration, and the open incident of that check if there is one. Never evidence values.
```

A comment for the helper: one line per run, never evidence values.

```ruby
  def print_canary_run(check_run)
    incident = Incident.open_now.find_by(check_id: check_run.check_id)
    puts [ check_run.check_id.ljust(24), check_run.status.ljust(5), "#{check_run.duration_ms}ms", (incident && "incident #{incident.id}") ].compact.join(" ").rstrip
  end
```

`print_canary_run` finds the open incident of that check, if any, and prints the id padded to 24 characters, the status padded to 5, the time in milliseconds, and the incident id. `.compact` drops the missing part, `rstrip` removes trailing spaces.

```ruby
end
```

`end` closes the namespace.

