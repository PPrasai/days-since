require "rails_helper"

# AC-045 (Should): the busiest minute of the last hour stays under 300 Kit calls (CON-days-since-001 section 7).
RSpec.describe Canary::Checks::RateBudget do
  let(:store) { ActiveSupport::Cache::MemoryStore.new }
  let(:now) { Time.utc(2026, 12, 2, 3, 40, 30) }

  before { allow(Rails).to receive(:cache).and_return(store) }
  # The store expires entries by the clock, so the counts must be written and read at the same frozen time.
  around { |example| travel_to(now) { example.run } }

  def calls_in_minute(count, at:)
    count.times { Kit::RateCounter.record(now: at) }
  end

  def run = described_class.new(timeout_s: 30).call

  { 10 => "pass", 299 => "pass", 300 => "fail", 301 => "fail" }.each do |calls, status|
    it "gives #{status} for #{calls} calls in the busiest minute" do
      calls_in_minute(calls, at: now - 5.minutes)
      calls_in_minute(3, at: now - 20.minutes)

      result = run

      expect(result.status).to eq(status)
      expect(result.evidence).to eq("peak_per_minute" => calls)
    end
  end

  it "passes with peak 0 when there were no calls" do
    result = run

    expect(result.status).to eq("pass")
    expect(result.evidence).to eq("peak_per_minute" => 0)
  end

  it "ignores calls older than an hour" do
    calls_in_minute(400, at: now - 61.minutes)
    calls_in_minute(7, at: now - 59.minutes)

    expect(run.evidence).to eq("peak_per_minute" => 7)
  end

  it "counts the minute that is running now" do
    calls_in_minute(5, at: now)

    expect(run.evidence).to eq("peak_per_minute" => 5)
  end

  it "records an error, never a vacuous pass, when the cache store keeps nothing (NullStore)" do
    allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::NullStore.new)

    result = run

    expect(result.status).to eq("error")
    expect(result.evidence).to include("error_class" => "RateCounterUnavailable", "reason" => "rate counter not available here")
  end

  it "needs no Kit connection and makes no request" do
    run

    expect(a_request(:any, /.*/)).not_to have_been_made
  end
end
