require "rails_helper"

# AC-044 (QA-06, CON-days-since-003 section 1.1, sprint review resolution 6): when Kit answers 429, 5xx or does not
# answer, a check records an error, never a pass and never nothing. Part A covers contract_drift and
# webhook_round_trip. Part B adds the token_health cells (T5 and T9 of the CAP-004 sprint): the cells themselves are in
# spec/canary/checks/token_health_spec.rb, and the board example is here.
# Each failure cell is asserted twice: the data (one CheckRun per run, status error) and, in the "on the public board"
# group at the end, that the page and /incidents.json show error.
RSpec.describe "Error states of the canary checks" do
  let(:client) { spec_client }
  let(:env) { { "KIT_WEBHOOK_ENDPOINT_ID" => "6030", "CANARY_EMAIL_TEMPLATE" => "canary+{n}@example.com" } }
  let(:now) { Time.utc(2026, 12, 2, 3, 0, 0) }

  before { allow(Canary::KitAccess).to receive(:client).and_return(client) }

  around { |example| travel_to(now) { with_env(env) { example.run } } }

  # Every way Kit can fail to answer properly, with the evidence each must leave.
  failures = {
    "429 without Retry-After" => [ { status: 429, body: "" }, 429, "rate_limited" ],
    "429 with Retry-After" => [ { status: 429, body: "", headers: { "Retry-After" => "30" } }, 429, "rate_limited" ],
    "503" => [ { status: 503, body: "" }, 503, "unavailable" ],
    "timeout" => [ :timeout, nil, "timeout" ]
  }.freeze

  def drift_failing(response)
    stub_kit_gets("kit.tags.list" => response == :timeout ? :timeout : response)
  end

  def run(check_id) = RunCheckJob.perform_now(check_id)

  describe "contract_drift" do
    failures.each do |name, (response, http_status, reason)|
      it "records #{name} on one endpoint as an error, with a CheckRun and one incident" do
        drift_failing(response)

        check_run = run("contract_drift")

        expect(check_run.status).to eq("error")
        tags = check_run.evidence["endpoints"].find { |e| e["id"] == "kit.tags.list" }
        expect(tags).to include("result" => "error", "http_status" => http_status, "reason" => reason)
        expect(CheckRun.where(check_id: "contract_drift").count).to eq(1)
        expect(Incident.open_now.where(check_id: "contract_drift").count).to eq(1)
      end
    end

    it "makes one request per endpoint on a 503 and does not retry (resolution 6)" do
      drift_failing({ status: 503, body: "" })

      run("contract_drift")

      expect(a_request(:get, "https://api.kit.com/v4/tags")).to have_been_made.once
      expect(a_request(:get, "https://api.kit.com/v4/account")).to have_been_made.once
    end

    it "does not wait for Retry-After, so a 429 with a long Retry-After ends the run quickly" do
      drift_failing({ status: 429, body: "", headers: { "Retry-After" => "3600" } })

      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      run("contract_drift")

      expect(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).to be < 5
    end
  end

  # Part B (review I1): AC-044 runs this file, so the token_health cells for 429 both ways, 503 and timeout live here.
  # The connection has 30 hours left, so the only Kit call is GET /v4/account.
  describe "token_health" do
    before { milestone_connection(baseline: 98) }

    failures.each do |name, (response, http_status, reason)|
      it "records #{name} on GET /v4/account as an error, with a CheckRun and one incident" do
        stub = stub_request(:get, KitOauthHelpers::ACCOUNT_URL)
        response == :timeout ? stub.to_raise(Faraday::TimeoutError) : stub.to_return(status: response[:status], body: "", headers: response[:headers] || {})

        check_run = run("token_health")

        expect(check_run.status).to eq("error")
        expect(check_run.evidence).to include("reason" => reason, "http_status" => http_status, "step" => "account")
        expect(CheckRun.where(check_id: "token_health").count).to eq(1)
        expect(Incident.open_now.where(check_id: "token_health").count).to eq(1)
      end
    end
  end

  describe "webhook_round_trip" do
    failures.each do |name, (response, http_status, reason)|
      it "records #{name} on the endpoint list as an error" do
        stub = stub_request(:get, "https://api.kit.com/v4/webhook_endpoints")
        response == :timeout ? stub.to_raise(Faraday::TimeoutError) : stub.to_return(status: response[:status], body: "", headers: response[:headers] || {})

        check_run = run("webhook_round_trip")

        expect(check_run.status).to eq("error")
        expect(check_run.evidence).to include("reason" => response == :timeout ? "timeout" : reason)
        expect(check_run.evidence["http_status"]).to eq(http_status)
        expect(Incident.open_now.where(check_id: "webhook_round_trip").count).to eq(1)
      end

      it "records #{name} on the subscriber create as an error" do
        stub_request(:get, "https://api.kit.com/v4/webhook_endpoints").to_return(status: 200, body: webhook_endpoints_body.to_json)
        stub = stub_request(:post, "https://api.kit.com/v4/subscribers")
        response == :timeout ? stub.to_raise(Faraday::TimeoutError) : stub.to_return(status: response[:status], body: "", headers: response[:headers] || {})

        check_run = run("webhook_round_trip")

        expect(check_run.status).to eq("error")
        expect(check_run.evidence["http_status"]).to eq(http_status)
        expect(Incident.open_now.where(check_id: "webhook_round_trip").count).to eq(1)
      end
    end

    it "makes one request on a 503 of the endpoint list and does not retry" do
      stub_request(:get, "https://api.kit.com/v4/webhook_endpoints").to_return(status: 503, body: "")

      run("webhook_round_trip")

      expect(a_request(:get, "https://api.kit.com/v4/webhook_endpoints")).to have_been_made.once
    end

    it "makes a 422 on the create a fail with a reason code and no Kit message, one incident" do
      stub_request(:get, "https://api.kit.com/v4/webhook_endpoints").to_return(status: 200, body: webhook_endpoints_body.to_json)
      stub_request(:post, "https://api.kit.com/v4/subscribers").to_return(status: 422, body: kit_body("subscribers_create.422").to_json)

      check_run = run("webhook_round_trip")

      expect(check_run.status).to eq("fail")
      expect(check_run.evidence).to include("failure" => "rejected", "http_status" => 422)
      expect(check_run.evidence.keys).not_to include("message")
      expect(Incident.open_now.where(check_id: "webhook_round_trip").count).to eq(1)
    end
  end

  # AC-044's last clause: the board shows error, never pass and never blank. The cells are the same Kit failures as
  # above, run for real through RunCheckJob. token_health has its own example at the end of this group.
  describe "on the public board", type: :request do
    failures.each do |name, (kit_answer, _http_status, _reason)|
      it "shows error for contract_drift and for webhook_round_trip after #{name}, on the page and in the JSON, and not run yet for the rest" do
        drift_failing(kit_answer)
        endpoints = stub_request(:get, "https://api.kit.com/v4/webhook_endpoints")
        kit_answer == :timeout ? endpoints.to_raise(Faraday::TimeoutError) : endpoints.to_return(status: kit_answer[:status], body: "", headers: kit_answer[:headers] || {})
        run("contract_drift")
        run("webhook_round_trip")

        get "/"
        words = board_page.css("li.check").to_h { |li| [ li["data-check-id"], li.at_css(".check-status").text.strip ] }
        get "/incidents.json"
        statuses = board_json.fetch("checks").to_h { |c| [ c["id"], c["status"] ] }

        expect(words).to include("contract_drift" => "error", "webhook_round_trip" => "error")
        expect(statuses).to include("contract_drift" => "error", "webhook_round_trip" => "error")
        expect(words.values_at("signature_replay", "token_health", "milestone_correctness", "rate_budget")).to eq([ "not run yet" ] * 4)
        expect(statuses.values_at("signature_replay", "token_health", "milestone_correctness", "rate_budget")).to eq([ "never_run" ] * 4)
        expect(words.values).not_to include("pass")
        expect(words.values).not_to include("")
      end
    end

    # T9 (Part B): the same rule for token_health. Its data cells (429 both ways, 503, timeout, drift) are in
    # token_health_spec.rb; here the last run is read back through the page and the JSON.
    it "shows error for token_health after a 429 on GET /v4/account, on the page and in the JSON" do
      milestone_connection(baseline: 98)
      stub_request(:get, KitOauthHelpers::ACCOUNT_URL).to_return(status: 429, body: "")

      run("token_health")
      get "/"
      words = board_page.css("li.check").to_h { |li| [ li["data-check-id"], li.at_css(".check-status").text.strip ] }
      get "/incidents.json"
      statuses = board_json.fetch("checks").to_h { |c| [ c["id"], c["status"] ] }

      expect(CheckRun.where(check_id: "token_health").sole.status).to eq("error")
      expect(words.fetch("token_health")).to eq("error")
      expect(statuses.fetch("token_health")).to eq("error")
    end
  end

  describe "across every cell" do
    it "never gives a pass, never a missing CheckRun, and never a second incident for a repeated error" do
      drift_failing({ status: 503, body: "" })

      3.times do
        run("contract_drift")
        travel 1.hour
      end

      expect(CheckRun.where(check_id: "contract_drift").pluck(:status)).to eq(%w[error error error])
      expect(Incident.where(check_id: "contract_drift").count).to eq(1)
    end

    it "keeps only the status, our own class name and a short reason: no header, token, Kit message or body" do
      stub_kit_gets("kit.tags.list" => { status: 503, body: "internal detail bearer #{CanaryHelpers::TOKEN} owner@example.org" })

      check_run = run("contract_drift")

      text = [ check_run.evidence, Incident.pluck(:evidence, :note, :title) ].to_json
      expect(text).not_to include(CanaryHelpers::TOKEN, "internal detail", "owner@example.org", "Authorization", "Bearer")
    end

    it "records token_health with no Kit connection as an error, not a pass, with the reason not_connected" do
      check_run = run("token_health")

      expect(check_run.status).to eq("error")
      expect(check_run.evidence).to include("reason" => "not_connected")
    end
  end
end
