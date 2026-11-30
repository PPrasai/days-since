module Kit
  # Faraday middleware: counts every call to Kit per UTC minute, so the rate_budget check can find the busiest
  # minute of the last hour (AS section 3, CON-001 section 7). Counts live in Rails.cache, one key per minute,
  # kept for two hours. Production's Solid Cache is one file shared by every process; the test store is swapped
  # for a memory store in the specs. It counts a call before it is sent, so failed calls and timeouts count too.
  # It logs nothing and keeps no URL, header or body. Counts can be a little low under heavy concurrency (read then
  # increment is not atomic on every store); that is fine for a budget check at under 100 calls a day.
  class RateCounter < Faraday::Middleware
    KEY_PREFIX = "kit/calls/".freeze
    KEEP_FOR = 2.hours
    WINDOW_MINUTES = 60

    # { minute_epoch => calls } for the last hour, now included. Minutes with no calls are left out.
    def self.counts_for_last_hour(now: Time.now)
      current = minute_of(now)
      ((current - WINDOW_MINUTES + 1)..current).each_with_object({}) do |minute, counts|
        calls = Rails.cache.read(key_for(minute)).to_i
        counts[minute] = calls if calls.positive?
      end
    end

    # False when Rails.cache is a NullStore (the test default): a count of 0 there would be a vacuous pass.
    def self.available?
      !Rails.cache.is_a?(ActiveSupport::Cache::NullStore)
    end

    def self.record(now: Time.now)
      key = key_for(minute_of(now))
      Rails.cache.write(key, 0, expires_in: KEEP_FOR, unless_exist: true)
      Rails.cache.increment(key, 1, expires_in: KEEP_FOR)
    rescue StandardError
      nil # a broken cache must never break the Kit call being counted; the count is only a budget hint
    end

    def self.minute_of(time) = time.to_i / 60
    def self.key_for(minute) = "#{KEY_PREFIX}#{minute}"

    def call(env)
      self.class.record
      @app.call(env)
    end
  end
end
