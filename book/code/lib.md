# lib/

Our rake tasks.

### src/lib/tasks/kit.rake
<!-- sha: 0f6fd2757496 -->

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

`kit:refresh_now` spends the real refresh token once and then proves the new access token works. `task refresh_now: :environment` loads the Rails app first, so the models and `Kit::TokenManager` exist. The `begin` ... `rescue` pair wraps all the Kit work. `Kit::TokenManager.refresh!` swaps the stored refresh token for a new pair and returns the updated `KitConnection`. Then a client is built with the new access token and `client.account` makes one GET to check it. The five `puts` lines print `key=value` pairs: the account id, the expiry as an ISO 8601 time in UTC, the hours left rounded to one decimal, the reuse flag (`nil` prints as the word `nil`, because that means "not tested yet") and the HTTP status of the account call. No token is ever printed. `rescue Kit::NotConnected` is the case where no connection row exists, and it says which two ways make one. `rescue Kit::Error => e` prints the error class, with the status in parentheses when there is one, and `exit 1` marks the task as failed for any script that runs it. `#{" (HTTP #{e.status})" if e.status}` is a string inside a string: it adds the status text only when a status exists.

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

```ruby
namespace :kit do
  desc "Owner only (LIVE_MILESTONE_OK=1): tag the first active Canary subscriber with the milestone tag in the real Kit. Prints key=value lines, never a token"
  task milestone_probe: :environment do
    unless ENV["LIVE_MILESTONE_OK"] == "1"
      puts "kit:milestone_probe needs the owner's go: it tags a real subscriber. Run it with LIVE_MILESTONE_OK=1 (nothing was sent)"
      exit 1
    end
```

A third `namespace :kit` block (Ruby lets a namespace be opened again and adds to it). `kit:milestone_probe` is the live proof for AC-033, a check against the real Kit that only the owner runs. The first lines are a gate: unless the environment variable `LIVE_MILESTONE_OK` is exactly `"1"`, it prints why and calls `exit 1`, before any client exists, so nothing can reach Kit by accident. `ENV[...]` reads an environment variable.

```ruby

    begin
      client = Kit::Client.new(access_token: Kit::TokenManager.fresh_token)
      puts "total_count=#{client.subscriber_total}"
      canary = client.subscribers["subscribers"].find { |s| s["first_name"] == "Canary" && s["state"] == "active" }
      unless canary
        puts "no canary subscriber on the first page of subscribers"
        exit 1
      end
```

It builds the client from the stored login and prints the subscriber total as `total_count=N`. Then it looks only at the first page of subscribers for the first one whose first name is `Canary` and whose state is `active`: `find` returns the first element for which the block is true, or `nil`. The probe will never tag a real reader, so when there is no such subscriber it says so and exits with failure. `puts` prints a line to the terminal.

```ruby

      tagged = Milestones::Tagger.call(client: client, subscriber_id: canary["id"])
      puts "subscriber_id=#{canary['id']}"
      puts "tag_id=#{tagged.tag_id}"
      puts "tagged_at=#{tagged.tagged_at.utc.iso8601}"
```

It runs the same `Milestones::Tagger` that the real job uses, so the probe proves the real code path. It then prints three more `key=value` lines: the subscriber id, the tag id and the time Kit said the tag was applied, in UTC ISO 8601. `script/live_checks.sh milestone` reads these lines. Never a token is printed.

```ruby
    rescue Kit::Error, Milestones::Tagger::TagListIncomplete => e
      puts "kit:milestone_probe: #{e.class}"
      exit 1
    end
  end
end
```

