require "faraday"

module Kit
  # The only place the app talks to Kit (CON-001). Slice 0 has one method: #account.
  # It returns a Hash that has passed the runtime schema, or raises one typed Kit::Error. No retries here: jobs own them.
  class Client
    BASE_URL = "https://api.kit.com".freeze
    OPEN_TIMEOUT = 5 # seconds to connect
    READ_TIMEOUT = 10 # seconds to wait for the answer
    DEFAULT_RETRY_AFTER = 60 # seconds, when a 429 has no Retry-After header
    RETRY_AFTER_RANGE = (1..3600) # a Retry-After outside this is clamped

    attr_reader :connection, :last_status

    def initialize(access_token:, logger: Rails.logger)
      @connection = Faraday.new(
        url: BASE_URL,
        headers: { "Authorization" => "Bearer #{access_token}", "Accept" => "application/json" },
        request: { open_timeout: OPEN_TIMEOUT, read_timeout: READ_TIMEOUT }
      ) do |f|
        f.use Kit::Timing, logger: logger
        f.adapter Faraday.default_adapter
      end
    end

    # GET /v4/account (endpoint id kit.account.get)
    def account
      get("/v4/account", ResponseShapes::ACCOUNT_GET)
    end

    private

    def get(path, shape)
      response = connection.get(path)
      @last_status = response.status
      raise_for_status!(response)
      ResponseShapes.check!(shape, parse(response, shape), status: response.status)
    rescue Faraday::TimeoutError, Faraday::ConnectionFailed => e
      @last_status = nil
      raise Unavailable, "Kit did not answer: #{e.class.name.demodulize}"
    rescue Faraday::Error => e
      @last_status = nil
      raise Unavailable, "Kit call failed: #{e.class.name.demodulize}"
    end

    # CON-001 section 2.1. A 2xx falls through to the schema check. Any other status is a plain Kit::Error.
    def raise_for_status!(response)
      case response.status
      when 401 then raise Unauthorized.new(error_message(response), status: 401)
      when 422 then raise Unprocessable.new(error_message(response), status: 422)
      when 429 then raise RateLimited.new("Kit rate limit", retry_after: retry_after(response))
      when 500..599 then raise Unavailable.new("Kit answered #{response.status}", status: response.status)
      when 200..299 then nil
      else raise Error.new("Kit answered #{response.status}, which the contract does not list", status: response.status)
      end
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
