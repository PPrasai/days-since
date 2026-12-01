require "rails_helper"

# Slice 3 (CAP-004), AC-032 first half, SPEC section 5.3: the job that tags the subscriber who reached a milestone.
# Kit is WebMock only. Every connection has 30 hours left, so fresh_token never refreshes and the token URL is never hit.
RSpec.describe TagMilestoneJob, type: :job do
  include_context "fake kit env"

  let(:now) { Time.utc(2026, 12, 2, 10, 0, 0) }
  let(:connection) { milestone_connection(baseline: 98) }
  # The clock moves first, so the connection's 30 hours are counted from the fake now.
  before { travel_to(now) }
  let!(:milestone) { Milestone.create!(kit_connection_id: connection.id, threshold: 100, kit_subscriber_id: MilestoneHelpers::SUBSCRIBER_ID) }

  describe "tagging" do
    it "J1 uses the tag that is already listed (no create) and stores tagged_at from Kit's answer" do
      stub_tags_list(tags_body([ "other", "milestone-reader" ]))
      create = stub_tag_create
      tag = stub_request(:post, tag_subscriber_url(tag_id: MilestoneHelpers::TAG_ID + 1)).to_return(status: 201, body: kit_body("tags_tag_subscriber").to_json)

      described_class.perform_now(milestone.id)

      expect(create).not_to have_been_requested
      expect(tag).to have_been_requested.once
      expect(milestone.reload.tagged_at).to eq(Time.iso8601(kit_body("tags_tag_subscriber").dig("subscriber", "tagged_at")))
    end

    it "J2 creates the tag once, with the manifest name, when the real list holds only days-since-canary, then tags" do
      list = stub_tags_list(kit_body("tags_list"))
      create = stub_tag_create
      stub_tag_subscriber

      described_class.perform_now(milestone.id)

      expect(list).to have_been_requested.once
      expect(create.with(body: { "name" => "milestone-reader" }.to_json)).to have_been_requested.once
      expect(a_request(:post, tag_subscriber_url)).to have_been_made.once
      expect(milestone.reload.tagged_at).to eq(Time.utc(2026, 12, 2, 10, 0, 6))
    end

    it "matches the tag name without regard to case or outer spaces, and uses the lowest id when two match" do
      stub_tags_list(tags_body([ "other", " Milestone-Reader ", "milestone-reader" ]))
      lowest = stub_tag_subscriber(tag_id: MilestoneHelpers::TAG_ID + 1)

      described_class.perform_now(milestone.id)

      expect(lowest).to have_been_requested.once
      expect(a_request(:post, MilestoneHelpers::TAGS_URL)).not_to have_been_made
    end

    it "J3 carries on when the create answers 422 but a second list now has the tag (a parallel job made it)" do
      stub_tags_list(kit_body("tags_list"), tags_body([ "milestone-reader" ]))
      stub_request(:post, MilestoneHelpers::TAGS_URL).to_return(status: 422, body: kit_body("subscribers_create.422").to_json) # built, no real capture
      tag = stub_tag_subscriber

      described_class.perform_now(milestone.id)

      expect(tag).to have_been_requested.once
      expect(milestone.reload.tagged_at).to be_present
    end

    it "J3 raises Unprocessable and tags nobody when the create answers 422 and the tag is still absent" do
      stub_tags_list(kit_body("tags_list"))
      stub_request(:post, MilestoneHelpers::TAGS_URL).to_return(status: 422, body: kit_body("subscribers_create.422").to_json)
      tag = stub_tag_subscriber

      expect { described_class.perform_now(milestone.id) }.to raise_error(Kit::Unprocessable)

      expect(tag).not_to have_been_requested
      expect(milestone.reload.tagged_at).to be_nil
    end

    it "J4 raises TagListIncomplete and creates nothing when the first page says there is a next page and lacks the tag" do
      stub_tags_list(tags_body([ "other" ], has_next_page: true))
      create = stub_tag_create

      expect { described_class.perform_now(milestone.id) }.to raise_error(Milestones::Tagger::TagListIncomplete)

      expect(create).not_to have_been_requested
      expect(milestone.reload.tagged_at).to be_nil
    end

    it "stores the current time, and logs only a class name, when Kit's tagged_at is not an ISO 8601 time" do
      stub_tagging(tagged_at: "yesterday-ish")

      log = captured_log { described_class.perform_now(milestone.id) }

      expect(milestone.reload.tagged_at).to eq(now)
      expect(log).to include("Milestones::Tagger")
      expect(log).not_to include("yesterday-ish")
    end
  end

  describe "idempotence" do
    it "J5 makes no Kit call for a row that is already tagged, and returns quietly for a row that is gone" do
      milestone.update!(tagged_at: now - 1.hour)

      described_class.perform_now(milestone.id)
      described_class.perform_now(milestone.id + 1000)

      expect(kit_requests).not_to have_been_made
      expect(milestone.reload.tagged_at).to eq(now - 1.hour)
    end
  end

  # AC-032, first half: Kit answers the tag request with an error on every try. KitRetry makes one try and three
  # retries, so four requests in all. The queue is not drained by a block: each retry is read from the test adapter
  # (its time is in :at) and run by hand at that time, so the wait of every retry can be checked.
  describe "retries on a rate limit or an outage (J6)" do
    # The tag exists already, so the only call that can fail is the tag request.
    before { stub_tags_list(tags_body([ "milestone-reader" ])) }

    def enqueued = ActiveJob::Base.queue_adapter.enqueued_jobs

    # Try 1, then each retry in turn. Returns [waits in seconds, the error the last try raised].
    def run_all_tries
      described_class.perform_now(milestone.id)
      waits = []
      raised = nil
      3.times do
        entry = enqueued.last
        waits << (entry[:at] - Time.current.to_f).round
        travel_to(Time.at(entry[:at]).utc)
        begin
          ActiveJob::Base.execute(entry)
        rescue Kit::Error => e
          raised = e
        end
      end
      [ waits, raised ]
    end

    {
      "429 with no Retry-After header" => [ { status: 429, body: "" }, [ 60, 60, 60 ], Kit::RateLimited ],
      "429 with Retry-After 30" => [ { status: 429, body: "", headers: { "Retry-After" => "30" } }, [ 30, 30, 30 ], Kit::RateLimited ],
      "503" => [ { status: 503, body: "" }, [ 5, 10, 20 ], Kit::Unavailable ],
      "a timeout" => [ :timeout, [ 5, 10, 20 ], Kit::Unavailable ]
    }.each do |name, (answer, expected_waits, error_class)|
      it "AC-032 (429/503): after #{name} on every try it sends 4 requests, waits #{expected_waits.join(', ')} s, raises #{error_class} and leaves tagged_at nil" do
        stub = stub_request(:post, tag_subscriber_url)
        answer == :timeout ? stub.to_timeout : stub.to_return(**answer)

        waits, raised = run_all_tries

        expect(a_request(:post, tag_subscriber_url)).to have_been_made.times(4)
        expect(waits).to eq(expected_waits)
        expect(raised).to be_a(error_class)
        expect(enqueued.size).to eq(3) # no fifth try is queued
        expect(milestone.reload.tagged_at).to be_nil
      end
    end

    it "recovers when the second try works: tagged_at is stored and no more retries are queued" do
      stub_request(:post, tag_subscriber_url).to_return({ status: 503, body: "" }, { status: 201, body: kit_body("tags_tag_subscriber").to_json })

      described_class.perform_now(milestone.id)
      travel_to(Time.at(enqueued.last[:at]).utc)
      ActiveJob::Base.execute(enqueued.last)

      expect(milestone.reload.tagged_at).to be_present
      expect(enqueued.size).to eq(1)
    end
  end

  describe "errors that waiting cannot fix (J7)" do
    it "tries exactly once, queues no retry and raises, for Unauthorized, ConnectionLost, NotConnected and ShapeDrift" do
      stub_tags_list(tags_body([ "milestone-reader" ]))
      drift = kit_body("tags_tag_subscriber").deep_dup.tap { |b| b["subscriber"]["id"] = "not-an-int" }
      answers = {
        Kit::Unauthorized => -> { stub_request(:post, tag_subscriber_url).to_return(status: 401, body: kit_body("account_get.401").to_json) },
        Kit::ShapeDrift => -> { stub_request(:post, tag_subscriber_url).to_return(status: 201, body: drift.to_json) },
        Kit::ConnectionLost => -> { connection.update!(status: "lost") },
        Kit::NotConnected => -> { connection.destroy }
      }

      answers.each do |error_class, arrange|
        arrange.call
        expect { described_class.perform_now(milestone.id) }.to raise_error(error_class)
        expect(ActiveJob::Base.queue_adapter.enqueued_jobs).to be_empty, error_class.name
        connection.update!(status: "active") if error_class == Kit::ConnectionLost
      end
      expect(a_request(:post, tag_subscriber_url)).to have_been_made.times(2) # the first two only; the last two never reached Kit
    end

    it "J8 keeps the token and Kit's text out of the whole log, whichever way a run ends" do
      stub_tags_list(tags_body([ "milestone-reader" ]))
      stub_request(:post, tag_subscriber_url).to_return(status: 422, body: { errors: [ "Kit-said-LEAKWORD owner@example.org" ] }.to_json)

      log = captured_log do
        expect { described_class.perform_now(milestone.id) }.to raise_error(Kit::Unprocessable)
      end

      expect(log).not_to include("access-old", "LEAKWORD", "owner@example.org", "Bearer")
    end
  end

  # Review I2: a burst (100, 1000, 1337) queues three of these jobs, and Solid Queue runs three worker threads. The jobs
  # must not run side by side, or each could list no tag and create it. The test adapter does not enforce the limit, so
  # the settings are asserted here and the one-create rule is asserted on jobs run one after the other.
  describe "one tag creation across a burst (I2)" do
    it "runs one at a time, under one shared key, so a parallel create cannot happen" do
      expect(described_class.concurrency_limit).to eq(1)
      expect(described_class.concurrency_key.call(milestone.id)).to eq("kit_milestone_tag")
      expect(described_class.concurrency_key.call(milestone.id + 1)).to eq("kit_milestone_tag")
    end

    it "asks Kit to create the tag at most once across the three jobs of a burst" do
      rows = [ 1000, 1337 ].map { |t| Milestone.create!(kit_connection_id: connection.id, threshold: t, kit_subscriber_id: MilestoneHelpers::SUBSCRIBER_ID) } << milestone
      empty = tags_body([])
      stub_request(:get, MilestoneHelpers::TAGS_URL).to_return({ status: 200, body: empty.to_json }, { status: 200, body: tags_body([ "milestone-reader" ]).to_json })
      create = stub_tag_create
      stub_tag_subscriber

      rows.each { |row| described_class.perform_now(row.id) }

      expect(create).to have_been_requested.once
      expect(rows.map { |row| row.reload.tagged_at }).to all(be_present)
    end
  end

  it "does not defer its enqueue to after a transaction commit, like the other jobs" do
    expect(described_class.enqueue_after_transaction_commit).to be(false)
  end
end
