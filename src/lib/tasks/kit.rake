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

namespace :kit do
  desc "Owner only (LIVE_MILESTONE_OK=1): tag the first active Canary subscriber with the milestone tag in the real Kit. Prints key=value lines, never a token"
  task milestone_probe: :environment do
    unless ENV["LIVE_MILESTONE_OK"] == "1"
      puts "kit:milestone_probe needs the owner's go: it tags a real subscriber. Run it with LIVE_MILESTONE_OK=1 (nothing was sent)"
      exit 1
    end

    begin
      client = Kit::Client.new(access_token: Kit::TokenManager.fresh_token)
      puts "total_count=#{client.subscriber_total}"
      canary = client.subscribers["subscribers"].find { |s| s["first_name"] == "Canary" && s["state"] == "active" }
      unless canary
        puts "no canary subscriber on the first page of subscribers"
        exit 1
      end

      tagged = Milestones::Tagger.call(client: client, subscriber_id: canary["id"])
      puts "subscriber_id=#{canary['id']}"
      puts "tag_id=#{tagged.tag_id}"
      puts "tagged_at=#{tagged.tagged_at.utc.iso8601}"
    rescue Kit::Error, Milestones::Tagger::TagListIncomplete => e
      puts "kit:milestone_probe: #{e.class}"
      exit 1
    end
  end
end

namespace :kit do
  desc "Owner only (REGISTER_WEBHOOK_OK=1): register the Kit webhook endpoint through the OAuth connection (D-19). Idempotent. Prints the id, url, event, status and, once, the secret"
  task register_webhook: :environment do
    unless ENV["REGISTER_WEBHOOK_OK"] == "1"
      puts "kit:register_webhook needs the owner's go: it creates a webhook endpoint in the real Kit. Run it with REGISTER_WEBHOOK_OK=1 (nothing was sent)"
      exit 1
    end

    base = ENV["PUBLIC_BASE_URL"].to_s.strip.chomp("/")
    unless base.start_with?("https://")
      puts "kit:register_webhook needs PUBLIC_BASE_URL set to the public https address, for example https://rails.pprasai.io (nothing was sent)"
      exit 1
    end

    target_url = "#{base}/webhooks/kit"
    event_name = "subscriber.created"
    print_endpoint = lambda do |endpoint|
      puts "endpoint_id=#{endpoint['id']}"
      puts "target_url=#{endpoint['url']}"
      puts "event=#{event_name}"
      puts "status=#{endpoint['status']}"
    end

    begin
      client = Canary::KitAccess.client
      listed = client.webhook_endpoints
      existing = listed["webhook_endpoints"].find { |e| e["url"] == target_url && Array(e["events"]).include?(event_name) }
      if existing
        print_endpoint.call(existing)
        puts "already registered through this connection: nothing was created. Kit shows the secret only when it creates an endpoint, so none is printed"
      elsif listed.dig("pagination", "has_next_page")
        puts "kit:register_webhook: the endpoint list has more than one page, so a match could be hidden. Nothing was created"
        exit 1
      else
        endpoint = client.create_webhook_endpoint(target_url: target_url, event_name: event_name)["webhook_endpoint"]
        print_endpoint.call(endpoint)
        puts "SECRET (copy into the VPS .env as KIT_WEBHOOK_SECRET, shown once): #{endpoint['secret']}"
        puts "Also set KIT_WEBHOOK_ENDPOINT_ID=#{endpoint['id']} in the VPS .env"
      end
    rescue Kit::NotConnected, Kit::ConnectionLost
      puts "kit:register_webhook: not connected to Kit, open /auth/kit first"
      exit 1
    rescue Kit::ShapeDrift => e
      puts "kit:register_webhook: #{e.class}: Kit's answer did not match the contract (#{e.paths.join(', ')}). The endpoint may exist now: run it again, it lists first and never creates twice"
      exit 1
    rescue Kit::Error => e
      puts "kit:register_webhook: #{e.class}#{" (HTTP #{e.status})" if e.status}"
      exit 1
    end
  end
end
