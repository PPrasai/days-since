require "rails_helper"

# CON-001 section 7 and AS section 3: Kit::RateCounter counts calls per minute for the rate_budget check.
RSpec.describe Kit::RateCounter do
  let(:store) { ActiveSupport::Cache::MemoryStore.new }
  let(:client) { Kit::Client.new(access_token: "tok_SPEC_ONLY", logger: Logger.new(log)) }
  let(:log) { StringIO.new }

  before { allow(Rails).to receive(:cache).and_return(store) }

  it "counts each call in the minute it was made" do
    stub_request(:get, "https://api.kit.com/v4/tags").to_return(status: 200, body: kit_body("tags_list").to_json)
    freeze_time do
      client.tags
      client.tags
      travel 61.seconds
      client.tags

      counts = described_class.counts_for_last_hour
      expect(counts.values).to contain_exactly(2, 1)
    end
  end

  it "counts a failed call (a 503 and a timeout) as a call" do
    freeze_time do
      stub_request(:get, "https://api.kit.com/v4/tags").to_return(status: 503)
      expect { client.tags }.to raise_error(Kit::Unavailable)
      stub_request(:get, "https://api.kit.com/v4/tags").to_timeout
      expect { client.tags }.to raise_error(Kit::Unavailable)

      expect(described_class.counts_for_last_hour.values.sum).to eq(2)
    end
  end

  it "ignores calls older than an hour" do
    freeze_time do
      described_class.record(now: 61.minutes.ago)
      described_class.record(now: 59.minutes.ago)

      expect(described_class.counts_for_last_hour.values).to eq([ 1 ])
    end
  end

  it "never breaks the Kit call it wraps when the cache raises" do
    allow(store).to receive(:write).and_raise(StandardError, "cache is down")
    stub = stub_request(:get, "https://api.kit.com/v4/tags").to_return(status: 200, body: kit_body("tags_list").to_json)

    expect { client.tags }.not_to raise_error
    expect(stub).to have_been_requested.once
    expect { described_class.record }.not_to raise_error
  end

  it "logs nothing and keeps no URL, header or token" do
    stub_request(:get, "https://api.kit.com/v4/tags").to_return(status: 200, body: kit_body("tags_list").to_json)
    client.tags

    expect(log.string).not_to include("SPEC_ONLY")
    expect(store.instance_variable_get(:@data).keys).to all(start_with(described_class::KEY_PREFIX))
  end

  it "says it is not available on a NullStore (the test default), so a check cannot pass on nothing" do
    allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::NullStore.new)

    expect(described_class.available?).to be(false)
  end

  it "says it is available on a real store" do
    expect(described_class.available?).to be(true)
  end
end
