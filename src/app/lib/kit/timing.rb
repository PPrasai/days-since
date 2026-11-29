module Kit
  # Faraday middleware: one log line per call with the method, the path, the status and how long it took.
  # It never logs headers, the query string or the body, so a token cannot end up in the log (CON-001 I-10).
  class Timing < Faraday::Middleware
    def initialize(app, logger: Rails.logger)
      super(app)
      @logger = logger
    end

    def call(env)
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      @app.call(env).on_complete { |done| log(done, done.status, started) }
    rescue Faraday::Error => e
      log(env, "error(#{e.class.name.demodulize})", started)
      raise
    end

    private

    def log(env, status, started)
      ms = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round(1)
      @logger.info("kit #{env.method.to_s.upcase} #{env.url.path} status=#{status} duration_ms=#{ms}")
    end
  end
end
