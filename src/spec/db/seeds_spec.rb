require "rails_helper"

# CON-days-since-003 I-09: the seeds create the DIS-001 incidents once. Running them again changes nothing.
RSpec.describe "db/seeds.rb" do
  let(:seeds) { Rails.root.join("db/seeds.rb") }
  let(:schema) { JSONSchemer.schema(Rails.root.join("config/contracts/incident.schema.json")) }

  # The public field names of the INCIDENT schema (Slice 5 owns the real mapping).
  def to_public_hash(incident)
    {
      "id" => incident.id, "check_id" => incident.check_id, "title" => incident.title, "state" => incident.state,
      "cause" => incident.cause, "opened_at" => incident.opened_at.utc.iso8601, "closed_at" => incident.closed_at&.utc&.iso8601,
      "ttf_minutes" => incident.ttf_minutes, "human_minutes" => incident.human_minutes,
      "found_while_building" => incident.found_while_building, "note" => incident.note, "github_issue_url" => incident.github_issue_url
    }
  end

  def run_seeds = silence_stream { load seeds }

  def silence_stream
    original = $stdout
    $stdout = StringIO.new
    yield
  ensure
    $stdout = original
  end

  it "creates the CON-003 section 5 entry, closed, cause kit, found while building, and it validates against INCIDENT" do
    run_seeds

    incident = Incident.find_by!(found_while_building: true, title: "Kit accepted the same refresh token twice")
    expect(to_public_hash(incident).except("id")).to eq(
      "check_id" => "token_health", "title" => "Kit accepted the same refresh token twice", "state" => "closed", "cause" => "kit",
      "opened_at" => "2026-11-29T14:00:00Z", "closed_at" => "2026-11-29T14:15:00Z", "ttf_minutes" => 15, "human_minutes" => 15,
      "found_while_building" => true, "note" => "Kit's docs say refresh tokens are single-use; a reused one returned 200.", "github_issue_url" => nil
    )
    expect(schema.validate(to_public_hash(incident)).to_a).to eq([])
  end

  it "creates the token lifetime entry, opened at the first token response, and it validates against INCIDENT" do
    run_seeds

    incident = Incident.find_by!(found_while_building: true, title: "Kit's token lifetime is not what its docs say")
    expect(to_public_hash(incident).except("id")).to eq(
      "check_id" => "token_health", "title" => "Kit's token lifetime is not what its docs say", "state" => "closed", "cause" => "kit",
      "opened_at" => "2026-11-29T14:06:31Z", "closed_at" => "2026-11-29T14:15:00Z", "ttf_minutes" => 8, "human_minutes" => 10,
      "found_while_building" => true, "note" => "Kit's docs show 7200 and 172800 seconds for a token's life; the first token response said 172799.", "github_issue_url" => nil
    )
    expect(schema.validate(to_public_hash(incident)).to_a).to eq([])
  end

  it "leaves one row of each entry after running twice" do
    2.times { run_seeds }

    expect(Incident.where(found_while_building: true).group(:title).count.values.uniq).to eq([ 1 ])
  end

  it "leaves an unrelated incident alone" do
    other = Incident.create!(check_id: "contract_drift", title: "kit.account.get changed", opened_at: Time.utc(2026, 12, 2), last_failed_at: Time.utc(2026, 12, 2))
    before = other.attributes

    run_seeds

    expect(other.reload.attributes).to eq(before)
  end

  it "does not touch a seeded incident the owner has classified since" do
    run_seeds
    incident = Incident.find_by!(found_while_building: true)
    incident.update!(human_minutes: 40)

    run_seeds

    expect(incident.reload.human_minutes).to eq(40)
  end

  it "creates exactly two incidents (I-09)" do
    run_seeds

    expect(Incident.where(found_while_building: true).count).to eq(2)
  end
end
