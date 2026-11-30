require "rails_helper"

# CON-days-since-003 section 1.1, sprint review resolution 9: four probes at our own /webhooks/kit. A forged, a
# stale and a replayed delivery must get 401, a fresh correctly signed one must get 200. No Kit call, no token.
RSpec.describe Canary::Checks::SignatureReplay do
  let(:base_url) { "https://rails.example.test" }
  let(:url) { "#{base_url}/webhooks/kit" }
  let(:now) { Time.utc(2026, 12, 2, 3, 20, 0) }
  let(:secret) { WebhookSigning::TEST_SECRET }
  let(:env) { { "PUBLIC_BASE_URL" => base_url, "KIT_WEBHOOK_SECRET" => secret } }
  let(:body) { kit_fixture("webhooks/subscriber_created").fetch("raw_body") }
  let(:seen) { [] }

  around { |example| travel_to(now) { example.run } }

  # Answers each probe with the next status of the list and records what it was sent.
  def stub_server(statuses, codes: %w[bad_signature stale stale])
    answers = statuses.each_with_index.map do |status, index|
      payload = status == 200 ? { received: 1, duplicates: 0 } : { error: codes.fetch(index, "bad_signature") }
      ->(request) { seen << request; { status: status, body: payload.to_json, headers: { "Content-Type" => "application/json" } } }
    end
    stub_request(:post, url).to_return(*answers)
  end

  def run(overrides = {}) = with_env(env.merge(overrides)) { described_class.new(timeout_s: 60).call }

  def header_parts(request)
    match = Webhooks::Signature::HEADER.match(request.headers["X-Kit-Signature"])
    { t: match[1].to_i, v1: match[2] }
  end

  def signature_for(t) = OpenSSL::HMAC.hexdigest("SHA256", secret, "#{t}.#{body}")

  describe "the probes" do
    it "sends forged, stale, replayed, fresh in that order, each built the way section 9 says" do
      stub_server([ 401, 401, 401, 200 ])

      run

      expect(seen.size).to eq(4)
      forged, stale, replayed, fresh = seen.map { |request| header_parts(request) }
      # forged: a well-formed header whose v1 is wrong
      expect(forged[:t]).to eq(now.to_i)
      expect(forged[:v1]).not_to eq(signature_for(forged[:t]))
      # stale: correct signature, 310 s old
      expect(stale).to eq(t: now.to_i - 310, v1: signature_for(now.to_i - 310))
      # replayed: correct signature, 600 s old
      expect(replayed).to eq(t: now.to_i - 600, v1: signature_for(now.to_i - 600))
      # fresh: correct signature, now
      expect(fresh).to eq(t: now.to_i, v1: signature_for(now.to_i))
    end

    it "posts the fixture body byte for byte, as JSON, with the delivery id header, to PUBLIC_BASE_URL/webhooks/kit" do
      stub_server([ 401, 401, 401, 200 ])

      run

      expect(seen.map(&:body).uniq).to eq([ body ])
      expect(seen.map { |r| r.headers["Content-Type"] }.uniq).to eq([ "application/json" ])
      expect(seen.map { |r| r.headers["X-Kit-Delivery"] }.uniq.first).to match(/\A[0-9]{1,12}\z/)
      expect(seen.map { |r| r.headers["User-Agent"] }.uniq).to eq([ "Kit-Webhooks/2.0" ])
    end

    it "passes with 401, 401, 401, 200 and lists each status with the error code from the body" do
      stub_server([ 401, 401, 401, 200 ], codes: %w[bad_signature stale stale])

      result = run

      expect(result.status).to eq("pass")
      expect(result.evidence["probes"]).to eq(
        [ { "name" => "forged", "status" => 401, "error" => "bad_signature" },
          { "name" => "stale", "status" => 401, "error" => "stale" },
          { "name" => "replayed", "status" => 401, "error" => "stale" },
          { "name" => "fresh", "status" => 200, "error" => nil } ]
      )
    end
  end

  describe "a wrong answer" do
    it "fails when the forged probe is accepted with 200, and lists all four statuses" do
      stub_server([ 200, 401, 401, 200 ])

      result = run

      expect(result.status).to eq("fail")
      expect(result.evidence["probes"].map { |p| p["status"] }).to eq([ 200, 401, 401, 200 ])
    end

    it "fails when the fresh probe is refused" do
      stub_server([ 401, 401, 401, 401 ], codes: %w[bad_signature stale stale bad_signature])

      expect(run.status).to eq("fail")
    end

    it "keeps no body, only the status and the error code" do
      stub_server([ 401, 401, 401, 200 ])

      expect(run.evidence.to_json).not_to include("Canary2", "canary@example.com", secret)
    end
  end

  describe "an error" do
    it "is error when a probe answers 5xx" do
      stub_server([ 401, 401, 503 ])

      result = run

      expect(result.status).to eq("error")
      expect(result.evidence["probes"][2]).to include("name" => "replayed", "status" => 503)
    end

    it "is error when the connection is refused, and names the probe" do
      stub_request(:post, url).to_raise(Errno::ECONNREFUSED)

      result = run

      expect(result.status).to eq("error")
      expect(result.evidence).to include("error_class" => "Errno::ECONNREFUSED")
      expect(result.evidence["probes"].first).to include("name" => "forged", "status" => nil)
    end

    it "is error on a timeout" do
      stub_request(:post, url).to_raise(Net::ReadTimeout)

      result = run

      expect(result.status).to eq("error")
      expect(result.evidence["error_class"]).to eq("Net::ReadTimeout")
    end

    it "is error, and sends no request, when KIT_WEBHOOK_SECRET is unset or blank" do
      [ nil, "", "   " ].each do |value|
        result = run("KIT_WEBHOOK_SECRET" => value)

        expect(result.status).to eq("error")
        expect(result.evidence).to include("error_class" => "NotConfigured", "setting" => "KIT_WEBHOOK_SECRET")
      end
      expect(a_request(:any, /.*/)).not_to have_been_made
    end

    it "is error when PUBLIC_BASE_URL is unset, and sends no request" do
      result = run("PUBLIC_BASE_URL" => nil)

      expect(result.status).to eq("error")
      expect(result.evidence).to include("setting" => "PUBLIC_BASE_URL")
      expect(a_request(:any, /.*/)).not_to have_been_made
    end

    it "stops starting probes when less than one probe's worst case is left of the time budget" do
      ticks = { at: now }
      slow = lambda do |_|
        ticks[:at] += 55
        nil
      end
      stub_server([ 401, 401, 401, 200 ])

      result = with_env(env) { described_class.new(timeout_s: 60, clock: -> { ticks[:at] }, sleeper: slow).call }
      # one probe ran and consumed no clock time here, so all four run: the clock only moves when we say so
      expect(result.status).to eq("pass")

      ticks[:at] = now + 55
      seen.clear
      stub_server([ 401, 401, 401, 200 ])
      late = with_env(env) { described_class.new(timeout_s: 60, clock: -> { ticks[:at] += 20 }, sleeper: slow).call }

      expect(late.status).to eq("error")
      expect(late.evidence["probes"].map { |p| p["status"] }).to include(nil)
    end
  end

  describe "the body" do
    it "is a byte-for-byte copy of the real captured delivery (the drift guard)" do
      copy = Rails.root.join("config/canary/subscriber_created.raw.json").binread

      expect(copy).to eq(body.b)
    end
  end

  it "uses open and read timeouts of 2 s and 5 s, so four probes fit in 60 s" do
    expect(described_class::OPEN_TIMEOUT).to eq(2)
    expect(described_class::READ_TIMEOUT).to eq(5)
  end
end
