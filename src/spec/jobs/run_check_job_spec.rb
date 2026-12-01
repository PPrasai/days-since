require "rails_helper"

# CON-days-since-003 section 1.2: RunCheckJob writes one CheckRun per run and hands it to the recorder.
RSpec.describe RunCheckJob do
  let(:manifest_check) { Canary::Manifest::Check.new(id: "spec_check", class_name: "SpecChecks::Subject", priority: "must", triggers: [ "schedule" ], schedule: "every hour", timeout_s: 1) }

  def define_check(&perform)
    klass = Class.new(Canary::Checks::Base)
    klass.define_method(:perform, &perform)
    stub_const("SpecChecks::Subject", klass)
    allow(Canary::Manifest).to receive(:check).with("spec_check").and_return(manifest_check)
  end

  it "writes a pass as a CheckRun with the start time and an integer duration, and opens no incident" do
    define_check { pass("n" => 1) }

    freeze_time do
      run = described_class.perform_now("spec_check")

      expect(run).to have_attributes(check_id: "spec_check", status: "pass", ran_at: Time.current, evidence: { "n" => 1 })
      expect(run.duration_ms).to be_a(Integer)
    end
    expect(Incident.count).to eq(0)
  end

  it "writes two rows for two sequential runs" do
    define_check { pass }

    2.times { described_class.perform_now("spec_check") }

    expect(CheckRun.count).to eq(2)
  end

  {
    "StandardError" => -> { raise StandardError, "secret detail canary@example.com" },
    "Timeout::Error" => -> { raise Timeout::Error, "took too long" }
  }.each do |name, failure|
    it "records a check that raises #{name} as an error with only the class name, and opens an incident" do
      define_check { instance_exec(&failure) }

      run = described_class.perform_now("spec_check")

      expect(run.status).to eq("error")
      expect(run.evidence["error_class"]).to eq(name)
      expect(run.evidence.to_json).not_to include("secret detail", "canary@example", "took too long")
      expect(Incident.sole).to have_attributes(check_id: "spec_check", closed_at: nil)
    end
  end

  it "stops a check that overruns its timeout_s on the real clock (the one real sleep in the slice)" do
    define_check { sleep 2 }
    manifest_check_short = manifest_check.with(timeout_s: 1)
    allow(Canary::Manifest).to receive(:check).with("spec_check").and_return(manifest_check_short)
    stub_const("RunCheckJob::BACKSTOP_GRACE_S", 0)

    run = described_class.perform_now("spec_check")

    expect(run.status).to eq("error")
    expect(run.evidence).to include("error_class" => "Timeout::Error", "timeout_s" => 1)
    expect(Incident.count).to eq(1)
  end

  it "keeps the CheckRun when the recorder raises, and lets the error out" do
    define_check { fail_with("x" => 1) }
    allow(Canary::IncidentRecorder).to receive(:record).and_raise(ActiveRecord::StatementInvalid, "disk is full")

    expect { described_class.perform_now("spec_check") }.to raise_error(ActiveRecord::StatementInvalid)

    expect(CheckRun.sole.status).to eq("fail")
  end

  it "raises naming the id for a check that is not in the manifest" do
    expect { described_class.perform_now("nope") }.to raise_error(KeyError, /nope/)
    expect(CheckRun.count).to eq(0)
  end

  it "records a check class that defines no perform (Base#perform raises NotBuilt) as an error naming NotBuilt" do
    stub_const("SpecChecks::Subject", Class.new(Canary::Checks::Base))
    allow(Canary::Manifest).to receive(:check).with("spec_check").and_return(manifest_check)

    run = described_class.perform_now("spec_check")

    expect(run.status).to eq("error")
    expect(run.evidence["error_class"]).to eq("Canary::Checks::Base::NotBuilt")
  end

  it "has no retry_on: a failed run is a result" do
    expect(described_class.rescue_handlers).to eq([])
  end
end
