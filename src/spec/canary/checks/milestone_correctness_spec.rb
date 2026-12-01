require "rails_helper"

# Slice 4 Part B, AC-032 second half (CON-days-since-003 section 1.1, row milestone_correctness). Two rules:
#   rule 1 (no Kit call): a Milestone with tagged_at nil and created_at more than 10 minutes ago is a fail;
#   rule 2 (one Kit call): a manifest threshold m with baseline < m <= Kit's total and no Milestone row is a fail.
# A fail beats an error. A Kit problem on rule 2 alone is an error (the check could not judge), never a pass.
# Kit is WebMock only; the connection has 30 hours left, so no token refresh happens.
RSpec.describe Canary::Checks::MilestoneCorrectness do
  include_context "fake kit env"

  let(:now) { Time.utc(2026, 12, 2, 10, 0, 0) }

  before { travel_to(now) }

  def run_check = described_class.new(timeout_s: 60).call

  def connect_with(baseline, **attributes)
    KitConnection.delete_all
    milestone_connection(baseline: baseline, **attributes)
  end

  def add_row(connection, threshold, created_ago:, tagged: false)
    Milestone.create!(kit_connection_id: connection.id, threshold: threshold, kit_subscriber_id: 4_412_185_600,
                      created_at: now - created_ago, updated_at: now - created_ago, tagged_at: tagged ? now : nil)
  end

  describe "a clean state" do
    it "M1 passes with no milestones and a total at or below the baseline, and keeps only whole numbers in the evidence" do
      connect_with(98)
      stub_total(98)

      result = run_check

      expect(result.status).to eq("pass")
      expect(result.evidence).to eq("baseline_total" => 98, "total_count" => 98, "overdue" => [], "missing" => [])
    end
  end

  describe "rule 1: tagged_at empty for more than 10 minutes" do
    let!(:connection) { connect_with(98) }

    before { stub_total(100) }

    it "M2 fails an untagged row older than 10 minutes, naming its threshold and the age in whole minutes" do
      add_row(connection, 100, created_ago: 10.minutes + 1.second)

      result = run_check

      expect(result.status).to eq("fail")
      expect(result.evidence["overdue"]).to eq([ { "threshold" => 100, "age_minutes" => 10 } ])
      expect(result.evidence["missing"]).to eq([])
    end

    it "M2 passes an untagged row that is exactly 10 minutes old, and a tagged row of any age, and ignores another connection's rows" do
      add_row(connection, 100, created_ago: 10.minutes)
      Milestone.create!(kit_connection_id: connection.id + 99, threshold: 1000, kit_subscriber_id: 1, created_at: now - 3.hours, updated_at: now)

      expect(run_check.status).to eq("pass")

      Milestone.where(kit_connection_id: connection.id).update_all(created_at: now - 3.hours, tagged_at: now - 2.hours)
      expect(run_check.status).to eq("pass")
    end

    it "M2 lists several overdue thresholds in ascending order, with no subscriber id in the evidence" do
      add_row(connection, 1000, created_ago: 40.minutes)
      add_row(connection, 100, created_ago: 25.minutes)

      result = run_check

      expect(result.evidence["overdue"]).to eq([ { "threshold" => 100, "age_minutes" => 25 }, { "threshold" => 1000, "age_minutes" => 40 } ])
      expect(result.evidence.to_json).not_to include("4412185600", "kit_subscriber_id")
    end

    it "M2 stays a fail, not an error, when rule 1 failed and the Kit call then answers 503" do
      add_row(connection, 100, created_ago: 30.minutes)
      stub_request(:get, KitOauthHelpers::TOTAL_URL).to_return(status: 503, body: "")

      result = run_check

      expect(result.status).to eq("fail")
      expect(result.evidence["overdue"]).to eq([ { "threshold" => 100, "age_minutes" => 30 } ])
    end
  end

  describe "rule 2: a threshold passed with no row" do
    it "M3 fails with missing [100] for baseline 98, total 100 and no row, and passes once the row is there" do
      connection = connect_with(98)
      stub_total(100)

      result = run_check
      expect(result).to have_attributes(status: "fail")
      expect(result.evidence).to include("missing" => [ 100 ], "total_count" => 100, "baseline_total" => 98)

      add_row(connection, 100, created_ago: 1.minute, tagged: true)
      expect(run_check.status).to eq("pass")
    end

    it "M3 passes when the baseline equals the total (nothing was passed since connecting)" do
      connect_with(100)
      stub_total(100)

      expect(run_check.status).to eq("pass")
    end

    it "M3 names every missing threshold in ascending order: baseline 0, total 1500, only 100 recorded gives [1000, 1337]" do
      connection = connect_with(0)
      add_row(connection, 100, created_ago: 1.hour, tagged: true)
      stub_total(1500)

      result = run_check

      expect(result.status).to eq("fail")
      expect(result.evidence["missing"]).to eq([ 1000, 1337 ])
    end

    it "reports both rules in one fail when a row is overdue and another threshold has no row" do
      connection = connect_with(0)
      add_row(connection, 100, created_ago: 20.minutes)
      stub_total(1500)

      result = run_check

      expect(result.status).to eq("fail")
      expect(result.evidence).to include("overdue" => [ { "threshold" => 100, "age_minutes" => 20 } ], "missing" => [ 1000, 1337 ])
    end
  end

  describe "errors: the check could not judge (M4)" do
    before { connect_with(98) }

    {
      "429 without Retry-After" => [ { status: 429, body: "" }, 429, "rate_limited" ],
      "429 with Retry-After" => [ { status: 429, body: "", headers: { "Retry-After" => "30" } }, 429, "rate_limited" ],
      "503" => [ { status: 503, body: "" }, 503, "unavailable" ],
      "a timeout" => [ :timeout, nil, "timeout" ],
      "a 401 (token_health owns the auth signal)" => [ :unauthorized, 401, "unauthorized" ],
      "a body that drifted" => [ { status: 200, body: { pagination: {} }.to_json }, 200, "shape_drift" ]
    }.each do |name, (answer, http_status, reason)|
      it "gives error, never pass, for #{name}, after exactly one request, with only a status, a class and a reason in the evidence" do
        answer = { status: 401, body: kit_body("account_get.401").to_json } if answer == :unauthorized
        stub = stub_request(:get, KitOauthHelpers::TOTAL_URL)
        answer == :timeout ? stub.to_timeout : stub.to_return(**answer)

        result = run_check

        expect(result.status).to eq("error")
        expect(stub).to have_been_requested.once
        expect(result.evidence).to include("http_status" => http_status, "reason" => reason)
        expect(result.evidence.keys - %w[http_status error_class reason paths]).to eq([])
        expect(result.evidence.to_json).not_to include("API key is invalid")
      end
    end

    it "gives error with reason not_connected when there is no connection, and sends nothing" do
      KitConnection.delete_all

      result = run_check

      expect(result).to have_attributes(status: "error", evidence: { "reason" => "not_connected", "error_class" => "Kit::NotConnected" })
      expect(kit_requests).not_to have_been_made
    end

    it "gives error with reason connection_lost, and sends nothing, when the connection is lost" do
      KitConnection.update_all(status: "lost")

      result = run_check

      expect(result.status).to eq("error")
      expect(result.evidence).to include("reason" => "connection_lost", "error_class" => "Kit::ConnectionLost")
      expect(kit_requests).not_to have_been_made
    end
  end

  # AC-032, the whole chain through RunCheckJob and the incident recorder.
  describe "through RunCheckJob (M5, AC-032)" do
    it "fails twice with one open incident that names threshold 100 in its title and note, then closes it with cause pending after the tag lands" do
      connection = connect_with(98)
      row = add_row(connection, 100, created_ago: 0.seconds)
      stub_total(100)

      travel 11.minutes
      2.times { RunCheckJob.perform_now("milestone_correctness") }

      expect(CheckRun.where(check_id: "milestone_correctness").pluck(:status)).to eq(%w[fail fail])
      incident = Incident.open_now.sole
      expect(incident.check_id).to eq("milestone_correctness")
      expect(incident.title).to eq("Milestone 100 is not tagged")
      expect(incident.note).to include("milestone 100 was reached 11 minutes ago and has no tag yet")

      row.update!(tagged_at: Time.current)
      RunCheckJob.perform_now("milestone_correctness")

      expect(CheckRun.where(check_id: "milestone_correctness").order(:ran_at, :id).last.status).to eq("pass")
      expect(incident.reload).to have_attributes(cause: "pending")
      expect(incident.closed_at).to be_present
    end

    it "names the threshold in the title and note of a missing row, too (Milestone 100 has no record)" do
      connect_with(98)
      stub_total(100)

      RunCheckJob.perform_now("milestone_correctness")

      incident = Incident.open_now.sole
      expect(incident.title).to eq("Milestone 100 has no record")
      expect(incident.note).to include("Kit reports 100 subscribers but milestone 100 was never recorded")
    end
  end
end
