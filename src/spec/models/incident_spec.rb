require "rails_helper"

# AS section 4 and CON-days-since-003 section 2.1: the incident record. One open incident per check id is
# enforced by a partial unique index, so even a race cannot make two.
RSpec.describe Incident do
  let(:opened) { Time.utc(2026, 12, 2, 3, 0, 4) }

  def build(**attrs)
    described_class.new({
      check_id: "contract_drift", title: "kit.account.get changed", evidence: { "endpoint" => "kit.account.get" },
      note: "contract_drift failed at 2026-12-02T03:00:04Z: x. Evidence below. Cause not yet classified.",
      opened_at: opened, last_failed_at: opened
    }.merge(attrs))
  end

  # The public field names of CON-003's INCIDENT schema. Slice 5 owns the real mapping; this guards that the
  # columns can express every INCIDENT state.
  def to_public_hash(incident)
    {
      "id" => incident.id, "check_id" => incident.check_id, "title" => incident.title, "state" => incident.state,
      "cause" => incident.cause, "opened_at" => incident.opened_at.utc.iso8601, "closed_at" => incident.closed_at&.utc&.iso8601,
      "ttf_minutes" => incident.ttf_minutes, "human_minutes" => incident.human_minutes,
      "found_while_building" => incident.found_while_building, "note" => incident.note, "github_issue_url" => incident.github_issue_url
    }
  end

  describe "the partial unique index" do
    it "refuses two open rows for one check id" do
      build.save!

      expect { build.save! }.to raise_error(ActiveRecord::RecordNotUnique)
    end

    it "allows an open row beside closed ones for the same check id" do
      build(closed_at: opened + 1.hour, cause: "pending").save!
      build(closed_at: opened + 2.hours, cause: "kit").save!

      expect { build.save! }.not_to raise_error
    end

    it "allows open rows for different check ids" do
      build.save!

      expect { build(check_id: "token_health").save! }.not_to raise_error
    end
  end

  describe "validations (the INCIDENT schema rules)" do
    it "refuses an open incident with cause pending" do
      expect(build(cause: "pending")).not_to be_valid
    end

    it "refuses a closed incident with cause null" do
      expect(build(closed_at: opened + 1.hour, cause: nil)).not_to be_valid
    end

    it "accepts the allowed causes and refuses others" do
      %w[kit ours infra].each { |cause| expect(build(cause: cause)).to be_valid }
      expect(build(cause: "bogus")).not_to be_valid
      expect(build(closed_at: opened + 1.hour, cause: "pending")).to be_valid
    end

    it "needs a check id, a title and an opened_at" do
      expect(build(check_id: nil)).not_to be_valid
      expect(build(title: "")).not_to be_valid
      expect(build(opened_at: nil)).not_to be_valid
    end
  end

  describe "derived values" do
    it "derives state from closed_at" do
      expect(build.state).to eq("open")
      expect(build(closed_at: opened + 1.hour, cause: "pending").state).to eq("closed")
    end

    it "derives ttf_minutes as whole minutes, rounded down; nil while open" do
      expect(build.ttf_minutes).to be_nil
      expect(build(closed_at: opened + 15.minutes + 59.seconds, cause: "pending").ttf_minutes).to eq(15)
      expect(build(closed_at: opened + 59.seconds, cause: "pending").ttf_minutes).to eq(0)
    end

    it "never reports a negative ttf_minutes, even for a closed_at before opened_at" do
      expect(build(closed_at: opened - 5.minutes, cause: "pending").ttf_minutes).to eq(0)
    end
  end

  describe "the public shape" do
    let(:schema) { JSONSchemer.schema(Rails.root.join("config/contracts/incident.schema.json")) }

    it "validates against INCIDENT for open, closed-pending and closed-classified rows" do
      rows = [
        build(check_id: "a"), build(check_id: "b", closed_at: opened + 1.day, cause: "pending"),
        build(check_id: "c", closed_at: opened + 15.minutes, cause: "kit", human_minutes: 15, found_while_building: true)
      ]
      rows.each(&:save!)

      rows.each { |row| expect(schema.validate(to_public_hash(row)).to_a).to eq([]), row.check_id }
    end

    it "has no column named like an email or a body" do
      expect(described_class.column_names).to match_array(%w[
        id check_id title evidence note cause opened_at closed_at last_failed_at classified_at human_minutes
        github_issue_url found_while_building created_at updated_at
      ])
    end
  end

  describe "masking on save (QA-07)" do
    def raw(incident, column) = ActiveRecord::Base.connection.select_value("SELECT #{column} FROM incidents WHERE id = #{incident.id}")

    it "masks evidence, note and title on create and on update, even with validation off" do
      incident = build(title: "bad for a@b.co", note: "Bearer abc123 for c@d.io", evidence: { "m" => "e@f.gh", "access_token" => "abc123" })
      incident.save!
      %w[evidence note title].each { |col| expect(raw(incident, col)).not_to match(/abc123|@(?!example\.com)\w/), col }

      incident.update!(note: "api_key=abc123 and h@i.jk")
      expect(raw(incident, "note")).not_to match(/abc123|h@i\.jk/)

      incident.title = "again j@k.lm"
      incident.save!(validate: false)
      expect(raw(incident, "title")).not_to include("j@k.lm")
    end
  end
end
