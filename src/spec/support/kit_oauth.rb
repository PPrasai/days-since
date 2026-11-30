# Helpers for the Kit OAuth specs (Slice 2). Nothing here reads .env: the client id, secret and redirect URI are fake
# values set around each example, and every token is a short fake string. Every token value in the real fixtures is
# the same redacted placeholder, so a spec that must tell two pairs apart builds its response with kit_oauth_body.
module KitOauthHelpers
  TOKEN_URL = "https://api.kit.com/v4/oauth/token".freeze
  ACCOUNT_URL = "https://api.kit.com/v4/account".freeze
  TOTAL_URL = "https://api.kit.com/v4/subscribers?include_total_count=true&per_page=1".freeze
  FAKE_ENV = {
    "KIT_CLIENT_ID" => "fake-client-id",
    "KIT_CLIENT_SECRET" => "fake-client-secret-ZZZ",
    "KIT_REDIRECT_URI" => "https://rails.example.test/auth/kit/callback"
  }.freeze

  # The fixture body with distinct fake tokens (expires_in keeps the captured value unless one is given).
  def kit_oauth_body(fixture = "oauth_token.refresh", access: "access-new-1", refresh: "refresh-new-1", **overrides)
    kit_body(fixture).merge("access_token" => access, "refresh_token" => refresh).merge(overrides.stringify_keys)
  end

  def oauth_response(body = kit_oauth_body, status: 200)
    { status: status, body: body.to_json, headers: { "Content-Type" => "application/json" } }
  end

  def invalid_grant_response
    oauth_response(kit_body("oauth_token.invalid_grant"), status: 400)
  end

  # Stubs POST /v4/oauth/token. The responses are given in order and the last one repeats. Returns the array that
  # collects the parsed JSON body of every request (thread safe). delay is how long Kit "thinks" before it answers.
  def stub_token_url(*responses, delay: 0)
    posts = []
    queue = responses.dup
    lock = Mutex.new
    stub_request(:post, TOKEN_URL).to_return do |request|
      sleep delay if delay.positive?
      lock.synchronize do
        posts << JSON.parse(request.body)
        queue.length > 1 ? queue.shift : queue.first
      end
    end
    posts
  end

  def make_connection(**attributes)
    KitConnection.create!({
      kit_account_id: 3_026_017, access_token: "access-old", refresh_token: "refresh-old",
      expires_at: 2.hours.from_now, status: "active", baseline_total: 2
    }.merge(attributes))
  end

  # Runs the block with a second logger on Rails.logger and returns everything it wrote.
  def captured_log
    io = StringIO.new
    logger = Logger.new(io)
    Rails.logger.broadcast_to(logger)
    yield
    io.string
  ensure
    Rails.logger.stop_broadcasting_to(logger)
  end

  FAKE_VALUES = %w[access-old refresh-old access-new-1 refresh-new-1 access-new-2 refresh-new-2 fake-client-secret-ZZZ abc-code-123].freeze
end

RSpec.shared_context "fake kit env" do
  around { |example| with_env(KitOauthHelpers::FAKE_ENV) { example.run } }
  before { WebMock.disable_net_connect! }
end

RSpec.configure { |config| config.include KitOauthHelpers }
