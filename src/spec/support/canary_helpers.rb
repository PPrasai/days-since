# Helpers for the canary specs: the five Kit GET endpoints with their real fixtures, as WebMock stubs.
# Kit is only ever stubbed with a body from fixtures/external/kit/ (or one derived from it in the spec).
module CanaryHelpers
  TOKEN = "tok_SPEC_ONLY_abc123".freeze

  ENDPOINTS = {
    "kit.account.get" => [ "https://api.kit.com/v4/account", "account_get" ],
    "kit.subscribers.list" => [ "https://api.kit.com/v4/subscribers", "subscribers_list" ],
    "kit.subscribers.list_total" => [ "https://api.kit.com/v4/subscribers?include_total_count=true&per_page=1", "subscribers_list.total_count" ],
    "kit.tags.list" => [ "https://api.kit.com/v4/tags", "tags_list" ],
    "kit.webhook_endpoints.list" => [ "https://api.kit.com/v4/webhook_endpoints", "webhook_endpoints_list" ]
  }.freeze

  def spec_client
    Kit::Client.new(access_token: TOKEN, logger: Logger.new(nil))
  end

  # Stubs every GET endpoint with its real fixture. overrides is { endpoint id => { status:, body:, headers: } or :timeout }.
  def stub_kit_gets(overrides = {})
    ENDPOINTS.each do |id, (url, fixture)|
      stub_kit_get(id, overrides.fetch(id) { { status: 200, body: kit_body(fixture) } })
    end
  end

  def stub_kit_get(id, response)
    url = ENDPOINTS.fetch(id).first
    stub = stub_request(:get, url)
    return stub.to_timeout if response == :timeout

    stub.to_return(status: response[:status], body: response[:body].is_a?(String) ? response[:body] : response[:body].to_json, headers: response[:headers] || {})
  end

  # The real create-endpoint capture holds endpoint 6030 (the real list capture is empty: it was taken before the
  # endpoint existed). This is the list body Kit would send with that endpoint in it.
  def webhook_endpoints_body(status: "active", id: 6030)
    endpoint = kit_body("webhook_endpoints_create").fetch("webhook_endpoint").slice("id", "url", "events", "status")
    { "webhook_endpoints" => [ endpoint.merge("id" => id, "status" => status) ], "pagination" => kit_body("webhook_endpoints_list").fetch("pagination") }
  end

  def drifted_account_body
    body = kit_body("account_get").deep_dup
    body["account"]["plan"]["trial"] = body["account"]["plan"].delete("on_trial")
    body
  end

  # Runs a block with some ENV values set and puts every one of them back afterwards. nil removes the variable.
  def with_env(values)
    saved = values.keys.to_h { |key| [ key, ENV.key?(key) ? ENV[key] : :absent ] }
    values.each { |key, value| value.nil? ? ENV.delete(key) : ENV[key] = value }
    yield
  ensure
    saved.each { |key, value| value == :absent ? ENV.delete(key) : ENV[key] = value }
  end
end

RSpec.configure { |config| config.include CanaryHelpers }
