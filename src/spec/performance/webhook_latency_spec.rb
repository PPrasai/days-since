require "rails_helper"

# AS QA-01, CON-days-since-002 I-08, acceptance AC-022: a signed delivery of 100 events is answered fast.
# The numbers come from the Docker container's SQLite, so they are not the VPS numbers (that is AC-023's
# live timing). The spec prints p50, p95 and max so the evaluator's output.txt carries them.
RSpec.describe "Webhook latency (QA-01)", type: :request do
  let(:p95_limit) { 1.0 }
  let(:max_limit) { 10.0 }

  # One helper for both examples: nearest-rank p95 and the verdict against the QA-01 limits.
  def percentile(sorted, fraction)
    sorted[(fraction * sorted.size).ceil - 1]
  end

  def verdict(samples)
    sorted = samples.sort
    ok = percentile(sorted, 0.95) < p95_limit && sorted.last < max_limit
    ok ? :pass : :fail
  end

  def timed_post(raw_body)
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    post "/webhooks/kit", params: raw_body, headers: webhook_headers(raw_body)
    Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
  end

  # Every event id is a fresh UUID, so every delivery inserts 100 new rows.
  def fresh_delivery(index)
    build_delivery(Array.new(100) { { id: SecureRandom.uuid, subscriber_id: 4_412_206_103 } }, delivery_id: index + 1)
  end

  it "answers 50 signed deliveries of 100 new events with 200, p95 < 1 s and max < 10 s" do
    bodies = Array.new(50) { |index| fresh_delivery(index) }
    expect(bodies.first.bytesize).to be < Webhooks::Signature::MAX_BODY_BYTES

    samples = bodies.map do |body|
      seconds = timed_post(body)
      expect(response).to have_http_status(:ok)
      expect(JSON.parse(response.body)).to eq("received" => 100, "duplicates" => 0)
      seconds
    end

    sorted = samples.sort
    puts format("webhook latency over %d deliveries of 100 events (%d bytes each): p50=%.3fs p95=%.3fs max=%.3fs",
                samples.size, bodies.first.bytesize, percentile(sorted, 0.5), percentile(sorted, 0.95), sorted.last)

    expect(WebhookEvent.count).to eq(5000)
    expect(enqueued_jobs.size).to eq(50)
    expect(verdict(samples)).to eq(:pass)
    expect(percentile(sorted, 0.95)).to be < p95_limit
    expect(sorted.last).to be < max_limit
  end

  it "detects a slow ingest: a stub that takes 1.1 s per delivery fails the verdict (the check can fail)" do
    allow(Webhooks::Ingest).to receive(:call) do
      sleep 1.1
      Webhooks::Ingest::Result.new(received: 0, duplicates: 0)
    end

    samples = Array.new(3) { |index| timed_post(fresh_delivery(index)) }

    expect(samples.min).to be >= 1.1
    expect(verdict(samples)).to eq(:fail)
  end
end
