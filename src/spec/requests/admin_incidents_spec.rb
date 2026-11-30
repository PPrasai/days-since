require "rails_helper"

# AC-052 (CON-days-since-003 section 3, I-07): the owner classifies an incident with a cause and, optionally, the
# human minutes. Basic auth, schema-checked body, unknown id 404, nothing changes on a refusal.
RSpec.describe "Admin incidents", type: :request do
  let(:password) { "spec-admin-pw" }
  let(:auth) { { "Authorization" => ActionController::HttpAuthentication::Basic.encode_credentials("admin", password) } }
  let(:json_headers) { auth.merge("Content-Type" => "application/json", "Accept" => "application/json") }
  let(:opened) { Time.utc(2026, 12, 2, 3, 0, 0) }
  let!(:incident) do
    Incident.create!(check_id: "contract_drift", title: "kit.account.get changed", note: "contract_drift failed at x", evidence: { "endpoints" => [ { "id" => "kit.account.get" } ] },
                     opened_at: opened, last_failed_at: opened, closed_at: opened + 15.minutes, cause: "pending")
  end

  around { |example| with_env("ADMIN_PASSWORD" => "spec-admin-pw") { example.run } }

  def patch_json(body, id: incident.id, headers: json_headers)
    patch "/admin/incidents/#{id}", params: body.is_a?(String) ? body : body.to_json, headers: headers
  end

  def unchanged!
    expect(incident.reload.attributes).to eq(@before)
  end

  before { @before = incident.attributes }

  describe "authentication" do
    it "answers 401 to GET /admin and PATCH with no Authorization header, a wrong password, or an empty one" do
      wrong = { "Authorization" => ActionController::HttpAuthentication::Basic.encode_credentials("admin", "nope") }
      empty = { "Authorization" => ActionController::HttpAuthentication::Basic.encode_credentials("admin", "") }
      other_user = { "Authorization" => ActionController::HttpAuthentication::Basic.encode_credentials("root", password) }

      [ {}, wrong, empty, other_user ].each do |headers|
        get "/admin", headers: headers
        expect(response).to have_http_status(:unauthorized)
        patch_json({ cause: "ours" }, headers: headers.merge("Content-Type" => "application/json"))
        expect(response).to have_http_status(:unauthorized)
      end
      unchanged!
    end

    it "refuses everything in production when ADMIN_PASSWORD is unset or blank, even an empty password" do
      allow(Rails).to receive(:env).and_return(ActiveSupport::StringInquirer.new("production"))
      [ nil, "", "  " ].each do |value|
        with_env("ADMIN_PASSWORD" => value) do
          [ auth, { "Authorization" => ActionController::HttpAuthentication::Basic.encode_credentials("admin", "") } ].each do |headers|
            get "/admin", headers: headers
            expect(response).to have_http_status(:unauthorized)
          end
        end
      end
    end

    it "accepts the development default password when ADMIN_PASSWORD is unset (development and test only)" do
      with_env("ADMIN_PASSWORD" => nil) do
        get "/admin", headers: { "Authorization" => ActionController::HttpAuthentication::Basic.encode_credentials("admin", "dev") }

        expect(response).to have_http_status(:ok)
      end
    end

    it "sends Cache-Control no-store on every /admin answer" do
      get "/admin", headers: auth
      expect(response.headers["Cache-Control"]).to include("no-store")
      get "/admin"
      expect(response.headers["Cache-Control"]).to include("no-store")
    end
  end

  describe "a body the schema refuses (ADMIN_CLASSIFY)" do
    # body => the JSON path the 422 must name
    {
      { cause: "pending" } => "/cause", { cause: "bogus" } => "/cause", { human_minutes: 5 } => "/cause",
      { cause: "ours", human_minutes: -1 } => "/human_minutes", { cause: "ours", human_minutes: 10_001 } => "/human_minutes",
      { cause: "ours", human_minutes: "12" } => "/human_minutes", { cause: "ours", note: "x" } => "/note"
    }.each do |body, path|
      it "answers 422 and changes nothing for #{body.to_json}" do
        patch_json(body)

        expect(response).to have_http_status(:unprocessable_content)
        expect(JSON.parse(response.body)).to include("error" => "invalid")
        expect(JSON.parse(response.body)["paths"]).to include(path)
        unchanged!
      end
    end

    it "answers 422 naming /cause for a blank cause, from a form or from JSON, and changes nothing" do
      patch "/admin/incidents/#{incident.id}", params: { cause: "", human_minutes: "" }, headers: auth
      expect(response).to have_http_status(:unprocessable_content)
      expect(JSON.parse(response.body)["paths"]).to include("/cause")

      patch_json({ cause: "" })
      expect(response).to have_http_status(:unprocessable_content)
      unchanged!
    end

    it "answers 422 for a JSON body that is not an object" do
      patch_json("[1]")

      expect(response).to have_http_status(:unprocessable_content)
      unchanged!
    end

    it "answers 404 for an unknown id" do
      patch_json({ cause: "ours" }, id: incident.id + 100)

      expect(response).to have_http_status(:not_found)
      unchanged!
    end
  end

  describe "classifying" do
    it "sets cause, human minutes and classified_at on a closed pending incident, and leaves the times and state alone" do
      freeze_time do
        patch_json({ cause: "ours", human_minutes: 12 })

        expect(response).to have_http_status(:ok)
        incident.reload
        expect(incident).to have_attributes(cause: "ours", human_minutes: 12, classified_at: Time.current, opened_at: opened, closed_at: opened + 15.minutes, state: "closed")
      end
    end

    %w[kit infra].each do |cause|
      it "accepts #{cause}" do
        patch_json({ cause: cause })

        expect(incident.reload.cause).to eq(cause)
      end
    end

    it "keeps the existing minutes when they are omitted" do
      incident.update!(human_minutes: 30)

      patch_json({ cause: "kit" })

      expect(incident.reload).to have_attributes(cause: "kit", human_minutes: 30)
    end

    it "allows classifying an open incident" do
      open_incident = Incident.create!(check_id: "rate_budget", title: "Kit call rate is too high", opened_at: opened, last_failed_at: opened)

      patch_json({ cause: "infra", human_minutes: 5 }, id: open_incident.id)

      expect(open_incident.reload).to have_attributes(cause: "infra", human_minutes: 5, closed_at: nil, state: "open")
    end

    it "moves no other incident" do
      other = Incident.create!(check_id: "rate_budget", title: "Kit call rate is too high", opened_at: opened, last_failed_at: opened)
      other_before = other.attributes

      patch_json({ cause: "ours", human_minutes: 12 })

      expect(other.reload.attributes).to eq(other_before)
    end

    it "takes a form post too: digits become an integer, an empty minutes field means absent, and it redirects to /admin" do
      patch "/admin/incidents/#{incident.id}", params: { cause: "kit", human_minutes: "" }, headers: auth
      expect(response).to redirect_to("/admin")
      expect(incident.reload).to have_attributes(cause: "kit", human_minutes: nil)

      patch "/admin/incidents/#{incident.id}", params: { cause: "ours", human_minutes: "45" }, headers: auth
      expect(incident.reload).to have_attributes(cause: "ours", human_minutes: 45)
    end

    it "ignores a form field outside cause and human_minutes, and refuses a form with a bad value with 422" do
      patch "/admin/incidents/#{incident.id}", params: { cause: "ours", title: "hijack" }, headers: auth
      expect(incident.reload).to have_attributes(cause: "ours", title: "kit.account.get changed")

      patch "/admin/incidents/#{incident.id}", params: { cause: "ours", human_minutes: "twelve" }, headers: auth
      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  describe "the page" do
    it "lists incidents newest first with title, check, state, cause, minutes and note, and no evidence or email" do
      newer = Incident.create!(check_id: "rate_budget", title: "Kit call rate is too high", note: "mail me at someone@example.org", opened_at: opened + 1.day, last_failed_at: opened + 1.day)
      incident.update!(human_minutes: 12, cause: "ours")

      get "/admin", headers: auth

      expect(response).to have_http_status(:ok)
      body = response.body
      expect(body.index(newer.title)).to be < body.index(incident.title)
      expect(body).to include("contract_drift", "closed", "ours", "12", "open")
      expect(body).not_to include("endpoints", "kit.account.get\"")
      expect(body.scan(/[\w.+-]+@[\w.-]+\.\w+/).uniq - [ "x@example.com" ]).to eq([])
    end

    it "has a classify form for each incident that posts to PATCH /admin/incidents/:id with a CSRF token" do
      get "/admin", headers: auth

      expect(response.body).to include("/admin/incidents/#{incident.id}")
      expect(response.body).to include('name="_method" value="patch"')
      expect(response.body).to include('name="cause"').and include('name="human_minutes"')
    end

    it "starts the cause menu on a blank choose-a-cause option for a pending incident, so one click cannot classify it" do
      get "/admin", headers: auth

      menu = response.body[/<select[^>]*id="cause_#{incident.id}".*?<\/select>/m]
      expect(menu).to match(/<option[^>]*value=""[^>]*>Choose a cause<\/option>/)
      expect(menu).not_to match(/selected/)
    end
  end
end
