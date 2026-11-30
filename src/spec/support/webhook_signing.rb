require "openssl"

# Signs a Kit delivery the way Kit does, by the scheme SPK-days-since-001 verified:
# X-Kit-Signature = "t=<unix>,v1=<hex HMAC-SHA256(secret, "<t>.<raw_body>")>" (CON-days-since-002 section 1).
# Specs always use the test secret below, never a value from .env (SPEC section 5.4).
module WebhookSigning
  TEST_SECRET = "test_webhook_secret".freeze

  def sign_delivery(raw_body, secret: TEST_SECRET, t: Time.now.to_i)
    "t=#{t},v1=#{OpenSSL::HMAC.hexdigest('SHA256', secret, "#{t}.#{raw_body}")}"
  end

  # The full header set of a Kit delivery (User-Agent, content type, delivery id, signature).
  def webhook_headers(raw_body, secret: TEST_SECRET, t: Time.now.to_i, delivery: "19473722", signature: nil)
    {
      "User-Agent" => "Kit-Webhooks/2.0",
      "Content-Type" => "application/json",
      "X-Kit-Delivery" => delivery,
      "X-Kit-Signature" => signature || sign_delivery(raw_body, secret: secret, t: t)
    }.compact
  end

  # The captured fixture body (307 bytes, email already masked). Never edit the fixture.
  def created_raw_body
    kit_fixture("webhooks/subscriber_created").fetch("raw_body")
  end

  def tag_added_raw_body
    kit_fixture("webhooks/subscriber_tag_added").fetch("raw_body")
  end

  # A delivery body with the given events, as compact JSON like Kit sends. Each event is a hash
  # { id:, type:, subscriber_id: } (subscriber_id nil leaves data empty).
  def build_delivery(events, delivery_id: 19_473_722)
    JSON.generate(
      "delivery_id" => delivery_id,
      "events" => events.map do |event|
        data = event[:subscriber_id] ? { "subscriber" => { "id" => event[:subscriber_id] } } : {}
        { "id" => event.fetch(:id), "type" => event.fetch(:type, "subscriber.created"),
          "created" => "2026-11-29T14:10:59Z", "data" => data }
      end
    )
  end
end

# The real KIT_WEBHOOK_SECRET is in the process ENV because ./rd loads .env. Every example gets the
# test secret, and no previous secret, so a spec can never depend on (or print) a real value.
RSpec.configure do |config|
  config.include WebhookSigning

  config.around do |example|
    saved = ENV.to_h.slice("KIT_WEBHOOK_SECRET", "KIT_WEBHOOK_SECRET_PREVIOUS")
    ENV["KIT_WEBHOOK_SECRET"] = WebhookSigning::TEST_SECRET
    ENV.delete("KIT_WEBHOOK_SECRET_PREVIOUS")
    begin
      example.run
    ensure
      %w[KIT_WEBHOOK_SECRET KIT_WEBHOOK_SECRET_PREVIOUS].each do |name|
        saved.key?(name) ? ENV[name] = saved[name] : ENV.delete(name)
      end
    end
  end
end
