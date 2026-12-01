require "faraday"

module Kit
  # The only place the app talks to Kit (CON-001). Slice 0 built #account; Slice 4 adds the five the canary checks need.
  # It returns a Hash that has passed the runtime schema, or raises one typed Kit::Error. No retries here: jobs own them.
  class Client
    include ErrorMapping

    BASE_URL = "https://api.kit.com".freeze
    OPEN_TIMEOUT = 5 # seconds to connect
    READ_TIMEOUT = 10 # seconds to wait for the answer
    # Kept here because other code names them as Kit::Client constants; the mapping itself is in ErrorMapping.
    DEFAULT_RETRY_AFTER = ErrorMapping::DEFAULT_RETRY_AFTER
    RETRY_AFTER_RANGE = ErrorMapping::RETRY_AFTER_RANGE

    attr_reader :connection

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

    # POST /v4/tags (endpoint id kit.tags.create). Kit answers 201 with the new tag. Whether it answers 200 or 422 for a
    # name that already exists is not captured, so callers accept any 2xx and handle 422 (Milestones::Tagger).
    def create_tag(name:)
      post("/v4/tags", { name: name }, ResponseShapes::TAGS_CREATE)
    end

    # POST /v4/tags/{tag_id}/subscribers/{subscriber_id} (endpoint id kit.tags.tag_subscriber), empty JSON body. Both ids
    # become integers before they enter the path, so a value like "1/../x" is refused here and nothing is sent.
    def tag_subscriber(tag_id:, subscriber_id:)
      post("/v4/tags/#{path_id(tag_id)}/subscribers/#{path_id(subscriber_id)}", {}, ResponseShapes::TAGS_TAG_SUBSCRIBER)
    end

    # POST /v4/webhook_endpoints (endpoint id kit.webhook_endpoints.create). Kit answers 201 with the new endpoint and its
    # signing secret, shown only now. The wire body is the captured one: url and a one-item events list. The answer
    # holds the secret, so a shape drift here names paths only (secret: true) and the secret never reaches an error.
    def create_webhook_endpoint(target_url:, event_name:)
      post("/v4/webhook_endpoints", { url: target_url, events: [ event_name ] }, ResponseShapes::WEBHOOK_ENDPOINTS_CREATE, secret: true)
    end

    private

    # Integer(text, 10) accepts digits only (no 0x, no spaces inside). It raises ArgumentError for anything else, and
    # to_s turns nil and floats into text that fails the same way. The result is an Integer, so it cannot carry a slash.
    def path_id(value)
      Integer(value.to_s, 10)
    end

    def get(path, shape, params: {})
      call(shape) { connection.get(path, params) }
    end

    def post(path, body, shape, secret: false)
      call(shape, secret: secret) { connection.post(path, body) }
    end
  end
end
