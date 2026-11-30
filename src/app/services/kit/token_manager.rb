module Kit
  # The one owner of the stored Kit tokens (AS section 3, CON-001 section 1.2). It hands out a fresh access token,
  # refreshes it when fewer than 24 hours are left, stores the connection the owner approves, and marks the connection
  # lost when Kit says invalid_grant. It never opens an incident: token_health (Slice 4 Part B) reads the outcome.
  #
  # Single flight: a refresh runs inside one database transaction in the kit database file, and the row is read again
  # inside it, so two callers can never both spend the same refresh token. The second caller waits for the write
  # lock, sees a fresh row, and returns it without a Kit call. Only this small file is locked, never the main one.
  # Never call fresh_token or refresh! inside a KitRecord.transaction: the detached thread uses its own connection and
  # would wait for a write lock that its own caller holds.
  class TokenManager
    REFRESH_WINDOW = 24.hours # SPEC section 5.3; exactly 24 hours left is not refreshed

    class << self
      # The access token of the current connection, refreshed first when it is due. Raises NotConnected or
      # ConnectionLost (no Kit call) when there is nothing usable, and a typed Kit::Error when the refresh fails.
      def fresh_token
        connection = usable_connection
        return connection.access_token unless due?(connection)

        refresh_cycle(force: false).access_token
      end

      # The same refresh, whether or not it is due. Returns the connection.
      def refresh!
        usable_connection
        refresh_cycle(force: true)
      end

      # The callback: swap the code for tokens, read the account id and the subscriber total with the new access
      # token, then store. Nothing is stored unless all three Kit calls worked.
      def connect!(code:)
        store_new_connection(oauth.exchange_code(code: code))
      end

      # The rake task for development: build the connection from the .env tokens. The account id and the total are
      # read first with the .env access token, while it is still valid, so a failure there costs nothing. Only then is
      # the refresh token spent (and probed), and the pair is stored with what was already read: nothing after the
      # spend can fail for a Kit reason. Returns [connection, created]; when a connection already exists nothing is
      # sent to Kit and nothing changes.
      def connect_from_env!(refresh_token:, access_token:)
        existing = KitConnection.current
        return [ existing, false ] if existing

        account_id, total = read_account(access_token)
        body = oauth.refresh(refresh_token: refresh_token)
        probed, reuse = probe_outcome(refresh_token)
        [ save_connection(account_id, probed || body, total, reuse), true ]
      end

      private

      def oauth = Kit::OAuth.new

      def usable_connection
        connection = KitConnection.current
        raise NotConnected, "no Kit connection has been stored yet" unless connection
        raise ConnectionLost, "the Kit connection is lost, connect again at /auth/kit" if connection.lost?

        connection
      end

      def due?(connection)
        connection.expires_at - Time.current < REFRESH_WINDOW
      end

      # Step A, then step B. Step A is where Kit rotates the refresh token, so from "the request is sent" to "the new
      # pair is committed" it must finish whatever happens to the caller: it runs in its own thread (detached).
      # RunCheckJob wraps a check in Timeout.timeout, which raises into the calling thread; that interrupts the wait
      # for the thread, never the thread itself, and the pair is still stored. (A mask on the caller with
      # Thread.handle_interrupt does not work: Rails turns async exceptions back on around every SQL call.)
      def refresh_cycle(force:)
        connection, spent, lost = detached { refresh_step(force: force) }
        raise lost if lost

        spent ? detached { probe(connection.id, spent) } : connection
      end

      # Inside one transaction in the kit file: read the row again, decide, send the refresh, store the new pair.
      # Returns [connection, spent refresh token or nil when nothing was sent, InvalidGrant or nil].
      def refresh_step(force:)
        spent = lost = nil
        connection = KitRecord.transaction do
          current = usable_connection # read again inside the lock
          next current unless force || due?(current)

          spent = current.refresh_token
          begin
            store(current, oauth.refresh(refresh_token: spent))
          rescue InvalidGrant => e
            current.update!(status: "lost") # committed when this block returns, before the error is raised
            lost = e
          end
          current
        end
        [ connection, spent, lost ]
      end

      # Step B: send the spent refresh token once more (CON-001 section 1.2, DIS-001) and record what Kit says. It runs
      # detached like step A, so a Timeout between Kit's 200 and the commit cannot lose the probe's pair. A timeout
      # before the 200 only interrupts the wait: the thread ends on its own and step A's pair stays stored.
      def probe(connection_id, spent)
        KitRecord.transaction do
          connection = KitConnection.find(connection_id)
          body, reuse = probe_outcome(spent)
          if body
            store(connection, body, refresh_reuse_accepted: true)
          elsif reuse == false
            connection.update!(refresh_reuse_accepted: false)
          end
          connection
        end
      end

      # [body, flag]: a 200 gives [body, true], invalid_grant gives [nil, false], anything else is "not observed"
      # [nil, nil], logged by class name only.
      def probe_outcome(spent)
        [ oauth.refresh_again(refresh_token: spent), true ]
      rescue InvalidGrant
        [ nil, false ]
      rescue Error => e
        Rails.logger.warn("kit refresh reuse probe not observed: #{e.class.name}")
        [ nil, nil ]
      end

      # Both tokens in the same UPDATE; expires_at is now plus what Kit said, never a constant.
      def store(connection, body, **extra)
        connection.update!(
          access_token: body["access_token"], refresh_token: body["refresh_token"],
          expires_at: Time.current + body["expires_in"].seconds, **extra
        )
      end

      def store_new_connection(body, reuse: nil)
        account_id, total = read_account(body["access_token"])
        save_connection(account_id, body, total, reuse)
      end

      # The account id and the subscriber total, read with the given access token.
      def read_account(access_token)
        client = Kit::Client.new(access_token: access_token)
        [ client.account.dig("account", "id"), client.subscriber_total ]
      end

      # Same account: the row is updated and keeps its baseline. A new account gets its own row, and every other row
      # is marked lost in the same transaction, so there is only ever one active connection.
      def save_connection(account_id, body, total, reuse)
        KitRecord.transaction do
          connection = KitConnection.find_or_initialize_by(kit_account_id: account_id)
          connection.baseline_total = total if connection.new_record?
          connection.status = "active"
          connection.refresh_reuse_accepted = reuse unless reuse.nil?
          store(connection, body)
          KitConnection.where.not(id: connection.id).where(status: "active").update_all(status: "lost")
          connection
        end
      end

      # Runs the block in a new thread and waits for its value. An error inside it is raised here, as if it had run
      # in this thread.
      def detached
        Thread.new do
          Thread.current.report_on_exception = false
          Rails.application.executor.wrap { yield }
        end.value
      end
    end
  end
end
