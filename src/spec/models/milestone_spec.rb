require "rails_helper"

# AS section 4 (Milestone) and CON-days-since-003 section 2.4: one row per (connection, threshold), ids and times only.
RSpec.describe Milestone do
  def build_row(**attributes)
    described_class.new({ kit_connection_id: 1, threshold: 100, kit_subscriber_id: 4_412_185_600 }.merge(attributes))
  end

  it "saves a row with a connection id, a threshold and a subscriber id, and leaves tagged_at empty" do
    row = build_row
    row.save!

    expect(row.reload).to have_attributes(threshold: 100, tagged_at: nil)
    expect(row.created_at).to be_present
  end

  it "refuses a second row for the same connection and threshold (the unique index), and lets another connection have it" do
    build_row.save!

    expect { described_class.insert!({ kit_connection_id: 1, threshold: 100, kit_subscriber_id: 2 }) }.to raise_error(ActiveRecord::RecordNotUnique)
    expect(build_row(kit_connection_id: 2)).to be_valid
    expect(build_row(threshold: 1000)).to be_valid
  end

  it "refuses a threshold that is 0, negative or not a whole number, and a missing subscriber or connection" do
    expect(build_row(threshold: 0)).not_to be_valid
    expect(build_row(threshold: -5)).not_to be_valid
    expect(build_row(threshold: 1.5)).not_to be_valid
    expect(build_row(kit_subscriber_id: nil)).not_to be_valid
    expect(build_row(kit_connection_id: nil)).not_to be_valid
  end

  it "has an untagged scope that returns only the rows whose tagged_at is nil" do
    open_row = build_row.tap(&:save!)
    build_row(threshold: 1000, tagged_at: Time.current).save!

    expect(described_class.untagged).to eq([ open_row ])
  end

  it "has no column that could hold an email, a name, a payload or a body: only ids, the threshold and times" do
    expect(described_class.column_names).to match_array(%w[id kit_connection_id threshold kit_subscriber_id tagged_at created_at updated_at])
  end
end
