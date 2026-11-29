require "rails_helper"
require "rake"

# `bin/rails kit:ping` makes one real GET /v4/account. Here the client is stubbed, so we test only the output.
RSpec.describe "kit:ping" do
  let(:token) { "tok_SPEC_ONLY_must_never_be_printed" }
  let(:task) { Rake::Task["kit:ping"] }
  let(:account_id) { kit_body("account_get").dig("account", "id") }

  before(:all) do
    Rails.application.load_tasks unless Rake::Task.task_defined?("kit:ping")
  end

  before do
    task.reenable
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with("KIT_TEST_ACCESS_TOKEN").and_return(token)
  end

  # Runs the task and returns [what it printed, its exit status (nil when it did not exit)].
  def run_task
    output = StringIO.new
    original = $stdout
    $stdout = output
    status = nil
    begin
      task.invoke
    rescue SystemExit => e
      status = e.status
    ensure
      $stdout = original
    end
    [ output.string, status ]
  end

  it "prints the HTTP status and the account id" do
    client = instance_double(Kit::Client, account: kit_body("account_get"), last_status: 200)
    expect(Kit::Client).to receive(:new).with(hash_including(access_token: token)).and_return(client)

    out, status = run_task
    expect(out).to eq("kit:ping GET /v4/account: HTTP 200, account id #{account_id}\n")
    expect(status).to be_nil
  end

  it "never prints the token" do
    client = instance_double(Kit::Client, account: kit_body("account_get"), last_status: 200)
    allow(Kit::Client).to receive(:new).and_return(client)
    out, = run_task
    expect(out).not_to include(token)
  end

  it "prints the typed error and exits 1 on 401, still without the token" do
    client = instance_double(Kit::Client)
    allow(client).to receive(:account).and_raise(Kit::Unauthorized.new("The API key is invalid", status: 401))
    allow(Kit::Client).to receive(:new).and_return(client)

    out, status = run_task
    expect(out).to eq("kit:ping GET /v4/account: Kit::Unauthorized (HTTP 401): The API key is invalid\n")
    expect(out).not_to include(token)
    expect(status).to eq(1)
  end

  it "never prints the token through the real client either (WebMock 401, 500 and a timeout)" do
    stubs = [
      ->(stub) { stub.to_return(status: 401, body: { errors: [ "The API key is invalid" ] }.to_json) },
      ->(stub) { stub.to_return(status: 500, body: "") },
      ->(stub) { stub.to_raise(Net::ReadTimeout) }
    ]
    stubs.each do |respond|
      respond.call(stub_request(:get, "https://api.kit.com/v4/account"))
      task.reenable
      out, status = run_task
      expect(out).to start_with("kit:ping GET /v4/account: Kit::")
      expect(out).not_to include(token)
      expect(status).to eq(1)
    end
  end

  it "prints the typed error without a status when there was none (timeout)" do
    client = instance_double(Kit::Client)
    allow(client).to receive(:account).and_raise(Kit::Unavailable, "Kit did not answer: TimeoutError")
    allow(Kit::Client).to receive(:new).and_return(client)

    out, status = run_task
    expect(out).to eq("kit:ping GET /v4/account: Kit::Unavailable: Kit did not answer: TimeoutError\n")
    expect(status).to eq(1)
  end

  it "says what is missing when KIT_TEST_ACCESS_TOKEN is not set, and exits 1" do
    allow(ENV).to receive(:[]).with("KIT_TEST_ACCESS_TOKEN").and_return(nil)
    expect(Kit::Client).not_to receive(:new)

    out, status = run_task
    expect(out).to eq("kit:ping needs KIT_TEST_ACCESS_TOKEN in the environment (see .env.example)\n")
    expect(status).to eq(1)
  end
end
