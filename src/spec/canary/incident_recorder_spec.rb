require "rails_helper"

# CON-days-since-003 section 2.1 and I-05 (AS QA-06): one incident per failure, closed by recovery, never
# reopened. The plain examples follow the lifecycle table row by row; the property example checks the same rules
# on generated histories against a small reference model that shares no code with the recorder.
RSpec.describe Canary::IncidentRecorder do
  let(:t0) { Time.utc(2026, 12, 2, 3, 0, 4) }
  let(:drift_evidence) { { "endpoints" => [ { "id" => "kit.account.get", "result" => "drift", "http_status" => 200, "paths" => [ "/account/plan/on_trial" ] } ] } }

  def run!(status, at, check_id: "contract_drift", evidence: nil)
    evidence ||= { "marker" => "run-at-#{at.to_i}" }
    CheckRun.create!(check_id: check_id, status: status, evidence: evidence, duration_ms: 5, ran_at: at)
  end

  def record(status, at, **opts) = described_class.record(run!(status, at, **opts))

  describe "the section 2.1 rows" do
    it "opens an incident on the first failure: cause null, evidence and note from that run" do
      run = run!("fail", t0, evidence: drift_evidence)

      described_class.record(run)

      incident = Incident.sole
      expect(incident).to have_attributes(check_id: "contract_drift", cause: nil, closed_at: nil, opened_at: t0, last_failed_at: t0, found_while_building: false)
      expect(incident.evidence).to eq(drift_evidence)
      expect(incident.note).to eq(Canary::NoteTemplates.note(run))
      expect(incident.title).to eq(Canary::NoteTemplates.title(run))
    end

    it "opens an incident for status error just like for fail" do
      record("error", t0, evidence: { "error_class" => "Kit::Unavailable" })

      expect(Incident.sole).to have_attributes(cause: nil, closed_at: nil)
      expect(Incident.sole.note).to include("the check could not run: Kit::Unavailable")
    end

    it "keeps one row on a repeat failure and updates last_failed_at, not the evidence" do
      record("fail", t0, evidence: { "marker" => "first" })
      record("fail", t0 + 1.day, evidence: { "marker" => "second" })

      incident = Incident.sole
      expect(incident.last_failed_at).to eq(t0 + 1.day)
      expect(incident.opened_at).to eq(t0)
      expect(incident.evidence).to eq("marker" => "first")
    end

    it "closes an open incident with a null cause as pending, at the passing run's time, with the derived ttf" do
      record("fail", t0)
      record("pass", t0 + 90.minutes)

      incident = Incident.sole
      expect(incident).to have_attributes(cause: "pending", closed_at: t0 + 90.minutes, state: "closed", ttf_minutes: 90)
    end

    it "closes an open incident that already has a cause and keeps the cause" do
      record("fail", t0)
      Incident.sole.update!(cause: "kit", classified_at: t0 + 1.minute)
      record("pass", t0 + 1.hour)

      expect(Incident.sole).to have_attributes(cause: "kit", closed_at: t0 + 1.hour)
    end

    it "opens a new row for a failure after a close and leaves the closed row unchanged" do
      record("fail", t0)
      record("pass", t0 + 1.hour)
      closed = Incident.sole.attributes

      record("fail", t0 + 1.day)

      expect(Incident.count).to eq(2)
      expect(Incident.find(closed["id"]).attributes).to eq(closed)
      expect(Incident.open_now.sole).to have_attributes(opened_at: t0 + 1.day, cause: nil)
    end

    it "does nothing for a pass when no incident is open" do
      expect { record("pass", t0) }.not_to change(Incident, :count)
    end

    it "only touches the incident of its own check id" do
      record("fail", t0, check_id: "contract_drift")
      record("pass", t0 + 1.hour, check_id: "rate_budget")

      expect(Incident.sole).to have_attributes(check_id: "contract_drift", closed_at: nil)
    end

    it "returns what it did, for the rake task and the job to print" do
      expect(record("fail", t0)).to have_attributes(action: :opened, incident: Incident.sole)
      expect(record("fail", t0 + 1.hour)).to have_attributes(action: :kept)
      expect(record("pass", t0 + 2.hours)).to have_attributes(action: :closed)
      expect(record("pass", t0 + 3.hours)).to have_attributes(action: :none, incident: nil)
    end
  end

  it "opens exactly one incident for three failures in a row: fail, error, fail (I-05)" do
    record("fail", t0)
    record("error", t0 + 1.day, evidence: { "error_class" => "X" })
    record("fail", t0 + 2.days)

    expect(Incident.count).to eq(1)
    expect(Incident.sole.last_failed_at).to eq(t0 + 2.days)
  end

  it "does not reopen or touch a closed incident, ever, when a later run fails" do
    record("fail", t0)
    record("pass", t0 + 1.hour)
    before = Incident.sole.attributes

    record("error", t0 + 2.hours, evidence: { "error_class" => "X" })

    expect(Incident.find(before["id"]).attributes).to eq(before)
  end

  it "survives the race: another writer opened the incident between our lookup and our insert" do
    record("fail", t0)
    first = Incident.sole
    open_scope = Incident.open_now
    calls = 0
    allow(Incident).to receive(:open_now) do
      calls += 1
      calls == 1 ? Incident.none : open_scope
    end

    result = nil
    expect { result = record("fail", t0 + 1.hour) }.not_to raise_error

    expect(Incident.count).to eq(1)
    expect(Incident.sole).to have_attributes(id: first.id, last_failed_at: t0 + 1.hour)
    expect(result.action).to eq(:kept)
  end

  describe "a run that is older than the incident" do
    it "does not close an open incident when the passing run is older than its last failure" do
      record("fail", t0 + 1.hour)

      result = record("pass", t0)

      expect(result.action).to eq(:none)
      expect(Incident.sole).to have_attributes(closed_at: nil, cause: nil, last_failed_at: t0 + 1.hour)
      expect(Incident.sole.ttf_minutes).to be_nil
    end

    it "never moves last_failed_at backwards on an older failing run" do
      record("fail", t0)
      record("fail", t0 + 2.hours)

      result = record("error", t0 + 1.hour)

      expect(result.action).to eq(:none)
      expect(Incident.sole.last_failed_at).to eq(t0 + 2.hours)
    end

    it "accepts a run at exactly the same time as the last failure" do
      record("fail", t0)

      expect(record("fail", t0).action).to eq(:kept)
      expect(record("pass", t0).action).to eq(:closed)
      expect(Incident.sole.ttf_minutes).to eq(0)
    end

    it "never gives a negative time to fix" do
      record("fail", t0 + 3.hours)
      record("pass", t0 + 1.hour)
      record("pass", t0 + 4.hours)

      expect(Incident.sole.ttf_minutes).to eq(60)
    end
  end

  # The "is one open?" lookup and the insert run inside one transaction, and SQLite takes the write lock when a
  # transaction begins, so two writers cannot interleave there. The RecordNotUnique fallback below is the guard
  # behind that guard.
  it "starts every write transaction with the write lock (default_transaction_mode: immediate)" do
    expect(ActiveRecord::Base.connection_db_config.configuration_hash[:default_transaction_mode].to_s).to eq("immediate")
  end

  it "does not name the agent notifier at all (Slice 6 adds it)" do
    source = Rails.root.join("app/services/canary/incident_recorder.rb").read

    expect(source).not_to include("Agent::")
  end

  # AC-050. A reference model: for each check id it keeps a list of incident hashes and applies the section 2.1
  # rules in the plainest way. After every step the database must equal the model.
  describe "property: generated histories", :property do
    def model_apply(model, step, at, ref_evidence)
      list = model[step[:check_id]] ||= []
      open_one = list.find { |i| i[:closed_at].nil? }
      case step[:op]
      when :fail, :error
        if open_one
          open_one[:last_failed_at] = at
        else
          list << { opened_at: at, closed_at: nil, cause: nil, last_failed_at: at, evidence: ref_evidence }
        end
      when :pass
        if open_one
          open_one[:closed_at] = at
          open_one[:cause] ||= "pending"
        end
      end
    end

    # Picks an existing incident from the model by the step's pick number and sets its cause.
    def classify(model, step, at)
      all = model.flat_map { |check_id, list| list.map { |incident| [ check_id, incident ] } }
      return nil if all.empty?

      check_id, incident = all[(step[:pick] * all.size).floor]
      incident[:cause] = step[:cause]
      incident[:classified_at] = at
      [ check_id, incident ]
    end

    it "keeps every section 2.1 rule over 200 generated histories" do
      rng = Random.new(1)

      200.times do |case_number|
        Incident.delete_all
        CheckRun.delete_all
        model = {}
        now = Time.utc(2026, 12, 1)
        steps = IncidentHistories.generate(rng, max_steps: 24)

        steps.each_with_index do |step, index|
          now += step[:minutes].minutes
          travel_to(now)

          if step[:op] == :classify
            check_id, target = classify(model, step, now)
            Incident.find_by!(check_id: check_id, opened_at: target[:opened_at]).update!(cause: step[:cause], classified_at: now) if target
          else
            evidence = { "marker" => "case-#{case_number}-step-#{index}" }
            model_apply(model, step, now, evidence)
            described_class.record(CheckRun.create!(check_id: step[:check_id], status: step[:op].to_s, evidence: evidence, ran_at: now))
          end
        end

        # One comparison pass per history: the writes above are the cost, so the reads happen once, here.
        # At most one open incident per check id, asked straight from the database.
        open_counts = Incident.open_now.group(:check_id).count
        expect(open_counts.values.max.to_i).to be <= 1, "case #{case_number}"

        # The database equals the model, per check id. The model sets opened_at and closed_at once and never
        # reopens, so equality at the end also proves a closed row never changed and was never reopened.
        rows_by_check = Incident.order(:opened_at, :id).to_a.group_by(&:check_id)
        expect(rows_by_check.keys.sort).to eq(model.select { |_, list| list.any? }.keys.sort), "case #{case_number}"
        model.each do |check_id, list|
          rows = rows_by_check.fetch(check_id, [])
          expect(rows.size).to eq(list.size), "case #{case_number}: incident count for #{check_id}"
          rows.zip(list).each do |row, expected|
            actual = [ row.opened_at, row.closed_at, row.cause, row.last_failed_at, row.evidence ]
            wanted = [ expected[:opened_at], expected[:closed_at], expected[:cause], expected[:last_failed_at], expected[:evidence] ]
            expect(actual).to eq(wanted), "case #{case_number}: #{check_id} (opened_at, closed_at, cause, last_failed_at, evidence)"
          end
        end
      end
    end
  end
end
