module Canary
  module Checks
    # CON-days-since-003 section 1.1 (row token_health), CON-days-since-001 section 1.2 and section 7. Once an hour it asks
    # the token manager for a fresh token and calls GET /v4/account with it. It never forces a refresh: fresh_token
    # refreshes by itself when fewer than 24 hours are left, and that is the only refresh this check can cause.
    #
    #   pass  the account answered 200 and Kit's refresh token rule (reuse accepted or refused) is unchanged
    #   fail  the stored login is dead (invalid_grant or a lost connection), Kit refused the access token (401, at the
    #         refresh or at the account call), or the reuse rule changed since the last time we looked
    #   error the check could not judge: Kit said 429 or 5xx, did not answer, sent a different shape, or no connection
    #         exists yet
    #
    # The evidence holds ids, statuses, times and booleans only. Never a token, the account name or any Kit wording.
    class TokenHealth < Base
      def initialize(token_source: Kit::TokenManager, **options)
        super(**options)
        @token_source = token_source
      end

      def perform
        before = Canary::KitAccess.connection_state
        return error_with("Kit::NotConnected", "reason" => "not_connected") unless before

        @step = "refresh"
        @last_known = last_recorded_flag(before)
        token = @token_source.fresh_token
        return error_with("TimeBudget", facts(before, before)) unless time_for?

        @step = "account"
        client = @client || Canary::KitAccess.client_for(token)
        account = client.account
        judge(before, client.last_status, account)
      rescue Kit::InvalidGrant, Kit::ConnectionLost
        fail_with(facts(before, Canary::KitAccess.connection_state || before))
      rescue Kit::Unauthorized => e
        fail_with(facts(before, Canary::KitAccess.connection_state || before, http_status: e.status))
      rescue Kit::Error => e
        error_with(e.class.name, kit_failure(e).merge("step" => @step))
      end

      private

      def judge(before, http_status, account)
        after = Canary::KitAccess.connection_state || before
        evidence = facts(before, after, http_status: http_status, on_trial: account.dig("account", "plan", "on_trial"))
        changed = !@last_known.nil? && !after[:refresh_reuse_accepted].nil? && @last_known != after[:refresh_reuse_accepted]
        changed ? fail_with(evidence) : pass(evidence)
      end

      # The eight facts, always the same keys. refresh_reuse_accepted_before is the value last recorded, not only this
      # run's own starting value: a refresh by another caller (the milestone detector asks for a fresh token too) can
      # flip the flag between two hourly runs.
      def facts(before, after, http_status: nil, on_trial: nil)
        {
          "http_status" => http_status, "step" => @step, "status" => after[:status], "expires_at" => after[:expires_at].utc.iso8601,
          "refreshed" => after[:expires_at] > before[:expires_at], "refresh_reuse_accepted_before" => @last_known,
          "refresh_reuse_accepted_after" => after[:refresh_reuse_accepted], "on_trial" => on_trial
        }
      end

      # The flag as the newest finished run saw it (a run that ended in error says nothing), else the stored value now.
      def last_recorded_flag(before)
        previous = CheckRun.where(check_id: "token_health").where.not(status: "error").order(ran_at: :desc, id: :desc).first
        value = previous&.evidence&.dig("refresh_reuse_accepted_after")
        [ true, false ].include?(value) ? value : before[:refresh_reuse_accepted]
      end
    end
  end
end
