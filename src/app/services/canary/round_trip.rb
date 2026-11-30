module Canary
  # Kept on purpose, and empty on purpose (DIS-days-since-003). ProcessDeliveryJob still calls observe once per
  # subscriber.created, but the webhook_round_trip check does not use it: it reads the WebhookEvent row, which is
  # the proof and is visible from every process. event is the WebhookEvent row.
  module RoundTrip
    def self.observe(event)
    end
  end
end
