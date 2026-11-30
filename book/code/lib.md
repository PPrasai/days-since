# lib/

Our rake tasks.

### src/lib/tasks/kit.rake
<!-- sha: 248f00ee232c -->

Our rake task, run as `bin/rails kit:ping`. It makes one real call to Kit and prints the result. It exists so we can see, at any time, that the client works against the real API, and to prove Slice 0's "one real external call". See [rake tasks](../02-rails.md#rake-tasks).

```ruby
namespace :kit do
  desc "Make one real GET /v4/account with KIT_TEST_ACCESS_TOKEN and print the HTTP status and account id"
  task ping: :environment do
```

`namespace :kit` groups tasks, so the full name is `kit:ping`. `desc` is the help text shown by `rails -T`. `task ping: :environment` means "load the Rails app first", which makes `Kit::Client` available.

```ruby
    token = ENV["KIT_TEST_ACCESS_TOKEN"]
    if token.blank?
      puts "kit:ping needs KIT_TEST_ACCESS_TOKEN in the environment (see .env.example)"
      exit 1
    end
```

Reads `KIT_TEST_ACCESS_TOKEN` from the environment. If it is empty, the task says what is missing and stops with `exit 1`, a failure code, before making any call.

```ruby
    client = Kit::Client.new(access_token: token)
    begin
      account = client.account
      puts "kit:ping GET /v4/account: HTTP #{client.last_status}, account id #{account.dig('account', 'id')}"
```

Builds the client. The `begin ... rescue` block runs the call. On success it prints one line with the HTTP status and the account id from the response, and nothing else. `dig('account', 'id')` goes two levels deep and gives `nil` instead of an error if a level is missing.

```ruby
    rescue Kit::Error => e
      detail = e.status ? "#{e.class} (HTTP #{e.status}): #{e.message}" : "#{e.class}: #{e.message}"
      puts "kit:ping GET /v4/account: #{detail}"
      exit 1
    end
  end
end
```

On any `Kit::Error` it prints the error class, the HTTP status when there is one, and the message, then exits 1. For a 401 that reads `Kit::Unauthorized (HTTP 401): ...`. The token is never printed, because it is never in a message.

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

