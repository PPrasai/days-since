require "rails_helper"

# CON-days-since-002 I-09: CSRF protection is skipped for the webhook action only.
# The test environment turns forgery protection off, so each example turns it on and restores it after.
#
# The second half is the literal I-09 example: a token-less POST (with _method=patch and valid basic auth) to
# /admin/incidents/:id is refused with 422 and changes nothing.
RSpec.describe "CSRF protection (I-09)", type: :request do
  around do |example|
    saved = ActionController::Base.allow_forgery_protection
    ActionController::Base.allow_forgery_protection = true
    begin
      example.run
    ensure
      ActionController::Base.allow_forgery_protection = saved
    end
  end

  it "is switched on for the example (so the checks below are not vacuous)" do
    expect(ActionController::Base.allow_forgery_protection).to be(true)
  end

  it "lets a token-less, correctly signed POST to /webhooks/kit through" do
    body = created_raw_body
    post "/webhooks/kit", params: body, headers: webhook_headers(body)

    expect(response).to have_http_status(:ok)
  end

  def admin_auth(password) = { "Authorization" => ActionController::HttpAuthentication::Basic.encode_credentials("admin", password) }

  def new_incident
    opened = Time.utc(2026, 12, 2, 3, 0, 0)
    Incident.create!(check_id: "contract_drift", title: "kit.account.get changed", opened_at: opened, last_failed_at: opened)
  end

  # The 422 comes from Rails raising ActionController::InvalidAuthenticityToken, not from some other 422. The
  # controller notification carries the class name of whatever the action raised.
  def exception_class_during
    raised = nil
    callback = ->(*, payload) { raised = payload[:exception]&.first }
    ActiveSupport::Notifications.subscribed(callback, "process_action.action_controller") { yield }
    raised
  end

  it "rejects a token-less POST (with _method=patch and valid basic auth) to /admin/incidents/:id with 422, and the incident is unchanged" do
    incident = new_incident
    before = incident.attributes

    raised = exception_class_during do
      with_env("ADMIN_PASSWORD" => "pw") { post "/admin/incidents/#{incident.id}", params: { _method: "patch", cause: "ours" }, headers: admin_auth("pw") }
    end

    expect(response).to have_http_status(:unprocessable_content)
    expect(raised).to eq("ActionController::InvalidAuthenticityToken")
    expect(incident.reload.attributes).to eq(before)
  end

  it "rejects a JSON PATCH with a valid body but no X-CSRF-Token with 422 InvalidAuthenticityToken, and the incident is unchanged" do
    incident = new_incident
    before = incident.attributes

    raised = exception_class_during do
      with_env("ADMIN_PASSWORD" => "pw") { patch "/admin/incidents/#{incident.id}", params: { cause: "ours" }.to_json, headers: admin_auth("pw").merge("Content-Type" => "application/json") }
    end

    expect(response).to have_http_status(:unprocessable_content)
    expect(raised).to eq("ActionController::InvalidAuthenticityToken")
    expect(incident.reload.attributes).to eq(before)
  end

  # AC-052 and I-07: the password is asked first. Whoever has no password gets 401, even with no token, and only an
  # authenticated PATCH reaches the token check.
  describe "the order of the checks on PATCH /admin/incidents/:id" do
    let(:incident) { new_incident }
    let(:json) { { "Content-Type" => "application/json" } }

    def patch_cause(headers)
      with_env("ADMIN_PASSWORD" => "pw") do
        patch "/admin/incidents/#{incident.id}", params: { cause: "ours" }.to_json, headers: json.merge(headers)
      end
    end

    it "answers 401 to no password and no token, and the incident is unchanged" do
      before = incident.attributes

      raised = exception_class_during { patch_cause({}) }

      expect(response).to have_http_status(:unauthorized)
      expect(raised).to be_nil
      expect(incident.reload.attributes).to eq(before)
    end

    it "answers 401 to a wrong password and no token, and the incident is unchanged" do
      before = incident.attributes

      raised = exception_class_during { patch_cause(admin_auth("nope")) }

      expect(response).to have_http_status(:unauthorized)
      expect(raised).to be_nil
      expect(incident.reload.attributes).to eq(before)
    end

    it "answers 422 InvalidAuthenticityToken to the right password and no token, and the incident is unchanged" do
      before = incident.attributes

      raised = exception_class_during { patch_cause(admin_auth("pw")) }

      expect(response).to have_http_status(:unprocessable_content)
      expect(raised).to eq("ActionController::InvalidAuthenticityToken")
      expect(incident.reload.attributes).to eq(before)
    end

    it "accepts the right password with the token the page gave" do
      incident
      with_env("ADMIN_PASSWORD" => "pw") { get "/admin", headers: admin_auth("pw") }
      token = response.body[/name="authenticity_token" value="([^"]+)"/, 1]
      expect(token).to be_present

      patch_cause(admin_auth("pw").merge("X-CSRF-Token" => token))

      expect(response).to have_http_status(:ok)
      expect(incident.reload.cause).to eq("ours")
    end
  end
end
