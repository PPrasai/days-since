require "rails_helper"

# CON-days-since-003 section 2.2: the note frame is fixed; the summary comes from a per-check template. No LLM,
# no network. These notes are public text on the board, so no email, no token, no exception message, no long dash.
RSpec.describe Canary::NoteTemplates do
  let(:ran_at) { Time.utc(2026, 12, 2, 3, 0, 4) }
  let(:frame) { /\A(?<id>\w+) failed at 2026-12-02T03:00:04Z: (?<summary>[^\n]+)\. Evidence below\. Cause not yet classified\.\z/ }

  def run(check_id, status, evidence) = CheckRun.new(check_id: check_id, status: status, evidence: evidence, ran_at: ran_at)

  let(:drift) do
    { "endpoints" => [
      { "id" => "kit.account.get", "result" => "drift", "http_status" => 200, "paths" => [ "/account/plan", "/account/plan/on_trial" ] },
      { "id" => "kit.tags.list", "result" => "pass", "http_status" => 200, "paths" => [] }
    ] }
  end

  let(:cases) do
    {
      "contract_drift" => [ "fail", drift ],
      "webhook_round_trip" => [ "fail", { "failure" => "no_event", "endpoint_id" => 6030, "subscriber_id" => 4_412_185_600, "wait_seconds" => 120 } ],
      "webhook_round_trip (disabled)" => [ "fail", { "failure" => "endpoint_not_active", "endpoint_id" => 6030, "endpoint_status" => "disabled" } ],
      "webhook_round_trip (missing)" => [ "fail", { "failure" => "endpoint_missing", "endpoint_id" => 6030 } ],
      "webhook_round_trip (422)" => [ "fail", { "failure" => "rejected", "http_status" => 422 } ],
      "signature_replay" => [ "fail", { "probes" => [ { "name" => "forged", "status" => 200 }, { "name" => "stale", "status" => 401 }, { "name" => "replayed", "status" => 401 }, { "name" => "fresh", "status" => 200 } ] } ],
      "rate_budget" => [ "fail", { "peak_per_minute" => 312 } ],
      "token_health" => [ "fail", {} ],
      "contract_drift (error)" => [ "error", { "error_class" => "Kit::RateLimited" } ]
    }
  end

  it "renders the CON-003 frame for every fail and error of every check, and the second error summary names only the class" do
    cases.each do |label, (status, evidence)|
      check_id = label.split.first
      note = described_class.note(run(check_id, status, evidence))

      expect(note).to match(frame), "#{label}: #{note}"
      expect(note).not_to match(/[–—]/), "#{label}: long dash"
      expect(note).not_to match(/@|Bearer|api_key|<redacted>/), label
    end
  end

  it "follows the stated summary for contract_drift: the endpoint, then the paths with the missing key" do
    note = described_class.note(run("contract_drift", "fail", drift))

    expect(note).to eq("contract_drift failed at 2026-12-02T03:00:04Z: Kit's kit.account.get response is missing or changed /account/plan, /account/plan/on_trial. Evidence below. Cause not yet classified.")
  end

  it "uses the approved summaries for the other checks (Ambiguity 18)" do
    expect(described_class.note(run("webhook_round_trip", "fail", cases["webhook_round_trip"].last))).to include("no subscriber.created for subscriber 4412185600 within 120 s")
    expect(described_class.note(run("webhook_round_trip", "fail", cases["webhook_round_trip (disabled)"].last))).to include("endpoint 6030 is disabled")
    expect(described_class.note(run("webhook_round_trip", "fail", cases["webhook_round_trip (missing)"].last))).to include("endpoint 6030 is not listed")
    expect(described_class.note(run("signature_replay", "fail", cases["signature_replay"].last))).to include("our webhook endpoint answered 200, 401, 401, 200, expected 401, 401, 401, 200")
    expect(described_class.note(run("rate_budget", "fail", cases["rate_budget"].last))).to include("peak 312 Kit calls in one minute, limit 300")
  end

  it "names the exception class and nothing from its message for status error" do
    evidence = { "error_class" => "RuntimeError", "message" => "secret stuff a@b.co" }

    note = described_class.note(run("rate_budget", "error", evidence))

    expect(note).to include("the check could not run: RuntimeError")
    expect(note).not_to include("secret stuff")
  end

  it "falls back to a plain summary for a check this slice has no template for (Part B checks)" do
    expect(described_class.note(run("token_health", "fail", {}))).to include("the token_health check reported fail")
  end

  it "gives a short human title for each case, never empty and never an email" do
    cases.each do |label, (status, evidence)|
      title = described_class.title(run(label.split.first, status, evidence))

      expect(title).to be_present, label
      expect(title).not_to match(/@/), label
    end
    expect(described_class.title(run("contract_drift", "fail", drift))).to eq("kit.account.get changed")
    expect(described_class.title(run("webhook_round_trip", "fail", cases["webhook_round_trip"].last))).to eq("No webhook within 120 s")
  end

  it "renders opened_at as ISO 8601 UTC with a Z, whatever the zone of the time" do
    zoned = run("rate_budget", "fail", { "peak_per_minute" => 300 }).tap { |r| r.ran_at = Time.new(2026, 12, 2, 8, 45, 4, "+05:45") }

    expect(described_class.note(zoned)).to include("failed at 2026-12-02T03:00:04Z")
  end
end
