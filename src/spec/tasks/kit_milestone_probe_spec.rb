require "rake"
require "rails_helper"

# AC-033 (live, should): kit:milestone_probe is built here and only ever run by the owner. These examples drive it with
# WebMock and fake tokens, so nothing real is touched. The task must refuse unless LIVE_MILESTONE_OK=1, tag only a
# subscriber whose first name is Canary and whose state is active, and print four key=value lines and no token.
RSpec.describe "kit:milestone_probe" do
  include_context "fake kit env"

  before(:all) { Rails.application.load_tasks unless Rake::Task.task_defined?("kit:milestone_probe") }

  before { milestone_connection(baseline: 98) }

  def run_task(env = {})
    task = Rake::Task["kit:milestone_probe"]
    task.reenable
    output = StringIO.new
    original = $stdout
    $stdout = output
    status = nil
    begin
      with_env(env) { task.invoke }
    rescue SystemExit => e
      status = e.status
    ensure
      $stdout = original
    end
    [ output.string, status ]
  end

  # The captured subscribers_list body holds no subscribers (the account is empty), so one is written by hand with the
  # fields the probe reads. The envelope (pagination) is the captured one.
  def subscribers_body(first_name: "Canary", state: "active", has_next_page: false)
    body = kit_body("subscribers_list").deep_dup
    body["subscribers"] = [ { "id" => MilestoneHelpers::SUBSCRIBER_ID, "first_name" => first_name, "state" => state, "created_at" => "2026-11-29T13:58:45Z" } ]
    body["pagination"]["has_next_page"] = has_next_page
    body
  end

  def stub_subscribers(body) = stub_request(:get, "https://api.kit.com/v4/subscribers").to_return(status: 200, body: body.to_json)

  it "refuses without LIVE_MILESTONE_OK=1, exits 1 and sends nothing to Kit" do
    out, status = run_task("LIVE_MILESTONE_OK" => nil)

    expect(out).to include("LIVE_MILESTONE_OK=1")
    expect(status).to eq(1)
    expect(kit_requests).not_to have_been_made
  end

  it "refuses for any other value than 1" do
    _out, status = run_task("LIVE_MILESTONE_OK" => "yes")

    expect(status).to eq(1)
    expect(kit_requests).not_to have_been_made
  end

  it "prints total_count, subscriber_id, tag_id and tagged_at after tagging the first active canary, and never a token" do
    stub_total(2)
    stub_subscribers(subscribers_body)
    stub_tags_list(tags_body([ "milestone-reader" ]))
    tag = stub_tag_subscriber

    out, status = run_task("LIVE_MILESTONE_OK" => "1")

    expect(status).to be_nil
    expect(out.lines.map(&:chomp)).to eq([ "total_count=2", "subscriber_id=#{MilestoneHelpers::SUBSCRIBER_ID}", "tag_id=#{MilestoneHelpers::TAG_ID}", "tagged_at=2026-12-02T10:00:06Z" ])
    expect(tag).to have_been_requested.once
    expect(out).not_to include("access-old", "refresh-old", "Bearer", "@")
  end

  it "exits 1 with 'no canary subscriber' and tags nobody when the first page holds no active Canary (even when there is a next page)" do
    stub_total(2)
    stub_subscribers(subscribers_body(first_name: "Reader", has_next_page: true))
    tag = stub_tag_subscriber

    out, status = run_task("LIVE_MILESTONE_OK" => "1")

    expect(status).to eq(1)
    expect(out).to include("no canary subscriber")
    expect(tag).not_to have_been_requested
    expect(a_request(:post, /api\.kit\.com/)).not_to have_been_made
  end

  it "does not tag a Canary whose state is not active" do
    stub_total(2)
    stub_subscribers(subscribers_body(state: "cancelled"))

    out, status = run_task("LIVE_MILESTONE_OK" => "1")

    expect(status).to eq(1)
    expect(out).to include("no canary subscriber")
  end

  it "exits 1 and prints the error class, not Kit's words, when a Kit call fails" do
    stub_request(:get, KitOauthHelpers::TOTAL_URL).to_return(status: 429, body: "")

    out, status = run_task("LIVE_MILESTONE_OK" => "1")

    expect(status).to eq(1)
    expect(out).to include("Kit::RateLimited")
    expect(out).not_to include("access-old")
  end
end
