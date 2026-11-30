require "rails_helper"

# AC-041 (AS QA-06, CON-days-since-003 I-05): a changed Kit response opens one incident with the missing path,
# keeps it open through the repeats, and closes it as cause pending on the next normal run.
RSpec.describe Canary::Checks::ContractDrift do
  let(:check) { described_class.new(client: spec_client, timeout_s: 60) }
  let(:ids) { %w[kit.account.get kit.subscribers.list kit.subscribers.list_total kit.tags.list kit.webhook_endpoints.list] }

  def endpoint_evidence(result, id) = result.evidence.fetch("endpoints").find { |e| e["id"] == id }

  it "passes when all five GET endpoints return their real fixtures, and lists each with status 200 and no paths" do
    stub_kit_gets

    result = check.call

    expect(result.status).to eq("pass")
    expect(result.evidence["endpoints"].map { |e| e["id"] }).to eq(ids)
    expect(result.evidence["endpoints"]).to all(include("result" => "pass", "http_status" => 200, "paths" => []))
  end

  it "fails with the missing path when plan.on_trial is renamed, naming the endpoint, the status and the key" do
    stub_kit_gets("kit.account.get" => { status: 200, body: drifted_account_body })

    result = check.call

    expect(result.status).to eq("fail")
    account = endpoint_evidence(result, "kit.account.get")
    expect(account).to include("result" => "drift", "http_status" => 200)
    expect(account["paths"]).to include("/account/plan/on_trial")
    expect(account["paths"].join).not_to include("creator") # values are never kept, only paths
    expect(ids - [ "kit.account.get" ]).to all(satisfy { |id| endpoint_evidence(result, id)["result"] == "pass" })
  end

  it "does not call a new field Kit added drift (schemas are lower bounds)" do
    richer = kit_body("account_get").deep_dup
    richer["account"]["brand_new_field"] = { "x" => 1 }
    stub_kit_gets("kit.account.get" => { status: 200, body: richer })

    expect(check.call.status).to eq("pass")
  end

  it "reports two drifted endpoints in one run, in one result" do
    tags = kit_body("tags_list").deep_dup
    tags["tags"].first.delete("name")
    stub_kit_gets("kit.account.get" => { status: 200, body: drifted_account_body }, "kit.tags.list" => { status: 200, body: tags })

    result = check.call

    expect(result.status).to eq("fail")
    drifted = result.evidence["endpoints"].select { |e| e["result"] == "drift" }.map { |e| e["id"] }
    expect(drifted).to eq(%w[kit.account.get kit.tags.list])
  end

  it "lets drift win over an error in the same run, and still checks the endpoints after the failing one" do
    stub_kit_gets("kit.account.get" => { status: 200, body: drifted_account_body }, "kit.subscribers.list" => { status: 429, body: "" })

    result = check.call

    expect(result.status).to eq("fail")
    expect(endpoint_evidence(result, "kit.subscribers.list")).to include("result" => "error", "http_status" => 429, "reason" => "rate_limited")
    expect(endpoint_evidence(result, "kit.subscribers.list_total")["result"]).to eq("pass")
    expect(endpoint_evidence(result, "kit.webhook_endpoints.list")["result"]).to eq("pass")
  end

  it "makes a 401 on one endpoint an error for that endpoint only (token_health owns the auth signal)" do
    stub_kit_gets("kit.tags.list" => { status: 401, body: kit_body("account_get.401") })

    result = check.call

    expect(result.status).to eq("error")
    expect(endpoint_evidence(result, "kit.tags.list")).to include("result" => "error", "http_status" => 401, "error_class" => "Kit::Unauthorized")
    expect(endpoint_evidence(result, "kit.account.get")["result"]).to eq("pass")
    expect(result.evidence["error_class"]).to eq("Kit::Unauthorized")
  end

  it "records a 200 that is not JSON as drift with an empty path, not as an exception" do
    stub_kit_gets("kit.subscribers.list" => { status: 200, body: "<html>maintenance</html>" })

    result = check.call

    expect(result.status).to eq("fail")
    expect(endpoint_evidence(result, "kit.subscribers.list")).to include("result" => "drift", "http_status" => 200, "paths" => [ "" ])
  end

  it "calls each endpoint exactly once, with no retry, even on a 503 (sprint review, resolution 6)" do
    stub_kit_gets("kit.tags.list" => { status: 503, body: "" })

    check.call

    ids.each { |id| expect(a_request(:get, CanaryHelpers::ENDPOINTS.fetch(id).first)).to have_been_made.once }
  end

  describe "the time budget (sprint review, resolution 7)" do
    # A client whose every call takes 15 s on the clock and times out.
    let(:slow_client) do
      Class.new do
        def initialize(spec) = @spec = spec
        %i[account subscribers subscriber_total tags webhook_endpoints].each do |name|
          define_method(name) do |*|
            @spec.travel(15.seconds)
            raise Kit::Unavailable.new("Kit did not answer: TimeoutError", kind: :timeout)
          end
        end
      end.new(self)
    end

    it "stops starting Kit calls when less than the worst case of one call is left, and says which were not checked" do
      freeze_time do
        result = described_class.new(client: slow_client, timeout_s: 60).call

        expect(result.status).to eq("error")
        expect(result.evidence["endpoints"].map { |e| e["result"] }).to eq(%w[error error error error not_checked])
        expect(result.evidence["endpoints"].last).to include("id" => "kit.webhook_endpoints.list", "reason" => "time budget")
        expect(result.evidence["endpoints"].first).to include("reason" => "timeout", "http_status" => nil)
      end
    end

    it "still reports a drift found before the budget ran out as fail" do
      stub_kit_gets("kit.account.get" => { status: 200, body: drifted_account_body })
      client = spec_client
      allow(client).to receive(:subscribers) do
        travel(50.seconds)
        raise Kit::Unavailable.new("Kit did not answer: TimeoutError", kind: :timeout)
      end

      freeze_time do
        result = described_class.new(client: client, timeout_s: 60).call

        expect(result.status).to eq("fail")
        expect(result.evidence["endpoints"].map { |e| e["result"] }).to eq(%w[drift error not_checked not_checked not_checked])
      end
    end
  end

  describe "through RunCheckJob (the AC-041 sequence)" do
    before { allow(Canary::KitAccess).to receive(:client).and_return(spec_client) }

    it "opens one incident on the first drift, keeps it through two repeats, and closes it as pending on the fourth run" do
      days = (0..3).map { |n| Time.utc(2026, 12, 2, 3, 0, 0) + n.days }

      3.times do |n|
        travel_to(days[n])
        stub_kit_gets("kit.account.get" => { status: 200, body: drifted_account_body })
        RunCheckJob.perform_now("contract_drift")

        incident = Incident.sole
        expect(Incident.count).to eq(1), "run #{n + 1}"
        expect(incident).to have_attributes(cause: nil, closed_at: nil, last_failed_at: days[n], opened_at: days[0])
        expect(incident.evidence.dig("endpoints", 0, "paths")).to include("/account/plan/on_trial")
        expect(incident.evidence.dig("endpoints", 0, "http_status")).to eq(200)
      end
      expect(CheckRun.count).to eq(3)

      travel_to(days[3])
      stub_kit_gets
      RunCheckJob.perform_now("contract_drift")

      expect(CheckRun.count).to eq(4)
      expect(CheckRun.order(:ran_at).map(&:status)).to eq(%w[fail fail fail pass])
      expect(Incident.count).to eq(1)
      incident = Incident.sole
      expect(incident).to have_attributes(cause: "pending", closed_at: CheckRun.order(:ran_at).last.ran_at, last_failed_at: days[2])
      expect(incident.evidence["endpoints"].first["result"]).to eq("drift") # evidence stays the first failing run
      expect(incident.note).to start_with("contract_drift failed at 2026-12-02T03:00:00Z:")
    end
  end
end
