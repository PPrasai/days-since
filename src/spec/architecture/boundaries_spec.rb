require "rails_helper"
require "tmpdir"
require "fileutils"

# AS section 3 (layering) and SPEC section 6: the rules that keep outside services behind their own folders.
# Each rule is a pattern plus the places allowed to use it. The scan is a plain text search, on purpose:
# it must not depend on the code it is guarding.
RSpec.describe "Architecture boundaries" do
  let(:kit_only) do
    {
      "api.kit.com" => /api\.kit\.com/,
      "Faraday" => /Faraday/,
      "X-Kit-Api-Key" => /X-Kit-Api-Key/i
    }
  end

  # Returns "path: rule" strings for every app/ file that names a Kit-only thing outside app/lib/kit/ (I-09),
  # or api.github.com outside Agent::Notify.
  def violations_under(app_dir)
    found = []
    Dir.glob(File.join(app_dir, "**", "*")).select { |path| File.file?(path) }.each do |path|
      relative = path.delete_prefix("#{app_dir}/")
      text = File.read(path, encoding: "UTF-8", invalid: :replace, undef: :replace)
      unless relative.start_with?("lib/kit/") || relative == "lib/kit.rb"
        kit_only.each { |label, pattern| found << "app/#{relative}: names #{label}" if text.match?(pattern) }
      end
      unless relative.match?(%r{(\A|/)agent/notify\.rb\z})
        found << "app/#{relative}: names api.github.com" if text.include?("api.github.com")
      end
    end
    found
  end

  it "keeps api.kit.com, Faraday and X-Kit-Api-Key inside app/lib/kit/ (CON-001 I-09)" do
    expect(violations_under(Rails.root.join("app").to_s)).to eq([])
  end

  it "notices a violation (the check itself works)" do
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "controllers"))
      FileUtils.mkdir_p(File.join(dir, "lib/kit"))
      File.write(File.join(dir, "controllers/bad_controller.rb"), "Faraday.get('https://api.kit.com/v4/account')\n")
      File.write(File.join(dir, "controllers/bad_header.rb"), "headers['x-kit-api-key'] = 'k'\n")
      File.write(File.join(dir, "controllers/bad_github.rb"), "url = 'https://api.github.com/repos'\n")
      File.write(File.join(dir, "lib/kit/fine.rb"), "Faraday.get('https://api.kit.com/v4/account')\n")

      expect(violations_under(dir)).to contain_exactly(
        "app/controllers/bad_controller.rb: names api.kit.com",
        "app/controllers/bad_controller.rb: names Faraday",
        "app/controllers/bad_header.rb: names X-Kit-Api-Key",
        "app/controllers/bad_github.rb: names api.github.com"
      )
    end
  end

  it "catches a Webhooks:: file that names Faraday, api.kit.com or X-Kit-Api-Key (CON-002 I-06)" do
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "services/webhooks"))
      File.write(File.join(dir, "services/webhooks/ingest.rb"), "Faraday.get('https://api.kit.com/v4/account', headers: { 'X-Kit-Api-Key' => 'k' })\n")

      expect(violations_under(dir)).to contain_exactly(
        "app/services/webhooks/ingest.rb: names api.kit.com",
        "app/services/webhooks/ingest.rb: names Faraday",
        "app/services/webhooks/ingest.rb: names X-Kit-Api-Key"
      )
    end
  end

  it "catches a Milestones:: file that names Faraday or api.kit.com (Milestones go through Kit::Client only)" do
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "services/milestones"))
      File.write(File.join(dir, "services/milestones/detector.rb"), "Faraday.get('https://api.kit.com/v4/tags')
")
      File.write(File.join(dir, "services/milestones/tagger.rb"), "client.tag_subscriber(tag_id: 1, subscriber_id: 2)
") # fine

      expect(violations_under(dir)).to contain_exactly(
        "app/services/milestones/detector.rb: names api.kit.com",
        "app/services/milestones/detector.rb: names Faraday"
      )
    end
  end

  # Layering (AS section 3): the webhook path makes no Kit call, and models never call services.
  # Returns "path: rule" strings for the files under app_dir that break either rule.
  def layering_violations_under(app_dir)
    found = []
    Dir.glob(File.join(app_dir, "**", "*.rb")).each do |path|
      relative = path.delete_prefix("#{app_dir}/")
      text = File.read(path, encoding: "UTF-8", invalid: :replace, undef: :replace)
      webhook_path = relative.start_with?("services/webhooks/") || relative == "controllers/webhooks_controller.rb"
      found << "app/#{relative}: names Kit::Client" if webhook_path && text.include?("Kit::Client")
      if relative.start_with?("models/") && text.match?(/\b(Webhooks|Milestones|Canary|Board)::/)
        found << "app/#{relative}: a model names a service"
      end
    end
    found
  end

  it "keeps Kit::Client out of Webhooks::* and WebhooksController, and services out of models" do
    expect(layering_violations_under(Rails.root.join("app").to_s)).to eq([])
  end

  it "notices a layering violation (the check itself works)" do
    Dir.mktmpdir do |dir|
      %w[controllers services/webhooks models services/milestones].each { |sub| FileUtils.mkdir_p(File.join(dir, sub)) }
      File.write(File.join(dir, "controllers/webhooks_controller.rb"), "Kit::Client.new\n")
      File.write(File.join(dir, "services/webhooks/ingest.rb"), "Kit::Client.new\n")
      File.write(File.join(dir, "models/bad.rb"), "Webhooks::Ingest.call({})\n")
      File.write(File.join(dir, "models/worse.rb"), "Canary::RoundTrip.observe(1)\n")
      File.write(File.join(dir, "services/milestones/detector.rb"), "Kit::Client.new\n") # allowed: Milestones may call Kit

      expect(layering_violations_under(dir)).to contain_exactly(
        "app/controllers/webhooks_controller.rb: names Kit::Client",
        "app/services/webhooks/ingest.rb: names Kit::Client",
        "app/models/bad.rb: a model names a service",
        "app/models/worse.rb: a model names a service"
      )
    end
  end

  it "notices a model that names Board:: (the check itself works)" do
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "models"))
      File.write(File.join(dir, "models/board_peeker.rb"), "Board::Summary.new
")

      expect(layering_violations_under(dir)).to eq([ "app/models/board_peeker.rb: a model names a service" ])
    end
  end

  # Slice 4 rules. Returns "path: rule" strings.
  #  - Net::HTTP only in the signature_replay check (it posts to our own URL; Faraday is for Kit only).
  #  - Incident rows are written only by the recorder, the admin controller and db/seeds.rb; CheckRun rows only by RunCheckJob.
  #  - A check gets its Kit client from the Canary::KitAccess seam, so it never builds Kit::Client itself,
  #    and the admin controller never names Kit::.
  def incident_write = /\bIncident\.(create|create!|new|update|update!|update_all|update_column|update_columns|insert|insert!|insert_all|insert_all!|upsert|upsert_all|delete|delete_all|destroy|destroy_all|find_or_create_by|find_or_create_by!|find_or_initialize_by)/
  def check_run_write = /\bCheckRun\.(create|create!|new|update|update!|update_all|update_column|update_columns|insert|insert!|insert_all|insert_all!|upsert|upsert_all|delete|delete_all|destroy|destroy_all|find_or_create_by|find_or_create_by!|find_or_initialize_by)/

  # Writes on a row that is already loaded: incident.update!(...), @check_run.save, Incident.find(1).destroy. The text
  # scan cannot know a variable's class, so it goes by the name (anything with "incident" or "check_run" in it) and
  # by a chain that starts at the class.
  def instance_writes = "(?:update!?|update_columns?|update_attribute|update_all|save!?|destroy!?|destroy_all|delete|delete_all|touch|increment!|decrement!|toggle!)(?![[:alnum:]_])"
  def incident_instance_write = /\b\w*incident\w*\.#{instance_writes}|\bIncident\.[^\n]*\)\s*\.#{instance_writes}/i
  def check_run_instance_write = /\b\w*check_?run\w*\.#{instance_writes}|\bCheckRun\.[^\n]*\)\s*\.#{instance_writes}/i

  def slice4_violations_under(app_dir)
    found = []
    Dir.glob(File.join(app_dir, "**", "*.rb")).each do |path|
      relative = path.delete_prefix("#{app_dir}/")
      text = File.read(path, encoding: "UTF-8", invalid: :replace, undef: :replace)
      found << "app/#{relative}: names Net::HTTP" if text.include?("Net::HTTP") && relative != "services/canary/checks/signature_replay.rb"
      incident_writers = %w[services/canary/incident_recorder.rb controllers/admin/incidents_controller.rb]
      found << "app/#{relative}: writes Incident" if (text.match?(incident_write) || text.match?(incident_instance_write)) && !incident_writers.include?(relative)
      found << "app/#{relative}: writes CheckRun" if (text.match?(check_run_write) || text.match?(check_run_instance_write)) && relative != "jobs/run_check_job.rb"
      found << "app/#{relative}: builds Kit::Client" if relative.start_with?("services/canary/checks/") && text.include?("Kit::Client.new")
      found << "app/#{relative}: names Kit::" if relative.start_with?("controllers/admin/") && text.include?("Kit::")
    end
    found
  end

  it "keeps Net::HTTP, Incident and CheckRun writes, Kit::Client.new and Kit:: in their places (Slice 4)" do
    expect(slice4_violations_under(Rails.root.join("app").to_s)).to eq([])
  end

  it "notices each Slice 4 violation (the check itself works)" do
    Dir.mktmpdir do |dir|
      %w[services/canary/checks controllers/admin controllers models].each { |sub| FileUtils.mkdir_p(File.join(dir, sub)) }
      File.write(File.join(dir, "services/canary/checks/other.rb"), "Net::HTTP.get(u)
Kit::Client.new(access_token: t)
")
      File.write(File.join(dir, "services/canary/checks/signature_replay.rb"), "Net::HTTP.get(u)
")
      File.write(File.join(dir, "controllers/sneaky.rb"), "Incident.create!(x: 1)
CheckRun.update_all(status: 'pass')
")
      File.write(File.join(dir, "controllers/admin/base_controller.rb"), "Kit::Client
Incident.update_all(cause: 'kit')
")
      File.write(File.join(dir, "controllers/admin/incidents_controller.rb"), "Incident.find_by(id: 1).update!(cause: 'kit')
")
      File.write(File.join(dir, "controllers/instance_writes.rb"), "incident.update!(cause: 'kit')
@check_run.save
")
      File.write(File.join(dir, "controllers/chained.rb"), "Incident.find_by(id: 1).destroy
")
      FileUtils.mkdir_p(File.join(dir, "services/canary"))
      FileUtils.mkdir_p(File.join(dir, "jobs"))
      File.write(File.join(dir, "services/canary/incident_recorder.rb"), "open_incident.update!(closed_at: t)
incident.save!
")
      File.write(File.join(dir, "jobs/run_check_job.rb"), "check_run.update!(status: 'pass')
")

      expect(slice4_violations_under(dir)).to contain_exactly(
        "app/services/canary/checks/other.rb: names Net::HTTP",
        "app/services/canary/checks/other.rb: builds Kit::Client",
        "app/controllers/sneaky.rb: writes Incident",
        "app/controllers/sneaky.rb: writes CheckRun",
        "app/controllers/instance_writes.rb: writes Incident",
        "app/controllers/instance_writes.rb: writes CheckRun",
        "app/controllers/chained.rb: writes Incident",
        "app/controllers/admin/base_controller.rb: names Kit::",
        "app/controllers/admin/base_controller.rb: writes Incident"
      )
    end
  end

  # Slice 5: the public board only reads (AS section 3, CAP-001 sprint test 38). The files that make the board never
  # build a Kit client, never call out over HTTP and never write. The write rule matches calls (".update!", ".save"),
  # not words, so a column like updated_at or a word like "order" does not trip it.
  def board_files = %r{\A(services/board/.+|controllers/board_controller\.rb|helpers/board_helper\.rb|views/board/.+|views/layouts/board\.html\.erb)\z}
  def board_names = { "Kit::Client" => /Kit::Client/, "KitAccess.client" => /KitAccess\.client\b/, "Net::HTTP" => /Net::HTTP/, "Faraday" => /Faraday/ }
  def board_write = /\.(create|update|save|destroy|delete|insert|upsert|touch|increment|decrement)(_all|!)?\b|Rails\.cache\.write/

  def board_violations_under(app_dir)
    found = []
    Dir.glob(File.join(app_dir, "**", "*")).select { |path| File.file?(path) }.each do |path|
      relative = path.delete_prefix("#{app_dir}/")
      next unless relative.match?(board_files)

      text = File.read(path, encoding: "UTF-8", invalid: :replace, undef: :replace)
      board_names.each { |label, pattern| found << "app/#{relative}: names #{label}" if text.match?(pattern) }
      found << "app/#{relative}: writes" if text.match?(board_write)
    end
    found
  end

  it "keeps the board files free of Kit::Client, KitAccess.client, Net::HTTP, Faraday and writes (Slice 5)" do
    scanned = Dir.glob(Rails.root.join("app/**/*").to_s).select { |path| File.file?(path) && path.delete_prefix("#{Rails.root.join('app')}/").match?(board_files) }

    expect(scanned).not_to be_empty
    expect(board_violations_under(Rails.root.join("app").to_s)).to eq([])
  end

  it "notices each board violation, and leaves updated_at, order and other files alone (the check itself works)" do
    Dir.mktmpdir do |dir|
      %w[services/board controllers helpers views/board views/layouts services/canary].each { |sub| FileUtils.mkdir_p(File.join(dir, sub)) }
      File.write(File.join(dir, "services/board/summary.rb"), "Kit::Client.new
Canary::KitAccess.client
")
      File.write(File.join(dir, "controllers/board_controller.rb"), "Net::HTTP.get(u)
Faraday.get(u)
")
      File.write(File.join(dir, "helpers/board_helper.rb"), "incident.update!(cause: 'kit')
")
      File.write(File.join(dir, "views/board/show.html.erb"), "<% Incident.create(x: 1) %>
")
      File.write(File.join(dir, "views/layouts/board.html.erb"), "<% Rails.cache.write('k', 1) %>
")
      File.write(File.join(dir, "services/board/fine.rb"), "rows.order(updated_at: :desc)
Canary::KitAccess.connection_state
row.updated_at
")
      File.write(File.join(dir, "services/canary/other.rb"), "Kit::Client.new
incident.save
") # not a board file

      expect(board_violations_under(dir)).to contain_exactly(
        "app/services/board/summary.rb: names Kit::Client",
        "app/services/board/summary.rb: names KitAccess.client",
        "app/controllers/board_controller.rb: names Net::HTTP",
        "app/controllers/board_controller.rb: names Faraday",
        "app/helpers/board_helper.rb: writes",
        "app/views/board/show.html.erb: writes",
        "app/views/layouts/board.html.erb: writes"
      )
    end
  end

  it "keeps api.kit.com, Faraday and X-Kit-Api-Key out of app/services/canary/ (seeded example)" do
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "services/canary/checks"))
      File.write(File.join(dir, "services/canary/checks/bad.rb"), "Faraday.get('https://api.kit.com/v4/account', headers: { 'X-Kit-Api-Key' => 'k' })
")

      expect(violations_under(dir)).to contain_exactly(
        "app/services/canary/checks/bad.rb: names api.kit.com",
        "app/services/canary/checks/bad.rb: names Faraday",
        "app/services/canary/checks/bad.rb: names X-Kit-Api-Key"
      )
    end
  end

  # The body is verified before it is parsed (CON-002 section 1). In the controller, request.raw_post is the
  # only way to read the body. The one mention of request_parameters allowed is the assignment that stops
  # Rails from parsing the body early (see DIS-days-since-002).
  def body_access_violations(code)
    lines = code.lines.reject { |line| line.strip.start_with?("#") }
    found = []
    found << "params" if lines.any? { |line| line.match?(/\bparams\b/) }
    found << "request.body" if lines.any? { |line| line.match?(/request\.body\b/) }
    found << "request.POST" if lines.any? { |line| line.match?(/request\.POST\b/) }
    reads = lines.select { |line| line.include?("request_parameters") && !line.match?(/\A\s*request\.request_parameters = \{\}\s*\z/) }
    found << "request_parameters read" if reads.any?
    found << "request.raw_post not read exactly once" unless lines.count { |line| line.include?("request.raw_post") } == 1
    found
  end

  it "reads the body only through request.raw_post in WebhooksController" do
    code = File.read(Rails.root.join("app/controllers/webhooks_controller.rb"))

    expect(body_access_violations(code)).to eq([])
    expect(code.scan("request.request_parameters = {}").size).to eq(1)
  end

  it "notices body accessors in a controller (the check itself works)" do
    expect(body_access_violations("x = params[:a]\nrequest.raw_post\n")).to eq([ "params" ])
    expect(body_access_violations("request.body.read\nrequest.raw_post\n")).to eq([ "request.body" ])
    expect(body_access_violations("request.POST\nrequest.raw_post\n")).to eq([ "request.POST" ])
    expect(body_access_violations("x = request.request_parameters\nrequest.raw_post\n")).to eq([ "request_parameters read" ])
    expect(body_access_violations("request.request_parameters = {}\nrequest.raw_post\n")).to eq([])
    expect(body_access_violations("request.raw_post\nrequest.raw_post\n")).to eq([ "request.raw_post not read exactly once" ])
  end

  it "has no LLM provider or key anywhere under src/ (SPEC section 6)" do
    skipped_dirs = %w[log tmp storage vendor node_modules]
    self_path = "spec/architecture/boundaries_spec.rb"
    pattern = /anthropic|openai|ANTHROPIC_API_KEY/i
    top = Dir.children(Rails.root).reject { |name| skipped_dirs.include?(name) }
    files = top.flat_map { |name| Dir.glob(Rails.root.join(name, "**", "*").to_s, File::FNM_DOTMATCH).push(Rails.root.join(name).to_s) }

    hits = files.select { |path| File.file?(path) }
      .map { |path| path.delete_prefix("#{Rails.root}/") }
      .reject { |relative| relative == self_path || relative.start_with?("public/assets/") }
      .select { |relative| File.read(Rails.root.join(relative), encoding: "BINARY").match?(pattern) }

    expect(hits).to eq([])
  end

  # Slice 2 (sprint CAP-002 resolutions 2 and 16): app.kit.com is Kit's browser host, so only app/lib/kit/ names it,
  # a model never calls a Kit class, and the one redirect that leaves our host is written exactly once.
  def slice2_violations_under(app_dir)
    found = []
    Dir.glob(File.join(app_dir, "**", "*")).select { |path| File.file?(path) }.each do |path|
      relative = path.delete_prefix("#{app_dir}/")
      text = File.read(path, encoding: "UTF-8", invalid: :replace, undef: :replace)
      found << "app/#{relative}: names app.kit.com" if text.include?("app.kit.com") && !relative.start_with?("lib/kit/")
      found << "app/#{relative}: a model names a Kit class" if relative.start_with?("models/") && text.match?(/Kit::(TokenManager|Client|OAuth)/)
    end
    found
  end

  def allow_other_host_files(app_dir)
    Dir.glob(File.join(app_dir, "**", "*.rb")).flat_map do |path|
      Array.new(File.read(path).scan("allow_other_host: true").size, path.delete_prefix("#{app_dir}/"))
    end
  end

  it "keeps app.kit.com in app/lib/kit/ and Kit classes out of models (Slice 2)" do
    expect(slice2_violations_under(Rails.root.join("app").to_s)).to eq([])
  end

  it "has allow_other_host: true exactly once, in the Kit controller (Slice 2)" do
    expect(allow_other_host_files(Rails.root.join("app").to_s)).to eq([ "controllers/auth/kit_controller.rb" ])
  end

  it "notices each Slice 2 violation (the check itself works)" do
    Dir.mktmpdir do |dir|
      %w[models controllers lib/kit services/kit].each { |sub| FileUtils.mkdir_p(File.join(dir, sub)) }
      File.write(File.join(dir, "controllers/sneaky_controller.rb"), "redirect_to 'https://app.kit.com/oauth/authorize', allow_other_host: true
")
      File.write(File.join(dir, "controllers/other_controller.rb"), "redirect_to url, allow_other_host: true
")
      File.write(File.join(dir, "models/peek.rb"), "Kit::TokenManager.fresh_token
")
      File.write(File.join(dir, "lib/kit/oauth.rb"), "AUTHORIZE = 'https://app.kit.com/oauth/authorize'
")
      File.write(File.join(dir, "services/kit/token_manager.rb"), "Faraday.post('https://api.kit.com/v4/oauth/token')
x = 'https://app.kit.com/oauth/token'
")

      expect(slice2_violations_under(dir)).to contain_exactly(
        "app/controllers/sneaky_controller.rb: names app.kit.com",
        "app/models/peek.rb: a model names a Kit class",
        "app/services/kit/token_manager.rb: names app.kit.com"
      )
      expect(allow_other_host_files(dir)).to match_array([ "controllers/sneaky_controller.rb", "controllers/other_controller.rb" ])
      expect(violations_under(dir)).to include("app/services/kit/token_manager.rb: names Faraday", "app/services/kit/token_manager.rb: names api.kit.com")
    end
  end
end
