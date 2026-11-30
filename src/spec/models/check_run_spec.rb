require "rails_helper"

# AS section 4: CheckRun is one result of one check. Written only by RunCheckJob (boundaries_spec); the model
# validates the status and masks the evidence before every save.
RSpec.describe CheckRun do
  def build(**attrs)
    described_class.new({ check_id: "contract_drift", status: "pass", duration_ms: 120, evidence: {}, ran_at: Time.current }.merge(attrs))
  end

  it "accepts pass, fail and error, and nothing else" do
    %w[pass fail error].each { |status| expect(build(status: status)).to be_valid }
    [ "green", "never_run", "", nil ].each { |status| expect(build(status: status)).not_to be_valid }
  end

  it "needs a check id and a ran_at" do
    expect(build(check_id: nil)).not_to be_valid
    expect(build(ran_at: nil)).not_to be_valid
  end

  it "has no column that could hold an email or a body" do
    expect(described_class.column_names).to match_array(%w[id check_id status duration_ms evidence ran_at created_at updated_at])
  end

  describe "masking on save (QA-07)" do
    let(:dirty) { { "msg" => "bad: bob@mail.example.org", "headers" => { "Authorization" => "Bearer abc123" }, "line" => "api_key=abc123" } }

    def raw_evidence(run) = ActiveRecord::Base.connection.select_value("SELECT evidence FROM check_runs WHERE id = #{run.id}")

    it "masks on create" do
      run = build(evidence: dirty)
      run.save!

      expect(raw_evidence(run)).not_to match(/bob@mail|abc123/)
      expect(raw_evidence(run)).to include("x@example.com").and include("<redacted>")
    end

    it "masks on update, and when validation is skipped" do
      run = build.tap(&:save!)

      run.update!(evidence: dirty)
      expect(raw_evidence(run)).not_to match(/bob@mail|abc123/)

      run.evidence = dirty.merge("again" => "z@y.io")
      run.save!(validate: false)
      expect(raw_evidence(run)).not_to match(/z@y\.io|abc123/)
    end

    it "masks symbol keys too" do
      run = build(evidence: { token: "abc123", note: "q@w.er" })
      run.save!

      expect(raw_evidence(run)).not_to match(/abc123|q@w\.er/)
    end
  end

  it "keeps two rows for two runs (no uniqueness on the check id)" do
    2.times { build.save! }

    expect(described_class.where(check_id: "contract_drift").count).to eq(2)
  end
end
