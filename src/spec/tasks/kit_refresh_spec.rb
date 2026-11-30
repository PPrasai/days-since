require "rake"
require "rails_helper"

# Sprint CAP-002 scope 10 and amendments 28 and 29: kit:refresh_now and kit:connect_from_env, with Kit stubbed by
# WebMock. The output is fixed key=value lines that script/live_checks.sh refresh reads, and never holds a token.
RSpec.describe "kit:refresh_now and kit:connect_from_env" do
  include_context "fake kit env"

  before(:all) { Rails.application.load_tasks unless Rake::Task.task_defined?("kit:refresh_now") }

  let(:now) { Time.utc(2026, 12, 1, 9, 0, 0) }

  before { travel_to(now) }

  def run_task(name)
    task = Rake::Task[name]
    task.reenable
    output = StringIO.new
    original = $stdout
    $stdout = output
    status = nil
    begin
      task.invoke
    rescue SystemExit => e
      status = e.status
    ensure
      $stdout = original
    end
    [ output.string, status ]
  end

  def stub_account_and_total(access: "access-new-1")
    stub_request(:get, KitOauthHelpers::ACCOUNT_URL).with(headers: { "Authorization" => "Bearer #{access}" })
      .to_return(status: 200, body: kit_body("account_get").to_json)
    stub_request(:get, KitOauthHelpers::TOTAL_URL).to_return(status: 200, body: kit_body("subscribers_list.total_count").to_json)
  end

  describe "kit:refresh_now" do
    it "refreshes, probes, calls /v4/account with the stored token, and prints the five lines and no token" do
      make_connection(expires_at: now + 2.hours)
      stub_token_url(oauth_response(kit_oauth_body("oauth_token.refresh")), invalid_grant_response)
      stub_account_and_total

      out, status = run_task("kit:refresh_now")

      expect(status).to be_nil
      expect(out.lines.map(&:chomp)).to eq(
        [ "account_id=3026017", "expires_at=#{(now + 172_800).iso8601}", "hours_left=48.0", "refresh_reuse_accepted=false", "account_status=200" ]
      )
      expect(out).not_to include(*KitOauthHelpers::FAKE_VALUES)
    end

    it "exits 1 with not connected, and makes no Kit call, when there is no connection" do
      out, status = run_task("kit:refresh_now")

      expect(out).to include("not connected")
      expect(status).to eq(1)
      expect(a_request(:any, /.*/)).not_to have_been_made
    end

    it "exits 1 with the typed error on invalid_grant, leaves the row lost and prints no token" do
      row = make_connection(expires_at: now + 2.hours)
      stub_token_url(invalid_grant_response)

      out, status = run_task("kit:refresh_now")

      expect(out).to include("Kit::InvalidGrant (HTTP 400):")
      expect(out).not_to include(*KitOauthHelpers::FAKE_VALUES)
      expect(status).to eq(1)
      expect(row.reload.status).to eq("lost")
    end

    it "exits 1 with a lost connection without calling Kit" do
      make_connection(status: "lost")

      out, status = run_task("kit:refresh_now")

      expect(out).to include("Kit::ConnectionLost")
      expect(status).to eq(1)
      expect(a_request(:any, /.*/)).not_to have_been_made
    end
  end

  describe "kit:connect_from_env" do
    let(:env) { { "KIT_TEST_ACCESS_TOKEN" => "access-env", "KIT_TEST_REFRESH_TOKEN" => "refresh-env" } }

    around { |example| with_env(env) { example.run } }

    before { allow(Rails).to receive(:env).and_return(ActiveSupport::StringInquirer.new("development")) }

    it "refreshes once, reads the account and the total, creates one row, and a second run changes nothing" do
      posts = stub_token_url(oauth_response(kit_oauth_body("oauth_token.refresh")), oauth_response(kit_oauth_body("oauth_token.refresh_reused", access: "access-new-2", refresh: "refresh-new-2")))
      stub_account_and_total(access: "access-env")

      out, status = run_task("kit:connect_from_env")

      expect(status).to be_nil
      expect(out).to include("connected account 3026017")
      expect(out).not_to include(*KitOauthHelpers::FAKE_VALUES, "access-env", "refresh-env")
      expect(posts.size).to eq(2)
      expect(KitConnection.sole).to have_attributes(kit_account_id: 3_026_017, baseline_total: 2, access_token: "access-new-2")
      expect(KitRecord.connection.select_value("SELECT access_token FROM kit_connections")).not_to include("access-new-2")

      WebMock.reset_executed_requests!
      out, status = run_task("kit:connect_from_env")

      expect(out).to include("already connected")
      expect([ status, posts.size, KitConnection.count ]).to eq([ nil, 2, 1 ])
      expect(a_request(:any, /.*/)).not_to have_been_made
    end

    it "refuses outside development, with no Kit request and no row" do
      %w[test production].each do |name|
        allow(Rails).to receive(:env).and_return(ActiveSupport::StringInquirer.new(name))

        out, status = run_task("kit:connect_from_env")

        expect(out).to include("only runs in development")
        expect(status).to eq(1)
      end
      expect(a_request(:any, /.*/)).not_to have_been_made
      expect(KitConnection.count).to eq(0)
    end

    it "names the variable that is blank, and exits 1" do
      %w[KIT_TEST_ACCESS_TOKEN KIT_TEST_REFRESH_TOKEN].each do |name|
        with_env(name => " ") do
          out, status = run_task("kit:connect_from_env")

          expect(out).to include(name)
          expect(status).to eq(1)
        end
      end
      expect(a_request(:any, /.*/)).not_to have_been_made
    end

    it "creates no row and prints the reconnect hint when the .env refresh token is dead" do
      stub_account_and_total(access: "access-env")
      stub_token_url(invalid_grant_response)

      out, status = run_task("kit:connect_from_env")

      expect(out).to include("connect through /auth/kit")
      expect(out).not_to include("refresh-env")
      expect(status).to eq(1)
      expect(KitConnection.count).to eq(0)
    end
  end
end
