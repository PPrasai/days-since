require "faraday"

module Kit
  # The OAuth calls (CON-001 sections 1 and 1.2): the browser redirect URL, the code exchange and the refresh. They
  # live here, next to Kit::Client, because only app/lib/kit/ may name Kit's hosts (I-09). Every call goes to
  # POST /v4/oauth/token with a JSON body and no Bearer header. The client id, the client secret and the redirect URI
  # are read from the environment at call time, and never logged or put in an error message.
  class OAuth
    include ErrorMapping

    BASE_URL = "https://api.kit.com".freeze
    TOKEN_PATH = "/v4/oauth/token".freeze
    AUTHORIZE_URL = "https://app.kit.com/oauth/authorize".freeze # a browser redirect, never a request we send
    OPEN_TIMEOUT = Client::OPEN_TIMEOUT
    READ_TIMEOUT = Client::READ_TIMEOUT

    attr_reader :connection

    # True when the two settings the authorize redirect needs are present.
    def self.configured?
      ENV["KIT_CLIENT_ID"].to_s.strip.present? && ENV["KIT_REDIRECT_URI"].to_s.strip.present?
    end

    # The URL the owner is sent to for Kit's consent screen. Pure: it sends nothing. The host is a constant, and
    # nothing from a request can change the query except the state we made.
    def self.authorize_url(state:)
      query = { client_id: ENV.fetch("KIT_CLIENT_ID"), response_type: "code", redirect_uri: ENV.fetch("KIT_REDIRECT_URI"), state: state }
      "#{AUTHORIZE_URL}?#{URI.encode_www_form(query)}"
    end

    def initialize(logger: Rails.logger)
      @connection = Faraday.new(
        url: BASE_URL,
        headers: { "Accept" => "application/json" },
        request: { open_timeout: OPEN_TIMEOUT, read_timeout: READ_TIMEOUT }
      ) do |f|
        f.use Kit::RateCounter
        f.use Kit::Timing, logger: logger
        f.request :json
        f.adapter Faraday.default_adapter
      end
    end

    # grant_type authorization_code: swap the one-time code from the callback for a token pair (kit.oauth.token).
    def exchange_code(code:)
      post({ grant_type: "authorization_code", code: code, redirect_uri: setting("KIT_REDIRECT_URI") }, ResponseShapes::OAUTH_TOKEN)
    end

    # grant_type refresh_token: swap the refresh token for a new pair (kit.oauth.refresh).
    def refresh(refresh_token:)
      post({ grant_type: "refresh_token", refresh_token: refresh_token }, ResponseShapes::OAUTH_REFRESH)
    end

    # The reuse probe (CON-001 section 1.2): the same request as refresh, sent a second time with the token that was
    # just spent. Its 200 is checked against OAUTH_TOKEN (endpoint id kit.oauth.refresh_reuse).
    def refresh_again(refresh_token:)
      post({ grant_type: "refresh_token", refresh_token: refresh_token }, ResponseShapes::OAUTH_TOKEN)
    end

    private

    def token_endpoint? = true

    def post(fields, shape)
      body = { client_id: setting("KIT_CLIENT_ID"), client_secret: setting("KIT_CLIENT_SECRET") }.merge(fields)
      call(shape) { connection.post(TOKEN_PATH, body) }
    end

    # A missing setting names the variable, never a value.
    def setting(name)
      ENV[name].to_s.strip.presence || raise(Error, "#{name} is not set")
    end
  end
end
