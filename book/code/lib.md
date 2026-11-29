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

