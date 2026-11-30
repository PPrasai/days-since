module Canary
  module Checks
    # The busiest minute of the last hour must stay under 300 Kit calls (CON-days-since-001 section 7, AC-045).
    # It reads the counts Kit::RateCounter keeps and makes no Kit call itself. Where the cache keeps nothing
    # (a NullStore) the count would always be 0, so that is an error, never a pass.
    class RateBudget < Base
      LIMIT_PER_MINUTE = 300

      def perform
        unless Kit::RateCounter.available?
          return error_with("RateCounterUnavailable", "reason" => "rate counter not available here")
        end

        peak = Kit::RateCounter.counts_for_last_hour(now: clock.call).values.max.to_i
        evidence = { "peak_per_minute" => peak }
        peak >= LIMIT_PER_MINUTE ? fail_with(evidence) : pass(evidence)
      end
    end
  end
end
