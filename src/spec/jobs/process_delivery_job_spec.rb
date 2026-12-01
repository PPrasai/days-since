require "rails_helper"
require "stringio"

# CON-days-since-002 section 2.2 (dispatch), I-05 (one event id, one row) and AS QA-03; acceptance AC-021.
# The handlers are stubs until Slice 3 and the canary slices, so the specs count calls with spies.
# The job is the thing under test, not the handlers.
RSpec.describe ProcessDeliveryJob, type: :request do
  let(:calls) { [] }

  before do
    allow(Milestones::Detector).to receive(:call) { |event| calls << [ :detector, event.kit_event_id ] }
    allow(Canary::RoundTrip).to receive(:observe) { |event| calls << [ :round_trip, event.kit_event_id ] }
  end

  def make_event(type: "subscriber.created", id: SecureRandom.uuid, subscriber_id: 7)
    WebhookEvent.create!(kit_event_id: id, event_type: type, delivery_id: 1, subscriber_id: subscriber_id)
  end

  def deliver(raw_body, delivery: "1")
    post "/webhooks/kit", params: raw_body, headers: webhook_headers(raw_body, delivery: delivery)
    JSON.parse(response.body)
  end

  describe "dispatch (section 2.2)" do
    it "calls Detector then RoundTrip, once each, with the WebhookEvent row, for subscriber.created" do
      event = make_event
      described_class.perform_now([ event.kit_event_id ])

      expect(Milestones::Detector).to have_received(:call).with(event).once.ordered
      expect(Canary::RoundTrip).to have_received(:observe).with(event).once.ordered
      expect(event.reload.processed_at).to be_present
    end

    it "calls no handler for subscriber.tag_added, but still marks it processed" do
      event = make_event(type: "subscriber.tag_added")
      described_class.perform_now([ event.kit_event_id ])

      expect(calls).to be_empty
      expect(event.reload.processed_at).to be_present
    end

    it "calls no handler for an unknown type, keeps the row, and logs once per type per run" do
      io = StringIO.new
      capture_logger = Logger.new(io)
      Rails.logger.broadcast_to(capture_logger)
      events = [ make_event(type: "subscriber.unsubscribed"), make_event(type: "subscriber.unsubscribed"), make_event(type: "form.subscribe") ]

      described_class.perform_now(events.map(&:kit_event_id))
      Rails.logger.stop_broadcasting_to(capture_logger)

      expect(calls).to be_empty
      expect(WebhookEvent.count).to eq(3)
      expect(io.string.scan(/webhook event type "subscriber\.unsubscribed" has no handler/).size).to eq(1)
      expect(io.string.scan(/webhook event type "form\.subscribe" has no handler/).size).to eq(1)
      expect(events.map { |e| e.reload.processed_at }).to all(be_present)
    end

    it "does nothing for an id that has no row" do
      expect { described_class.perform_now([ SecureRandom.uuid ]) }.not_to raise_error
      expect(calls).to be_empty
    end
  end

  describe "running twice" do
    it "calls handlers 0 more times when the same ids are run again (processed_at guard)" do
      event = make_event
      described_class.perform_now([ event.kit_event_id ])
      expect { described_class.perform_now([ event.kit_event_id ]) }.not_to(change { calls.size })
      expect(calls.size).to eq(2) # one Detector call and one RoundTrip call, from the first run
    end
  end

  describe "a handler that raises (resolution 10)" do
    it "fails visibly, leaves processed_at nil for that event and the later ones, and is safe to re-run" do
      first = make_event
      second = make_event
      ids = [ first.kit_event_id, second.kit_event_id ]
      fault = true
      allow(Milestones::Detector).to receive(:call) do |event|
        raise "boom" if fault && event.kit_event_id == first.kit_event_id

        calls << [ :detector, event.kit_event_id ]
      end

      expect { described_class.perform_now(ids) }.to raise_error("boom")
      expect([ first, second ].map { |e| e.reload.processed_at }).to eq([ nil, nil ])
      expect(calls).to be_empty # no handler ran for the second event

      fault = false
      described_class.perform_now(ids)
      expect(calls.select { |kind, _| kind == :detector }).to eq([ [ :detector, ids[0] ], [ :detector, ids[1] ] ])
      expect([ first, second ].map { |e| e.reload.processed_at }).to all(be_present)

      expect { described_class.perform_now(ids) }.not_to(change { calls.size })
    end

    # CON-001 section 7 (frozen) says this job retries when Kit does not answer. Only the two errors that waiting can
    # heal are retried (rate limit, outage); every other error stays visible in the failed table.
    it "retries Kit rate limit and outage errors only, nothing else (KitRetry)" do
      expect(described_class.rescue_handlers.map(&:first)).to contain_exactly("Kit::RateLimited", "Kit::Unavailable")
    end

    it "queues a retry, and leaves the event unprocessed, when the Detector raises Kit::RateLimited or Kit::Unavailable" do
      [ Kit::RateLimited.new("slow down", retry_after: 30), Kit::Unavailable.new("Kit answered 503", status: 503) ].each do |error|
        event = make_event
        allow(Milestones::Detector).to receive(:call).and_raise(error)

        expect { described_class.perform_now([ event.kit_event_id ]) }.not_to raise_error

        expect(event.reload.processed_at).to be_nil
        expect(described_class).to have_been_enqueued.with([ event.kit_event_id ])
        clear_enqueued_jobs
      end
    end

    it "does not retry any other error: it raises, so the job lands in the failed table" do
      event = make_event
      allow(Milestones::Detector).to receive(:call).and_raise(Kit::Unauthorized.new("no", status: 401))

      expect { described_class.perform_now([ event.kit_event_id ]) }.to raise_error(Kit::Unauthorized)
      expect(described_class).not_to have_been_enqueued
    end

    # Review M2: Kit's 401 text can hold a name or an email, and Active Job writes the error message to the log.
    it "keeps Kit's error text out of the log and out of the raised error, as TagMilestoneJob does" do
      event = make_event
      allow(Milestones::Detector).to receive(:call).and_raise(Kit::Unauthorized.new("Kit-said-LEAKWORD owner@example.org", status: 401))

      log = captured_log do
        expect { described_class.perform_now([ event.kit_event_id ]) }.to raise_error(Kit::Unauthorized) { |error| expect(error.message).not_to include("LEAKWORD") }
      end

      expect(log).not_to include("LEAKWORD", "owner@example.org")
    end

    it "runs only the rows that are still unprocessed when a retry comes (the first event is not handled twice)" do
      first = make_event
      second = make_event
      attempts = 0
      allow(Milestones::Detector).to receive(:call) do |event|
        calls << [ :detector, event.kit_event_id ]
        raise Kit::Unavailable.new("Kit answered 503", status: 503) if event == second && (attempts += 1) == 1
      end

      described_class.perform_now([ first.kit_event_id, second.kit_event_id ]) # first done, second raised and queued a retry
      described_class.perform_now([ first.kit_event_id, second.kit_event_id ]) # the retry

      expect(calls.select { |kind, _| kind == :detector }.map(&:last)).to eq([ first.kit_event_id, second.kit_event_id, second.kit_event_id ])
      expect([ first, second ].map { |e| e.reload.processed_at }).to all(be_present)
    end
  end

  describe "idempotency through the endpoint (QA-03)" do
    it "handles one event once when the same delivery is posted twice" do
      body = created_raw_body
      deliver(body)
      deliver(body)
      perform_enqueued_jobs

      expect(WebhookEvent.count).to eq(1)
      expect(calls.count { |kind, _| kind == :detector }).to eq(1)
    end

    it "handles one event once when its id arrives in two different deliveries" do
      id = SecureRandom.uuid
      deliver(build_delivery([ { id: id, subscriber_id: 5 } ], delivery_id: 1), delivery: "1")
      deliver(build_delivery([ { id: id, subscriber_id: 5 } ], delivery_id: 2), delivery: "2")
      perform_enqueued_jobs

      expect(WebhookEvent.count).to eq(1)
      expect(WebhookEvent.last.delivery_id).to eq(1)
      expect(calls.count { |kind, _| kind == :detector }).to eq(1)
    end
  end

  # AC-021, SPEC section 5.4: seeded, 200+ cases, plain RSpec loops.
  describe "property: any sequence of deliveries", :property do
    types = %w[subscriber.created subscriber.tag_added subscriber.unsubscribed].freeze

    it "stores one row per distinct id and calls each subscriber.created handler exactly once (200 cases)" do
      rng = Random.new(1) # seeded and local: the global RNG is left alone
      200.times do |case_number|
        WebhookEvent.delete_all
        clear_enqueued_jobs
        calls.clear

        pool = Array.new(10) { { id: SecureRandom.uuid, type: types.sample(random: rng) } } # one fixed type per id for the case
        sequence = Array.new(rng.rand(1..5)) { Array.new(rng.rand(1..5)) { pool.sample(random: rng) } }
        late = rng.rand < 0.5

        received = 0
        duplicates = 0
        sequence.each_with_index do |events, index|
          answer = deliver(build_delivery(events.map { |e| { id: e[:id], type: e[:type], subscriber_id: 1 } }, delivery_id: index + 1))
          received += answer.fetch("received")
          duplicates += answer.fetch("duplicates")
          perform_enqueued_jobs unless late
        end
        perform_enqueued_jobs if late

        sent = sequence.flatten
        distinct = sent.uniq { |e| e[:id] }
        context = "case #{case_number}, late=#{late}"

        expect(WebhookEvent.count).to eq(distinct.size), context
        expect(received).to eq(distinct.size), context
        expect(duplicates).to eq(sent.size - distinct.size), context
        distinct.each do |event|
          expected = event[:type] == "subscriber.created" ? 1 : 0
          expect(calls.count { |kind, id| kind == :detector && id == event[:id] }).to eq(expected), context
          expect(calls.count { |kind, id| kind == :round_trip && id == event[:id] }).to eq(expected), context
        end
      end
    end
  end
end
