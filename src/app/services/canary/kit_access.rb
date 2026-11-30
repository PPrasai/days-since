module Canary
  # The one place the checks get a Kit client and the connection state (sprint review, resolution 3).
  # Part A of Slice 4 runs before Slice 2 has stored a Kit connection, so there is nothing to build a client from:
  # .client raises Kit::NotConnected and .connection_state answers nil. A check that needs Kit then records
  # status error with "not connected". Slice 2 changes only this file:
  #
  #   client           -> Kit::Client.new(access_token: Kit::TokenManager.fresh_token)
  #   connection_state -> { status:, expires_at:, refresh_reuse_accepted:, baseline_total: } from KitConnection
  #
  # Specs hand a client to a check by keyword, or stub these two methods when the check is built by RunCheckJob.
  module KitAccess
    def self.client
      raise Kit::NotConnected, "no Kit connection has been stored yet"
    end

    def self.connection_state
      nil
    end
  end
end
