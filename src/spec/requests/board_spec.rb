require "rails_helper"

# CON-days-since-003 I-08, AS QA-08 and the HTML halves of AC-001, AC-002, AC-004, AC-007, AC-040: the public board
# shows both signs, every check row, the timeline, the month block, "how this works" and the footer.
RSpec.describe "The public board", type: :request do
  before { travel_to(BoardRequests::NOW) }

  def sign(page, name) = page.at_css(%(section.sign[data-sign="#{name}"]))
  def check_row(page, id) = page.at_css(%(li.check[data-check-id="#{id}"]))
  def text_of(node) = node.text.squish

  # AC-051: the owner classifies a closed pending incident through the real admin route (basic auth and the CSRF
  # token the admin page gives), and the board moves the sign, in the page and in the JSON, to the same value.
  describe "the owner classifies a pending incident (AC-051, C-5)" do
    around do |example|
      saved = ActionController::Base.allow_forgery_protection
      ActionController::Base.allow_forgery_protection = true
      begin
        with_env("ADMIN_PASSWORD" => "spec-board-pw") { example.run }
      ensure
        ActionController::Base.allow_forgery_protection = saved
      end
    end

    it "moves the ours sign from the launch date to the incident close time, and the page and the JSON agree" do
      auth = { "Authorization" => ActionController::HttpAuthentication::Basic.encode_credentials("admin", "spec-board-pw") }
      closed = Time.utc(2026, 12, 3, 8, 0, 0)
      incident = make_closed_incident(check_id: "contract_drift", cause: "pending", opened_at: closed - 12.minutes, closed_at: closed)

      get "/incidents.json"
      before = board_json
      expect(before.dig("signs", "ours", "reset_at")).to eq(Time.utc(2026, 11, 30).iso8601)
      expect(before.dig("signs", "ours", "days")).to eq(3)

      get "/admin", headers: auth
      token = response.body[/name="authenticity_token" value="([^"]+)"/, 1]
      expect(token).to be_present
      patch "/admin/incidents/#{incident.id}", params: { cause: "ours", human_minutes: 12 }.to_json,
                                                headers: auth.merge("Content-Type" => "application/json", "X-CSRF-Token" => token)
      expect(response).to have_http_status(:ok)

      get "/incidents.json"
      after = board_json
      get "/"
      node = board_page.at_css(%(section.sign[data-sign="ours"]))

      expect(after.dig("signs", "ours", "reset_at")).to eq(closed.iso8601)
      expect(after.dig("signs", "ours", "days")).to eq(0)
      expect(after.dig("signs", "kit", "reset_at")).to eq(before.dig("signs", "kit", "reset_at"))
      expect(node.at_css(".sign-days").text.to_i).to eq(after.dig("signs", "ours", "days"))
      expect(node.at_css("time")["datetime"]).to eq(closed.iso8601)
      expect(after["incidents"].first).to include("cause" => "ours", "human_minutes" => 12)
      expect(board_page.at_css(".incident-cause").text.strip).to eq("us")
      expect(board_page.at_css(".incident-human").text.strip).to eq("12 min")
    end
  end

  it "answers GET /up with 200" do
    get "/up"
    expect(response).to have_http_status(:ok)
  end

  describe "with the seeds and one run of each check (I-08)" do
    before do
      load_seeds
      Canary::Manifest.checks.each_with_index do |check, index|
        make_run(check.id, status: %w[pass fail error pass pass pass].fetch(index), ran_at: Time.utc(2026, 12, 3, 3, index, 0), duration_ms: [ 45, 1200, 3, 80, 7, 15 ].fetch(index))
      end
      get "/"
    end

    it "answers 200 with a title, both sign titles and a whole number on each" do
      page = board_page

      expect(response).to have_http_status(:ok)
      expect(page.at_css("title").text).to eq("Days Since")
      expect(text_of(sign(page, "kit").at_css("h2"))).to eq("Days since Kit surprised us")
      expect(text_of(sign(page, "ours").at_css("h2"))).to eq("Days since we surprised ourselves")
      %w[kit ours].each { |name| expect(sign(page, name).at_css(".sign-days").text).to match(/\A\d+\z/) }
      expect(text_of(sign(page, "kit").at_css(".sign-since"))).to eq("since 29 Nov 2026")
      expect(text_of(sign(page, "ours").at_css(".sign-since"))).to eq("since 30 Nov 2026")
    end

    it "lists six check rows in manifest order with the status word, a time and a duration" do
      page = board_page
      rows = page.css("li.check")

      expect(rows.map { |row| row["data-check-id"] }).to eq(Canary::Manifest.checks.map(&:id))
      expect(rows.map { |row| row.at_css(".check-status").text.strip }).to eq(%w[pass fail error pass pass pass])
      expect(text_of(check_row(page, "contract_drift").at_css("time"))).to eq("3 Dec 2026, 03:00 UTC")
      expect(check_row(page, "contract_drift").at_css("time")["datetime"]).to eq("2026-12-03T03:00:00Z")
      expect(rows.map { |row| row.at_css(".check-duration").text.strip }).to eq([ "45 ms", "1.2 s", "3 ms", "80 ms", "7 ms", "15 ms" ])
      expect(rows.map { |row| row.at_css(".check-priority").text.strip }).to eq(%w[must must must must must should])
    end

    it "shows the seed entry with Kit and found while building, and the month block" do
      page = board_page
      incident = page.css("li.incident").find { |item| text_of(item.at_css(".incident-title")) == "Kit accepted the same refresh token twice" }

      expect(incident).not_to be_nil
      expect(text_of(incident.at_css(".incident-cause"))).to eq("Kit")
      expect(text_of(incident)).to include("found while building")
      expect(text_of(incident.at_css(".incident-fix"))).to eq("15 min")
      expect(text_of(incident.at_css(".incident-human"))).to eq("15 min")
      expect(text_of(page.at_css(".month-label"))).to eq("December 2026")
    end

    it "explains how it works: the counter rules, the burst sentence and where the JSON is" do
      how = text_of(board_page.at_css("section.how"))

      expect(how).to include("Kit causes reset the Kit sign")
      expect(how).to include("our code and infrastructure reset ours")
      expect(how).to include("investigating")
      expect(how).to include("cause pending")
      expect(how).to include("milestone reader")
      expect(how).to include("/incidents.json")
      expect(how).to match(/whole UTC days/)
      %w[contract_drift webhook_round_trip signature_replay token_health milestone_correctness rate_budget].each { |id| expect(how).to include(id) }
    end

    it "puts the header and the footer outside main, so they are the banner and contentinfo landmarks, with one h1" do
      page = board_page

      expect(page.css("body > header, body > footer").map(&:name)).to eq(%w[header footer])
      expect(page.css("main header, main footer")).to be_empty
      expect(page.css("main").size).to eq(1)
      expect(page.css("h1").size).to eq(1)
      expect(page.at_css("body > header h1")).to be_present
    end

    it "shows no duration for a run that has none, and does not invent 0 ms" do
      CheckRun.where(check_id: "contract_drift").update_all(duration_ms: nil)
      get "/"
      row = check_row(board_page, "contract_drift")

      expect(row.at_css("time.check-time")).to be_present
      expect(row.at_css(".check-duration")).to be_nil
      expect(row.text).not_to include("0 ms")
    end

    it "ends with the footer: independent, not made by Kit" do
      expect(text_of(board_page.at_css("footer"))).to eq("Days Since is independent, not made by Kit.")
    end
  end

  describe "a fresh install: the seeds and no check run (AC-002)" do
    before do
      load_seeds
      get "/"
    end

    it "says not run yet on every row, shows no time and no pass, and still shows the signs and the seed entry" do
      page = board_page
      rows = page.css("li.check")

      expect(rows.size).to eq(6)
      expect(rows.map { |row| row.at_css(".check-status").text.strip }).to eq([ "not run yet" ] * 6)
      expect(rows.flat_map { |row| row.css("time").to_a }).to be_empty
      expect(rows.map { |row| text_of(row) }.join(" ")).not_to match(/\bpass\b/)
      expect(page.css("section.sign").size).to eq(2)
      expect(page.css("li.incident .incident-title").map { |title| text_of(title) }).to include("Kit accepted the same refresh token twice", "Kit's token lifetime is not what its docs say")
    end
  end

  describe "no incident at all (the empty state)" do
    it "says No incidents yet., shows an empty month and counts both signs from the launch date" do
      Incident.delete_all

      get "/"
      page = board_page

      expect(text_of(page.at_css(".timeline-empty"))).to eq("No incidents yet.")
      expect(page.css("li.incident")).to be_empty
      expect(text_of(page.at_css(".month-incidents"))).to eq("0")
      expect(text_of(page.at_css(".month-median"))).to eq("no fixes yet")
      expect(text_of(page.at_css(".month-human"))).to eq("0 min")
      expect(%w[kit ours].map { |name| [ sign(page, name).at_css(".sign-days").text, sign(page, name).at_css(".sign-state").text.strip ] }).to eq([ %w[3 ok] ] * 2)
    end
  end

  describe "rendered states (QA-08 b to d)" do
    it "puts investigating on both signs, with their numbers, for an open incident with no cause" do
      make_open_incident(cause: nil)

      get "/"
      page = board_page

      %w[kit ours].each do |name|
        expect(sign(page, name).at_css(".sign-state").text.strip).to eq("investigating")
        expect(sign(page, name).at_css(".sign-days").text).to eq("3")
      end
      expect(text_of(page.at_css("li.incident .incident-cause"))).to eq("investigating")
      expect(text_of(page.at_css("li.incident .incident-fix"))).to eq("still open")
    end

    it "puts investigating on the Kit sign only for an open Kit incident" do
      make_open_incident(cause: "kit")

      get "/"
      page = board_page

      expect(sign(page, "kit").at_css(".sign-state").text.strip).to eq("investigating")
      expect(sign(page, "ours").at_css(".sign-state").text.strip).to eq("ok")
    end

    it "labels a closed pending incident cause pending, and a closed Kit one Kit with its time to fix" do
      make_closed_incident(check_id: "rate_budget", cause: "pending", opened_at: BoardRequests::NOW - 5.hours, closed_at: BoardRequests::NOW - 4.hours)
      make_closed_incident(check_id: "webhook_round_trip", cause: "kit", opened_at: BoardRequests::NOW - 9.hours, closed_at: BoardRequests::NOW - 7.hours - 55.minutes)

      get "/"
      page = board_page
      rows = page.css("li.incident")

      expect(rows.map { |row| text_of(row.at_css(".incident-cause")) }).to eq([ "cause pending", "Kit" ])
      expect(text_of(rows.last.at_css(".incident-fix"))).to eq("1 h 5 min")
      expect(text_of(rows.first.at_css(".incident-human"))).to eq("not recorded yet")
    end
  end

  describe "the Kit connection (AC-010, AC-012 board phrases; the connection lost example name feeds AC-012's -e)" do
    it "shows Kit not connected, and one plain sentence about the checks, when there is no connection" do
      allow(Canary::KitAccess).to receive(:connection_state).and_return(nil)

      get "/"

      expect(text_of(board_page.at_css("p.connection"))).to include("Kit not connected")
      expect(text_of(board_page.at_css("p.connection"))).to include("report error")
    end

    it "shows Kit connection lost in the token_health row instead of its status when the connection is lost" do
      allow(Canary::KitAccess).to receive(:connection_state).and_return({ status: "lost" })
      make_run("token_health", status: "pass")

      get "/"
      page = board_page

      expect(text_of(check_row(page, "token_health"))).to include("Kit connection lost")
      expect(check_row(page, "token_health").at_css(".check-status").text.strip).to eq("Kit connection lost")
      expect(page.css("p.connection")).to be_empty
    end

    it "shows neither phrase when the connection is active" do
      allow(Canary::KitAccess).to receive(:connection_state).and_return({ status: "active" })

      get "/"

      expect(response.body).not_to include("Kit not connected")
      expect(response.body).not_to include("Kit connection lost")
    end
  end

  describe "accessibility structure (AC-007)" do
    it "has lang en, one h1, a name on each sign with title, number and state, and a datetime on every time tag" do
      load_seeds
      Canary::Manifest.checks.each { |check| make_run(check.id) }
      make_open_incident(cause: "kit")

      get "/"
      page = board_page

      expect(response.body).to include('<html lang="en"')
      expect(page.css("h1").size).to eq(1)
      expect(sign(page, "kit")["aria-label"]).to eq("Days since Kit surprised us: 4 days, investigating")
      expect(sign(page, "ours")["aria-label"]).to eq("Days since we surprised ourselves: 3 days, ok")
      expect(page.css("time").size).to be > 6
      expect(page.css("time").map { |node| node["datetime"] }).to all(match(BoardHelpers::TIME_FORMAT))
    end
  end

  describe "no inline code, and the policy header" do
    before do
      load_seeds
      make_open_incident(cause: nil)
      get "/"
    end

    it "sends a Content-Security-Policy with default-src none and no unsafe-inline or unsafe-eval" do
      policy = response.headers["Content-Security-Policy"]

      expect(policy).to include("default-src 'none'")
      expect(policy).to include("style-src 'self'")
      expect(policy).not_to include("unsafe-inline")
      expect(policy).not_to include("unsafe-eval")
    end

    it "has no script, style element, style attribute or on-event attribute, and no long dash" do
      body = response.body

      expect(body).not_to match(/<script/i)
      expect(body).not_to match(/<style/i)
      expect(body).not_to match(/\sstyle\s*=/i)
      expect(body).not_to match(/\son[a-z]+\s*=/i)
      expect(body).not_to include("–")
      expect(body).not_to include("—")
    end
  end

  describe "caching (Scope 2, review R8)" do
    before { load_seeds }

    it "sends max-age=0, public, must-revalidate, an ETag and no cookie" do
      get "/"

      expect(response.headers["Cache-Control"]).to eq("max-age=0, public, must-revalidate")
      expect(response.headers["ETag"]).to be_present
      expect(response.headers["Set-Cookie"]).to be_nil
    end

    it "answers 304 to a repeat request with If-None-Match, and 200 once a visible CheckRun lands" do
      get "/"
      etag = response.headers["ETag"]

      get "/", headers: { "If-None-Match" => etag }
      expect(response).to have_http_status(:not_modified)

      make_run("contract_drift", status: "fail", ran_at: BoardRequests::NOW - 3.minutes, duration_ms: 99)
      get "/", headers: { "If-None-Match" => etag }
      expect(response).to have_http_status(:ok)
      expect(response.headers["ETag"]).not_to eq(etag)
    end

    it "answers 200 on the next UTC day, because the days change" do
      get "/"
      etag = response.headers["ETag"]

      travel_to(Time.utc(2026, 12, 4, 0, 0, 1))
      get "/", headers: { "If-None-Match" => etag }

      expect(response).to have_http_status(:ok)
    end
  end

  describe "routes (review item 40)" do
    it "answers HEAD / and HEAD /incidents.json with 200, no body and the same Cache-Control" do
      [ "/", "/incidents.json" ].each do |path|
        head path

        expect(response).to have_http_status(:ok), path
        expect(response.body).to eq("")
        expect(response.headers["Cache-Control"]).to eq("max-age=0, public, must-revalidate")
      end
    end

    it "answers 404 to /nope and /incidents" do
      %w[/nope /incidents].each do |path|
        get path

        expect(response).to have_http_status(:not_found), path
      end
    end

    it "answers GET / with Accept: application/json as 200 text/html" do
      get "/", headers: { "Accept" => "application/json" }

      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq("text/html")
    end

    it "keeps /up at 200" do
      get "/up"
      expect(response).to have_http_status(:ok)
    end
  end

  describe "text from incidents is escaped (review item 39)" do
    let(:attack) { "<script>alert(1)</script>" }
    let(:other) { %("><img src=x onerror=alert(1)>) }

    it "shows the markup as text in the title, the note and the evidence, and creates no element from it" do
      make_closed_incident(cause: "kit", title: attack, note: other, evidence: { "path" => attack, other => 1 })

      get "/"
      page = board_page

      expect(response.body).to include("&lt;script&gt;alert(1)&lt;/script&gt;")
      expect(response.body).not_to include("<script")
      expect(response.body).not_to include("<img src=x")
      expect(page.css("script")).to be_empty
      expect(page.css("img")).to be_empty
      expect(page.css("[onerror]")).to be_empty
      expect(text_of(page.at_css(".incident-title"))).to eq(attack)
    end

    it "links github_issue_url only when it starts with https://github.com/, and shows anything else as text" do
      make_closed_incident(check_id: "rate_budget", cause: "kit", github_issue_url: "javascript:alert(1)",
                           opened_at: BoardRequests::NOW - 9.hours, closed_at: BoardRequests::NOW - 8.hours)
      make_closed_incident(check_id: "webhook_round_trip", cause: "kit", github_issue_url: "https://github.com/kit/days-since/issues/7")

      get "/"
      page = board_page

      links = page.css("li.incident a").map { |a| a["href"] }
      expect(links).to eq([ "https://github.com/kit/days-since/issues/7" ])
      expect(response.body).not_to match(/href="javascript:/i)
      expect(text_of(page.css("li.incident").last)).to include("javascript:alert(1)")
    end
  end

  describe "the board is open to every browser (review R14)" do
    let(:safari15) { "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/15.6 Safari/605.1.15" }

    it "answers 200 to an old Safari, while /admin keeps its modern-browser gate" do
      get "/", headers: { "User-Agent" => safari15 }
      expect(response).to have_http_status(:ok)

      get "/admin", headers: { "User-Agent" => safari15, "Authorization" => ActionController::HttpAuthentication::Basic.encode_credentials("admin", "dev") }
      expect(response).to have_http_status(:not_acceptable)
    end
  end

  describe "the policy stays on the board (review R7)" do
    it "sends no Content-Security-Policy on /up or on /admin" do
      get "/up"
      expect(response.headers["Content-Security-Policy"]).to be_nil

      get "/admin", headers: { "Authorization" => ActionController::HttpAuthentication::Basic.encode_credentials("admin", "dev") }
      expect(response).to have_http_status(:ok)
      expect(response.headers["Content-Security-Policy"]).to be_nil
    end
  end

  describe "the Kit connection keeps its details off the page" do
    it "shows nothing of expires_at, baseline_total or refresh_reuse_accepted" do
      allow(Canary::KitAccess).to receive(:connection_state).and_return(
        { status: "active", expires_at: Time.utc(2027, 1, 1), baseline_total: 150, refresh_reuse_accepted: true }
      )

      get "/"

      expect(response.body).not_to match(/baseline_total|expires_at|refresh_reuse|2027-01-01/)
      expect(response.body).not_to match(/\b150\b/)
    end
  end
end
