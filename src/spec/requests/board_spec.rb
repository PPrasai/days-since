require "rails_helper"

RSpec.describe "Coming-soon page", type: :request do
  it "answers GET / with 200, the title and the footer" do
    get "/"
    expect(response).to have_http_status(:ok)
    expect(response.body).to include('<html lang="en"')
    expect(response.body).to include("<title>Days Since</title>")
    expect(response.body).to include("Days since Kit surprised us")
    expect(response.body).to include("independent, not made by Kit")
  end

  it "answers GET /up with 200" do
    get "/up"
    expect(response).to have_http_status(:ok)
  end
end
