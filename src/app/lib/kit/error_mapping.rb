require "faraday"

module Kit
  # CON-001 section 2.1, shared by Kit::Client and Kit::OAuth so the two can never map an answer differently.
  # The including class provides #connection, uses #call for each request and says in #token_endpoint? whether the
  # call goes to the OAuth token URL, where a 400 can mean invalid_grant. No retries here: jobs own them.
  module ErrorMapping
    DEFAULT_RETRY_AFTER = 60 # seconds, when a 429 has no Retry-After header
    RETRY_AFTER_RANGE = (1..3600) # a Retry-After outside this is clamped

    attr_reader :last_status

    private

    # One request, parsed through its schema, with Faraday failures turned into Kit::Unavailable.
    # secret: true is for an answer that carries a secret even off the token URL (a new webhook endpoint).
    def call(shape, secret: false)
      response = yield
      @last_status = response.status
      raise_for_status!(response)
      ResponseShapes.check!(shape, parse(response, shape), status: response.status, secret: secret || token_endpoint?)
    rescue Faraday::TimeoutError, Faraday::ConnectionFailed => e
      @last_status = nil
      raise Unavailable.new("Kit did not answer: #{e.class.name.demodulize}", kind: timeout?(e) ? :timeout : :no_answer)
    rescue Faraday::Error => e
      @last_status = nil
      raise Unavailable, "Kit call failed: #{e.class.name.demodulize}"
    end

    def token_endpoint? = false

    # A read timeout is Faraday::TimeoutError. A connect timeout arrives as Faraday::ConnectionFailed whose cause is a
    # timeout class (Net::OpenTimeout). The class decides, the message text never does.
    def timeout?(error)
      error.is_a?(Faraday::TimeoutError) || error.cause.is_a?(Timeout::Error)
    end

    # A 2xx falls through to the schema check. Any other status is a plain Kit::Error.
    def raise_for_status!(response)
      case response.status
      when 400 then raise_bad_request!(response)
      when 401 then raise Unauthorized.new(unauthorized_message(response), status: 401)
      when 422 then raise Unprocessable.new(error_message(response), status: 422)
      when 429 then raise RateLimited.new("Kit rate limit", retry_after: retry_after(response))
      when 500..599 then raise Unavailable.new("Kit answered #{response.status}", status: response.status)
      when 200..299 then nil
      else raise unlisted(response)
      end
    end

    # On the token URL a 400 with error "invalid_grant" is InvalidGrant (message: Kit's error_description only).
    # Any other 400, or one whose body does not match OAUTH_ERROR, is the plain unlisted-status error: no body text.
    def raise_bad_request!(response)
      grant = token_endpoint? && invalid_grant_body(response)
      raise unlisted(response) unless grant

      raise InvalidGrant.new(grant["error_description"].presence || "Kit refused the grant", status: 400)
    end

    def invalid_grant_body(response)
      body = ResponseShapes.check!(ResponseShapes::OAUTH_ERROR, JSON.parse(response.body), secret: true)
      body if body["error"] == "invalid_grant"
    rescue JSON::ParserError, ShapeDrift
      nil
    end

    def unlisted(response)
      Error.new("Kit answered #{response.status}, which the contract does not list", status: response.status)
    end

    # The token URL can answer 401 with an OAuth-shaped body (RFC 6749), so the message is fixed and the body is
    # never read there.
    def unauthorized_message(response)
      token_endpoint? ? "Kit refused the client credentials" : error_message(response)
    end

    def retry_after(response)
      seconds = Integer(response.headers["Retry-After"], exception: false) || DEFAULT_RETRY_AFTER
      seconds.clamp(RETRY_AFTER_RANGE.min, RETRY_AFTER_RANGE.max)
    end

    def error_message(response)
      body = ResponseShapes.check!(ResponseShapes::KIT_ERRORS, JSON.parse(response.body))
      body["errors"].join("; ")
    rescue JSON::ParserError, ShapeDrift
      "Kit answered #{response.status} with an unexpected body"
    end

    def parse(response, shape)
      JSON.parse(response.body)
    rescue JSON::ParserError
      raise ShapeDrift.new(shape: ResponseShapes::NAMES.fetch(shape), paths: [ "" ], detail: "body is not JSON", status: response.status)
    end
  end
end
