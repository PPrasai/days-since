require "rails_helper"

# AS QA-07 and CON-days-since-002 I-07: no email, name, fields, payload or raw body is stored.
# The columns, a stored webhook row, and (Slice 4) the evidence, notes and titles the canary writes.
RSpec.describe "Privacy (QA-07)", type: :request do
  # The rule, in one place, so the self-check below tests the same code the real check uses.
  def forbidden_column?(name)
    name.match?(/email|payload|raw_body|first_name/) || name == "fields"
  end

  it "has no column named like email, payload, raw_body or first_name, and none named fields, in any table" do
    offenders = ActiveRecord::Base.connection.tables.flat_map do |table|
      ActiveRecord::Base.connection.columns(table).map(&:name).select { |name| forbidden_column?(name) }
        .map { |name| "#{table}.#{name}" }
    end

    expect(offenders).to eq([])
  end

  it "checks the column rule itself: a table with email or payload would be caught" do
    names = %w[email_address raw_body first_name payload fields kit_event_id subscriber_id]

    expect(names.select { |name| forbidden_column?(name) }).to eq(%w[email_address raw_body first_name payload fields])
  end

  it "gives webhook_events exactly the columns of CON-002 section 1, plus id and timestamps" do
    columns = ActiveRecord::Base.connection.columns("webhook_events").map(&:name)

    expect(columns).to match_array(%w[id kit_event_id delivery_id event_type kit_created_at subscriber_id processed_at created_at updated_at])
  end

  it "hides first_name and fields (and email) in the Rails parameter log filter" do
    filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
    filtered = filter.filter("first_name" => "Canary2", "fields" => { "a" => "b" }, "email_address" => "x@example.com", "delivery_id" => 1)

    expect(filtered).to eq("first_name" => "[FILTERED]", "fields" => "[FILTERED]", "email_address" => "[FILTERED]", "delivery_id" => 1)
  end

  it "stores no email or name from a real-shape delivery (the fixture holds both)" do
    raw = created_raw_body
    expect(raw).to include("canary@example.com").and include("Canary2") # the fixture really has them

    post "/webhooks/kit", params: raw, headers: webhook_headers(raw)
    expect(response).to have_http_status(:ok)

    stored = WebhookEvent.all.map(&:attributes).to_json
    expect(stored).not_to match(/canary@example\.com|Canary2|first_name|email_address/)
    expect(stored).not_to match(/[\w.+-]+@[\w-]+\.[\w.]+/)
  end

  # The one email-shaped string the stored text may contain (Evidence::MASKED_EMAIL). Named here, in one place.
  def emails_in(text) = text.scan(/[\w.+-]+@[\w-]+\.[\w.]+/).uniq - [ "x@example.com" ]

  it "keeps the email-scan helper honest: it finds a real address and allows only the masked literal" do
    expect(emails_in("a canary@example.com b x@example.com")).to eq([ "canary@example.com" ])
  end

  describe "what the canary stores (AC-053 data half, QA-07)" do
    let(:token) { "tok_LEAKCHECK_9f8e7d" }
    let(:client) { Kit::Client.new(access_token: token, logger: Logger.new(nil)) }
    let(:now) { Time.utc(2026, 12, 2, 3, 10, 0) }

    before { allow(Canary::KitAccess).to receive(:client).and_return(client) }

    # Sprint test 23 (amended): Kit's own free text on a 422 is never stored. The create really runs: the list
    # stub is a realistic one (endpoint 6030, with url and events), so the check gets as far as the 422.
    it "stores nothing of a Kit 422 message that holds an email and a token-looking string" do
      secret_text = "tok-fake-not-a-real-key-0001"
      message = "Kit-said-LEAKWORD owner@example.org is invalid, token #{secret_text}"
      stub_request(:get, "https://api.kit.com/v4/webhook_endpoints").to_return(status: 200, body: webhook_endpoints_body.to_json)
      create = stub_request(:post, "https://api.kit.com/v4/subscribers").to_return(status: 422, body: { errors: [ message ] }.to_json)
      log = StringIO.new
      logger = ActiveSupport::Logger.new(log)
      Rails.logger.broadcast_to(logger)

      begin
        travel_to(now) do
          with_env("KIT_WEBHOOK_ENDPOINT_ID" => "6030", "CANARY_EMAIL_TEMPLATE" => "canary+{n}@example.org") do
            RunCheckJob.perform_now("webhook_round_trip")
          end
        end
        page = get("/admin", headers: { "Authorization" => ActionController::HttpAuthentication::Basic.encode_credentials("admin", "dev") }) && response.body
      ensure
        Rails.logger.stop_broadcasting_to(logger)
      end

      expect(create).to have_been_requested.once # the 422 path really ran
      run = CheckRun.find_by!(check_id: "webhook_round_trip")
      expect(run.status).to eq("fail")
      expect(run.evidence).to include("failure" => "rejected", "http_status" => 422)
      stored = [ CheckRun.all.map { |r| [ r.evidence, r.status ] }, Incident.all.map { |i| [ i.evidence, i.note, i.title ] }, page, log.string ].to_json
      expect(Incident.pluck(:check_id)).to eq([ "webhook_round_trip" ])
      [ "owner@example.org", secret_text, "LEAKWORD", "is invalid", "canary+" ].each { |needle| expect(stored).not_to include(needle), needle }
      expect(emails_in(stored)).to eq([])
    end

    it "holds no email and no token in any CheckRun, Incident evidence, note or title, even when Kit echoes them back" do
      drifted = kit_body("account_get").deep_dup
      drifted["account"]["plan"].delete("on_trial")
      drifted["account"]["primary_email_address"] = "owner@example.org"
      drifted["note"] = "Bearer #{token} owner@example.org"
      stub_request(:get, "https://api.kit.com/v4/account").to_return(status: 200, body: drifted.to_json)
      stub_request(:get, %r{https://api\.kit\.com/v4/(subscribers|tags)}).to_return(status: 200, body: kit_body("tags_list").to_json)
      stub_request(:get, "https://api.kit.com/v4/webhook_endpoints").to_return(status: 200, body: webhook_endpoints_body.to_json)
      stub_request(:post, "https://api.kit.com/v4/subscribers").to_return(
        status: 422, body: { errors: [ "Email address owner@example.org is invalid, token #{token}" ] }.to_json
      )

      travel_to(now) do
        with_env("KIT_WEBHOOK_ENDPOINT_ID" => "6030", "CANARY_EMAIL_TEMPLATE" => "canary+{n}@example.org") do
          RunCheckJob.perform_now("contract_drift")
          RunCheckJob.perform_now("webhook_round_trip")
        end
      end

      expect(CheckRun.count).to eq(2)
      expect(CheckRun.find_by!(check_id: "webhook_round_trip").evidence).to include("failure" => "rejected") # the create ran
      stored = [ CheckRun.all.map { |r| [ r.evidence, r.check_id, r.status ] }, Incident.all.map { |i| [ i.evidence, i.note, i.title ] } ].to_json
      expect(emails_in(stored)).to eq([])
      expect(stored).not_to include(token)
      expect(Incident.pluck(:check_id)).to include("webhook_round_trip")

      # AC-053, the page half (a): the public board and the public JSON, read after that scenario, hold no email
      # and no token.
      [ "/", "/incidents.json" ].each do |path|
        get path
        expect(response).to have_http_status(:ok), path
        expect(emails_in(response.body)).to eq([]), path
        expect(response.body).not_to include(token), path
      end
    end
  end

  # AC-053, the page half (b). The scenario above stores no email at all, so on its own it proves little about
  # what the board shows. Here an incident goes through the model (before_save masks it) with an email and a token
  # in the evidence and the note, and the board must show only the masked forms (sprint review item 37).
  describe "what the board shows of a stored incident (AC-053)" do
    it "shows x@example.com and <redacted> in the evidence block, and neither the email nor the token anywhere" do
      Incident.create!(
        check_id: "contract_drift", title: "Kit changed an answer", cause: "kit", opened_at: Time.utc(2026, 12, 2, 3), closed_at: Time.utc(2026, 12, 2, 4),
        last_failed_at: Time.utc(2026, 12, 2, 3), note: "Bearer tok_LEAK_1a2b owner@example.org",
        evidence: { "reason" => "owner@example.org rejected", "access_token" => "tok_LEAK_1a2b" }
      )

      get "/"
      page = Nokogiri::HTML(response.body)
      html = response.body
      get "/incidents.json"
      json = response.body

      shown = page.at_css("li.incident details pre").text
      expect(shown).to include("x@example.com")
      expect(shown).to include("<redacted>")
      [ html, json ].each do |body|
        expect(body).not_to include("owner@example.org")
        expect(body).not_to include("tok_LEAK_1a2b")
        expect(emails_in(body)).to eq([])
      end
      expect(JSON.parse(json).fetch("incidents").flat_map(&:keys)).not_to include("evidence")
    end
  end

  # Slice 3 and Part B (P1): the milestones table and the two new checks keep ids, thresholds and times only.
  describe "what milestones and the two Part B checks store (QA-07)" do
    include_context "fake kit env"

    it "gives the milestones table no personal column, and only the columns the migration made" do
      columns = ActiveRecord::Base.connection.columns("milestones").map(&:name)

      expect(columns.select { |name| forbidden_column?(name) }).to eq([])
      expect(columns).to match_array(%w[id kit_connection_id threshold kit_subscriber_id tagged_at created_at updated_at])
    end

    it "stores no email, token or Kit wording from a failing token_health or milestone_correctness run, in CheckRun, Incident or the log" do
      connection = milestone_connection(baseline: 98)
      echo = { errors: [ "Kit-said-LEAKWORD owner@example.org token tok-fake-0001" ] }.to_json
      stub_request(:get, KitOauthHelpers::ACCOUNT_URL).to_return(status: 401, body: echo)
      stub_request(:get, KitOauthHelpers::TOTAL_URL).to_return(status: 503, body: echo)
      Milestone.create!(kit_connection_id: connection.id, threshold: 100, kit_subscriber_id: 4_412_185_600, created_at: 30.minutes.ago)

      log = captured_log do
        RunCheckJob.perform_now("token_health")
        RunCheckJob.perform_now("milestone_correctness")
      end

      stored = [ CheckRun.all.map { |r| [ r.evidence, r.status ] }, Incident.all.map { |i| [ i.evidence, i.note, i.title ] }, log ].to_json
      expect(CheckRun.pluck(:check_id, :status)).to contain_exactly([ "token_health", "fail" ], [ "milestone_correctness", "fail" ])
      [ "owner@example.org", "tok-fake-0001", "LEAKWORD", "access-old", "4412185600" ].each { |needle| expect(stored).not_to include(needle), needle }
      expect(emails_in(stored)).to eq([])
    end
  end
end
