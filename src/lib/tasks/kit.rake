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
