require "rails_helper"

# Sprint CAP-002 amendments 13, 23 and 29: the Kit panel at the top of /admin and the board facts from a real row.
# The basic auth rules themselves are in admin_incidents_spec.rb and admin_rate_limit_spec.rb.
RSpec.describe "The Kit connection on /admin and on the board", type: :request do
  let(:auth) { { "Authorization" => ActionController::HttpAuthentication::Basic.encode_credentials("admin", "spec-admin-pw") } }

  around { |example| with_env("ADMIN_PASSWORD" => "spec-admin-pw") { example.run } }

  def panel
    get "/admin", headers: auth
    expect(response).to have_http_status(:ok)
    Nokogiri::HTML(response.body).at_css("section.kit-connection").text.squish
  end

  describe "the /admin panel" do
    it "says Not connected to Kit, with a link to /auth/kit, when there is no connection" do
      expect(panel).to include("Not connected to Kit")
      expect(response.body).to include(%(href="/auth/kit"))
    end

    it "says Connected to Kit account 3026017 with the expiry time in UTC and the reuse flag as words" do
      row = make_connection(expires_at: Time.utc(2026, 11, 29, 14, 6, 59), refresh_reuse_accepted: true)

      expect(panel).to include("Connected to Kit account 3026017", "29 Nov 2026 14:06 UTC", "Refresh token reuse: accepted")
      row.update!(refresh_reuse_accepted: false)
      expect(panel).to include("Refresh token reuse: refused")
      row.update!(refresh_reuse_accepted: nil)
      expect(panel).to include("Refresh token reuse: not tested yet")
    end

    it "says Kit connection lost, with a link to reconnect, for a lost row" do
      make_connection(status: "lost")

      expect(panel).to include("Kit connection lost")
      expect(response.body).to include(%(href="/auth/kit"))
    end

    it "never shows a token, a prefix of one, the encrypted column or the word access_token" do
      make_connection(access_token: "ACCESSTOKENSECRET1234", refresh_token: "REFRESHTOKENSECRET5678")
      encrypted = KitRecord.connection.select_value("SELECT access_token FROM kit_connections")

      panel

      expect(response.body).not_to include("ACCESSTOKEN", "REFRESHTOKEN", "ACCES", "REFRES", "access_token", "refresh_token", encrypted[0, 20])
    end
  end

  describe "Canary::KitAccess (sprint amendment 23)" do
    it "answers nil with no connection, and exactly five facts (the four of the board plus the connection id), no token, with one" do
      expect(Canary::KitAccess.connection_state).to be_nil

      make_connection(access_token: "ACCESSTOKENSECRET1234", refresh_reuse_accepted: false)

      state = Canary::KitAccess.connection_state
      expect(state.keys).to eq(%i[status expires_at refresh_reuse_accepted baseline_total id])
      expect(state.values.map(&:to_s).join).not_to include("ACCESSTOKEN")
      expect(state).to include(status: "active", refresh_reuse_accepted: false, baseline_total: 2)
    end

    it "builds a client from the fresh token, and raises the typed errors with no Kit call" do
      expect { Canary::KitAccess.client }.to raise_error(Kit::NotConnected)
      make_connection(status: "lost")
      expect { Canary::KitAccess.client }.to raise_error(Kit::ConnectionLost)
      KitConnection.delete_all
      make_connection(access_token: "access-live", expires_at: 3.days.from_now)

      client = Canary::KitAccess.client

      expect(client).to be_a(Kit::Client)
      expect(client.connection.headers["Authorization"]).to eq("Bearer access-live")
      expect(a_request(:any, /.*/)).not_to have_been_made
    end

    it "shows the board's connected, lost and not connected phrases from a real row, without any stub" do
      get "/"
      expect(response.body).to include("Kit not connected")

      row = make_connection
      get "/"
      expect(response.body).not_to include("Kit not connected", "Kit connection lost")
      expect(Nokogiri::HTML(response.body).css("[data-connection]")).to be_empty # no connection banner at all
      expect(response).to have_http_status(:ok)

      row.update!(status: "lost")
      make_check_run_for_board
      get "/"
      expect(response.body).to include("Kit connection lost")
    end

    def make_check_run_for_board
      CheckRun.create!(check_id: "token_health", status: "pass", evidence: {}, ran_at: Time.current)
    end
  end
end
