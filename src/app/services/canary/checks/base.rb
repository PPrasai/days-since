module Canary
  module Checks
    # What every check has in common (CON-days-since-003 section 1.1). A check's #call answers a Result:
    #
    #   status   "pass", "fail" or "error". fail means the check judged and found a problem. error means the
    #            check could not judge (Kit said 429 or 503, a timeout, a missing setting, our own bug).
    #   evidence a Hash of ids, statuses and failing paths. Never an email, a token, a body or an exception
    #            message. When the status is error, evidence["error_class"] names why.
    #
    # Subclasses define #perform. Everything outside Kit is injectable by keyword, so specs never sleep for real:
    # client (default: Canary::KitAccess.client, read only when a check needs it), clock and sleeper.
    class Base
      Result = Data.define(:status, :evidence)

      # Raised by Base#perform itself: a check class that forgot to define perform is recorded as an error, never a pass.
      class NotBuilt < StandardError; end

      # The longest one Kit call can take: open timeout plus read timeout. A check stops starting Kit calls
      # when less than this is left of its timeout_s (sprint review, resolution 7).
      KIT_CALL_BUDGET_S = Kit::Client::OPEN_TIMEOUT + Kit::Client::READ_TIMEOUT

      # "contract_drift" for Canary::Checks::ContractDrift
      def self.check_id
        name.demodulize.underscore
      end

      def initialize(client: nil, clock: -> { Time.current }, sleeper: ->(seconds) { sleep(seconds) }, timeout_s: nil)
        @client = client
        @clock = clock
        @sleeper = sleeper
        @timeout_s = timeout_s
      end

      def call
        @started_at = clock.call
        perform
      end

      def perform
        raise NotBuilt, "#{self.class.name} does not define perform"
      end

      private

      attr_reader :clock, :sleeper

      def kit_client
        @client || Canary::KitAccess.client
      end

      def timeout_s
        @timeout_s || Canary::Manifest.check(self.class.check_id).timeout_s
      end

      def elapsed_s
        clock.call - @started_at
      end

      # True when a call that may take up to needed_s still fits inside this check's timeout_s.
      def time_for?(needed_s = KIT_CALL_BUDGET_S)
        timeout_s - elapsed_s >= needed_s
      end

      def pass(evidence = {}) = Result.new(status: "pass", evidence: evidence)
      def fail_with(evidence) = Result.new(status: "fail", evidence: evidence)

      def error_with(error_class, evidence = {})
        Result.new(status: "error", evidence: evidence.merge("error_class" => error_class))
      end

      # What we keep about a Kit failure: the status, our own class name and a short reason, plus the failing JSON
      # paths when the answer had the wrong shape. Never the message (Kit's wording can carry values) and never a
      # header or body.
      def kit_failure(error)
        reason = if error.is_a?(Kit::RateLimited) then "rate_limited"
        elsif error.is_a?(Kit::Unavailable) && error.status.nil? then error.kind == :timeout ? "timeout" : "no_answer"
        elsif error.is_a?(Kit::Unavailable) then "unavailable"
        elsif error.is_a?(Kit::ShapeDrift) then "shape_drift"
        elsif error.is_a?(Kit::Unauthorized) then "unauthorized"
        elsif error.is_a?(Kit::NotConnected) then "not_connected"
        elsif error.is_a?(Kit::ConnectionLost) then "connection_lost"
        else "unexpected_status"
        end
        evidence = { "http_status" => error.status, "error_class" => error.class.name, "reason" => reason }
        evidence["paths"] = error.paths if error.is_a?(Kit::ShapeDrift)
        evidence
      end
    end
  end
end
