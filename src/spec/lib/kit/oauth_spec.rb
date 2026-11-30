require "rails_helper"

# CON-001 section 1.2 and section 7 (rows kit.oauth.token, kit.oauth.refresh, kit.oauth.refresh_reuse): the shape of
# each request. The mapping of Kit's answers is in client_spec.rb (CON-001 I-04).
RSpec.describe Kit::OAuth do
  include_context "fake kit env"

  let(:oauth) { described_class.new(logger: Logger.new(nil)) }

  it "exchanges a code with exactly the keys of the captured request, JSON, and no Authorization header" do
    posts = stub_token_url(oauth_response(kit_oauth_body("oauth_token")))

    body = oauth.exchange_code(code: "abc-code-123")

    expect(a_request(:post, KitOauthHelpers::TOKEN_URL).with(headers: { "Content-Type" => "application/json" })).to have_been_made.once
    request_body = posts.last
    expect(request_body.keys).to match_array(kit_fixture("oauth_token").dig("_capture", "request_body").keys)
    expect(request_body).to include(
      "client_id" => "fake-client-id", "client_secret" => "fake-client-secret-ZZZ", "grant_type" => "authorization_code",
      "code" => "abc-code-123", "redirect_uri" => "https://rails.example.test/auth/kit/callback"
    )
    expect(a_request(:post, KitOauthHelpers::TOKEN_URL).with { |req| req.headers.key?("Authorization") }).not_to have_been_made
    expect(body).to include("access_token" => "access-new-1", "refresh_token" => "refresh-new-1")
  end

  it "refreshes with exactly the keys of the captured refresh request, and returns the validated body" do
    posts = stub_token_url(oauth_response)

    body = oauth.refresh(refresh_token: "refresh-old")
    request_body = posts.last

    expect(request_body.keys).to match_array(kit_fixture("oauth_token.refresh").dig("_capture", "request_body").keys)
    expect(request_body).to include("grant_type" => "refresh_token", "refresh_token" => "refresh-old", "client_id" => "fake-client-id")
    expect(body["expires_in"]).to eq(172_800)
  end

  it "sends the reuse probe as the same request as the refresh, and checks it against the code-exchange shape" do
    posts = stub_token_url(oauth_response(kit_oauth_body("oauth_token.refresh_reused")))

    body = oauth.refresh_again(refresh_token: "refresh-old")
    request_body = posts.last

    expect(request_body).to include("grant_type" => "refresh_token", "refresh_token" => "refresh-old")
    expect(body["expires_in"]).to eq(172_799)
  end

  it "names the missing setting, never a value, when the environment is incomplete" do
    with_env("KIT_CLIENT_SECRET" => "") do
      expect { oauth.refresh(refresh_token: "refresh-old") }.to raise_error(Kit::Error, "KIT_CLIENT_SECRET is not set")
    end
    expect(a_request(:any, /.*/)).not_to have_been_made
  end

  describe ".authorize_url" do
    it "is the Kit consent URL with exactly four parameters, URL encoded" do
      url = URI.parse(described_class.authorize_url(state: "st ate+/="))
      query = URI.decode_www_form(url.query).to_h

      expect("#{url.scheme}://#{url.host}#{url.path}").to eq("https://app.kit.com/oauth/authorize")
      expect(query).to eq(
        "client_id" => "fake-client-id", "response_type" => "code",
        "redirect_uri" => "https://rails.example.test/auth/kit/callback", "state" => "st ate+/="
      )
      expect(a_request(:any, /.*/)).not_to have_been_made
    end

    it "reports whether it is configured" do
      expect(described_class).to be_configured
      with_env("KIT_REDIRECT_URI" => " ") { expect(described_class).not_to be_configured }
      with_env("KIT_CLIENT_ID" => nil) { expect(described_class).not_to be_configured }
    end
  end
end
