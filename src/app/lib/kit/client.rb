require "faraday"

module Kit
  # The only place the app talks to Kit (CON-001). Slice 0 built #account; Slice 4 adds the five the canary checks need.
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
        f.use Kit::RateCounter
        f.use Kit::Timing, logger: logger
        f.request :json
        f.adapter Faraday.default_adapter
      end
    end

    # GET /v4/account (endpoint id kit.account.get)
    def account
      get("/v4/account", ResponseShapes::ACCOUNT_GET)
    end

    # GET /v4/subscribers?include_total_count=true&per_page=1 (endpoint id kit.subscribers.list_total). Returns the count.
    def subscriber_total
      body = get("/v4/subscribers?include_total_count=true&per_page=1", ResponseShapes::SUBSCRIBERS_LIST_TOTAL)
      body.dig("pagination", "total_count")
    end

    # GET /v4/subscribers (endpoint id kit.subscribers.list). after is the cursor from a previous page.
    def subscribers(after: nil)
      get("/v4/subscribers", ResponseShapes::SUBSCRIBERS_LIST, params: { after: after }.compact)
    end

    # GET /v4/tags (endpoint id kit.tags.list)
    def tags
      get("/v4/tags", ResponseShapes::TAGS_LIST)
    end

    # GET /v4/webhook_endpoints (endpoint id kit.webhook_endpoints.list)
    def webhook_endpoints
      get("/v4/webhook_endpoints", ResponseShapes::WEBHOOK_ENDPOINTS_LIST)
    end

    # POST /v4/subscribers (endpoint id kit.subscribers.create). Kit answers 201 with the new subscriber.
    def create_subscriber(email:, first_name:)
      post("/v4/subscribers", { email_address: email, first_name: first_name }, ResponseShapes::SUBSCRIBERS_CREATE)
    end

    private

    def get(path, shape, params: {})
      call(shape) { connection.get(path, params) }
    end

    def post(path, body, shape)
      call(shape) { connection.post(path, body) }
    end

    # One request, parsed through its schema, with Faraday failures turned into Kit::Unavailable.
    def call(shape)
      response = yield
      @last_status = response.status
      raise_for_status!(response)
      ResponseShapes.check!(shape, parse(response, shape), status: response.status)
    rescue Faraday::TimeoutError, Faraday::ConnectionFailed => e
      @last_status = nil
      raise Unavailable.new("Kit did not answer: #{e.class.name.demodulize}", kind: timeout?(e) ? :timeout : :no_answer)
    rescue Faraday::Error => e
      @last_status = nil
      raise Unavailable, "Kit call failed: #{e.class.name.demodulize}"
    end

    # A read timeout is Faraday::TimeoutError. A connect timeout arrives as Faraday::ConnectionFailed whose cause is a
    # timeout class (Net::OpenTimeout). The class decides, the message text never does.
    def timeout?(error)
      error.is_a?(Faraday::TimeoutError) || error.cause.is_a?(Timeout::Error)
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
