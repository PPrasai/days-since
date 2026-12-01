require "rails_helper"

# CON-001 section 1.1 (the request) and section 2.1 (the error mapping), for the one method Slice 0 needs.
RSpec.describe Kit::Client do
  let(:token) { "tok_SPEC_ONLY_not_a_real_token" }
  let(:client) { described_class.new(access_token: token) }
  let(:url) { "https://api.kit.com/v4/account" }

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

    it "raises Kit::Unavailable for any other Faraday failure, such as an SSL error" do
      stub_request(:get, url).to_raise(Faraday::SSLError.new("certificate verify failed"))
      expect { client.account }.to raise_error(Kit::Unavailable, /SSLError/)
    end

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

    it "clamps retry_after to 1..3600 seconds" do
      { "0" => 1, "-5" => 1, "99999" => 3600, "30" => 30 }.each do |header, expected|
        stub_request(:get, url).to_return(status: 429, body: "", headers: { "Retry-After" => header })
        expect { client.account }.to raise_error(Kit::RateLimited) { |e| expect(e.retry_after).to eq(expected) }
      end
    end

    it "uses an open timeout of 5 s and a read timeout of 10 s" do
      expect(client.connection.options.open_timeout).to eq(5)
      expect(client.connection.options.read_timeout).to eq(10)
    end

    it "raises Kit::Unauthorized on 401 with Kit's message" do
      stub_request(:get, url).to_return(status: 401, body: kit_body("account_get.401").to_json)
      expect { client.account }.to raise_error(Kit::Unauthorized, /The API key is invalid/) { |e| expect(e.status).to eq(401) }
    end

    it "raises Kit::Unprocessable on 422 with the messages joined by '; '" do
      stub_request(:get, url).to_return(status: 422, body: { errors: [ "one", "two" ] }.to_json)
      expect { client.account }.to raise_error(Kit::Unprocessable, "one; two")
    end

    it "raises Kit::RateLimited on 429 with retry_after from the header" do
      stub_request(:get, url).to_return(status: 429, body: "", headers: { "Retry-After" => "17" })
      expect { client.account }.to raise_error(Kit::RateLimited) { |e| expect(e.retry_after).to eq(17) }
    end

    it "uses 60 s as retry_after on 429 without the header (status only, body never read)" do
      stub_request(:get, url).to_return(status: 429, body: "<html>not json</html>")
      expect { client.account }.to raise_error(Kit::RateLimited) { |e| expect(e.retry_after).to eq(60) }
    end

    it "raises Kit::Unavailable on 5xx" do
      [ 500, 502, 503 ].each do |status|
        stub_request(:get, url).to_return(status: status, body: "")
        expect { client.account }.to raise_error(Kit::Unavailable, /#{status}/)
      end
    end

    it "raises Kit::Unavailable on an open timeout and on a read timeout" do
      [ Net::OpenTimeout, Net::ReadTimeout ].each do |timeout|
        stub_request(:get, url).to_raise(timeout)
        expect { client.account }.to raise_error(Kit::Unavailable) { |e| expect(e.kind).to eq(:timeout), timeout.name }
      end
    end

    it "raises Kit::Unavailable when the connection fails" do
      stub_request(:get, url).to_raise(Faraday::ConnectionFailed.new("refused"))
      expect { client.account }.to raise_error(Kit::Unavailable) { |e| expect(e.kind).to eq(:no_answer) }
    end

    it "raises plain Kit::Error for a status the contract does not list (403, 404), never ShapeDrift" do
      stub_request(:get, url).to_return(status: 403, body: { errors: [ "forbidden" ] }.to_json)
      expect { client.account }.to raise_error(Kit::Error) { |e|
        expect(e.class).to eq(Kit::Error)
        expect(e.status).to eq(403)
        expect(e.message).to include("403")
      }
    end

    it "raises Kit::ShapeDrift with the failing paths when a 200 body misses a listed field" do
      drifted = kit_body("account_get").deep_dup
      drifted["account"].delete("plan_type")
      stub_request(:get, url).to_return(status: 200, body: drifted.to_json)

      expect { client.account }.to raise_error(Kit::ShapeDrift) { |e|
        expect(e.paths).to include("/account")
        expect(e.message).to include("/account")
      }
    end

    it "raises Kit::ShapeDrift when the 200 body is not JSON" do
      stub_request(:get, url).to_return(status: 200, body: "<html>maintenance</html>")
      expect { client.account }.to raise_error(Kit::ShapeDrift)
    end

    it "accepts new fields Kit adds (schemas are lower bounds)" do
      richer = kit_body("account_get").deep_dup
      richer["account"]["brand_new_field"] = 1
      stub_request(:get, url).to_return(status: 200, body: richer.to_json)
      expect { client.account }.not_to raise_error
    end
  end

  # Slice 4 (CAP-005): the methods the canary checks call. Each one sends the request of CON-001 section 1.1,
  # parses through its schema, and maps every row of section 2.1 to its error class.
  describe "canary methods" do
    let(:json) { { "Content-Type" => "application/json" } }
    let(:endpoint_list_body) { kit_body("webhook_endpoints_create").fetch("webhook_endpoint").slice("id", "url", "events", "status") }

    # name => [http method, request url, call, fixture name, error-free call result check]
    let(:specs) do
      {
        subscriber_total: [ :get, "https://api.kit.com/v4/subscribers?include_total_count=true&per_page=1", -> { client.subscriber_total }, "subscribers_list.total_count" ],
        subscribers: [ :get, "https://api.kit.com/v4/subscribers", -> { client.subscribers }, "subscribers_list" ],
        tags: [ :get, "https://api.kit.com/v4/tags", -> { client.tags }, "tags_list" ],
        webhook_endpoints: [ :get, "https://api.kit.com/v4/webhook_endpoints", -> { client.webhook_endpoints }, "webhook_endpoints_list" ],
        create_subscriber: [ :post, "https://api.kit.com/v4/subscribers", -> { client.create_subscriber(email: "x@example.com", first_name: "Canary") }, "subscribers_create" ],
        create_tag: [ :post, "https://api.kit.com/v4/tags", -> { client.create_tag(name: "milestone-reader") }, "tags_create" ],
        tag_subscriber: [ :post, "https://api.kit.com/v4/tags/26586596/subscribers/4412185600", -> { client.tag_subscriber(tag_id: 26_586_596, subscriber_id: 4_412_185_600) }, "tags_tag_subscriber" ]
      }
    end

    it "sends each request with the Bearer token and returns the parsed real body" do
      specs.each do |name, (verb, url, call, fixture)|
        status = verb == :post ? 201 : 200
        stub = stub_request(verb, url).with(headers: { "Authorization" => "Bearer #{token}" })
          .to_return(status: status, body: kit_body(fixture).to_json, headers: json)

        result = call.call

        expect(stub).to have_been_requested.once, "#{name} did not send #{verb} #{url}"
        expect(client.last_status).to eq(status)
        expect(result).to be_a(name == :subscriber_total ? Integer : Hash)
        WebMock.reset!
      end
    end

    it "returns pagination.total_count from subscriber_total" do
      stub_request(:get, "https://api.kit.com/v4/subscribers?include_total_count=true&per_page=1")
        .to_return(status: 200, body: kit_body("subscribers_list.total_count").to_json)

      expect(client.subscriber_total).to eq(kit_body("subscribers_list.total_count").dig("pagination", "total_count"))
    end

    it "sends the after cursor from subscribers(after:)" do
      stub = stub_request(:get, "https://api.kit.com/v4/subscribers").with(query: { "after" => "NDQxMjIwNjEwMw==" })
        .to_return(status: 200, body: kit_body("subscribers_list").to_json)

      client.subscribers(after: "NDQxMjIwNjEwMw==")

      expect(stub).to have_been_requested.once
    end

    it "sends the JSON body of create_subscriber and returns the subscriber" do
      stub = stub_request(:post, "https://api.kit.com/v4/subscribers")
        .with(body: { "email_address" => "x@example.com", "first_name" => "Canary" }.to_json, headers: { "Content-Type" => "application/json" })
        .to_return(status: 201, body: kit_body("subscribers_create").to_json)

      result = client.create_subscriber(email: "x@example.com", first_name: "Canary")

      expect(stub).to have_been_requested.once
      expect(result.dig("subscriber", "id")).to eq(kit_body("subscribers_create").dig("subscriber", "id"))
    end

    it "returns the endpoints of webhook_endpoints when the list holds one" do
      body = { "webhook_endpoints" => [ endpoint_list_body ], "pagination" => { "has_next_page" => false } }
      stub_request(:get, "https://api.kit.com/v4/webhook_endpoints").to_return(status: 200, body: body.to_json)

      expect(client.webhook_endpoints["webhook_endpoints"].first).to include("id" => 6030, "status" => "active")
    end

    it "raises ShapeDrift with the missing key in the path when a listed field goes (every method)" do
      drifts = {
        subscriber_total: ->(b) { b["pagination"].delete("total_count") },
        subscribers: ->(b) { b.delete("pagination") },
        tags: ->(b) { b["tags"].first.delete("name") },
        webhook_endpoints: ->(b) { b["webhook_endpoints"] = [ { "id" => 1, "url" => "u", "events" => [] } ] },
        create_subscriber: ->(b) { b["subscriber"].delete("state") },
        create_tag: ->(b) { b.delete("tag") },
        tag_subscriber: ->(b) { b["subscriber"]["id"] = b["subscriber"]["id"].to_s }
      }
      specs.each do |name, (verb, url, call, fixture)|
        body = kit_body(fixture).deep_dup
        drifts.fetch(name).call(body)
        stub_request(verb, url).to_return(status: verb == :post ? 201 : 200, body: body.to_json)

        expect { call.call }.to raise_error(Kit::ShapeDrift) { |e| expect(e.paths).not_to be_empty }
        WebMock.reset!
      end
    end

    it "maps every CON-001 section 2.1 row on every new method" do
      specs.each do |name, (verb, url, call, _fixture)|
        stub_request(verb, url).to_return(status: 401, body: kit_body("account_get.401").to_json)
        expect { call.call }.to raise_error(Kit::Unauthorized, /invalid/), "#{name} 401"

        stub_request(verb, url).to_return(status: 422, body: kit_body("subscribers_create.422").to_json)
        expect { call.call }.to raise_error(Kit::Unprocessable, /Email address can't be blank; Email address is invalid/), "#{name} 422"

        stub_request(verb, url).to_return(status: 429, body: "<html>", headers: { "Retry-After" => "17" })
        expect { call.call }.to raise_error(Kit::RateLimited) { |e| expect(e.retry_after).to eq(17) }

        stub_request(verb, url).to_return(status: 429, body: "")
        expect { call.call }.to raise_error(Kit::RateLimited) { |e| expect(e.retry_after).to eq(60) }

        stub_request(verb, url).to_return(status: 503, body: "")
        expect { call.call }.to raise_error(Kit::Unavailable, /503/), "#{name} 503"

        stub_request(verb, url).to_raise(Faraday::TimeoutError)
        expect { call.call }.to raise_error(Kit::Unavailable), "#{name} timeout"

        stub_request(verb, url).to_raise(Faraday::ConnectionFailed.new("refused"))
        expect { call.call }.to raise_error(Kit::Unavailable), "#{name} refused"

        stub_request(verb, url).to_return(status: 200, body: "<html>maintenance</html>")
        expect { call.call }.to raise_error(Kit::ShapeDrift) { |e| expect(e.paths).to eq([ "" ]) }
        WebMock.reset!
      end
    end

    it "counts every call in Kit::RateCounter, so rate_budget has something to read" do
      store = ActiveSupport::Cache::MemoryStore.new
      allow(Rails).to receive(:cache).and_return(store)
      freeze_time do
        stub_request(:get, "https://api.kit.com/v4/tags").to_return(status: 200, body: kit_body("tags_list").to_json)

        3.times { client.tags }

        expect(Kit::RateCounter.counts_for_last_hour.values.sum).to eq(3)
      end
    end
  end

  # Slice 3 (CAP-004): the two calls that tag a subscriber. The 401, 422, 429, 503, timeout, refused and drift cells of
  # both are in the "canary methods" tables above (create_tag and tag_subscriber are rows there). The 422 has no real
  # capture for tags, so those cells use the subscribers_create.422 fixture: built, no real capture.
  describe "tag methods (Slice 3)" do
    it "sends POST /v4/tags with the JSON name and the Bearer token, and returns the tags_create body" do
      stub = stub_request(:post, "https://api.kit.com/v4/tags")
        .with(body: { "name" => "milestone-reader" }.to_json, headers: { "Authorization" => "Bearer #{token}", "Content-Type" => "application/json" })
        .to_return(status: 201, body: kit_body("tags_create").to_json)

      expect(client.create_tag(name: "milestone-reader")).to eq(kit_body("tags_create"))
      expect(stub).to have_been_requested.once
    end

    it "sends POST /v4/tags/26586596/subscribers/4412185600 with an empty JSON body and returns the tags_tag_subscriber body" do
      stub = stub_request(:post, "https://api.kit.com/v4/tags/26586596/subscribers/4412185600")
        .with(body: "{}", headers: { "Authorization" => "Bearer #{token}" })
        .to_return(status: 201, body: kit_body("tags_tag_subscriber").to_json)

      expect(client.tag_subscriber(tag_id: 26_586_596, subscriber_id: 4_412_185_600)).to eq(kit_body("tags_tag_subscriber"))
      expect(stub).to have_been_requested.once
    end

    it "refuses a tag id or subscriber id that is not an integer before anything is sent (path injection guard)" do
      [ "1/../x", "12abc", "", nil, "1\n/x", 1.5 ].each do |bad|
        expect { client.tag_subscriber(tag_id: bad, subscriber_id: 1) }.to raise_error(ArgumentError), "tag_id #{bad.inspect}"
        expect { client.tag_subscriber(tag_id: 1, subscriber_id: bad) }.to raise_error(ArgumentError), "subscriber_id #{bad.inspect}"
      end
      expect(a_request(:any, /.*/)).not_to have_been_made
    end

    it "accepts the ids as numeric strings, the way a job argument may arrive" do
      stub = stub_request(:post, "https://api.kit.com/v4/tags/7/subscribers/9").to_return(status: 201, body: kit_body("tags_tag_subscriber").to_json)

      client.tag_subscriber(tag_id: "7", subscriber_id: "9")

      expect(stub).to have_been_requested.once
    end

    it "accepts a 200 from create_tag too, because the answer for an existing name is not captured" do
      stub_request(:post, "https://api.kit.com/v4/tags").to_return(status: 200, body: kit_body("tags_create").to_json)

      expect(client.create_tag(name: "milestone-reader").dig("tag", "id")).to eq(26_586_596)
    end
  end

  # D-19: create a webhook endpoint through the OAuth connection. The request body is the captured one (url, events);
  # the 201 is inferred in the fixture (DIS-days-since-005). The body carries the signing secret, so no error may repeat it.
  describe "#create_webhook_endpoint (D-19)" do
    let(:endpoint_url) { "https://api.kit.com/v4/webhook_endpoints" }
    let(:target) { "https://rails.pprasai.io/webhooks/kit" }
    let(:created) { kit_body("webhook_endpoints_create").deep_dup.tap { |b| b["webhook_endpoint"]["secret"] = "whsec_SPEC_ONLY_secret" } }

    it "sends POST /v4/webhook_endpoints with the captured request shape and returns the validated body" do
      stub = stub_request(:post, endpoint_url)
        .with(body: { "url" => target, "events" => [ "subscriber.created" ] }.to_json, headers: { "Authorization" => "Bearer #{token}", "Content-Type" => "application/json" })
        .to_return(status: 201, body: created.to_json)

      body = client.create_webhook_endpoint(target_url: target, event_name: "subscriber.created")

      expect(stub).to have_been_requested.once
      expect(body.dig("webhook_endpoint", "id")).to eq(6030)
      expect(body.dig("webhook_endpoint", "secret")).to eq("whsec_SPEC_ONLY_secret")
    end

    it "raises Kit::Unprocessable with Kit's message on the captured 422" do
      stub_request(:post, endpoint_url).to_return(status: 422, body: kit_body("webhook_endpoints_create.422").to_json)

      expect { client.create_webhook_endpoint(target_url: target, event_name: "subscriber.created") }
        .to raise_error(Kit::Unprocessable, /events must include/)
    end

    it "raises Kit::Unauthorized on 401 and Kit::Unavailable on 503" do
      stub_request(:post, endpoint_url).to_return(status: 401, body: kit_body("account_get.401").to_json)
      expect { client.create_webhook_endpoint(target_url: target, event_name: "subscriber.created") }.to raise_error(Kit::Unauthorized)
      stub_request(:post, endpoint_url).to_return(status: 503, body: "")
      expect { client.create_webhook_endpoint(target_url: target, event_name: "subscriber.created") }.to raise_error(Kit::Unavailable)
    end

    it "raises Kit::ShapeDrift naming the path, and the error text never holds the secret value" do
      drifted = created.deep_dup.tap { |b| b["webhook_endpoint"]["id"] = "6030" }
      stub_request(:post, endpoint_url).to_return(status: 201, body: drifted.to_json)

      expect { client.create_webhook_endpoint(target_url: target, event_name: "subscriber.created") }.to raise_error(Kit::ShapeDrift) { |e|
        expect(e.paths).to include("/webhook_endpoint/id")
        expect(e.message).not_to include("whsec_SPEC_ONLY_secret")
        expect(e.detail.to_s).not_to include("whsec_SPEC_ONLY_secret") if e.respond_to?(:detail)
      }
    end

    it "does not write the secret to the call log" do
      log = StringIO.new
      logged = described_class.new(access_token: token, logger: Logger.new(log))
      stub_request(:post, endpoint_url).to_return(status: 201, body: created.to_json)

      logged.create_webhook_endpoint(target_url: target, event_name: "subscriber.created")

      expect(log.string).to include("kit POST /v4/webhook_endpoints status=201")
      expect(log.string).not_to include("whsec_SPEC_ONLY_secret")
    end
  end

  describe "Kit::NotConnected" do
    it "is a Kit::Error, so a check can rescue every Kit failure in one line" do
      expect(Kit::NotConnected.ancestors).to include(Kit::Error)
    end
  end
end

# CON-001 section 2.1 on the token URL (I-04): the same mapping as Kit::Client, plus invalid_grant. The 401 bodies on
# the token URL are built here, because no real capture of one exists (sprint review, resolution 5).
RSpec.describe Kit::OAuth do
  include_context "fake kit env"

  let(:url) { KitOauthHelpers::TOKEN_URL }
  let(:log) { StringIO.new }
  let(:oauth) { described_class.new(logger: Logger.new(log)) }
  let(:calls) do
    {
      exchange_code: -> { oauth.exchange_code(code: "abc-code-123") },
      refresh: -> { oauth.refresh(refresh_token: "refresh-old") },
      refresh_again: -> { oauth.refresh_again(refresh_token: "refresh-old") }
    }
  end

  it "raises Kit::InvalidGrant with Kit's description as the message on every call, from the real 400 fixture" do
    stub_request(:post, url).to_return(invalid_grant_response)
    description = kit_body("oauth_token.invalid_grant").fetch("error_description")

    calls.each_value { |call| expect { call.call }.to raise_error(Kit::InvalidGrant, description) { |e| expect(e.status).to eq(400) } }
  end

  it "raises a plain Kit::Error, with no body text, for a 400 that is not invalid_grant" do
    bodies = {
      "Kit error shape (built, no real capture)" => { errors: [ "planted-body-text" ] }.to_json,
      "another OAuth error (built, no real capture)" => { error: "invalid_client", error_description: "planted-body-text" }.to_json,
      "not JSON" => "<html>planted-body-text</html>"
    }
    bodies.each_value do |body|
      stub_request(:post, url).to_return(status: 400, body: body)
      calls.each_value do |call|
        expect { call.call }.to raise_error(Kit::Error) { |e|
          expect(e).not_to be_a(Kit::InvalidGrant)
          expect(e.message).to eq("Kit answered 400, which the contract does not list")
        }
      end
    end
  end

  it "raises Kit::Unauthorized with a fixed message for a 401, whatever the body (built, no real capture)" do
    [ { error: "invalid_client", error_description: "planted-body-text" }.to_json, kit_body("account_get.401").to_json, "" ].each do |body|
      stub_request(:post, url).to_return(status: 401, body: body)
      calls.each_value { |call| expect { call.call }.to raise_error(Kit::Unauthorized, "Kit refused the client credentials") }
    end
  end

  it "maps 429 with and without Retry-After, 5xx, timeouts and refused connections" do
    stub_request(:post, url).to_return(status: 429, body: "", headers: { "Retry-After" => "30" })
    expect { calls[:refresh].call }.to raise_error(Kit::RateLimited) { |e| expect(e.retry_after).to eq(30) }
    stub_request(:post, url).to_return(status: 429, body: "")
    expect { calls[:refresh].call }.to raise_error(Kit::RateLimited) { |e| expect(e.retry_after).to eq(60) }
    stub_request(:post, url).to_return(status: 502, body: "")
    expect { calls[:refresh].call }.to raise_error(Kit::Unavailable, /502/)
    stub_request(:post, url).to_raise(Faraday::TimeoutError)
    expect { calls[:refresh].call }.to raise_error(Kit::Unavailable) { |e| expect(e.kind).to eq(:timeout) }
    stub_request(:post, url).to_raise(Faraday::ConnectionFailed.new("refused"))
    expect { calls[:refresh].call }.to raise_error(Kit::Unavailable) { |e| expect(e.kind).to eq(:no_answer) }
  end

  it "raises Kit::ShapeDrift listing /expires_in when a 200 has expires_in as a string (seeded violation)" do
    stub_request(:post, url).to_return(oauth_response(kit_oauth_body.merge("expires_in" => "172800")))

    calls.each_value { |call| expect { call.call }.to raise_error(Kit::ShapeDrift) { |e| expect(e.paths).to include("/expires_in") } }
  end

  it "keeps token values out of a shape drift: the message, the paths and the log hold none of them (new 31)" do
    marker = "planted-marker-9f3a"
    stub_request(:post, url).to_return(oauth_response(kit_oauth_body.merge("access_token" => 12_345, "refresh_token" => marker, "token_type" => marker)))

    captured = captured_log do
      expect { calls[:refresh].call }.to raise_error(Kit::ShapeDrift) do |e|
        expect(e.paths).to include("/access_token")
        expect([ e.message, e.paths, e.shape ].flatten.join(" ")).not_to include(marker, "12345")
      end
    end

    expect(captured + log.string).not_to include(marker)
  end

  it "logs the token call as POST /v4/oauth/token status=200 and never the secret, the code or a token (I-10)" do
    stub_request(:post, url).to_return(oauth_response(kit_oauth_body("oauth_token", access: "access-secret-1", refresh: "refresh-secret-1")))

    oauth.exchange_code(code: "abc-code-123")

    expect(log.string).to match(%r{kit POST /v4/oauth/token status=200 duration_ms=\d})
    expect(log.string).not_to include("fake-client-secret-ZZZ", "abc-code-123", "access-secret-1", "refresh-secret-1", "fake-client-id")
  end

  it "uses an open timeout of 5 s and a read timeout of 10 s, and sends no Bearer header" do
    options = oauth.connection.options

    expect([ options.open_timeout, options.read_timeout ]).to eq([ 5, 10 ])
    expect(oauth.connection.headers.keys).not_to include("Authorization")
  end
end
