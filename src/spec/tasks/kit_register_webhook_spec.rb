require "rake"
require "rails_helper"

# D-19: kit:register_webhook creates the webhook endpoint through the OAuth connection, because the endpoint made with
# the API key (6030) is invisible to the OAuth token. Only the owner runs it. These examples use WebMock and a fake
# token, so nothing real is touched. It must refuse without REGISTER_WEBHOOK_OK=1, create nothing when an endpoint for
# the same url and event already exists, and print the secret once (labelled) and never log it.
RSpec.describe "kit:register_webhook" do
  let(:list_url) { "https://api.kit.com/v4/webhook_endpoints" }
  let(:target) { "https://rails.pprasai.io/webhooks/kit" }
  let(:secret) { "whsec_SPEC_ONLY_secret" }
  let(:env) { { "REGISTER_WEBHOOK_OK" => "1", "PUBLIC_BASE_URL" => "https://rails.pprasai.io" } }
  let(:created) { kit_body("webhook_endpoints_create").deep_dup.tap { |b| b["webhook_endpoint"].merge!("id" => 7001, "secret" => secret) } }
  let(:log) { StringIO.new }

  before(:all) { Rails.application.load_tasks unless Rake::Task.task_defined?("kit:register_webhook") }

  before do
    WebMock.disable_net_connect!
    client = Kit::Client.new(access_token: "tok_SPEC_ONLY_fake", logger: Logger.new(log))
    allow(Canary::KitAccess).to receive(:client).and_return(client)
    allow(Rails.logger).to receive(:info).and_wrap_original { |m, *a, &b| log.puts(a.first || b&.call); m.call(*a, &b) }
  end

  def run_task(values = env)
    task = Rake::Task["kit:register_webhook"]
    task.reenable
    output = StringIO.new
    original = $stdout
    $stdout = output
    status = nil
    begin
      with_env(values) { task.invoke }
    rescue SystemExit => e
      status = e.status
    ensure
      $stdout = original
    end
    [ output.string, status ]
  end

  def stub_list(endpoints)
    body = kit_body("webhook_endpoints_list").deep_dup.merge("webhook_endpoints" => endpoints)
    stub_request(:get, list_url).to_return(status: 200, body: body.to_json)
  end

  def stub_create = stub_request(:post, list_url).to_return(status: 201, body: created.to_json)

  it "refuses without REGISTER_WEBHOOK_OK=1, exits 1 and sends nothing to Kit" do
    out, status = run_task(env.merge("REGISTER_WEBHOOK_OK" => nil))

    expect(out).to include("REGISTER_WEBHOOK_OK=1")
    expect(status).to eq(1)
    expect(a_request(:any, /api\.kit\.com/)).not_to have_been_made
  end

  it "refuses for any other value than 1" do
    _, status = run_task(env.merge("REGISTER_WEBHOOK_OK" => "yes"))

    expect(status).to eq(1)
    expect(a_request(:any, /api\.kit\.com/)).not_to have_been_made
  end

  it "refuses when PUBLIC_BASE_URL is missing or not https, and sends nothing" do
    [ nil, "", "http://rails.pprasai.io" ].each do |bad|
      out, status = run_task(env.merge("PUBLIC_BASE_URL" => bad))

      expect(status).to eq(1), bad.inspect
      expect(out).to include("PUBLIC_BASE_URL")
    end
    expect(a_request(:any, /api\.kit\.com/)).not_to have_been_made
  end

  it "lists first, then creates one endpoint for subscriber.created at PUBLIC_BASE_URL/webhooks/kit" do
    list = stub_list([])
    create = stub_create.with(body: { "url" => target, "events" => [ "subscriber.created" ] }.to_json)

    _, status = run_task

    expect(status).to be_nil
    expect(list).to have_been_requested.once
    expect(create).to have_been_requested.once
  end

  it "uses the real route, and a trailing slash on PUBLIC_BASE_URL makes no double slash" do
    expect(Rails.application.routes.recognize_path("/webhooks/kit", method: :post)).to include(controller: "webhooks", action: "create")
    stub_list([])
    create = stub_create.with(body: hash_including("url" => target))

    run_task(env.merge("PUBLIC_BASE_URL" => "https://rails.pprasai.io/"))

    expect(create).to have_been_requested.once
  end

  it "prints the id, the target url, the event, the status and the labelled secret, and nothing else from Kit" do
    stub_list([])
    stub_create

    out, = run_task

    expect(out).to include("endpoint_id=7001", "target_url=#{target}", "event=subscriber.created", "status=active")
    expect(out).to match(/^SECRET \(copy into the VPS \.env as KIT_WEBHOOK_SECRET, shown once\): #{secret}$/)
    expect(out).not_to include("Webhook 1", "creator", "tok_SPEC_ONLY_fake")
    expect(out.scan(secret).length).to eq(1)
  end

  it "is idempotent: an endpoint with the same url and event is reported and nothing is created" do
    existing = created["webhook_endpoint"].slice("id", "url", "events", "status").merge("id" => 6999, "url" => target)
    stub_list([ existing ])
    create = stub_create

    out, status = run_task

    expect(status).to be_nil
    expect(create).not_to have_been_requested
    expect(out).to include("endpoint_id=6999", "target_url=#{target}", "event=subscriber.created", "status=active")
    expect(out).to include("already registered")
    expect(out).not_to include("SECRET (")
    expect(out).to include("Kit shows the secret only when it creates an endpoint")
  end

  it "creates when the existing endpoint has another url or another event" do
    other_url = created["webhook_endpoint"].slice("id", "url", "events", "status").merge("url" => "https://example.test/hook")
    other_event = other_url.merge("id" => 2, "url" => target, "events" => [ "subscriber.tag_added" ])
    stub_list([ other_url, other_event ])
    create = stub_create

    run_task

    expect(create).to have_been_requested.once
  end

  it "does not create when the list has another page, because the match could be on it" do
    body = kit_body("webhook_endpoints_list").deep_dup.tap { |b| b["pagination"]["has_next_page"] = true }
    stub_request(:get, list_url).to_return(status: 200, body: body.to_json)
    create = stub_create

    out, status = run_task

    expect(status).to eq(1)
    expect(create).not_to have_been_requested
    expect(out).to include("more than one page")
  end

  it "never writes the secret or the token to the log" do
    stub_list([])
    stub_create

    run_task

    expect(log.string).not_to include(secret)
    expect(log.string).not_to include("tok_SPEC_ONLY_fake")
  end

  it "prints only the error class and status for a Kit failure, and exits 1" do
    stub_list([])
    stub_request(:post, list_url).to_return(status: 422, body: { errors: [ "secret whsec_LEAK in message" ] }.to_json)

    out, status = run_task

    expect(status).to eq(1)
    expect(out).to include("Kit::Unprocessable", "422")
    expect(out).not_to include("whsec_LEAK")
  end

  it "treats a create answer without a secret as a shape drift: prints the class, tells the owner to run it again, exits 1" do
    stub_list([])
    drifted = created.deep_dup.tap { |b| b["webhook_endpoint"].delete("secret") }
    stub_request(:post, list_url).to_return(status: 201, body: drifted.to_json)

    out, status = run_task

    expect(status).to eq(1)
    expect(out).to include("Kit::ShapeDrift", "run it again")
  end

  it "reports a connection that is not set up, without a stack trace" do
    allow(Canary::KitAccess).to receive(:client).and_raise(Kit::NotConnected)

    out, status = run_task

    expect(status).to eq(1)
    expect(out).to include("not connected")
  end
end
