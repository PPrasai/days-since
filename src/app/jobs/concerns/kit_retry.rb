# The retry rule for a job that calls Kit (SPEC section 5.3, CON-days-since-001 section 7). When Kit answers 429 or is
# not answering (5xx, timeout), the job runs again later: the first try plus three retries, four tries in all. The wait
# doubles from 5 seconds (5, 10, 20) and is never shorter than the Retry-After Kit sent, so a 429 without the header
# waits the client default of 60 seconds. After the fourth try the error is raised, so the job lands in Solid Queue's
# failed table where /admin can see it. Every other Kit error is not retried, because waiting cannot fix it.
#
# The same module also withholds Kit's error text. Kit's 401 or 422 text can hold a name or an email, and Active Job writes
# the error message to the log while Solid Queue stores it in the failed table. So any Kit::Error that leaves perform is
# raised again with a fixed message. exception(msg) copies the error, so its class, status and retry_after stay.
#
# This is not retry_on with a lambda, because Active Job hands such a lambda only the try number, not the error, so it
# could not read Retry-After, and retry_on adds random jitter that a spec cannot pin.
module KitRetry
  extend ActiveSupport::Concern

  MAX_TRIES = 4
  FIRST_WAIT_S = 5

  # tries is how many times the job has run so far, this run included. Seconds, never below the error's retry_after.
  def self.wait_for(tries, error)
    [ FIRST_WAIT_S * 2**(tries - 1), error.respond_to?(:retry_after) ? error.retry_after : 0 ].max
  end

  included do
    around_perform do |_job, block|
      block.call
    rescue Kit::Error => e
      raise e.exception("#{e.class.name}, Kit's text withheld")
    end

    rescue_from(Kit::RateLimited, Kit::Unavailable) do |error|
      raise error if executions >= MAX_TRIES

      retry_job(wait: KitRetry.wait_for(executions, error), error: error)
    end
  end
end
