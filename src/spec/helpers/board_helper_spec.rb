require "rails_helper"

# The text formats of the board (Scope 5 of the CAP-001 sprint contract). Every one is UTC, whatever Time.zone is.
RSpec.describe BoardHelper, type: :helper do
  around { |example| Time.use_zone("Asia/Kathmandu") { example.run } }

  let(:moment) { Time.utc(2026, 11, 29, 14, 15, 0) }

  it "writes a date as 29 Nov 2026, and a date and time as 29 Nov 2026, 14:15 UTC, in UTC under another Time.zone" do
    zoned = moment.in_time_zone
    late = Time.utc(2026, 11, 29, 20, 30, 0).in_time_zone # already 30 Nov 02:15 in Kathmandu

    expect(helper.board_date(zoned)).to eq("29 Nov 2026")
    expect(helper.board_datetime(zoned)).to eq("29 Nov 2026, 14:15 UTC")
    expect(helper.board_date(late)).to eq("29 Nov 2026")
    expect(helper.board_datetime(late)).to eq("29 Nov 2026, 20:30 UTC")
  end

  it "writes the machine time of a <time> tag with a Z and no fraction" do
    expect(helper.board_iso(Time.utc(2026, 11, 29, 14, 15, 0, 900_000).in_time_zone)).to eq("2026-11-29T14:15:00Z")
  end

  it "counts days: 0 days, 1 day, 3 days" do
    expect([ 0, 1, 3 ].map { |n| helper.day_count(n) }).to eq([ "0 days", "1 day", "3 days" ])
  end

  it "writes a time to fix as minutes, hours and minutes, or days and hours, and says still open for nil" do
    expect([ 0, 15, 59, 60, 65, 120, 1439, 1440, 1500, 3000, 4380 ].map { |m| helper.time_to_fix(m) }).to eq(
      [ "0 min", "15 min", "59 min", "1 h", "1 h 5 min", "2 h", "23 h 59 min", "1 day", "1 day 1 h", "2 days 2 h", "3 days 1 h" ]
    )
    expect(helper.time_to_fix(nil)).to eq("still open")
  end

  it "writes a duration as milliseconds under one second and seconds with one decimal above" do
    expect([ 0, 45, 999, 1000, 1234, 12_000 ].map { |ms| helper.check_duration(ms) }).to eq([ "0 ms", "45 ms", "999 ms", "1.0 s", "1.2 s", "12.0 s" ])
  end

  it "writes human minutes, and says not recorded yet for nil" do
    expect(helper.human_minutes_text(15)).to eq("15 min")
    expect(helper.human_minutes_text(0)).to eq("0 min")
    expect(helper.human_minutes_text(nil)).to eq("not recorded yet")
  end

  it "gives each sign its fixed title and raises for a name it does not know" do
    expect(helper.sign_title(:kit)).to eq("Days since Kit surprised us")
    expect(helper.sign_title(:ours)).to eq("Days since we surprised ourselves")
    expect { helper.sign_title(:other) }.to raise_error(KeyError)
  end

  it "gives a check row its status key and words, and says Kit connection lost only on token_health when the connection is lost" do
    token = Board::Summary::CheckRow.new(id: "token_health", priority: "must", status: "pass", ran_at: nil, duration_ms: nil)
    other = Board::Summary::CheckRow.new(id: "contract_drift", priority: "must", status: "fail", ran_at: nil, duration_ms: nil)

    expect(helper.check_status(token, :lost)).to eq([ "lost", "Kit connection lost" ])
    expect(helper.check_status(token, :connected)).to eq([ "pass", "pass" ])
    expect(helper.check_status(token, :not_connected)).to eq([ "pass", "pass" ])
    expect(helper.check_status(other, :lost)).to eq([ "fail", "fail" ])
  end

  it "names the causes: Kit, us, infrastructure, cause pending, and investigating for an open one with none" do
    expect([ "kit", "ours", "infra", "pending", nil ].map { |cause| helper.cause_label(cause) }).to eq([ "Kit", "us", "infrastructure", "cause pending", "investigating" ])
  end

  it "names the check statuses, with not run yet for never_run, and shows an unknown one as it is" do
    expect(%w[pass fail error never_run strange].map { |status| helper.status_word(status) }).to eq([ "pass", "fail", "error", "not run yet", "strange" ])
  end

  it "writes the month label as a month name and a year" do
    expect(helper.month_name("2026-11")).to eq("November 2026")
    expect(helper.month_name("2027-01")).to eq("January 2027")
  end

  it "builds the accessible name of a sign from its title, number and state" do
    expect(helper.sign_name("Days since Kit surprised us", 1, "ok")).to eq("Days since Kit surprised us: 1 day, ok")
    expect(helper.sign_name("Days since we surprised ourselves", 0, "investigating")).to eq("Days since we surprised ourselves: 0 days, investigating")
  end
end
