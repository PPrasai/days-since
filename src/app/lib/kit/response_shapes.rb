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
    TAGS_LIST = schema_from("tags_list")
    WEBHOOK_ENDPOINTS_LIST = schema_from("webhook_endpoints_list")

    NAMES = {
      ACCOUNT_GET => "ACCOUNT_GET", KIT_ERRORS => "KIT_ERRORS", SUBSCRIBERS_LIST => "SUBSCRIBERS_LIST",
      SUBSCRIBERS_LIST_TOTAL => "SUBSCRIBERS_LIST_TOTAL", SUBSCRIBERS_CREATE => "SUBSCRIBERS_CREATE",
      TAGS_LIST => "TAGS_LIST", WEBHOOK_ENDPOINTS_LIST => "WEBHOOK_ENDPOINTS_LIST"
    }.freeze

    # Returns the body when it matches; raises Kit::ShapeDrift (with the JSON paths that failed) when not.
    def self.check!(shape, body, status: nil)
      errors = shape.validate(body).to_a
      return body if errors.empty?

      raise ShapeDrift.new(
        shape: NAMES.fetch(shape),
        paths: errors.flat_map { |e| failing_paths(e) }.uniq,
        detail: errors.map { |e| e["error"] }.first(3).join("; "),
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
