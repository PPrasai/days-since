require "rails_helper"
require "tmpdir"
require "fileutils"

# AC-042 (AS QA-09, CON-days-since-003 I-02 and I-03): a broken manifest stops the app and says why, and with a
# valid manifest every scheduled check is a Solid Queue recurring task.
RSpec.describe Canary::Manifest do
  let(:shipped_path) { Rails.root.join("config/app_manifest.yml") }
  let(:shipped) { YAML.safe_load_file(shipped_path) }
  let(:six_ids) { %w[contract_drift webhook_round_trip signature_replay token_health milestone_correctness rate_budget] }

  # The manifest the build ships, as written in CON-days-since-003 section 5 (copied here so the spec does not
  # reach outside src/). Only launch_date may differ: SPEC section 5.3 sets it to the first deploy date.
  let(:con003_sample) do
    {
      "version" => 1,
      "app" => { "name" => "Milestone Confetti", "milestone_tag" => "milestone-reader" },
      "endpoints" => %w[kit.account.get kit.subscribers.list kit.subscribers.list_total kit.tags.list kit.webhook_endpoints.list],
      "events" => [ "subscriber.created" ],
      "milestones" => [ 100, 1000, 1337 ],
      "checks" => [
        { "id" => "contract_drift", "class" => "Canary::Checks::ContractDrift", "priority" => "must", "triggers" => [ "schedule" ], "schedule" => "every day at 3am", "timeout_s" => 60 },
        { "id" => "webhook_round_trip", "class" => "Canary::Checks::WebhookRoundTrip", "priority" => "must", "triggers" => [ "schedule" ], "schedule" => "every day at 3:10am", "timeout_s" => 180 },
        { "id" => "signature_replay", "class" => "Canary::Checks::SignatureReplay", "priority" => "must", "triggers" => [ "schedule" ], "schedule" => "every day at 3:20am", "timeout_s" => 60 },
        { "id" => "token_health", "class" => "Canary::Checks::TokenHealth", "priority" => "must", "triggers" => [ "schedule" ], "schedule" => "every hour", "timeout_s" => 60 },
        { "id" => "milestone_correctness", "class" => "Canary::Checks::MilestoneCorrectness", "priority" => "must", "triggers" => [ "schedule", "event" ], "schedule" => "every day at 3:30am", "timeout_s" => 60 },
        { "id" => "rate_budget", "class" => "Canary::Checks::RateBudget", "priority" => "should", "triggers" => [ "schedule" ], "schedule" => "every hour at minute 40", "timeout_s" => 30 }
      ]
    }
  end

  # Writes a variant of the shipped manifest to a temp file and loads it. The block edits a deep copy.
  def load_variant(contracts_dir: nil)
    data = shipped.deep_dup
    yield data
    Dir.mktmpdir do |dir|
      path = File.join(dir, "app_manifest.yml")
      File.write(path, data.to_yaml)
      options = contracts_dir ? { contracts_dir: contracts_dir } : {}
      described_class.load(path, **options)
    end
  end

  def check_entry(data, id) = data["checks"].find { |c| c["id"] == id }

  describe "the shipped manifest" do
    it "loads, validates and has exactly the six section 1.1 ids" do
      manifest = described_class.load(shipped_path)

      expect(manifest.checks.map(&:id)).to eq(six_ids)
      expect(manifest.checks.map(&:priority)).to eq(%w[must must must must must should])
    end

    it "equals the CON-003 section 5 sample, except that launch_date is the first deploy date" do
      data = shipped.deep_dup
      launch = data["app"].delete("launch_date")

      expect(data).to eq(con003_sample)
      expect(launch).to match(/\A20\d\d-\d\d-\d\d\z/)
      expect(Date.iso8601(launch)).to be >= Date.new(2026, 11, 30)
    end

    it "answers the readers the other slices use" do
      manifest = described_class.load(shipped_path)

      expect(manifest.app["name"]).to eq("Milestone Confetti")
      expect(manifest.milestone_tag).to eq("milestone-reader")
      expect(manifest.milestones).to eq([ 100, 1000, 1337 ])
      expect(manifest.events).to eq([ "subscriber.created" ])
      expect(manifest.launch_date).to be_a(Date)
      expect(manifest.check("rate_budget").timeout_s).to eq(30)
      expect(manifest.event_triggered_ids).to eq([ "milestone_correctness" ])
      expect(manifest.get_endpoint_ids).to eq(manifest.endpoints)
      expect { manifest.check("nope") }.to raise_error(KeyError, /nope/)
    end

    it "is the manifest the running app loaded at boot" do
      expect(described_class.current.checks.map(&:id)).to eq(six_ids)
      expect(described_class.checks.map(&:id)).to eq(six_ids)
    end
  end

  describe "refusals name the check id or the endpoint" do
    it "refuses an unknown check id" do
      expect { load_variant { |d| check_entry(d, "rate_budget")["id"] = "delivery_reconciliation" } }
        .to raise_error(described_class::Invalid, /delivery_reconciliation/)
    end

    it "refuses a scheduled check with no schedule" do
      expect { load_variant { |d| check_entry(d, "token_health").delete("schedule") } }
        .to raise_error(described_class::Invalid, /check token_health/)
    end

    it "refuses a class outside Canary::Checks, such as Kernel" do
      expect { load_variant { |d| check_entry(d, "token_health")["class"] = "Kernel" } }
        .to raise_error(described_class::Invalid, /check token_health/)
    end

    it "refuses an endpoint written as a URL" do
      expect { load_variant { |d| d["endpoints"][0] = "https://api.kit.com/v4/account" } }
        .to raise_error(described_class::Invalid, %r{endpoint https://api\.kit\.com/v4/account})
    end

    it "refuses a class that does not exist" do
      expect { load_variant { |d| check_entry(d, "contract_drift")["class"] = "Canary::Checks::DoesNotExist" } }
        .to raise_error(described_class::Invalid, /check contract_drift: class Canary::Checks::DoesNotExist does not exist/)
    end

    it "refuses a class that exists but is not a Canary::Checks::Base" do
      expect { load_variant { |d| check_entry(d, "contract_drift")["class"] = "Canary::Manifest" } }
        .to raise_error(described_class::Invalid, /check contract_drift: class Canary::Manifest is not a Canary::Checks::Base/)
    end

    it "refuses a class that does not match its id" do
      expect { load_variant { |d| check_entry(d, "contract_drift")["class"] = "Canary::Checks::RateBudget" } }
        .to raise_error(described_class::Invalid, /check contract_drift: class must be Canary::Checks::ContractDrift/)
    end

    it "refuses an endpoint id that is not in endpoints.json" do
      expect { load_variant { |d| d["endpoints"] << "kit.broadcasts.list" } }
        .to raise_error(described_class::Invalid, /endpoint kit\.broadcasts\.list: not in endpoints\.json/)
    end

    it "refuses an endpoint whose schema file is missing" do
      Dir.mktmpdir do |dir|
        FileUtils.cp_r(Rails.root.join("config/contracts").to_s + "/.", dir)
        File.delete(File.join(dir, "account_get.schema.json"))

        expect { load_variant(contracts_dir: Pathname.new(dir)) { |_d| } }
          .to raise_error(described_class::Invalid, /endpoint kit\.account\.get: schema file account_get\.schema\.json is missing/)
      end
    end

    it "refuses missing, duplicated, extra and renamed check ids (exactly the six)" do
      expect { load_variant { |d| d["checks"].delete_if { |c| c["id"] == "rate_budget" } } }
        .to raise_error(described_class::Invalid, /check rate_budget: missing/)
      expect { load_variant { |d| d["checks"] << d["checks"].first.deep_dup } }
        .to raise_error(described_class::Invalid, /check contract_drift: listed 2 times/)
      expect { load_variant { |d| d["checks"] << d["checks"].first.deep_dup.merge("id" => "extra_check") } }
        .to raise_error(described_class::Invalid, /check extra_check/)
      expect { load_variant { |d| check_entry(d, "contract_drift")["id"] = "contract_drifts" } }
        .to raise_error(described_class::Invalid, /contract_drifts.*|check contract_drift: missing/m)
    end

    it "refuses a schedule Fugit cannot read, naming the check" do
      expect { load_variant { |d| check_entry(d, "signature_replay")["schedule"] = "every purple moon" } }
        .to raise_error(described_class::Invalid, /check signature_replay: schedule "every purple moon"/)
    end

    it "accepts an event-only check with no schedule" do
      manifest = load_variant do |d|
        entry = check_entry(d, "milestone_correctness")
        entry["triggers"] = [ "event" ]
        entry.delete("schedule")
      end

      expect(manifest.check("milestone_correctness")).not_to be_scheduled
      expect(manifest.recurring_tasks.keys).not_to include("canary_check_milestone_correctness")
    end

    it "refuses a GET endpoint that contract_drift has no call for (no silent skip)" do
      stub_const("Canary::Checks::ContractDrift::CALLS", Canary::Checks::ContractDrift::CALLS.except("kit.tags.list"))

      expect { described_class.load(shipped_path) }
        .to raise_error(described_class::Invalid, /endpoint kit\.tags\.list: a GET endpoint with no drift call/)
    end

    it "accepts a non-GET endpoint id and leaves it out of the drift list" do
      manifest = load_variant { |d| d["endpoints"] << "kit.subscribers.create" }

      expect(manifest.endpoints).to include("kit.subscribers.create")
      expect(manifest.get_endpoint_ids).not_to include("kit.subscribers.create")
    end

    it "reports every problem in one error, not only the first" do
      expect do
        load_variant do |d|
          d["endpoints"] << "kit.broadcasts.list"
          check_entry(d, "contract_drift")["class"] = "Canary::Checks::DoesNotExist"
          check_entry(d, "signature_replay")["schedule"] = "every purple moon"
          d["checks"].delete_if { |c| c["id"] == "rate_budget" }
        end
      end.to raise_error(described_class::Invalid) { |error|
        expect(error.message).to include("kit.broadcasts.list", "contract_drift", "signature_replay", "rate_budget")
      }
    end

    it "refuses a file that is not YAML or not a mapping" do
      Dir.mktmpdir do |dir|
        path = File.join(dir, "m.yml")
        File.write(path, "- just\n- a list\n")
        expect { described_class.load(path) }.to raise_error(described_class::Invalid, /not a mapping/)
        File.write(path, "a: [unclosed")
        expect { described_class.load(path) }.to raise_error(described_class::Invalid, /cannot read it/)
        expect { described_class.load(File.join(dir, "missing.yml")) }.to raise_error(described_class::Invalid, /cannot read it/)
      end
    end
  end

  describe "recurring tasks (ADR-04, QA-09)" do
    let(:manifest) { described_class.load(shipped_path) }

    it "has one task per scheduled check, with the check id as its argument and a schedule Fugit reads as a cron" do
      tasks = manifest.recurring_tasks

      expect(tasks.keys).to eq(six_ids.map { |id| "canary_check_#{id}" })
      tasks.each do |key, task|
        id = key.delete_prefix("canary_check_")
        expect(task).to include("class" => "RunCheckJob", "args" => [ id ])
        expect(Fugit.parse(task["schedule"])).to be_a(Fugit::Cron), key
      end
      expect(tasks.values.map { |t| t["schedule"] }).to include("every hour at minute 40", "every day at 3:10am")
    end

    it "drops the task of a check that is removed (the manifest object, without the boot refusal)" do
      data = shipped.deep_dup
      data["checks"].delete_if { |c| c["id"] == "rate_budget" }

      expect(described_class.new(data).recurring_tasks.keys).not_to include("canary_check_rate_budget")
    end

    it "reaches Solid Queue: config/recurring.yml is exactly what the manifest generates (the generated-file path, A-AS-03)" do
      expect(Rails.root.join("config/recurring.yml").read).to eq(manifest.recurring_yaml)
    end

    it "reaches Solid Queue: its own configuration reads every scheduled check as a production task Solid Queue can build" do
      # The test database has no solid_queue tables (they live in the queue database in production), so the
      # RecurringTask rows cannot be built here. Solid Queue's own reader of the file is used, and the two things
      # RecurringTask validates are checked by hand: a schedule Fugit reads as a cron, and a class that exists.
      allow(Rails).to receive(:env).and_return(ActiveSupport::StringInquirer.new("production"))
      configuration = SolidQueue::Configuration.new(recurring_schedule_file: Rails.root.join("config/recurring.yml"), only_recurring: true)

      tasks = configuration.send(:recurring_tasks_config)
      expect(tasks.keys.map(&:to_s)).to include(*six_ids.map { |id| "canary_check_#{id}" }, "clear_solid_queue_finished_jobs")
      scheduled = tasks.select { |key, _| key.to_s.start_with?("canary_check_") }
      expect(scheduled.size).to eq(6)
      scheduled.each do |key, task|
        expect(task[:class].constantize).to be < ApplicationJob
        expect(Fugit.parse(task[:schedule])).to be_a(Fugit::Cron), key.to_s
      end
      expect(scheduled.values.flat_map { |task| task[:args] }).to match_array(six_ids)
    end

    it "is not scheduled in development or test (only the production block exists)" do
      expect(YAML.safe_load(Rails.root.join("config/recurring.yml").read).keys).to eq([ "production" ])
    end
  end

  describe "boot refusal" do
    it "raises Invalid naming the bad id when the boot hook meets a bad manifest" do
      Dir.mktmpdir do |dir|
        path = File.join(dir, "app_manifest.yml")
        data = shipped.deep_dup
        check_entry(data, "token_health")["class"] = "Canary::Checks::Nope"
        File.write(path, data.to_yaml)

        expect { described_class.boot!(path: path) }.to raise_error(described_class::Invalid, /token_health/)
      end
    end

    it "keeps the last good manifest when a boot attempt fails" do
      before = described_class.current
      expect { described_class.boot!(path: "/nonexistent/app_manifest.yml") }.to raise_error(described_class::Invalid)

      expect(described_class.current).to equal(before)
    end

    it "has an initializer that runs Manifest.boot! after the app is initialised, and has no environment knob" do
      captured = nil
      allow(Rails.application.config).to receive(:after_initialize) { |&block| captured = block }
      initializer = Rails.root.join("config/initializers/canary_manifest.rb")
      load initializer

      expect(captured).to be_a(Proc)
      expect(Canary::Manifest).to receive(:boot!).once
      captured.call(Rails.application)
      expect(initializer.read).not_to match(/ENV/)
    end
  end

  describe "time budgets (sprint review, resolution 7)" do
    it "gives every check room for at least one Kit call, and the two multi-call checks room for all of theirs" do
      manifest = described_class.load(shipped_path)
      call = Canary::Checks::Base::KIT_CALL_BUDGET_S

      expect(call).to eq(Kit::Client::OPEN_TIMEOUT + Kit::Client::READ_TIMEOUT)
      expect(manifest.checks.map(&:timeout_s)).to all(be >= call)
      # webhook_round_trip: two Kit calls, then waits up to 120 s for the event
      expect(2 * call + Canary::Checks::WebhookRoundTrip::WAIT_SECONDS).to be <= manifest.check("webhook_round_trip").timeout_s
      # signature_replay: four own-URL posts, each limited by its own open and read timeouts
      probe = Canary::Checks::SignatureReplay::OPEN_TIMEOUT + Canary::Checks::SignatureReplay::READ_TIMEOUT
      expect(4 * probe).to be <= manifest.check("signature_replay").timeout_s
    end
  end
end
