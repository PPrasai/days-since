require "json_schemer"

module Webhooks
  # The runtime schemas for the webhook endpoint, loaded from the files script/contracts.py copies out of
  # CON-days-since-002. Same pattern as Kit::ResponseShapes, kept out of Kit:: on purpose (CON-001 I-09).
  module Shapes
    DIR = Rails.root.join("config/contracts")

    def self.schema_from(file)
      JSONSchemer.schema(DIR.join("#{file}.schema.json"))
    end

    DELIVERY = schema_from("webhook_delivery")
    # Our own answers. Only the specs check it, so a drift in a response body is caught there.
    RESPONSE = schema_from("webhook_response")
  end
end
