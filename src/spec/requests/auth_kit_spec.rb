require "rails_helper"

# AC-011 and CON-001 I-11: the state check on the OAuth callback. Plus the happy path with the real fixtures (the local
# evidence for AC-010), the failure paths and the log. Kit is WebMock only; every token is a fake string.
RSpec.describe "Kit OAuth connect", type: :request do
  include_context "fake kit env"

  let(:auth) { { "Authorization" => ActionController::HttpAuthentication::Basic.encode_credentials("admin", "spec-admin-pw") } }
  let(:expired_text) { "This sign-in link expired. Start again." }

  around { |example| with_env("ADMIN_PASSWORD" => "spec-admin-pw") { example.run } }

  def start!
    get "/auth/kit", headers: auth
    Rack::Utils.parse_query(URI.parse(response.location).query)["state"]
  end

  # Stubs the three Kit calls of a connect; returns the array of token request bodies.
  def stub_kit_connect
    posts = stub_token_url(oauth_response(kit_oauth_body("oauth_token", access: "access-new-1", refresh: "refresh-new-1")))
    stub_request(:get, KitOauthHelpers::ACCOUNT_URL).to_return(status: 200, body: kit_body("account_get").to_json)
    stub_request(:get, KitOauthHelpers::TOTAL_URL).to_return(status: 200, body: kit_body("subscribers_list.total_count").to_json)
    posts
  end

  describe "GET /auth/kit" do
    it "redirects to Kit's consent screen with exactly client_id, response_type, redirect_uri and a fresh 32 byte state" do
      get "/auth/kit", headers: auth

      location = URI.parse(response.location)
      query = Rack::Utils.parse_query(location.query)
      expect(response).to have_http_status(:found)
      expect("#{location.scheme}://#{location.host}#{location.path}").to eq("https://app.kit.com/oauth/authorize")
      expect(query.except("state")).to eq(
        "client_id" => "fake-client-id", "response_type" => "code", "redirect_uri" => "https://rails.example.test/auth/kit/callback"
      )
      expect(query["state"]).to match(/\A[A-Za-z0-9_-]{43,}\z/)
      expect(start!).not_to eq(query["state"])
    end

    it "ignores every request parameter: the Location is built from the environment and a code constant only" do
      get "/auth/kit?redirect_uri=https://evil.example&host=evil.example&client_id=evil", headers: auth

      expect(response.location).to start_with("https://app.kit.com/oauth/authorize?client_id=fake-client-id&response_type=code&redirect_uri=https%3A%2F%2Frails.example.test")
      expect(response.location).not_to include("evil")
    end

    it "answers 401 with no state in the session when the admin password is missing or wrong" do
      get "/auth/kit"
      expect(response).to have_http_status(:unauthorized)

      get "/auth/kit", headers: { "Authorization" => ActionController::HttpAuthentication::Basic.encode_credentials("admin", "nope") }
      expect(response).to have_http_status(:unauthorized)
      get "/auth/kit/callback", params: { state: "x", code: "abc-code-123" }
      expect(response).to have_http_status(:unprocessable_content) # no state was ever stored for this browser
    end

    it "answers a plain 503 page and no redirect when the client id or the redirect URI is blank" do
      %w[KIT_CLIENT_ID KIT_REDIRECT_URI].each do |name|
        with_env(name => "") do
          get "/auth/kit", headers: auth
          expect(response).to have_http_status(:service_unavailable)
          expect(response.location).to be_nil
          expect(response.body).to include("Kit sign-in is not configured here")
        end
      end
    end

    it "sets a session cookie that is SameSite=Lax, so it comes back on the cross-site return from Kit" do
      get "/auth/kit", headers: auth

      expect(response.headers["Set-Cookie"].to_s.downcase).to include("samesite=lax")
    end
  end

  describe "the state check on the callback (AC-011)" do
    # Every example below: 422, the expired page with a link back, no Kit request at all, no row, no state left.
    def expect_refused_without_side_effects
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include(expired_text)
      expect(response.body).to include(%(href="/auth/kit"))
      expect(a_request(:any, /.*/)).not_to have_been_made
      expect(KitConnection.count).to eq(0)
    end

    it "refuses a wrong state" do
      start!
      get "/auth/kit/callback", params: { state: "wrong-state", code: "abc-code-123" }

      expect_refused_without_side_effects
    end

    it "refuses a missing state parameter, and an empty state= " do
      start!
      get "/auth/kit/callback", params: { code: "abc-code-123" }
      expect_refused_without_side_effects

      start!
      get "/auth/kit/callback?state=&code=abc-code-123"
      expect_refused_without_side_effects
    end

    it "refuses any state when the session holds no state at all" do
      get "/auth/kit/callback", params: { state: "anything", code: "abc-code-123" }

      expect_refused_without_side_effects
    end

    it "refuses a state that matches only a prefix of the stored one, or has extra characters" do
      state = start!
      get "/auth/kit/callback", params: { state: state[0, 20], code: "abc-code-123" }
      expect_refused_without_side_effects

      state = start!
      get "/auth/kit/callback", params: { state: "#{state}x", code: "abc-code-123" }
      expect_refused_without_side_effects
    end

    it "uses the state once: a replay of a valid state is refused, and the state is gone after any callback" do
      stub_kit_connect
      state = start!
      get "/auth/kit/callback", params: { state: state, code: "abc-code-123" }
      expect(response).to redirect_to("/admin")
      WebMock.reset_executed_requests!
      KitConnection.delete_all

      get "/auth/kit/callback", params: { state: state, code: "abc-code-123" }

      expect_refused_without_side_effects
    end

    it "forgets the old state after a wrong callback, so the right state is no longer accepted either" do
      state = start!
      get "/auth/kit/callback", params: { state: "wrong", code: "abc-code-123" }
      get "/auth/kit/callback", params: { state: state, code: "abc-code-123" }

      expect_refused_without_side_effects
    end

    it "answers Kit said no, without a token request and without echoing the description, when the owner denies (valid state)" do
      state = start!
      get "/auth/kit/callback", params: { state: state, error: "access_denied", error_description: "<script>x</script>" }

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("Kit said no")
      expect(response.body).not_to include("<script>x</script>")
      expect(a_request(:any, /.*/)).not_to have_been_made
      expect(KitConnection.count).to eq(0)
    end

    it "answers the expired page for a valid state with no code" do
      state = start!
      get "/auth/kit/callback", params: { state: state }

      expect_refused_without_side_effects
    end
  end

  describe "connecting with the real fixtures (the local evidence for AC-010)" do
    it "stores the connection, redirects to /admin and the page says Connected to Kit account 3026017 with the expiry time" do
      posts = stub_kit_connect
      state = start!

      get "/auth/kit/callback", params: { state: state, code: "abc-code-123" }

      expect(response).to redirect_to("/admin")
      connection = KitConnection.sole
      expect(connection).to have_attributes(kit_account_id: 3_026_017, status: "active", baseline_total: 2, access_token: "access-new-1", refresh_token: "refresh-new-1")
      expect(connection.expires_at).to be_within(2.seconds).of(Time.current + 172_799)
      expect(posts.last).to include(
        "client_id" => "fake-client-id", "client_secret" => "fake-client-secret-ZZZ", "grant_type" => "authorization_code",
        "code" => "abc-code-123", "redirect_uri" => "https://rails.example.test/auth/kit/callback"
      )
      expect(a_request(:get, KitOauthHelpers::ACCOUNT_URL).with(headers: { "Authorization" => "Bearer access-new-1" })).to have_been_made.once

      get "/admin", headers: auth
      expect(response.body).to include("Connected to Kit account 3026017")
      expect(response.body).to include(connection.expires_at.utc.strftime("%-d %b %Y %H:%M"))
      expect(response.body).not_to include("access-new-1", "refresh-new-1")
    end

    it "heals a lost connection of the same account, with one row left and the old baseline" do
      row = make_connection(status: "lost", baseline_total: 150)
      stub_kit_connect
      state = start!

      get "/auth/kit/callback", params: { state: state, code: "abc-code-123" }

      expect(KitConnection.count).to eq(1)
      expect(row.reload).to have_attributes(status: "active", baseline_total: 150)
    end
  end

  describe "when Kit or the connect calls fail, nothing is stored and nothing secret is shown" do
    def callback!
      get "/auth/kit/callback", params: { state: start!, code: "abc-code-123" }
    end

    def expect_clean(status)
      expect(response).to have_http_status(status)
      expect(KitConnection.count).to eq(0)
      expect(response.body).not_to include(*KitOauthHelpers::FAKE_VALUES, "fake-client-id")
    end

    it "answers 422 Kit said no for invalid_grant on the code" do
      stub_token_url(invalid_grant_response)
      callback!

      expect_clean(422)
      expect(response.body).to include("Kit said no")
      expect(response.body).not_to include(kit_body("oauth_token.invalid_grant").fetch("error_description"))
    end

    it "answers 503 with a retry page for a 5xx or a timeout on the token URL, and 502 for a refused client" do
      stub_request(:post, KitOauthHelpers::TOKEN_URL).to_return(status: 503, body: "")
      callback!
      expect_clean(503)
      expect(response.body).to include("Kit is not answering")

      stub_request(:post, KitOauthHelpers::TOKEN_URL).to_timeout
      callback!
      expect_clean(503)

      stub_request(:post, KitOauthHelpers::TOKEN_URL).to_return(status: 401, body: "")
      callback!
      expect_clean(502)
    end

    it "answers an error page and stores no row when the token call worked but the account call answers 401 (no half connection)" do
      stub_kit_connect
      stub_request(:get, KitOauthHelpers::ACCOUNT_URL).to_return(status: 401, body: kit_body("account_get.401").to_json)
      callback!

      expect_clean(502)
    end

    it "stores no row when the token and account calls worked but the total call fails" do
      stub_kit_connect
      stub_request(:get, KitOauthHelpers::TOTAL_URL).to_return(status: 503, body: "")
      callback!

      expect_clean(503)
    end
  end

  describe "the whole log (I-11)" do
    it "holds no token, client secret, code or state value for the authorize redirect, a good callback and a bad one" do
      stub_kit_connect
      states = []

      log = captured_log do
        states << start!
        get "/auth/kit/callback", params: { state: states.last, code: "abc-code-123" }
        states << start!
        get "/auth/kit/callback", params: { state: "wrong-state-value", code: "abc-code-456" }
        get "/admin", headers: auth
      end

      expect(log).to include("Started GET").and include("/auth/kit/callback").and include("Redirected to")
      expect(log).not_to include(*KitOauthHelpers::FAKE_VALUES, "abc-code-456", "wrong-state-value", *states, "fake-client-id")
      expect(log).to include("[FILTERED]")
      expect(log).not_to include("spec-admin-pw")
    end

    it "shows [FILTERED] for code and state on the Started, Parameters and Redirected lines" do
      stub_kit_connect
      log = captured_log do
        state = start!
        get "/auth/kit/callback", params: { state: state, code: "abc-code-123" }
      end

      expect(log).to match(%r{Started GET "/auth/kit/callback\?(state=\[FILTERED\]&code=\[FILTERED\]|code=\[FILTERED\]&state=\[FILTERED\])"})
      expect(log).to match(/Parameters: \{.*"code" => "\[FILTERED\]"/)
      expect(log).to match(/Parameters: \{.*"state" => "\[FILTERED\]"/)
      expect(log).to include("Redirected to [FILTERED]")
    end
  end

  describe "routes" do
    it "has GET routes for the two OAuth paths and nothing that changes anything on a POST" do
      expect { post "/auth/kit/callback" }.not_to raise_error
      expect(response).to have_http_status(:not_found)
      post "/admin", headers: auth
      expect(response).to have_http_status(:not_found)
      expect(Rails.application.routes.routes.select { |r| r.path.spec.to_s.start_with?("/auth/kit") }.map { |r| r.verb }).to all(eq("GET"))
    end
  end
end