If Kit fails, the probe prints only the error class (never Kit's wording, which could hold a name) and exits with 1. `rescue A, B => e` catches either class. The `end`s close the `begin`, the task and the namespace.

The last block in the file, `kit:register_webhook`, is new for decision D-19. Production has a problem: the webhook endpoint (6030) was created with the API key, and Kit lists an endpoint only for the credential that made it, so the OAuth connection sees none and the daily `webhook_round_trip` check fails with `endpoint_missing`. This task creates a new endpoint through the OAuth connection. Only the owner runs it, so it refuses by default.

```ruby
namespace :kit do
  desc "Owner only (REGISTER_WEBHOOK_OK=1): register the Kit webhook endpoint through the OAuth connection (D-19). Idempotent. Prints the id, url, event, status and, once, the secret"
  task register_webhook: :environment do
```

Another `namespace :kit` block (Rake lets a namespace be reopened). The `desc` text shows in `rake -T`. `task register_webhook: :environment` loads Rails first, so the models and `Kit::Client` exist.

```ruby
    unless ENV["REGISTER_WEBHOOK_OK"] == "1"
      puts "kit:register_webhook needs the owner's go: it creates a webhook endpoint in the real Kit. Run it with REGISTER_WEBHOOK_OK=1 (nothing was sent)"
      exit 1
    end
```

The refusal. `ENV["REGISTER_WEBHOOK_OK"] == "1"` is true only for the exact text `1`, so `yes` or `true` is not enough. Nothing has been sent to Kit at this point, and the message says so. `exit 1` stops the task with a failure code, and `unless` runs its body when the condition is false. The `rd` wrapper script forwards this variable into Docker the same way it forwards `LIVE_MILESTONE_OK`.

```ruby
    base = ENV["PUBLIC_BASE_URL"].to_s.strip.chomp("/")
    unless base.start_with?("https://")
      puts "kit:register_webhook needs PUBLIC_BASE_URL set to the public https address, for example https://rails.pprasai.io (nothing was sent)"
      exit 1
    end
```

The address Kit will call. `PUBLIC_BASE_URL` is the variable the `signature_replay` check reads too. `.to_s.strip.chomp("/")` turns a missing value into an empty string, removes spaces and removes one trailing slash, so a base of `https://rails.pprasai.io/` does not give a double slash. If the result does not start with `https://` the task stops: a wrong target would be a mistake in a real account.

```ruby
    target_url = "#{base}/webhooks/kit"
    event_name = "subscriber.created"
    print_endpoint = lambda do |endpoint|
      puts "endpoint_id=#{endpoint['id']}"
      puts "target_url=#{endpoint['url']}"
      puts "event=#{event_name}"
      puts "status=#{endpoint['status']}"
    end
```

`target_url` joins the base with `/webhooks/kit`, the route in `config/routes.rb` (`post "webhooks/kit"`). The event is `subscriber.created`, the only type our endpoint needs: CON-002 section 2.2 says `subscriber.tag_added` is recorded when it arrives but is not subscribed. `print_endpoint` is a lambda, a small function kept in a variable, so the two branches below print the same four lines: id, url, event and status, and nothing else Kit returns.

```ruby
    begin
      client = Canary::KitAccess.client
      listed = client.webhook_endpoints
      existing = listed["webhook_endpoints"].find { |e| e["url"] == target_url && Array(e["events"]).include?(event_name) }
```

`begin` opens the block whose errors the `rescue` lines at the bottom catch. `Canary::KitAccess.client` gives a client with a fresh OAuth token. The task lists the endpoints before anything else, and that is the idempotency step. `find` returns the first listed endpoint whose `url` equals ours and whose `events` list includes our event, or `nil`. `Array(e["events"])` turns a missing value into an empty array instead of an error.

```ruby
      if existing
        print_endpoint.call(existing)
        puts "already registered through this connection: nothing was created. Kit shows the secret only when it creates an endpoint, so none is printed"
```

If a match exists the task prints it and creates nothing, so running it twice is safe. The last line says why there is no secret: Kit shows it only when it creates an endpoint, so the owner must use the one printed the first time.

```ruby
      elsif listed.dig("pagination", "has_next_page")
        puts "kit:register_webhook: the endpoint list has more than one page, so a match could be hidden. Nothing was created"
        exit 1
```

`elsif` is the second case: no match, but the list has a next page, so a match could sit on a page we did not read. Creating then could make a duplicate, so the task stops. `dig("pagination", "has_next_page")` walks into the nested hash and gives `nil` instead of raising when a key is missing.

```ruby
      else
        endpoint = client.create_webhook_endpoint(target_url: target_url, event_name: event_name)["webhook_endpoint"]
        print_endpoint.call(endpoint)
        puts "SECRET (copy into the VPS .env as KIT_WEBHOOK_SECRET, shown once): #{endpoint['secret']}"
        puts "Also set KIT_WEBHOOK_ENDPOINT_ID=#{endpoint['id']} in the VPS .env"
      end
```

The create case. `create_webhook_endpoint` returns the validated body and `["webhook_endpoint"]` takes the object out of it. The task prints the four lines, then the secret on one line that starts with `SECRET` and says to copy it into the VPS `.env` as `KIT_WEBHOOK_SECRET`, then a reminder to set `KIT_WEBHOOK_ENDPOINT_ID`. This is the only place the secret is printed. It goes in no log, and the client's timing line holds the method, path, status and time only.

```ruby
    rescue Kit::NotConnected, Kit::ConnectionLost
      puts "kit:register_webhook: not connected to Kit, open /auth/kit first"
      exit 1
```

No connection stored, or a lost one (the refresh token was refused): the task tells the owner to open `/auth/kit` and exits with 1. `rescue A, B` catches either class. The lines have no `=> e` because the text of the error is not needed.

```ruby
    rescue Kit::ShapeDrift => e
      puts "kit:register_webhook: #{e.class}: Kit's answer did not match the contract (#{e.paths.join(', ')}). The endpoint may exist now: run it again, it lists first and never creates twice"
      exit 1
```

`Kit::ShapeDrift` means Kit's answer did not match the contract, which is what a create answer without a `secret` looks like. The endpoint may exist by then, so the message tells the owner to run the task again: it lists first, finds the endpoint and does not create a second. Only the JSON paths are printed (`e.paths.join(', ')`), never a value.

```ruby
    rescue Kit::Error => e
      puts "kit:register_webhook: #{e.class}#{" (HTTP #{e.status})" if e.status}"
      exit 1
    end
  end
end
```

Any other Kit failure (401, 422, 429, 5xx, no answer) prints the class name and the HTTP status when there is one, never Kit's wording, as `kit:milestone_probe` does. The order matters: Ruby tries the `rescue` clauses from the top, and `Kit::Error` is the parent of the two classes above, so it must come last. The `end`s close the `begin`, the task and the namespace.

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

