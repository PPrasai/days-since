require "json_schemer"

module Kit
  # The runtime check for every Kit response. The schemas are the files in config/contracts/, which
  # script/contracts.py copies byte for byte from the frozen contracts. We never cast a body.
  module ResponseShapes
    DIR = Rails.root.join("config/contracts")

    def self.schema_from(file)
      JSONSchemer.schema(DIR.join("#{file}.schema.json"))
    end

    # Each constant is named like the schema in CON-days-since-001 section 2. We load only the ones in use.
    ACCOUNT_GET = schema_from("account_get")
    KIT_ERRORS = schema_from("kit_errors")
    SUBSCRIBERS_LIST = schema_from("subscribers_list")
    SUBSCRIBERS_LIST_TOTAL = schema_from("subscribers_list_total")
    SUBSCRIBERS_CREATE = schema_from("subscribers_create")
    OAUTH_TOKEN = schema_from("oauth_token")
    OAUTH_REFRESH = schema_from("oauth_refresh")
    OAUTH_ERROR = schema_from("oauth_error")
    TAGS_LIST = schema_from("tags_list")
    TAGS_CREATE = schema_from("tags_create")
    TAGS_TAG_SUBSCRIBER = schema_from("tags_tag_subscriber")
    WEBHOOK_ENDPOINTS_LIST = schema_from("webhook_endpoints_list")
    WEBHOOK_ENDPOINTS_CREATE = schema_from("webhook_endpoints_create")

    NAMES = {
      ACCOUNT_GET => "ACCOUNT_GET", KIT_ERRORS => "KIT_ERRORS", SUBSCRIBERS_LIST => "SUBSCRIBERS_LIST",
      SUBSCRIBERS_LIST_TOTAL => "SUBSCRIBERS_LIST_TOTAL", SUBSCRIBERS_CREATE => "SUBSCRIBERS_CREATE",
      TAGS_LIST => "TAGS_LIST", TAGS_CREATE => "TAGS_CREATE", TAGS_TAG_SUBSCRIBER => "TAGS_TAG_SUBSCRIBER", WEBHOOK_ENDPOINTS_LIST => "WEBHOOK_ENDPOINTS_LIST",
      WEBHOOK_ENDPOINTS_CREATE => "WEBHOOK_ENDPOINTS_CREATE",
      OAUTH_TOKEN => "OAUTH_TOKEN", OAUTH_REFRESH => "OAUTH_REFRESH", OAUTH_ERROR => "OAUTH_ERROR"
    }.freeze

    # Returns the body when it matches; raises Kit::ShapeDrift (with the JSON paths that failed) when not.
    # secret: true is for bodies that carry tokens (the OAuth ones). json_schemer's messages can repeat the value
    # that failed, so for those the error keeps the JSON pointers only.
    def self.check!(shape, body, status: nil, secret: false)
      errors = shape.validate(body).to_a
      return body if errors.empty?

      raise ShapeDrift.new(
        shape: NAMES.fetch(shape),
        paths: errors.flat_map { |e| failing_paths(e) }.uniq,
        detail: secret ? nil : errors.map { |e| e["error"] }.first(3).join("; "),
        status: status
      )
    end

    # The pointer of the object that failed, plus, for a missing required key, the pointer of the key itself
    # ("/account/plan/on_trial"), so the evidence names the field and not only its parent. Values are never read.
    def self.failing_paths(error)
      pointer = error["data_pointer"]
      missing = Array(error.dig("details", "missing_keys")).map { |key| "#{pointer}/#{key}" }
      [ pointer, *missing ]
    end
  end
end
