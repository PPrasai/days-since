module Canary
  # The one place the checks get a Kit client and the connection state (sprint review, resolution 3). Specs hand a
  # client to a check by keyword, or stub these two methods when the check is built by RunCheckJob.
  module KitAccess
    # A client holding a fresh access token. Kit::TokenManager refreshes first when fewer than 24 hours are left, and
    # raises Kit::NotConnected or Kit::ConnectionLost when there is nothing to refresh.
    def self.client
      Kit::Client.new(access_token: Kit::TokenManager.fresh_token)
    end

    # What the board and the checks may know about the connection: four facts, never a token. nil when there is none.
    def self.connection_state
      connection = KitConnection.current
      return nil unless connection

      {
        status: connection.status, expires_at: connection.expires_at,
        refresh_reuse_accepted: connection.refresh_reuse_accepted, baseline_total: connection.baseline_total
      }
    end
  end
end
