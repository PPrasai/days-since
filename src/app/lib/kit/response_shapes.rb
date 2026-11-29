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

    NAMES = { ACCOUNT_GET => "ACCOUNT_GET", KIT_ERRORS => "KIT_ERRORS" }.freeze

    # Returns the body when it matches; raises Kit::ShapeDrift (with the JSON paths that failed) when not.
    def self.check!(shape, body, status: nil)
      errors = shape.validate(body).to_a
      return body if errors.empty?

      raise ShapeDrift.new(
        shape: NAMES.fetch(shape),
        paths: errors.map { |e| e["data_pointer"] }.uniq,
        detail: errors.map { |e| e["error"] }.first(3).join("; "),
        status: status
      )
    end
  end
end
