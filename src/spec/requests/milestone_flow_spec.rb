require "rails_helper"

# Slice 3 (CAP-004), AC-031: the whole milestone path through the front door. A signed subscriber.created delivery is
# posted, the stored event is processed, Milestones::Detector reads Kit's total, records the milestone, and
# TagMilestoneJob creates the tag once and tags the subscriber. Kit is WebMock only; the delivery is the real capture.
RSpec.describe "Milestone flow (AC-031)", type: :request do
  include_context "fake kit env"

  let(:raw_body) { created_raw_body }
  let(:subscriber_id) { JSON.parse(raw_body).dig("events", 0, "data", "subscriber", "id") }

  # Posts the delivery and runs the two jobs that matter. only: keeps the delayed RunCheckJob out of the run, because
  # it would add Kit calls and an incident that this example is not about.
  def deliver_and_process
    perform_enqueued_jobs(only: [ ProcessDeliveryJob, TagMilestoneJob ]) do
      post "/webhooks/kit", params: raw_body, headers: webhook_headers(raw_body)
    end
  end

  def stub_tag_flow(total)
    stub_total(total)
    list = stub_tags_list(kit_body("tags_list")) # the real list: only days-since-canary, no milestone-reader
    create = stub_tag_create
    tag = stub_tag_subscriber(subscriber_id: subscriber_id)
    [ list, create, tag ]
  end

  it "records milestone 100 with its time, creates the milestone-reader tag once and tags the delivery's subscriber, and does nothing more when the delivery repeats" do
    milestone_connection(baseline: 98)
    _list, create, tag = stub_tag_flow(100)

    deliver_and_process

    expect(response).to have_http_status(:ok)
    row = Milestone.sole
    expect(row).to have_attributes(threshold: 100, kit_subscriber_id: subscriber_id)
    expect(row.created_at).to be_within(1.minute).of(Time.current)
    expect(row.tagged_at).to eq(Time.utc(2026, 12, 2, 10, 0, 6))
    expect(create.with(body: { "name" => "milestone-reader" }.to_json)).to have_been_requested.once
    expect(tag).to have_been_requested.once
    expect(RunCheckJob).to have_been_enqueued.with("milestone_correctness")

    deliver_and_process # QA-03: the same event id is a no-op

    expect(Milestone.count).to eq(1)
    expect(create).to have_been_requested.once
    expect(tag).to have_been_requested.once
    expect(WebhookEvent.count).to eq(1)
  end

  it "records no milestone and makes no tag call when the baseline is already 100" do
    milestone_connection(baseline: 100)
    _list, create, tag = stub_tag_flow(100)

    deliver_and_process

    expect(Milestone.count).to eq(0)
    expect(create).not_to have_been_requested
    expect(tag).not_to have_been_requested
    expect(WebhookEvent.sole.processed_at).to be_present
  end
end
