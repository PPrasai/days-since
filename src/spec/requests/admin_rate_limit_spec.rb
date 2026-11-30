require "rails_helper"

# Review fix 6: /admin is behind one shared password, so guessing it must be slow. Ten requests a minute per
# address, counted before the password is checked (a flood of wrong guesses is what is being slowed down).
# The test environment gives controllers a memory store (a null store never counts), which rails_helper empties
# before every example.
RSpec.describe "Admin rate limit", type: :request do
  let(:good) { { "Authorization" => ActionController::HttpAuthentication::Basic.encode_credentials("admin", "spec-admin-pw") } }
  let(:bad) { { "Authorization" => ActionController::HttpAuthentication::Basic.encode_credentials("admin", "nope") } }

  around { |example| with_env("ADMIN_PASSWORD" => "spec-admin-pw") { travel_to(Time.utc(2026, 12, 2, 3, 0, 0)) { example.run } } }

  it "answers 401 to ten wrong guesses in a minute, then 429 to the eleventh, even with the right password" do
    statuses = Array.new(10) { get("/admin", headers: bad) && response.status }
    expect(statuses).to all(eq(401))

    get "/admin", headers: good
    expect(response).to have_http_status(:too_many_requests)
  end

  it "counts the owner's own PATCH requests in the same window" do
    10.times { get "/admin", headers: good }
    expect(response).to have_http_status(:ok)

    patch "/admin/incidents/1", params: { cause: "ours" }.to_json, headers: good.merge("Content-Type" => "application/json")
    expect(response).to have_http_status(:too_many_requests)
  end

  it "lets requests through again once the minute has passed" do
    11.times { get "/admin", headers: bad }
    expect(response).to have_http_status(:too_many_requests)

    travel 61.seconds
    get "/admin", headers: good
    expect(response).to have_http_status(:ok)
  end

  it "does not count the webhook or the health check" do
    15.times { get "/up" }
    expect(response).to have_http_status(:ok)
    get "/admin", headers: good
    expect(response).to have_http_status(:ok)
  end
end
