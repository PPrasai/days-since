require "rails_helper"
require "stringio"

# CON-days-since-002 section 2.1 (every row), I-03, I-04, I-06; AS QA-02; acceptance AC-020 and AC-025.
# Example names that contain "malformed" or "too_large" are selected by AC-025's `-e` filter.
RSpec.describe "POST /webhooks/kit", type: :request do
  let(:log_io) { StringIO.new }
  let(:capture_logger) { Logger.new(log_io) }
  let(:event_id) { "80d693f3-e779-4867-9792-ebeed2dad527" }
  let(:one_mib) { 1024 * 1024 }

  before do
    WebMock.disable_net_connect!
    Rails.logger.broadcast_to(capture_logger)
    freeze_time # "now" stays one value, so a t of now +/- 301 cannot flip across a second boundary
  end

  after do
    Rails.logger.stop_broadcasting_to(capture_logger)
    expect(WebMock).not_to have_requested(:any, /.*/) # I-06: no Kit call during the request
  end

  def deliver(raw_body, headers: nil, **sign)
    post "/webhooks/kit", params: raw_body, headers: headers || webhook_headers(raw_body, **sign)
  end

  def answer
    JSON.parse(response.body)
  end

  def fresh_id
    SecureRandom.uuid
  end

  def fresh_delivery(type: "subscriber.created")
    build_delivery([ { id: fresh_id, type: type, subscriber_id: 1 } ])
  end

  def expect_refused(status, error)
    expect(response).to have_http_status(status)
    expect(answer).to eq("error" => error)
    expect(Webhooks::Shapes::RESPONSE.valid?(answer)).to be(true)
    expect(WebhookEvent.count).to eq(0)
    expect(enqueued_jobs).to be_empty
  end

  def expect_still_working
    deliver(fresh_delivery)
    expect(response).to have_http_status(:ok)
    expect(answer).to eq("received" => 1, "duplicates" => 0)
    WebhookEvent.delete_all
    clear_enqueued_jobs
  end

  def log_text
    log_io.string
  end

  describe "a valid delivery" do
    it "stores one row with the stored columns and nothing more, and enqueues one job with the event id" do
      deliver(created_raw_body)

      expect(response).to have_http_status(:ok)
      expect(answer).to eq("received" => 1, "duplicates" => 0)
      expect(Webhooks::Shapes::RESPONSE.valid?(answer)).to be(true)

      expect(WebhookEvent.count).to eq(1)
      row = WebhookEvent.last
      expect(row.attributes.except("id", "created_at", "updated_at")).to eq(
        "kit_event_id" => event_id,
        "delivery_id" => 19_473_722,
        "event_type" => "subscriber.created",
        "kit_created_at" => Time.utc(2026, 11, 29, 14, 10, 59),
        "subscriber_id" => 4_412_206_103,
        "processed_at" => nil
      )
      expect(enqueued_jobs.size).to eq(1)
      expect(enqueued_jobs.first["job_class"]).to eq("ProcessDeliveryJob")
      expect(enqueued_jobs.first["arguments"]).to eq([ [ event_id ] ])
    end

    it "answers the same delivery again with duplicates: 1, still one row and no second job" do
      deliver(created_raw_body)
      deliver(created_raw_body)

      expect(response).to have_http_status(:ok)
      expect(answer).to eq("received" => 0, "duplicates" => 1)
      expect(WebhookEvent.count).to eq(1)
      expect(enqueued_jobs.size).to eq(1)
    end

    it "counts a seen id as a duplicate and enqueues only the new id" do
      deliver(created_raw_body)
      new_id = fresh_id
      body = build_delivery([ { id: event_id, subscriber_id: 4_412_206_103 }, { id: new_id, subscriber_id: 2 } ])
      deliver(body)

      expect(answer).to eq("received" => 1, "duplicates" => 1)
      expect(WebhookEvent.count).to eq(2)
      expect(enqueued_jobs.last["arguments"]).to eq([ [ new_id ] ])
    end

    it "counts a repeat inside one body as a duplicate (received + duplicates == events.length)" do
      body = build_delivery([ { id: event_id, subscriber_id: 1 }, { id: event_id, subscriber_id: 1 } ])
      deliver(body)

      expect(answer).to eq("received" => 1, "duplicates" => 1)
      expect(WebhookEvent.count).to eq(1)
    end

    it "stores an event with no subscriber (data: {}) with subscriber_id nil" do
      deliver(build_delivery([ { id: fresh_id, type: "subscriber.created" } ]))

      expect(response).to have_http_status(:ok)
      expect(WebhookEvent.last.subscriber_id).to be_nil
    end

    it "stores kit_created_at as nil when created is not ISO 8601, and still answers 200" do
      body = JSON.generate("delivery_id" => 1, "events" => [
        { "id" => fresh_id, "type" => "subscriber.created", "created" => "last Tuesday", "data" => {} }
      ])
      deliver(body)

      expect(response).to have_http_status(:ok)
      expect(WebhookEvent.last.kit_created_at).to be_nil
    end

    it "accepts the real subscriber_tag_added capture, re-signed, and stores its type" do
      deliver(tag_added_raw_body)

      expect(response).to have_http_status(:ok)
      expect(WebhookEvent.last.event_type).to eq("subscriber.tag_added")
    end

    it "accepts a delivery of 100 events" do
      deliver(build_delivery(Array.new(100) { { id: fresh_id, subscriber_id: 1 } }))

      expect(answer).to eq("received" => 100, "duplicates" => 0)
    end
  end

  describe "an enqueue that fails, and a delivery that arrives again" do
    it "keeps the enqueue inside the insert's transaction: the job setting does not defer it past the commit" do
      expect(ProcessDeliveryJob.enqueue_after_transaction_commit).to eq(false)
    end

    it "rolls the rows back and answers 500 when the enqueue raises, so Kit's retry is not a silent duplicate" do
      allow(ProcessDeliveryJob).to receive(:perform_later).and_raise(RuntimeError, "queue down")
      env_config = Rails.application.env_config
      saved = env_config["action_dispatch.show_exceptions"]
      env_config["action_dispatch.show_exceptions"] = :all
      begin
        deliver(created_raw_body)
      ensure
        env_config["action_dispatch.show_exceptions"] = saved
      end

      expect(response).to have_http_status(:internal_server_error)
      expect(WebhookEvent.count).to eq(0)
    end

    it "enqueues again, on a delivery of already-seen ids, for events unprocessed for over 5 minutes" do
      deliver(created_raw_body)
      expect(enqueued_jobs.size).to eq(1)

      travel_to(4.minutes.from_now) { deliver(created_raw_body) }
      expect(enqueued_jobs.size).to eq(1) # too recent: the first job may still be queued

      travel_to(6.minutes.from_now) { deliver(created_raw_body) }
      expect(answer).to eq("received" => 0, "duplicates" => 1)
      expect(enqueued_jobs.size).to eq(2)
      expect(enqueued_jobs.last["arguments"]).to eq([ [ event_id ] ])
      expect(WebhookEvent.count).to eq(1)
    end

    it "does not enqueue again for an old event that is already processed" do
      deliver(created_raw_body)
      WebhookEvent.update_all(processed_at: Time.current)

      travel_to(6.minutes.from_now) { deliver(created_raw_body) }

      expect(answer).to eq("received" => 0, "duplicates" => 1)
      expect(enqueued_jobs.size).to eq(1)
    end
  end

  describe "refusals (AC-020, QA-02)" do
    it "gives 401 bad_signature for a missing header, an empty header and a wrong v1" do
      body = created_raw_body
      headers = webhook_headers(body)

      post "/webhooks/kit", params: body, headers: headers.except("X-Kit-Signature")
      expect_refused(401, "bad_signature")

      post "/webhooks/kit", params: body, headers: headers.merge("X-Kit-Signature" => "")
      expect_refused(401, "bad_signature")

      wrong = "t=#{Time.now.to_i},v1=#{'0' * 64}"
      post "/webhooks/kit", params: body, headers: headers.merge("X-Kit-Signature" => wrong)
      expect_refused(401, "bad_signature")
      expect_still_working
    end

    it "gives 401 stale when t is 301 s old or 301 s ahead" do
      deliver(created_raw_body, t: Time.now.to_i - 301)
      expect_refused(401, "stale")

      deliver(created_raw_body, t: Time.now.to_i + 301)
      expect_refused(401, "stale")
      expect_still_working
    end

    it "gives bad_signature, not stale, for a malformed header whose t is also old" do
      header = "t=#{Time.now.to_i - 400},v1=#{'a' * 63}"
      deliver(created_raw_body, signature: header)

      expect_refused(401, "bad_signature")
    end

    it "refuses a valid delivery replayed 301 s later, and accepts the replay at 300 s with duplicates = n" do
      travel_back # this example moves the clock itself, with blocks
      signed_at = Time.now.to_i
      headers = webhook_headers(created_raw_body, t: signed_at)
      post "/webhooks/kit", params: created_raw_body, headers: headers
      expect(response).to have_http_status(:ok)
      jobs_before = enqueued_jobs.size

      travel_to(Time.at(signed_at + 300)) do
        post "/webhooks/kit", params: created_raw_body, headers: headers
        expect(response).to have_http_status(:ok)
        expect(answer).to eq("received" => 0, "duplicates" => 1)
      end

      travel_to(Time.at(signed_at + 301)) do
        post "/webhooks/kit", params: created_raw_body, headers: headers
        expect(response).to have_http_status(:unauthorized)
        expect(answer).to eq("error" => "stale")
      end
      expect(WebhookEvent.count).to eq(1)
      expect(enqueued_jobs.size).to eq(jobs_before)
    end

    it "checks the signature before the body: a stale delivery that is not JSON is 401 stale, not 400" do
      deliver("this is not json", t: Time.now.to_i - 301)
      expect_refused(401, "stale")
    end

    it "gives 401 for an unsigned body that is not JSON" do
      post "/webhooks/kit", params: "not json {", headers: webhook_headers("x").except("X-Kit-Signature")
      expect_refused(401, "bad_signature")
    end

    it "gives 401 for the same body signed with a wrong secret" do
      deliver(created_raw_body, secret: "some_other_secret")
      expect_refused(401, "bad_signature")
    end
  end

  describe "the order of work (size, signature, parse)" do
    it "gives 413 for an oversized body with a wrong signature (size first)" do
      body = "x" * (one_mib + 1)
      deliver(body, signature: "t=#{Time.now.to_i},v1=#{'0' * 64}")

      expect_refused(413, "too_large")
    end

    it "never parses JSON for an unsigned, a stale or a wrong-v1 body (verify before parse)" do
      body = created_raw_body # reads the fixture with JSON.parse, so load it before the spy
      allow(JSON).to receive(:parse).and_call_original
      allow(ActiveSupport::JSON).to receive(:decode).and_call_original

      post "/webhooks/kit", params: body, headers: webhook_headers(body).except("X-Kit-Signature")
      deliver(body, t: Time.now.to_i - 301)
      deliver(body, secret: "other")

      expect(JSON).not_to have_received(:parse)
      expect(ActiveSupport::JSON).not_to have_received(:decode)
    end

    it "verifies the signature before it parses, and never uses ActiveSupport::JSON.decode" do
      body = created_raw_body
      allow(Webhooks::Signature).to receive(:verify).and_call_original
      allow(JSON).to receive(:parse).and_call_original
      allow(ActiveSupport::JSON).to receive(:decode).and_call_original

      deliver(body)

      expect(response).to have_http_status(:ok)
      expect(Webhooks::Signature).to have_received(:verify).ordered
      expect(JSON).to have_received(:parse).ordered
      expect(ActiveSupport::JSON).not_to have_received(:decode)
    end
  end

  describe "malformed bodies (AC-025)" do
    {
      "not JSON" => "this is not json",
      "JSON but not an object" => "[1,2,3]",
      "a JSON scalar number" => "123",
      "a JSON scalar string" => '"x"',
      "empty events" => '{"delivery_id":1,"events":[]}',
      "event id not a uuid" => '{"delivery_id":1,"events":[{"id":"123","type":"subscriber.created","created":"2026-11-29T14:10:59Z","data":{}}]}',
      "subscriber id as a string" => '{"delivery_id":1,"events":[{"id":"80d693f3-e779-4867-9792-ebeed2dad527","type":"subscriber.created","created":"2026-11-29T14:10:59Z","data":{"subscriber":{"id":"4412206103"}}}]}',
      "delivery_id missing" => '{"events":[{"id":"80d693f3-e779-4867-9792-ebeed2dad527","type":"subscriber.created","created":"2026-11-29T14:10:59Z","data":{}}]}',
      "nested deeper than the JSON limit" => ("[" * 200) + ("]" * 200),
      "invalid UTF-8 inside a string" => "{\"delivery_id\":1,\"events\":[],\"x\":\"\xFF\xFE\"}".b
    }.each do |label, body|
      it "answers 400 malformed for #{label}, with no rows, no job, and a log line with the delivery id only" do
        deliver(body, delivery: "777")

        expect_refused(400, "malformed")
        expect(log_text).to include("777")
        expect(log_text).not_to match(/Canary2|first_name|email_address|canary@example\.com|"events"/)
        expect_still_working
      end
    end

    it "answers 400 malformed for 101 events" do
      body = build_delivery(Array.new(101) { { id: fresh_id, subscriber_id: 1 } })
      deliver(body)

      expect_refused(400, "malformed")
    end

    it "logs a sanitised delivery id: digits only, else unknown, never the raw header" do
      [ "", "abc", "12\nINJECTED", "someone@example.com", "9" * 40 ].each do |bad|
        deliver("not json", delivery: bad)
        expect_refused(400, "malformed")
      end
      headers = webhook_headers("not json").except("X-Kit-Delivery")
      post "/webhooks/kit", params: "not json", headers: headers
      expect(response).to have_http_status(:bad_request)

      expect(log_text).to include("delivery=unknown")
      expect(log_text).not_to match(/INJECTED|someone@example\.com|abc/)
    end

    it "keeps answering 401 with a hostile X-Kit-Delivery on a refused request" do
      deliver(created_raw_body, delivery: "12\nbad", signature: "nonsense")

      expect_refused(401, "bad_signature")
      expect(log_text).not_to include("bad\n")
    end
  end

  describe "too_large bodies (AC-025)" do
    it "answers 413 too_large for a correctly signed body of 1 MiB + 1 bytes, by Content-Length" do
      body = "x" * (one_mib + 1)
      deliver(body)

      expect_refused(413, "too_large")
      expect_still_working
    end

    it "does not refuse a body of exactly 1 MiB for size: it fails as malformed, which proves the boundary" do
      body = "x" * one_mib
      deliver(body)

      expect_refused(400, "malformed")
    end

    it "answers 413 too_large when the body has no Content-Length (chunked) and is over 1 MiB" do
      body = "x" * (one_mib + 1)
      # rack-test always adds CONTENT_LENGTH, so go through the app with a hand-built env.
      env = Rack::MockRequest.env_for("/webhooks/kit", method: "POST", input: body)
      env.delete("CONTENT_LENGTH")
      env["HTTP_TRANSFER_ENCODING"] = "chunked"
      env["CONTENT_TYPE"] = "application/json"
      webhook_headers(body).each { |name, value| env["HTTP_#{name.upcase.tr('-', '_')}"] = value }
      env["HTTP_CONTENT_TYPE"] = nil
      env.delete("HTTP_CONTENT_TYPE")
      status, _headers, rack_body = Rails.application.call(env)
      payload = +""
      rack_body.each { |chunk| payload << chunk }

      expect(status).to eq(413)
      expect(JSON.parse(payload)).to eq("error" => "too_large")
      expect(WebhookEvent.count).to eq(0)
      expect(enqueued_jobs).to be_empty
    end

    it "does not read the body when Content-Length already says it is too large" do
      expect_any_instance_of(ActionDispatch::Request).not_to receive(:raw_post)
      post "/webhooks/kit", params: "x" * (one_mib + 1), headers: webhook_headers("x")

      expect(response).to have_http_status(413)
    end
  end

  describe "the Rails log" do
    it "never holds the body of a valid delivery, or of any refusal" do
      deliver(created_raw_body)
      deliver(created_raw_body, t: Time.now.to_i - 301)
      deliver("not json")
      deliver("x" * (one_mib + 1))
      deliver(created_raw_body, secret: "wrong")

      expect(log_text).not_to match(/Canary2|first_name|email_address|canary@example\.com|"events"/)
    end
  end

  describe "secrets and content types" do
    it "accepts a v1 made with KIT_WEBHOOK_SECRET_PREVIOUS (rotation)" do
      ENV["KIT_WEBHOOK_SECRET_PREVIOUS"] = "old_webhook_secret"
      deliver(created_raw_body, secret: "old_webhook_secret")

      expect(response).to have_http_status(:ok)
    end

    it "gives 401 for every delivery when the secret is unset, even one signed with the empty string" do
      ENV.delete("KIT_WEBHOOK_SECRET")
      deliver(created_raw_body, secret: "")
      expect_refused(401, "bad_signature")

      ENV["KIT_WEBHOOK_SECRET"] = ""
      deliver(created_raw_body, secret: "")
      expect_refused(401, "bad_signature")
    end

    it "still verifies over the raw bytes with Content-Type text/plain" do
      deliver(created_raw_body, headers: webhook_headers(created_raw_body).merge("Content-Type" => "text/plain"))

      expect(response).to have_http_status(:ok)
    end

    it "still verifies over the raw bytes with Content-Type application/x-www-form-urlencoded" do
      deliver(created_raw_body, headers: webhook_headers(created_raw_body).merge("Content-Type" => "application/x-www-form-urlencoded"))

      expect(response).to have_http_status(:ok)
      expect(WebhookEvent.count).to eq(1)
    end

    it "answers a signed delivery with an old Chrome user agent 200, and an unsigned one 401 JSON, not 406" do
      chrome = "Mozilla/5.0 (Windows NT 10.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/50.0.2661.102 Safari/537.36"
      deliver(created_raw_body, headers: webhook_headers(created_raw_body).merge("User-Agent" => chrome))
      expect(response).to have_http_status(:ok)

      unsigned = webhook_headers(created_raw_body).except("X-Kit-Signature").merge("User-Agent" => chrome)
      deliver(created_raw_body, headers: unsigned)
      expect(response).to have_http_status(:unauthorized)
      expect(response.media_type).to eq("application/json")
      expect(answer).to eq("error" => "bad_signature")
    end
  end
end
