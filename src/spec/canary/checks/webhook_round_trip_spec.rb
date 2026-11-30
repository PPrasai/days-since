require "rails_helper"

# AC-024 (CON-days-since-003 section 1.1, sprint review resolution 8): the Kit webhook endpoint is active, and a
# subscriber we create makes Kit send us subscriber.created. The check never keeps the email.
RSpec.describe Canary::Checks::WebhookRoundTrip do
  let(:endpoint_url) { "https://api.kit.com/v4/webhook_endpoints" }
  let(:create_url) { "https://api.kit.com/v4/subscribers" }
  let(:created_id) { kit_body("subscribers_create").dig("subscriber", "id") }
  let(:now) { Time.utc(2026, 12, 2, 3, 10, 0) }
  # A clock the sleeper moves, so no example waits for real.
  let(:ticks) { { at: now } }
  let(:clock) { -> { ticks[:at] } }
  let(:on_sleep) { ->(_seconds) { } }
  let(:sleeper) { ->(seconds) { ticks[:at] += seconds; on_sleep.call(seconds) } }
  let(:check) { described_class.new(client: spec_client, clock: clock, sleeper: sleeper, timeout_s: 180) }
  let(:env) { { "KIT_WEBHOOK_ENDPOINT_ID" => "6030", "CANARY_EMAIL_TEMPLATE" => "canary+{n}@example.com" } }

  def stub_endpoints(status: "active", id: 6030) = stub_request(:get, endpoint_url).to_return(status: 200, body: webhook_endpoints_body(status: status, id: id).to_json)
  def stub_create(status: 201, body: kit_body("subscribers_create")) = stub_request(:post, create_url).to_return(status: status, body: body.to_json)
  def run = with_env(env) { check.call }

  around { |example| travel_to(now) { example.run } }

  describe "the happy path" do
    let(:on_sleep) do
      calls = 0
      lambda do |_seconds|
        calls += 1
        WebhookEvent.create!(kit_event_id: "evt-1", event_type: "subscriber.created", subscriber_id: created_id) if calls == 2
      end
    end

    it "passes when the event arrives on the second poll, and keeps ids and times but never the email" do
      stub_endpoints
      stub_create

      result = run

      expect(result.status).to eq("pass")
      expect(result.evidence).to include("endpoint_id" => 6030, "endpoint_status" => "active", "subscriber_id" => created_id, "wait_seconds" => 4)
      expect(result.evidence.to_json).not_to include("@")
      expect(a_request(:post, create_url).with { |req| JSON.parse(req.body) == { "email_address" => "canary+#{now.to_i}@example.com", "first_name" => "Canary" } }).to have_been_made.once
    end
  end

  describe "no event" do
    it "fails after 120 s on the stubbed clock, inside the manifest limit of 180 s" do
      stub_endpoints
      stub_create

      result = run

      expect(result.status).to eq("fail")
      expect(result.evidence).to include("failure" => "no_event", "wait_seconds" => 120, "subscriber_id" => created_id, "endpoint_status" => "active")
      expect(2 * described_class::KIT_CALL_BUDGET_S + described_class::WAIT_SECONDS).to be <= 180
    end

    it "ignores an event of another type, another subscriber, or one that existed before the check started" do
      stub_endpoints
      stub_create
      WebhookEvent.create!(kit_event_id: "old", event_type: "subscriber.created", subscriber_id: created_id, created_at: now - 1.minute)
      WebhookEvent.create!(kit_event_id: "tag", event_type: "subscriber.tag_add", subscriber_id: created_id)
      WebhookEvent.create!(kit_event_id: "other", event_type: "subscriber.created", subscriber_id: created_id + 1)

      result = run

      expect(result.status).to eq("fail")
      expect(result.evidence).to include("failure" => "no_event", "wait_seconds" => 120, "subscriber_id" => created_id)
    end
  end

  describe "the endpoint" do
    it "fails with the endpoint status when it is not active, and creates no subscriber" do
      stub_endpoints(status: "disabled")

      result = run

      expect(result.status).to eq("fail")
      expect(result.evidence).to include("failure" => "endpoint_not_active", "endpoint_id" => 6030, "endpoint_status" => "disabled")
      expect(a_request(:post, create_url)).not_to have_been_made
    end

    it "fails when endpoint 6030 is not listed, and creates no subscriber" do
      stub_endpoints(id: 7777)

      result = run

      expect(result.status).to eq("fail")
      expect(result.evidence).to include("failure" => "endpoint_missing", "endpoint_id" => 6030)
      expect(a_request(:post, create_url)).not_to have_been_made
    end

    it "is an error, naming the setting, when KIT_WEBHOOK_ENDPOINT_ID is unset, and calls Kit not at all" do
      result = with_env(env.merge("KIT_WEBHOOK_ENDPOINT_ID" => nil)) { check.call }

      expect(result.status).to eq("error")
      expect(result.evidence).to include("error_class" => "NotConfigured", "setting" => "KIT_WEBHOOK_ENDPOINT_ID")
      expect(a_request(:any, /api\.kit\.com/)).not_to have_been_made
    end
  end

  describe "the template (development leaves it unset)" do
    it "is an error 'not configured here' and creates nothing when CANARY_EMAIL_TEMPLATE is unset, after the endpoint read" do
      stub_endpoints

      result = with_env(env.merge("CANARY_EMAIL_TEMPLATE" => nil)) { check.call }

      expect(result.status).to eq("error")
      expect(result.evidence).to include("error_class" => "NotConfigured", "setting" => "CANARY_EMAIL_TEMPLATE", "reason" => "not configured here", "endpoint_status" => "active")
      expect(a_request(:get, endpoint_url)).to have_been_made.once
      expect(a_request(:post, create_url)).not_to have_been_made
    end

    it "is an error, and sends no request, when the template has no {n}" do
      stub_endpoints

      result = with_env(env.merge("CANARY_EMAIL_TEMPLATE" => "canary@example.com")) { check.call }

      expect(result.status).to eq("error")
      expect(result.evidence).to include("setting" => "CANARY_EMAIL_TEMPLATE")
      expect(a_request(:post, create_url)).not_to have_been_made
    end
  end

  describe "Kit errors (AC-044)" do
    [ [ 429, "rate_limited" ], [ 503, "unavailable" ] ].each do |status, reason|
      it "makes #{status} on the endpoint list an error" do
        stub_request(:get, endpoint_url).to_return(status: status, body: "")

        result = run

        expect(result.status).to eq("error")
        expect(result.evidence).to include("http_status" => status, "reason" => reason)
        expect(a_request(:post, create_url)).not_to have_been_made
      end

      it "makes #{status} on the subscriber create an error" do
        stub_endpoints
        stub_request(:post, create_url).to_return(status: status, body: "")

        result = run

        expect(result.status).to eq("error")
        expect(result.evidence).to include("http_status" => status, "reason" => reason)
      end
    end

    it "makes a timeout on the endpoint list an error" do
      stub_request(:get, endpoint_url).to_raise(Faraday::TimeoutError)

      expect(run.evidence).to include("reason" => "timeout", "error_class" => "Kit::Unavailable")
    end

    it "makes a timeout on the create an error" do
      stub_endpoints
      stub_request(:post, create_url).to_raise(Faraday::TimeoutError)

      result = run

      expect(result.status).to eq("error")
      expect(result.evidence).to include("reason" => "timeout")
    end

    it "makes a 422 from the create a fail with a fixed reason code, and keeps neither Kit's message nor a token" do
      stub_endpoints
      stub_request(:post, create_url).to_return(status: 422, body: { errors: [ "Email address is invalid" ] }.to_json)

      result = run

      expect(result.status).to eq("fail")
      expect(result.evidence).to include("failure" => "rejected", "http_status" => 422)
      expect(result.evidence.keys).not_to include("message")
      expect(result.evidence.to_json).not_to include("Email address is invalid")
      expect(result.evidence.to_json).not_to include(CanaryHelpers::TOKEN)
    end

    it "names the failing JSON paths when the endpoint list is not the shape we recorded" do
      body = webhook_endpoints_body
      body["webhook_endpoints"].first.delete("url")
      body["webhook_endpoints"].first.delete("events")
      stub_request(:get, endpoint_url).to_return(status: 200, body: body.to_json)

      result = run

      expect(result.status).to eq("error")
      expect(result.evidence).to include("reason" => "shape_drift", "error_class" => "Kit::ShapeDrift")
      expect(result.evidence["paths"]).to include("/webhook_endpoints/0/url", "/webhook_endpoints/0/events")
      expect(a_request(:post, create_url)).not_to have_been_made
    end

    it "makes a 401 an error for this check (token_health owns the auth signal)" do
      stub_request(:get, endpoint_url).to_return(status: 401, body: kit_body("account_get.401").to_json)

      result = run

      expect(result.status).to eq("error")
      expect(result.evidence).to include("reason" => "unauthorized")
    end
  end

  # AC-024's last clause: "the board SHALL show the check as failing". Run through RunCheckJob, so the CheckRun and
  # the incident are the real rows, then read the public page and the public JSON.
  describe "on the public board", type: :request do
    it "shows the webhook_round_trip row as fail on the page and in the JSON, with one open incident and both signs investigating" do
      allow(Canary::KitAccess).to receive(:client).and_return(spec_client)
      stub_endpoints(status: "disabled")

      with_env(env) { RunCheckJob.perform_now("webhook_round_trip") }
      get "/"
      row = board_page.at_css('li.check[data-check-id="webhook_round_trip"]')
      page_signs = board_page.css("section.sign .sign-state").map { |node| node.text.strip }
      get "/incidents.json"
      json = board_json

      expect(row.at_css(".check-status").text.strip).to eq("fail")
      expect(page_signs).to eq(%w[investigating investigating])
      expect(json.fetch("checks").find { |c| c["id"] == "webhook_round_trip" }).to include("status" => "fail")
      expect(json.fetch("incidents").map { |i| [ i["check_id"], i["state"] ] }).to eq([ %w[webhook_round_trip open] ])
      expect(json.fetch("signs").values.map { |s| s["state"] }).to eq(%w[investigating investigating])
    end
  end

  describe "no Kit connection yet (Part A)" do
    it "records an error that says not connected, because the default client is the KitAccess seam" do
      result = with_env(env) { described_class.new(clock: clock, sleeper: sleeper, timeout_s: 180).call }

      expect(result.status).to eq("error")
      expect(result.evidence).to include("error_class" => "Kit::NotConnected", "reason" => "not_connected")
    end
  end
end
