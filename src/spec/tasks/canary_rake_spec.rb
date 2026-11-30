require "rails_helper"
require "rake"

# CON-days-since-003 section 1.2 and sprint review resolution 13: the canary tasks run checks inline, in manifest
# order, print one line per check and never print evidence, tokens or emails.
RSpec.describe "canary rake tasks" do
  before(:all) do
    Rails.application.load_tasks unless Rake::Task.task_defined?("canary:run_all")
  end

  let(:six_ids) { Canary::Manifest.checks.map(&:id) }
  let(:env) { { "KIT_WEBHOOK_ENDPOINT_ID" => "6030", "CANARY_EMAIL_TEMPLATE" => nil, "PUBLIC_BASE_URL" => nil } }

  before do
    allow(Canary::KitAccess).to receive(:client).and_return(spec_client)
    stub_kit_gets
    stub_request(:get, "https://api.kit.com/v4/webhook_endpoints").to_return(status: 200, body: webhook_endpoints_body.to_json)
  end

  def invoke(name, *args)
    task = Rake::Task[name]
    task.reenable
    task.invoke(*args)
  end

  def stdout_of(name, *args)
    output = StringIO.new
    original = $stdout
    $stdout = output
    with_env(env) { invoke(name, *args) }
    output.string
  ensure
    $stdout = original
  end

  it "runs the six checks in manifest order, writes six CheckRun rows and prints six lines" do
    printed = stdout_of("canary:run_all")

    expect(CheckRun.order(:id).pluck(:check_id)).to eq(six_ids)
    lines = printed.lines
    expect(lines.size).to eq(6)
    expect(lines.map { |line| line.split.first }).to eq(six_ids)
    expect(lines.map { |line| line.split[1] }).to all(satisfy { |status| %w[pass fail error].include?(status) })
  end

  it "prints the status, the duration and the incident id, and no evidence, token or email" do
    printed = stdout_of("canary:run_all")

    drift = printed.lines.first
    expect(drift).to match(/\Acontract_drift\s+pass\s+\d+ms\s*\z/)
    token = printed.lines.find { |line| line.start_with?("token_health") }
    expect(token).to match(/error\s+\d+ms\s+incident #{Incident.find_by!(check_id: "token_health").id}\b/)
    expect(printed).not_to include(CanaryHelpers::TOKEN, "@", "endpoints", "{")
  end

  it "reports the round trip as an error 'not configured here' in development, and creates no subscriber" do
    stdout_of("canary:run", "webhook_round_trip")

    run = CheckRun.find_by!(check_id: "webhook_round_trip")
    expect(run.status).to eq("error")
    expect(run.evidence).to include("reason" => "not configured here", "setting" => "CANARY_EMAIL_TEMPLATE")
    expect(a_request(:post, "https://api.kit.com/v4/subscribers")).not_to have_been_made
  end

  it "runs one check with canary:run[id]" do
    stdout_of("canary:run", "contract_drift")

    expect(CheckRun.pluck(:check_id)).to eq([ "contract_drift" ])
  end

  it "exits 1 listing the six ids for an unknown id, and runs nothing" do
    expect do
      expect { stdout_of("canary:run", "nope") }.to raise_error(SystemExit) { |error| expect(error.status).to eq(1) }
    end.to output(/nope.*#{six_ids.join(', ')}/m).to_stderr

    expect(CheckRun.count).to eq(0)
  end

  it "exits 0 even when a check ends in error (a failing check is a result, not a task failure)" do
    expect { stdout_of("canary:run_all") }.not_to raise_error
  end

  it "writes config/recurring.yml from the manifest" do
    path = Rails.root.join("config/recurring.yml")
    original = path.binread
    stdout = stdout_of("canary:write_recurring")

    expect(stdout).to match(/wrote config\/recurring.yml \(6 scheduled checks\)/)
    expect(path.binread).to eq(Canary::Manifest.recurring_yaml)
    expect(path.binread).to eq(original)
  end
end
