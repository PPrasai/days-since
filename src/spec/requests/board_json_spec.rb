require "rails_helper"

# AC-005, CON-days-since-003 I-04: /incidents.json passes BOARD_JSON and every item passes INCIDENT, in every board
# state, newest first. The schemas are the frozen ones in config/contracts/, read with json_schemer.
RSpec.describe "GET /incidents.json", type: :request do
  before { travel_to(BoardRequests::NOW) }

  def fetch_json
    get "/incidents.json"
    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq("application/json")
    board_json
  end

  def expect_valid(body)
    expect(board_json_problems(body)).to eq([])
    expect(body.fetch("incidents").flat_map { |item| incident_problems(item) }).to eq([])
    opened = body.fetch("incidents").map { |item| [ item.fetch("opened_at"), item.fetch("id") ] }
    expect(opened).to eq(opened.sort.reverse)
    times = [ body["generated_at"], *body["signs"].values.map { |s| s["reset_at"] }, *body["checks"].filter_map { |c| c["ran_at"] },
              *body["incidents"].flat_map { |i| i.values_at("opened_at", "closed_at").compact } ]
    expect(times).to all(match(BoardHelpers::TIME_FORMAT))
  end

  it "with no incidents: 200, passes BOARD_JSON, an empty incidents list and six checks that never ran" do
    body = fetch_json

    expect_valid(body)
    expect(body.fetch("incidents")).to eq([])
    expect(body.fetch("checks").map { |c| c.fetch("status") }).to eq([ "never_run" ] * 6)
    expect(body.fetch("signs").transform_values { |s| [ s["days"], s["state"] ] }).to eq("kit" => [ 3, "ok" ], "ours" => [ 3, "ok" ])
  end

  it "with one open unclassified incident: both signs investigating, neither reset" do
    make_open_incident(cause: nil)

    body = fetch_json

    expect_valid(body)
    expect(body.fetch("incidents").map { |i| [ i["state"], i["cause"] ] }).to eq([ [ "open", nil ] ])
    expect(body.fetch("signs").values.map { |s| s["state"] }).to eq(%w[investigating investigating])
    expect(body.fetch("signs").values.map { |s| s["reset_at"] }).to eq([ "2026-11-30T00:00:00Z" ] * 2)
  end

  it "with one closed Kit incident: the Kit sign resets to its closed_at" do
    make_closed_incident(cause: "kit")

    body = fetch_json

    expect_valid(body)
    expect(body.dig("signs", "kit")).to eq("days" => 0, "state" => "ok", "reset_at" => (BoardRequests::NOW - 4.hours).iso8601)
    expect(body.dig("signs", "ours", "reset_at")).to eq("2026-11-30T00:00:00Z")
  end

  it "with one closed pending incident: it is listed as pending and neither sign resets" do
    make_closed_incident(cause: "pending")

    body = fetch_json

    expect_valid(body)
    expect(body.fetch("incidents").map { |i| i["cause"] }).to eq([ "pending" ])
    expect(body.fetch("signs").values.map { |s| s["reset_at"] }).to eq([ "2026-11-30T00:00:00Z" ] * 2)
  end

  it "with all three together (open, closed Kit, closed pending): valid, newest first, signs as the table says" do
    now = BoardRequests::NOW
    make_closed_incident(check_id: "webhook_round_trip", cause: "kit", opened_at: now - 9.hours, closed_at: now - 8.hours)
    make_closed_incident(check_id: "rate_budget", cause: "pending", opened_at: now - 5.hours, closed_at: now - 4.hours)
    open_row = make_open_incident(check_id: "contract_drift", cause: nil)

    body = fetch_json

    expect_valid(body)
    expect(body.fetch("incidents").map { |i| i["check_id"] }).to eq(%w[contract_drift rate_budget webhook_round_trip])
    expect(body.fetch("incidents").first.fetch("id")).to eq(open_row.id)
    expect(body.dig("signs", "kit")).to include("state" => "investigating", "reset_at" => (now - 8.hours).iso8601)
    expect(body.dig("signs", "ours")).to include("state" => "investigating", "reset_at" => "2026-11-30T00:00:00Z")
  end

  it "gives each item exactly the INCIDENT keys: no evidence, last_failed_at, classified_at or email" do
    make_closed_incident(cause: "kit", evidence: { "path" => "/x", "email_address" => "a@b.co" })

    keys = fetch_json.fetch("incidents").first.keys

    expect(keys).to match_array(%w[id check_id title state cause opened_at closed_at ttf_minutes human_minutes found_while_building note github_issue_url])
  end

  it "sends Cache-Control max-age=0, public, must-revalidate and no cookie" do
    get "/incidents.json"

    expect(response.headers["Cache-Control"]).to eq("max-age=0, public, must-revalidate")
    expect(response.headers["Set-Cookie"]).to be_nil
  end

  it "agrees with the page at one frozen time: signs, states, statuses, month and titles in order" do
    now = BoardRequests::NOW
    make_closed_incident(check_id: "rate_budget", cause: "kit", opened_at: now - 9.hours, closed_at: now - 8.hours, title: "Older one")
    make_open_incident(check_id: "contract_drift", cause: nil)
    make_run("rate_budget", status: "pass")
    make_run("contract_drift", status: "fail")

    get "/incidents.json"
    json = board_json
    get "/"
    page = board_page

    %w[kit ours].each do |sign|
      node = page.at_css(%(section.sign[data-sign="#{sign}"]))
      expect(node.at_css(".sign-days").text.to_i).to eq(json.dig("signs", sign, "days"))
      expect(node.at_css(".sign-state").text.strip).to eq(json.dig("signs", sign, "state"))
    end
    expect(page.css("li.check").map { |li| li["data-check-id"] }).to eq(json["checks"].map { |c| c["id"] })
    expect(page.css("li.check .check-status").map { |s| s["data-status"] }).to eq(json["checks"].map { |c| c["status"] })
    expect(page.at_css(".month-incidents").text.to_i).to eq(json.dig("month", "incidents"))
    expect(page.at_css(".month-human").text.to_i).to eq(json.dig("month", "human_minutes"))
    expect(page.at_css(".month-label").text.strip).to eq(Date.strptime(json.dig("month", "label"), "%Y-%m").strftime("%B %Y"))
    expect(json.dig("month", "median_ttf_minutes")).to eq(60)
    expect(page.at_css(".month-median").text.strip).to eq("1 h")
    expect(page.css("li.incident .incident-title").map { |t| t.text.strip }).to eq(json["incidents"].map { |i| i["title"] })
  end

  describe "when the manifest lists five checks (AC-040, the removal clause at the board)" do
    it "shows five rows on the page and five checks in the JSON, whatever CheckRun rows exist" do
      all_checks = Canary::Manifest.current.checks
      five = all_checks.reject { |check| check.id == "rate_budget" }
      allow(Canary::Manifest.current).to receive(:checks).and_return(five)
      all_checks.each { |check| make_run(check.id) }

      get "/incidents.json"
      expect(board_json.fetch("checks").map { |c| c["id"] }).to eq(five.map(&:id))
      get "/"
      expect(board_page.css("li.check").map { |li| li["data-check-id"] }).to eq(five.map(&:id))
    end
  end

  describe "scale" do
    it "makes a handful of queries however many incidents and runs there are (500 incidents, 100 runs per check)" do
      now = BoardRequests::NOW
      rows = Array.new(500) do |index|
        opened = now - (index + 2).hours
        { check_id: "contract_drift", title: "Row #{index}", note: "n", cause: %w[kit ours infra pending].fetch(index % 4),
          opened_at: opened, closed_at: opened + 10.minutes, last_failed_at: opened }
      end
      Incident.insert_all(rows)
      runs = Canary::Manifest.current.checks.flat_map do |check|
        Array.new(100) { |index| { check_id: check.id, status: "pass", ran_at: now - (index + 1).minutes, duration_ms: 10 } }
      end
      CheckRun.insert_all(runs)

      [ "/incidents.json", "/" ].each do |path|
        queries = []
        callback = ->(*, payload) { queries << payload[:sql] unless %w[SCHEMA TRANSACTION].include?(payload[:name]) }
        ActiveSupport::Notifications.subscribed(callback, "sql.active_record") { get path }

        expect(response).to have_http_status(:ok)
        expect(queries.size).to be <= 10, "#{path} made #{queries.size} queries:\n#{queries.join("\n")}"
        # Review 41: the board never loads every CheckRun. Each read of check_runs names one check and takes one row.
        run_reads = queries.select { |sql| sql.match?(/FROM "check_runs"/i) }
        expect(run_reads.size).to eq(Canary::Manifest.current.checks.size), "#{path} read check_runs #{run_reads.size} times"
        run_reads.each { |sql| expect(sql).to match(/"check_id" = .+LIMIT/im), "unbounded check_runs read: #{sql}" }
      end
    end
  end
end
