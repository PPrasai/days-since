require "rails_helper"

# Slice 4 Part B (CON-days-since-003 section 1.1 row token_health, CON-001 section 1.2 and section 7, QA-05 on the check
# side, CAP-002 review resolutions 10, 12 and 19). The check asks the token manager for a fresh token (it never forces a
# refresh), calls GET /v4/account with it, and judges what it finds. The real TokenManager and the real KitConnection
# run here; only Kit is stubbed, with WebMock and the real fixtures. Every token is a short fake string.
RSpec.describe Canary::Checks::TokenHealth do
  include_context "fake kit env"

  let(:now) { Time.utc(2026, 12, 2, 10, 0, 0) }

  before { travel_to(now) }

  EVIDENCE_KEYS = %w[http_status step status expires_at refreshed refresh_reuse_accepted_before refresh_reuse_accepted_after on_trial].freeze

  def run_check(**options) = described_class.new(timeout_s: 60, **options).call

  def account_stub(token: "access-old", **answer)
    answer = { status: 200, body: kit_body("account_get").to_json } if answer.empty?
    stub_request(:get, KitOauthHelpers::ACCOUNT_URL).with(headers: { "Authorization" => "Bearer #{token}" }).to_return(**answer)
  end

  def refresh_answer(access: "access-new-1", refresh: "refresh-new-1") = oauth_response(kit_oauth_body("oauth_token.refresh", access: access, refresh: refresh))
  def probe_answer = oauth_response(kit_oauth_body("oauth_token.refresh_reused", access: "access-new-2", refresh: "refresh-new-2"))

  def stored_run(after:, status: "pass", at: now - 1.hour)
    CheckRun.create!(check_id: "token_health", status: status, ran_at: at, evidence: { "refresh_reuse_accepted_after" => after })
  end

  describe "a healthy token (T1, T2)" do
    it "T1 makes one account call with the stored token and no token request when 30 hours are left, and passes with exactly the documented evidence" do
      make_connection(expires_at: now + 30.hours, refresh_reuse_accepted: true)
      stub = account_stub
      tokens = stub_token_url(refresh_answer)

      result = run_check

      expect(result.status).to eq("pass")
      expect(tokens).to be_empty
      expect(stub).to have_been_requested.once
      expect(result.evidence.keys).to match_array(EVIDENCE_KEYS)
      expect(result.evidence).to include(
        "http_status" => 200, "step" => "account", "status" => "active", "refreshed" => false, "on_trial" => true,
        "expires_at" => (now + 30.hours).iso8601, "refresh_reuse_accepted_before" => true, "refresh_reuse_accepted_after" => true
      )
      expect(result.evidence.to_json).not_to include("access-old", "refresh-old", "Parikshit", "owner@example.com")
    end

    it "T2 refreshes and probes when 23 hours are left (two token requests with the same spent token), then calls the account with the NEW token" do
      make_connection(expires_at: now + 23.hours, refresh_reuse_accepted: true)
      tokens = stub_token_url(refresh_answer, probe_answer)
      stub = account_stub(token: "access-new-2") # the probe's 200 stored its own pair last
      old_token_call = account_stub(token: "access-old")

      result = run_check

      expect(tokens.map { |post| post["refresh_token"] }).to eq(%w[refresh-old refresh-old])
      expect(old_token_call).not_to have_been_requested
      expect(stub).to have_been_requested.once
      expect(result.status).to eq("pass")
      expect(result.evidence).to include("refreshed" => true, "expires_at" => (now + 172_799).iso8601, "refresh_reuse_accepted_after" => true)
    end
  end

  describe "the refresh-token reuse flag (T3, CON-001 section 1.2)" do
    def flag_after_run(stored:, probe:, previous: nil)
      make_connection(expires_at: now + 23.hours, refresh_reuse_accepted: stored)
      stored_run(after: previous) unless previous.nil?
      stub_token_url(refresh_answer, probe)
      account_stub(token: probe == probe_answer ? "access-new-2" : "access-new-1")
      run_check
    end

    it "T3 fails when the probe turns true into false, with both values in the evidence" do
      result = flag_after_run(stored: true, probe: invalid_grant_response)

      expect(result.status).to eq("fail")
      expect(result.evidence).to include("refresh_reuse_accepted_before" => true, "refresh_reuse_accepted_after" => false, "step" => "account")
    end

    it "T3 turns the flag change into an incident whose note says it is probably Kit's change" do
      make_connection(expires_at: now + 23.hours, refresh_reuse_accepted: true)
      stub_token_url(refresh_answer, invalid_grant_response)
      account_stub(token: "access-new-1")

      RunCheckJob.perform_now("token_health")

      incident = Incident.open_now.sole
      expect(incident.title).to eq("Kit's refresh token rules changed")
      expect(incident.note).to include("probably Kit's change")
    end

    it "T3 passes when the probe keeps true, and when the flag goes from unknown (nil) to a value for the first time" do
      expect(flag_after_run(stored: true, probe: probe_answer).status).to eq("pass")

      KitConnection.delete_all
      first = flag_after_run(stored: nil, probe: probe_answer)
      expect(first.status).to eq("pass")
      expect(first.evidence).to include("refresh_reuse_accepted_before" => nil, "refresh_reuse_accepted_after" => true)
    end

    it "T3 fails when the stored flag is unchanged during this run but differs from what the previous run recorded (another caller refreshed in between)" do
      make_connection(expires_at: now + 30.hours, refresh_reuse_accepted: false)
      stored_run(after: true)
      account_stub

      result = run_check

      expect(result.status).to eq("fail")
      expect(result.evidence).to include("refresh_reuse_accepted_before" => true, "refresh_reuse_accepted_after" => false)
    end

    it "T3 passes when the flag equals what the previous run recorded, and ignores an earlier run that ended in error" do
      make_connection(expires_at: now + 30.hours, refresh_reuse_accepted: false)
      stored_run(after: false, at: now - 2.hours)
      stored_run(after: true, status: "error", at: now - 1.hour)
      account_stub

      expect(run_check.status).to eq("pass")
    end
  end

  describe "a lost or missing connection (T4)" do
    it "T4 fails with status lost and step refresh when Kit answers invalid_grant to the refresh, marks the row lost, and sends one request only" do
      connection = make_connection(expires_at: now + 23.hours)
      tokens = stub_token_url(invalid_grant_response)

      result = run_check

      expect(result.status).to eq("fail")
      expect(result.evidence).to include("status" => "lost", "step" => "refresh")
      expect(connection.reload.status).to eq("lost")
      expect(tokens.size).to eq(1)
      expect(result.evidence.to_json).not_to include("provided authorization grant", "refresh-old")
    end

    it "T4 fails again with no Kit request at all on the second run, because the row is lost already" do
      make_connection(status: "lost", expires_at: now + 23.hours)

      result = run_check

      expect(result.status).to eq("fail")
      expect(result.evidence).to include("status" => "lost", "step" => "refresh")
      expect(kit_requests).not_to have_been_made
    end

    it "T4 gives error with reason not_connected, and sends nothing, when there is no connection" do
      result = run_check

      expect(result).to have_attributes(status: "error", evidence: { "reason" => "not_connected", "error_class" => "Kit::NotConnected" })
      expect(kit_requests).not_to have_been_made
    end
  end

  describe "what Kit can answer (T5)" do
    before { make_connection(expires_at: now + 30.hours) }

    it "T5 fails with http_status 401 and the step account, and keeps Kit's message out, when GET /v4/account answers the real 401 body" do
      account_stub(status: 401, body: kit_body("account_get.401").to_json)

      result = run_check

      expect(result.status).to eq("fail")
      expect(result.evidence).to include("http_status" => 401, "step" => "account")
      expect(result.evidence.to_json).not_to include("API key is invalid")
    end

    it "T5 fails with step refresh when the token URL itself answers 401" do
      KitConnection.update_all(expires_at: now + 23.hours)
      stub_request(:post, KitOauthHelpers::TOKEN_URL).to_return(status: 401, body: "")

      result = run_check

      expect(result.status).to eq("fail")
      expect(result.evidence).to include("http_status" => 401, "step" => "refresh")
    end

    {
      "429 without Retry-After" => [ { status: 429, body: "" }, "rate_limited", 429 ],
      "429 with Retry-After 30" => [ { status: 429, body: "", headers: { "Retry-After" => "30" } }, "rate_limited", 429 ],
      "503" => [ { status: 503, body: "" }, "unavailable", 503 ],
      "a timeout" => [ :timeout, "timeout", nil ]
    }.each do |name, (answer, reason, http_status)|
      it "T5 gives error, never fail and never pass, for #{name} on the account call" do
        stub = stub_request(:get, KitOauthHelpers::ACCOUNT_URL)
        answer == :timeout ? stub.to_timeout : stub.to_return(**answer)

        result = run_check

        expect(result.status).to eq("error")
        expect(result.evidence).to include("reason" => reason, "http_status" => http_status, "step" => "account")
      end
    end

    it "T5 gives error with the failing paths when the account body drifted (plan.on_trial renamed)" do
      account_stub(status: 200, body: drifted_account_body.to_json)

      result = run_check

      expect(result.status).to eq("error")
      expect(result.evidence).to include("reason" => "shape_drift")
      expect(result.evidence["paths"]).to include("/account/plan/on_trial")
    end

    it "T8 (AC-003 support) fails and opens one incident when the stored access token was revoked and the account call answers 401" do
      KitConnection.current.update!(access_token: "revoked")
      account_stub(token: "revoked", status: 401, body: kit_body("account_get.401").to_json)

      RunCheckJob.perform_now("token_health")

      incident = Incident.open_now.sole
      expect(incident.check_id).to eq("token_health")
      expect(incident.title).to eq("Kit refused the access token")
      expect([ incident.note, incident.evidence ].to_json).not_to include("revoked")
    end
  end

  describe "the time budget (T7)" do
    it "T7 gives error TimeBudget and makes no account request when too little of the timeout is left after the token step" do
      make_connection(expires_at: now + 30.hours)
      seconds = [ 0 ] # the fake clock; the token step moves it 50 s ahead, so 10 s of the 60 s are left
      clock = -> { Time.at(seconds.first).utc }
      slow_tokens = Object.new
      slow_tokens.define_singleton_method(:fresh_token) do
        seconds[0] = 50
        "access-old"
      end
      stub = account_stub

      result = described_class.new(timeout_s: 60, token_source: slow_tokens, clock: clock).call

      expect(result.status).to eq("error")
      expect(result.evidence["error_class"]).to eq("TimeBudget")
      expect(stub).not_to have_been_requested
    end
  end

  describe "privacy" do
    it "keeps every token, Kit's wording and the account name out of the stored evidence, the incident and the log" do
      make_connection(expires_at: now + 30.hours)
      account_stub(status: 401, body: { errors: [ "Kit-said-LEAKWORD owner@example.org token tok-fake-0001" ] }.to_json)

      log = captured_log { 2.times { RunCheckJob.perform_now("token_health") } }

      stored = [ CheckRun.pluck(:evidence), Incident.pluck(:title, :note, :evidence), log ].to_json
      expect(stored).not_to include("LEAKWORD", "owner@example.org", "tok-fake-0001", "access-old", "refresh-old", "Bearer")
      expect(Incident.open_now.count).to eq(1)
    end
  end
end
