require "rails_helper"

# CON-001 invariant I-10: a Kit call log has method, path, status and duration, and never a token.
RSpec.describe Kit::Timing do
  let(:token) { "tok_SPEC_ONLY_do_not_log_me" }
  let(:log) { StringIO.new }
  let(:logger) { Logger.new(log) }

  def build_connection
    Faraday.new(url: "https://api.kit.com", headers: { "Authorization" => "Bearer #{token}" }) do |f|
      f.use described_class, logger: logger
      f.adapter :net_http
    end
  end

  it "logs method, path, status and duration_ms for a successful call" do
    stub_request(:get, "https://api.kit.com/v4/account?secret_looking=1").to_return(status: 200, body: "{}")
    build_connection.get("/v4/account?secret_looking=1")

    line = log.string
    expect(line).to include("GET", "/v4/account", "status=200")
    expect(line).to match(/duration_ms=\d+(\.\d+)?/)
  end

  it "never writes the token, the Authorization header or the query string" do
    stub_request(:get, "https://api.kit.com/v4/account?secret_looking=1").to_return(status: 200, body: "{}")
    build_connection.get("/v4/account?secret_looking=1")

    expect(log.string).not_to include(token)
    expect(log.string).not_to include("Authorization")
    expect(log.string).not_to include("secret_looking")
  end

  it "logs the failure class when the call raises, and lets the error through" do
    stub_request(:get, "https://api.kit.com/v4/account").to_raise(Net::ReadTimeout)
    expect { build_connection.get("/v4/account") }.to raise_error(Faraday::TimeoutError)

    expect(log.string).to include("GET", "/v4/account", "status=error", "TimeoutError")
    expect(log.string).not_to include(token)
  end

  it "logs a 4xx the same way as a 2xx" do
    stub_request(:get, "https://api.kit.com/v4/account").to_return(status: 401, body: "{}")
    build_connection.get("/v4/account")
    expect(log.string).to include("status=401")
  end
end
