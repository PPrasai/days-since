require "rails_helper"

# Slice 3 (CAP-004), AC-030: Milestones::Detector, the real CON-days-since-003 section 2.4 rule, I-10 and QA-04.
# A milestone is recorded for every manifest threshold m with baseline < m <= the Kit total, once, and only the insert
# that wins the unique index enqueues the tag job. Kit is WebMock only. Totals are mostly handed in through client:
# (a FixedTotal), so the examples are about the rule and not about HTTP.
RSpec.describe Milestones::Detector, type: :job do
  include_context "fake kit env"

  # A client that only knows the total. A plain object, not a double, because the threaded examples share it.
  FixedTotal = Struct.new(:total) do
    def subscriber_total = total
  end

  let(:now) { Time.utc(2026, 12, 2, 10, 0, 0) }
  let(:thresholds) { Canary::Manifest.milestones }

  before { travel_to(now) }

  # One connection with the given baseline; any earlier one is removed so a loop can start again.
  def connect_with(baseline, **attributes)
    KitConnection.delete_all
    milestone_connection(baseline: baseline, **attributes)
  end

  def detect(total, event: make_subscriber_event, **options)
    described_class.call(event, client: FixedTotal.new(total), **options)
  end

  def recorded = Milestone.order(:threshold).pluck(:threshold)

  describe "recording (D1 to D6)" do
    it "D1 records milestone 100 with the event's subscriber when the total goes from 98 to 100, and queues one tag job and one delayed correctness run" do
      connection = connect_with(98)

      detect(100)

      row = Milestone.sole
      expect(row).to have_attributes(kit_connection_id: connection.id, threshold: 100, kit_subscriber_id: MilestoneHelpers::SUBSCRIBER_ID, tagged_at: nil)
      expect(row.created_at).to be_within(1.second).of(now)
      expect(row.updated_at).to be_within(1.second).of(now)
      expect(TagMilestoneJob).to have_been_enqueued.exactly(:once).with(row.id)
      expect(RunCheckJob).to have_been_enqueued.exactly(:once).with("milestone_correctness").at(now + 11.minutes)
    end

    it "D2 (I-10) gives a baseline of 150 no row for 100, at totals 150, 999 and 1000, and the 1000 row appears at 1000" do
      connect_with(150)

      detect(150)
      detect(999)
      expect(recorded).to eq([])

      detect(1000)
      expect(recorded).to eq([ 1000 ])
    end

    it "D2 does not record a threshold equal to the baseline, and does record it for a baseline one below" do
      connect_with(100)
      detect(100)
      expect(recorded).to eq([])

      connect_with(99)
      detect(100)
      expect(recorded).to eq([ 100 ])
    end

    it "D3 records nothing, queues nothing and makes one Kit read when the total is below the next threshold" do
      connect_with(98)
      reader = instance_double(Kit::Client, subscriber_total: 99)

      described_class.call(make_subscriber_event, client: reader)

      expect(reader).to have_received(:subscriber_total).once
      expect(Milestone.count).to eq(0)
      expect(enqueued_jobs).to be_empty
    end

    it "D4 records one row per threshold for a burst (50 to 1500), all with this event's subscriber, and queues three tag jobs and one correctness run" do
      connect_with(50)

      detect(1500)

      expect(Milestone.order(:threshold).pluck(:threshold, :kit_subscriber_id)).to eq(thresholds.sort.map { |m| [ m, MilestoneHelpers::SUBSCRIBER_ID ] })
      expect(enqueued_jobs.count { |job| job[:job] == TagMilestoneJob }).to eq(3)
      expect(enqueued_jobs.count { |job| job[:job] == RunCheckJob }).to eq(1)
    end

    it "D5 makes no Kit call and does not touch the token manager when every threshold is at or below the baseline" do
      connect_with(1337)
      allow(Kit::TokenManager).to receive(:fresh_token)

      described_class.call(make_subscriber_event)

      expect(kit_requests).not_to have_been_made
      expect(Kit::TokenManager).not_to have_received(:fresh_token)
    end

    it "D5 makes no Kit call either when every pending threshold already has its row" do
      connection = connect_with(50)
      thresholds.each { |m| Milestone.create!(kit_connection_id: connection.id, threshold: m, kit_subscriber_id: 1, tagged_at: now) }

      described_class.call(make_subscriber_event)

      expect(kit_requests).not_to have_been_made
    end

    it "D5 raises nothing and sends nothing for a lost connection when nothing is pending" do
      connect_with(1337, status: "lost")

      expect { described_class.call(make_subscriber_event) }.not_to raise_error
      expect(kit_requests).not_to have_been_made
    end

    it "D6 (sequential repeat) adds no row and no job when a second event reads the same total after the row exists" do
      connect_with(98)

      detect(100)
      detect(100, event: make_subscriber_event(subscriber_id: 7))

      expect(Milestone.sole.kit_subscriber_id).to eq(MilestoneHelpers::SUBSCRIBER_ID)
      expect(enqueued_jobs.count { |job| job[:job] == TagMilestoneJob }).to eq(1)
      expect(enqueued_jobs.count { |job| job[:job] == RunCheckJob }).to eq(1)
    end

    it "D11 keeps a row that was recorded and re-tags nothing when the total later falls (a deletion)" do
      connect_with(98)
      detect(1000)
      first_jobs = enqueued_jobs.size

      detect(150, event: make_subscriber_event(subscriber_id: 8))

      expect(recorded).to eq([ 100, 1000 ])
      expect(enqueued_jobs.size).to eq(first_jobs)
    end

    it "reads the total with the connection's own access token when no client is handed in" do
      connect_with(98)
      stub = stub_request(:get, KitOauthHelpers::TOTAL_URL).with(headers: { "Authorization" => "Bearer access-old" })
        .to_return(status: 200, body: total_body(100).to_json)

      described_class.call(make_subscriber_event)

      expect(stub).to have_been_requested.once
      expect(recorded).to eq([ 100 ])
    end
  end

  describe "errors (D8)" do
    before { connect_with(98) }

    {
      "429" => [ { status: 429, body: "" }, Kit::RateLimited ],
      "503" => [ { status: 503, body: "" }, Kit::Unavailable ],
      "a timeout" => [ :timeout, Kit::Unavailable ],
      "a body without total_count (seeded drift)" => [ { status: 200, body: { subscribers: [], pagination: { has_next_page: false, end_cursor: nil, per_page: 1 } }.to_json }, Kit::ShapeDrift ]
    }.each do |name, (answer, error_class)|
      it "raises #{error_class} and records nothing when the total call answers #{name}" do
        stub = stub_request(:get, KitOauthHelpers::TOTAL_URL)
        answer == :timeout ? stub.to_timeout : stub.to_return(**answer)

        expect { described_class.call(make_subscriber_event) }.to raise_error(error_class)

        expect(Milestone.count).to eq(0)
        expect(enqueued_jobs).to be_empty
      end
    end

    it "raises Kit::NotConnected when there is no connection, and Kit::ConnectionLost, with no Kit call, when the connection is lost" do
      KitConnection.update_all(status: "lost")
      expect { described_class.call(make_subscriber_event) }.to raise_error(Kit::ConnectionLost)
      KitConnection.delete_all
      expect { described_class.call(make_subscriber_event) }.to raise_error(Kit::NotConnected)

      expect(kit_requests).not_to have_been_made
    end

    it "logs one line with ids only and does nothing else for an event with no subscriber id" do
      reader = instance_double(Kit::Client, subscriber_total: 100)
      event = WebhookEvent.create!(kit_event_id: "evt-no-subscriber", event_type: "subscriber.created", delivery_id: 1, subscriber_id: nil)

      log = captured_log { described_class.call(event, client: reader) }

      expect(reader).not_to have_received(:subscriber_total)
      expect(Milestone.count).to eq(0)
      expect(log.lines.grep(/evt-no-subscriber/).size).to eq(1)
      expect(log).not_to match(/\b100\b|1000|1337/) # threshold-free
    end
  end

  describe "privacy (D12)" do
    it "writes no token, no Kit body and no name to the whole log across a record, a skip and a failed read" do
      connect_with(98)
      stub_request(:get, KitOauthHelpers::TOTAL_URL).to_return({ status: 200, body: total_body(100).to_json }, { status: 503, body: "internal Kit-said-LEAKWORD" })
      silent = WebhookEvent.create!(kit_event_id: "evt-silent", event_type: "subscriber.created", delivery_id: 1, subscriber_id: nil)

      log = captured_log do
        described_class.call(make_subscriber_event) # records 100
        described_class.call(silent) # skipped: no subscriber id
        expect { described_class.call(make_subscriber_event(subscriber_id: 9)) }.to raise_error(Kit::Unavailable)
      end

      expect(log).not_to include("access-old", "refresh-old", "Bearer", "LEAKWORD", "Canary", "canary@example.com")
    end
  end

  # AC-030 and the two-thread rule of CON-003 section 2.4 (QA-04). These groups run without the wrapping test
  # transaction, because a thread has its own database connection and cannot see rows that a still-open transaction
  # has not committed. They clean up by hand. D7 and its guard are plain examples, so a run that leaves out the property
  # examples still has the race check. D10 carries its own :property tag.
  describe "two events at once" do
    self.use_transactional_tests = false

    after do
      Milestone.delete_all
      KitConnection.delete_all
      WebhookEvent.delete_all
      clear_enqueued_jobs
    end

    # Runs each block in its own thread, released together, inside the Rails executor. A thread that is stuck fails the
    # example after 20 s instead of hanging the run.
    def run_together(blocks)
      gate = Queue.new
      threads = blocks.map do |block|
        Thread.new do
          gate.pop
          Rails.application.executor.wrap { block.call }
        end
      end
      blocks.size.times { gate << :go }
      threads.each { |thread| raise "a detector thread did not finish in 20 s" unless thread.join(20) }
    end

    it "D7 records exactly one row and queues exactly one tag job when two events read the same total at once (10 rounds)" do
      10.times do |round|
        Milestone.delete_all
        clear_enqueued_jobs
        connect_with(98)
        events = [ make_subscriber_event(subscriber_id: 1), make_subscriber_event(subscriber_id: 2) ]

        run_together(events.map { |event| -> { described_class.call(event, client: FixedTotal.new(100)) } })

        expect(Milestone.count).to eq(1), "round #{round}"
        expect(enqueued_jobs.count { |job| job[:job] == TagMilestoneJob }).to eq(1), "round #{round}"
        WebhookEvent.delete_all
      end
    end

    it "D7 guard: a check-then-insert version of the same step queues the tag job twice, so the example above can tell" do
      connect_with(98)
      ready = Queue.new
      release = Queue.new
      naive = lambda do |connection_id|
        next if Milestone.exists?(kit_connection_id: connection_id, threshold: 100)

        ready << :checked # both threads have looked and seen nothing before either one inserts
        release.pop
        Milestone.insert_all([ { kit_connection_id: connection_id, threshold: 100, kit_subscriber_id: 1 } ])
        TagMilestoneJob.perform_later(0)
      end
      connection_id = KitConnection.current.id
      threads = 2.times.map { Thread.new { Rails.application.executor.wrap { naive.call(connection_id) } } }
      2.times { ready.pop }
      2.times { release << :go }
      threads.each { |thread| raise "a guard thread did not finish in 20 s" unless thread.join(20) }

      expect(Milestone.count).to eq(1) # the index still keeps one row ...
      expect(enqueued_jobs.count { |job| job[:job] == TagMilestoneJob }).to eq(2) # ... but both threads queued the job
    end

    # AC-030, two threads: the same oracle as the single-thread property, with the events split over two threads.
    it "D10 property (AC-030, Random.new(1), 15 cases): two threads give the same rows and one tag request per row", :property do
      rng = Random.new(1)
      15.times do |case_number|
        baseline = rng.rand(0..1500)
        totals = Array.new(rng.rand(2..6)) { baseline + rng.rand(0..1400) }.sort
        Milestone.delete_all
        WebhookEvent.delete_all
        clear_enqueued_jobs
        WebMock.reset!
        connect_with(baseline)
        stub_tags_list(tags_body([ MilestoneHelpers::MANIFEST_TAG ]))
        stub_request(:post, %r{/v4/tags/\d+/subscribers/\d+}).to_return(status: 201, body: kit_body("tags_tag_subscriber").to_json)
        events = totals.each_index.map { |i| make_subscriber_event(subscriber_id: 100 + i) }
        halves = totals.each_index.partition(&:even?)

        run_together(halves.map { |indexes| -> { indexes.each { |i| described_class.call(events[i], client: FixedTotal.new(totals[i])) } } })
        perform_enqueued_jobs(only: TagMilestoneJob)

        expected = thresholds.select { |m| baseline < m && m <= totals.max }.sort
        expect(recorded).to eq(expected), "case #{case_number}: baseline #{baseline} totals #{totals}"
        expect(a_request(:post, %r{/v4/tags/\d+/subscribers/\d+})).to have_been_made.times(expected.size)
      end
    end
  end

  # AC-030, the property: for any baseline and any non-decreasing totals, a row exists for m exactly when
  # baseline < m <= the last total, and each row is tagged exactly once. 200 cases from a fixed seed.
  describe "the milestone rule as a property", :property do
    let(:fixed_baselines) { [ 0, 1, 98, 99, 100, 101, 150, 999, 1000, 1336, 1337, 5000 ] }

    it "AC-030 holds for 200 cases (Random.new(1)): rows are exactly the thresholds in (baseline, last total], one tag request each, none at or below the baseline" do
      rng = Random.new(1)
      baselines = fixed_baselines + Array.new(188) { rng.rand(0..2000) }
      tag_any = %r{/v4/tags/\d+/subscribers/\d+}

      baselines.each_with_index do |baseline, case_number|
        connect_with(baseline)
        Milestone.delete_all
        WebMock.reset!
        clear_enqueued_jobs
        stub_tags_list(tags_body([ MilestoneHelpers::MANIFEST_TAG ]))
        stub_request(:post, tag_any).to_return(status: 201, body: kit_body("tags_tag_subscriber").to_json)
        totals = Array.new(rng.rand(1..6)) { rng.rand(0..5000) }.sort
        events = totals.each_index.map { |i| WebhookEvent.create!(kit_event_id: "p#{case_number}-#{i}", event_type: "subscriber.created", delivery_id: 1, subscriber_id: 500 + i) }

        perform_enqueued_jobs(only: TagMilestoneJob) do
          events.each_with_index { |event, i| described_class.call(event, client: FixedTotal.new(totals[i])) }
        end

        expected = thresholds.select { |m| baseline < m && m <= totals.last }.sort
        context = "case #{case_number}: baseline #{baseline}, totals #{totals}"
        expect(recorded).to eq(expected), context
        expect(a_request(:post, tag_any)).to have_been_made.times(expected.size), context
        expect(Milestone.untagged.count).to eq(0), context
        expect(Milestone.where("threshold <= ?", baseline).count).to eq(0), context
      end
    end
  end
end
