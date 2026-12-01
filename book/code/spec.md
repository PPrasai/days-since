# spec/

The RSpec tests. See the [Rails chapter](../02-rails.md) for how RSpec works.

### src/spec/architecture/boundaries_spec.rb
<!-- sha: 65f83743502c -->

The layering rules from AS section 3 and the "must not" list in SPEC section 6, as a test. It reads files as plain text on purpose, so the check does not depend on the code it guards. This covers invariant I-09.

```ruby
require "rails_helper"
require "tmpdir"
require "fileutils"
```

Loads Rails plus `tmpdir` and `fileutils`, which the self-test uses. The comment explains the idea: each rule is a pattern plus the places that may use it.

```ruby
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
```

The architecture rules, as spec examples that read the source files.

```ruby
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
```

`violations_under` walks every file below a folder and reads it as text. A file under `lib/kit/` (or `lib/kit.rb`) may use the Kit patterns. Any other file that does is reported as `path: names X`. A file other than `agent/notify.rb` that names `api.github.com` is reported too. It returns the list of reports.

```ruby
  it "keeps api.kit.com, Faraday and X-Kit-Api-Key inside app/lib/kit/ (CON-001 I-09)" do
    expect(violations_under(Rails.root.join("app").to_s)).to eq([])
  end
```

The real check: scanning the real `app/` folder must return an empty list.

```ruby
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
```

A check that can never fail proves nothing. So this example builds a temporary folder with three bad files and one fine file under `lib/kit/`, and expects exactly the four right reports. The fine file must not be reported.

```ruby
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
```

A seeded violation. It makes a temporary `app` tree with `services/webhooks/ingest.rb` that names Faraday, `api.kit.com` and the API-key header. `violations_under` must list exactly those three problems for that file, so the scanner demonstrably catches them.

```ruby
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
```

Finds code that breaks the layering rules.

```ruby
  it "keeps Kit::Client out of Webhooks::* and WebhooksController, and services out of models" do
    expect(layering_violations_under(Rails.root.join("app").to_s)).to eq([])
  end
```

Runs the layering scan on the real `app/` folder and expects no problems: webhook code does not name `Kit::Client`, and no model names a service.

```ruby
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
```

Builds a temporary tree with four bad files (the webhooks controller and ingest naming `Kit::Client`, a model calling `Webhooks::Ingest`, a model calling `Canary::RoundTrip`) and one allowed file (the milestone detector may call Kit). The scan must report exactly the four bad ones and not the allowed one.

```ruby
  it "notices a model that names Board:: (the check itself works)" do
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "models"))
      File.write(File.join(dir, "models/board_peeker.rb"), "Board::Summary.new
")

      expect(layering_violations_under(dir)).to eq([ "app/models/board_peeker.rb: a model names a service" ])
    end
  end
```

The example that proves the new word works. `Dir.mktmpdir do |dir|` makes a temporary folder and deletes it after the block. `FileUtils.mkdir_p` makes a `models` folder inside it, and `File.write` puts a model file there that names `Board::Summary`. `layering_violations_under(dir)` is the scanner, run on that folder and not on the real app. `expect(...).to eq([ "app/models/board_peeker.rb: a model names a service" ])` demands exactly that one finding. If the scanner stopped looking for `Board`, this would fail. A check that can not fail proves nothing, so each rule gets one of these.

```ruby
  # Slice 4 rules. Returns "path: rule" strings.
  #  - Net::HTTP only in the signature_replay check (it posts to our own URL; Faraday is for Kit only).
  #  - Incident rows are written only by the recorder, the admin controller and db/seeds.rb; CheckRun rows only by RunCheckJob.
  #  - A check gets its Kit client from the Canary::KitAccess seam, so it never builds Kit::Client itself,
  #    and the admin controller never names Kit::.
  def incident_write = /\bIncident\.(create|create!|new|update|update!|update_all|update_column|update_columns|insert|insert!|insert_all|insert_all!|upsert|upsert_all|delete|delete_all|destroy|destroy_all|find_or_create_by|find_or_create_by!|find_or_initialize_by)/
  def check_run_write = /\bCheckRun\.(create|create!|new|update|update!|update_all|update_column|update_columns|insert|insert!|insert_all|insert_all!|upsert|upsert_all|delete|delete_all|destroy|destroy_all|find_or_create_by|find_or_create_by!|find_or_initialize_by)/
```

The pattern for a class-level write to Incident.

```ruby
  # Writes on a row that is already loaded: incident.update!(...), @check_run.save, Incident.find(1).destroy. The text
  # scan cannot know a variable's class, so it goes by the name (anything with "incident" or "check_run" in it) and
  # by a chain that starts at the class.
  def instance_writes = "(?:update!?|update_columns?|update_attribute|update_all|save!?|destroy!?|destroy_all|delete|delete_all|touch|increment!|decrement!|toggle!)(?![[:alnum:]_])"
  def incident_instance_write = /\b\w*incident\w*\.#{instance_writes}|\bIncident\.[^\n]*\)\s*\.#{instance_writes}/i
  def check_run_instance_write = /\b\w*check_?run\w*\.#{instance_writes}|\bCheckRun\.[^\n]*\)\s*\.#{instance_writes}/i
```

The pattern for instance-level writes.

```ruby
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
```

Finds Slice 4 rule breaks.

```ruby
  it "keeps Net::HTTP, Incident and CheckRun writes, Kit::Client.new and Kit:: in their places (Slice 4)" do
    expect(slice4_violations_under(Rails.root.join("app").to_s)).to eq([])
  end
```

Runs the Slice 4 scan on the real `app/` and expects no problems.

```ruby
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
```

Writes a temporary tree with files that break each rule in turn: `Net::HTTP` and `Kit::Client.new` in a check, writes to `Incident` and `CheckRun` in controllers (class-level, instance-level and chained forms), `Kit::` in the admin base controller. Files the rules allow (the signature check using `Net::HTTP`, the recorder and the job writing their own records) are also written. The scan must report exactly the nine expected lines and nothing for the allowed files.

```ruby
  # Slice 5: the public board only reads (AS section 3, CAP-001 sprint test 38). The files that make the board never
  # build a Kit client, never call out over HTTP and never write. The write rule matches calls (".update!", ".save"),
  # not words, so a column like updated_at or a word like "order" does not trip it.
  def board_files = %r{\A(services/board/.+|controllers/board_controller\.rb|helpers/board_helper\.rb|views/board/.+|views/layouts/board\.html\.erb)\z}
  def board_names = { "Kit::Client" => /Kit::Client/, "KitAccess.client" => /KitAccess\.client\b/, "Net::HTTP" => /Net::HTTP/, "Faraday" => /Faraday/ }
  def board_write = /\.(create|update|save|destroy|delete|insert|upsert|touch|increment|decrement)(_all|!)?\b|Rails\.cache\.write/
```

Three comment lines say what the rule is: the files that make the board never build a Kit client, never call out over HTTP and never write. The write rule matches calls such as `.update!` or `.save`, and not words, so a column named `updated_at` or the word `order` does not trip it. `def board_files = %r{...}` is a one-line method (the `=` form) that returns a regular expression. `%r{ }` is Ruby's regex literal with braces, which saves escaping slashes. `\A` and `\z` anchor the start and end of the text. The pieces between `|` list the board's files: everything under `services/board/`, the controller, the helper, everything under `views/board/` and the board layout.

```ruby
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
```

`board_violations_under(app_dir)` returns a list of findings. `found = []` starts the list. `Dir.glob(File.join(app_dir, "**", "*"))` lists every path under the folder, and `select { File.file? }` keeps files. In the loop, `relative` is the path without the folder name. `next unless relative.match?(board_files)` skips any file that is not a board file, like `continue` in other languages. `File.read(path, encoding: "UTF-8", invalid: :replace, undef: :replace)` reads text and swaps bad bytes, so a stray byte does not crash the scan. `board_names.each { |label, pattern| ... }` walks the hash and pushes `"app/<file>: names <label>"` for each name found, and the next line pushes `"...: writes"` if the write rule matches. The last `found` returns the list.

```ruby
  it "keeps the board files free of Kit::Client, KitAccess.client, Net::HTTP, Faraday and writes (Slice 5)" do
    scanned = Dir.glob(Rails.root.join("app/**/*").to_s).select { |path| File.file?(path) && path.delete_prefix("#{Rails.root.join('app')}/").match?(board_files) }

    expect(scanned).not_to be_empty
    expect(board_violations_under(Rails.root.join("app").to_s)).to eq([])
  end
```

The real check. It first collects the board files that exist and requires that the list is not empty (`not_to be_empty`), so a wrong path pattern can not make the rule pass by looking at nothing. Then `board_violations_under` on the real `app` folder must equal the empty list.

```ruby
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
```

The proof that the rule can fail. In a temporary folder it builds the same directory shape as the app, with one bad file per board path: the service file names `Kit::Client` and `KitAccess.client`, the controller names `Net::HTTP` and `Faraday`, the helper calls `update!`, the view calls `Incident.create`, and the layout calls `Rails.cache.write`. It also writes two files that must be left alone: `fine.rb` inside the board folder, which uses `order(updated_at: :desc)` and `KitAccess.connection_state` (reading the connection state is allowed), and a file under `services/canary` that breaks the rule but is not a board file. `contain_exactly` demands exactly the seven findings, in any order. Because the allowed lines and the other file produce nothing, the same example also shows the rule does not trip on innocent code.

```ruby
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
```

A seeded violation for the canary folder: a check file names Faraday, `api.kit.com` and the API-key header, and `violations_under` must report exactly those three.

```ruby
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
```

Finds reads of a Kit response body outside the allowed code.

```ruby
  it "reads the body only through request.raw_post in WebhooksController" do
    code = File.read(Rails.root.join("app/controllers/webhooks_controller.rb"))

    expect(body_access_violations(code)).to eq([])
    expect(code.scan("request.request_parameters = {}").size).to eq(1)
  end
```

Reads the real webhooks controller. `body_access_violations` must find nothing wrong, and the text `request.request_parameters = {}` must appear exactly once, the one line that empties Rails' own parsed body.

```ruby
  it "notices body accessors in a controller (the check itself works)" do
    expect(body_access_violations("x = params[:a]\nrequest.raw_post\n")).to eq([ "params" ])
    expect(body_access_violations("request.body.read\nrequest.raw_post\n")).to eq([ "request.body" ])
    expect(body_access_violations("request.POST\nrequest.raw_post\n")).to eq([ "request.POST" ])
    expect(body_access_violations("x = request.request_parameters\nrequest.raw_post\n")).to eq([ "request_parameters read" ])
    expect(body_access_violations("request.request_parameters = {}\nrequest.raw_post\n")).to eq([])
    expect(body_access_violations("request.raw_post\nrequest.raw_post\n")).to eq([ "request.raw_post not read exactly once" ])
  end
```

Feeds six small code strings to `body_access_violations`. Reading `params` gives `params`; `request.body` gives `request.body`; `request.POST` is named; reading `request_parameters` is named; assigning it is allowed (empty list); and reading `raw_post` twice gives "not read exactly once". Each result shows one rule fires.

```ruby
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
```

The rule that no LLM provider or key appears anywhere under `src/` (the owner decided the app has no LLM key). It scans every file except logs, temp files, storage, vendored code and this spec itself (which has to contain the words) for `anthropic`, `openai` or `ANTHROPIC_API_KEY`.

Slice 1 added more rules to this file.

- **A seeded `Webhooks::` violation.** A temporary folder gets a `services/webhooks/ingest.rb` that names `Faraday`, `api.kit.com` and `X-Kit-Api-Key`, and the scan must report all three. This proves the existing whole-`app/` scan covers the new folder.
- **Layering.** `layering_violations_under` reports a `Webhooks::` service or `WebhooksController` that names `Kit::Client` (no Kit call in the request path), and any model that names `Webhooks::`, `Milestones::` or `Canary::` (models never call services). The real `app/` must have none, and a seeded folder proves each rule can fire. (It also caught a comment in `WebhookEvent` that named a service, which we reworded.) A `Milestones::` file may call Kit, so the seeded example includes one that must not be reported.
- **Body access.** `body_access_violations` reads the controller as text, ignores comment lines, and reports `params`, `request.body`, `request.POST`, any read of `request_parameters`, or `request.raw_post` not appearing exactly once. The only allowed mention of `request_parameters` is the line `request.request_parameters = {}`. This backs the rule "the body is verified before it is parsed". Self-tests feed it small bad snippets.

Slice 4 change: Slice 4 adds `Board::` to the models rule, and rules for `Net::HTTP` (one file), writers of `Incident` and `CheckRun`, `Kit::Client.new` in checks and `Kit::` in the admin controller, each with a seeded violation that proves the rule can fail.

Review fix 12 change: the Slice 4 rule now also catches writes on an instance (`incident.update!`, `check_run.save`, `destroy` and the like) outside the recorder, the job and the admin controller. It uses the pattern `(?![[:alnum:]_])` so a longer name is not matched. The seeded-violation example proves it: it writes files with instance writes and a chained call, and expects the rule to flag them but to allow the recorder and the job.

**Slice 5 additions.** Three pieces were added. The first two are small: the model-layering rule now also names `Board`, and a new example proves that rule catches it. The third is the new rule that the public board only reads. See [the board](../04-our-app.md#the-public-board-slice-5).

```ruby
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
```

Scans `app/` for two Slice 2 rules: `app.kit.com` appears only under `app/lib/kit/`, and no model names `Kit::TokenManager`, `Kit::Client` or `Kit::OAuth`.

```ruby
  def allow_other_host_files(app_dir)
    Dir.glob(File.join(app_dir, "**", "*.rb")).flat_map do |path|
      Array.new(File.read(path).scan("allow_other_host: true").size, path.delete_prefix("#{app_dir}/"))
    end
  end
```

Lists each file that has `allow_other_host: true`, once per occurrence. The one allowed place is the Kit controller.

```ruby
  it "keeps app.kit.com in app/lib/kit/ and Kit classes out of models (Slice 2)" do
    expect(slice2_violations_under(Rails.root.join("app").to_s)).to eq([])
  end
```

Slice 2. Runs `slice2_violations_under` on the real `app/` and expects an empty list: `app.kit.com` appears only under `app/lib/kit/`, and no model names `Kit::TokenManager`, `Kit::Client` or `Kit::OAuth`.

```ruby
  it "has allow_other_host: true exactly once, in the Kit controller (Slice 2)" do
    expect(allow_other_host_files(Rails.root.join("app").to_s)).to eq([ "controllers/auth/kit_controller.rb" ])
  end
```

Slice 2. Collects every occurrence of `allow_other_host: true` under `app/`. The list must be exactly the Kit controller's own file, once: the only redirect that leaves our host.

```ruby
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
```

Slice 2. Makes a temporary tree with a controller that redirects to `app.kit.com` with `allow_other_host`, another controller with `allow_other_host`, a model naming `Kit::TokenManager`, an allowed `app.kit.com` in the Kit library folder, and a service naming Faraday, `api.kit.com` and `app.kit.com`. The Slice 2 scan must list exactly the three real violations, the `allow_other_host` scan must list the two controllers, and the older scan must also report the service for Faraday and `api.kit.com`.

**Slice 3 addition.** One example was added after the example that seeds a webhook file with Faraday. It proves the same scanner catches the new `Milestones` folder.

```ruby
  it "catches a Milestones:: file that names Faraday or api.kit.com (Milestones go through Kit::Client only)" do
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "services/milestones"))
      File.write(File.join(dir, "services/milestones/detector.rb"), "Faraday.get('https://api.kit.com/v4/tags')\n")
      File.write(File.join(dir, "services/milestones/tagger.rb"), "client.tag_subscriber(tag_id: 1, subscriber_id: 2)\n") # fine

      expect(violations_under(dir)).to contain_exactly(
        "app/services/milestones/detector.rb: names api.kit.com",
        "app/services/milestones/detector.rb: names Faraday"
      )
    end
  end
```

The milestone code may talk to Kit only through `Kit::Client`. The example builds a temporary folder with `Dir.mktmpdir` (Ruby deletes it afterwards) and writes two files in `services/milestones/`. The detector file names `Faraday` and `api.kit.com`, which is forbidden. The tagger file only calls `client.tag_subscriber`, which is fine. `violations_under` must report exactly the two problems of the first file and nothing for the second. `contain_exactly` ignores order but not extra or missing items, so a scanner that stopped looking at the new folder would fail here. `File.write` writes a file in one call, and `FileUtils.mkdir_p` makes the folder and any missing parents.

### src/spec/canary/checks/milestone_correctness_spec.rb
<!-- sha: 4a4bd82e2ed9 -->

Specs for the `milestone_correctness` check (AC-032, second half). Kit is faked with WebMock, the connection has 30 hours left so no refresh happens, and the clock is frozen so row ages are exact.

```ruby
require "rails_helper"
```

`require "rails_helper"` loads Rails and the spec setup.

```ruby
# Slice 4 Part B, AC-032 second half (CON-days-since-003 section 1.1, row milestone_correctness). Two rules:
#   rule 1 (no Kit call): a Milestone with tagged_at nil and created_at more than 10 minutes ago is a fail;
#   rule 2 (one Kit call): a manifest threshold m with baseline < m <= Kit's total and no Milestone row is a fail.
# A fail beats an error. A Kit problem on rule 2 alone is an error (the check could not judge), never a pass.
# Kit is WebMock only; the connection has 30 hours left, so no token refresh happens.
RSpec.describe Canary::Checks::MilestoneCorrectness do
  include_context "fake kit env"
```

The comment states the two rules and one precedence: a fail beats an error, and a Kit problem on rule 2 alone is an error, never a pass. `fake kit env` provides fake Kit credentials and switches WebMock on.

```ruby
  let(:now) { Time.utc(2026, 12, 2, 10, 0, 0) }

  before { travel_to(now) }
```

A fixed time, frozen with `travel_to` before each example.

```ruby
  def run_check = described_class.new(timeout_s: 60).call
```

`run_check` builds the check with a 60 second timeout and runs it with `.call`.

```ruby
  def connect_with(baseline, **attributes)
    KitConnection.delete_all
    milestone_connection(baseline: baseline, **attributes)
  end
```

`connect_with(baseline)` replaces the stored connection with one at that baseline.

```ruby
  def add_row(connection, threshold, created_ago:, tagged: false)
    Milestone.create!(kit_connection_id: connection.id, threshold: threshold, kit_subscriber_id: 4_412_185_600,
                      created_at: now - created_ago, updated_at: now - created_ago, tagged_at: tagged ? now : nil)
  end
```

`add_row` creates a `Milestone` for a connection with an age (`created_ago`) and optionally a `tagged_at`. It sets `created_at` and `updated_at` by hand, which Active Record allows on `create!`, so a row can be made to look 25 minutes old. The conditional `tagged ? now : nil` is a ternary.

```ruby
  describe "a clean state" do
```

The clean case.

```ruby
    it "M1 passes with no milestones and a total at or below the baseline, and keeps only whole numbers in the evidence" do
      connect_with(98)
      stub_total(98)

      result = run_check

      expect(result.status).to eq("pass")
      expect(result.evidence).to eq("baseline_total" => 98, "total_count" => 98, "overdue" => [], "missing" => [])
    end
  end
```

M1: baseline 98, total 98, no rows. The check passes, and the evidence is exactly four values, all whole numbers or empty lists. `eq("baseline_total" => 98, ...)` compares the whole hash, so an extra key would fail.

```ruby
  describe "rule 1: tagged_at empty for more than 10 minutes" do
    let!(:connection) { connect_with(98) }

    before { stub_total(100) }
```

Rule 1 examples. `let!(:connection)` makes the connection eagerly, and the `before` stubs a total of 100 so rule 2 has nothing to say.

```ruby
    it "M2 fails an untagged row older than 10 minutes, naming its threshold and the age in whole minutes" do
      add_row(connection, 100, created_ago: 10.minutes + 1.second)

      result = run_check

      expect(result.status).to eq("fail")
      expect(result.evidence["overdue"]).to eq([ { "threshold" => 100, "age_minutes" => 10 } ])
      expect(result.evidence["missing"]).to eq([])
    end
```

M2: a row 10 minutes and 1 second old is overdue. The check fails, the evidence names threshold 100 and an age of 10 whole minutes, and `missing` is empty.

```ruby
    it "M2 passes an untagged row that is exactly 10 minutes old, and a tagged row of any age, and ignores another connection's rows" do
      add_row(connection, 100, created_ago: 10.minutes)
      Milestone.create!(kit_connection_id: connection.id + 99, threshold: 1000, kit_subscriber_id: 1, created_at: now - 3.hours, updated_at: now)

      expect(run_check.status).to eq("pass")

      Milestone.where(kit_connection_id: connection.id).update_all(created_at: now - 3.hours, tagged_at: now - 2.hours)
      expect(run_check.status).to eq("pass")
    end
```

The boundary: exactly 10 minutes is not overdue, a row of another connection is ignored (its connection id is `connection.id + 99`), and a tagged row of any age is fine. `update_all` changes rows without callbacks.

```ruby
    it "M2 lists several overdue thresholds in ascending order, with no subscriber id in the evidence" do
      add_row(connection, 1000, created_ago: 40.minutes)
      add_row(connection, 100, created_ago: 25.minutes)

      result = run_check

      expect(result.evidence["overdue"]).to eq([ { "threshold" => 100, "age_minutes" => 25 }, { "threshold" => 1000, "age_minutes" => 40 } ])
      expect(result.evidence.to_json).not_to include("4412185600", "kit_subscriber_id")
    end
```

Two overdue rows are listed smallest threshold first, each with its own age. The JSON of the evidence must not include the subscriber id or the column name, so nothing identifying leaks.

```ruby
    it "M2 stays a fail, not an error, when rule 1 failed and the Kit call then answers 503" do
      add_row(connection, 100, created_ago: 30.minutes)
      stub_request(:get, KitOauthHelpers::TOTAL_URL).to_return(status: 503, body: "")

      result = run_check

      expect(result.status).to eq("fail")
      expect(result.evidence["overdue"]).to eq([ { "threshold" => 100, "age_minutes" => 30 } ])
    end
  end
```

A fail beats an error: rule 1 failed, then the Kit read answers 503. The result is still a fail, and the overdue row is in the evidence.

```ruby
  describe "rule 2: a threshold passed with no row" do
```

Rule 2 examples.

```ruby
    it "M3 fails with missing [100] for baseline 98, total 100 and no row, and passes once the row is there" do
      connection = connect_with(98)
      stub_total(100)

      result = run_check
      expect(result).to have_attributes(status: "fail")
      expect(result.evidence).to include("missing" => [ 100 ], "total_count" => 100, "baseline_total" => 98)

      add_row(connection, 100, created_ago: 1.minute, tagged: true)
      expect(run_check.status).to eq("pass")
    end
```

M3: baseline 98, total 100, no row is a fail with `missing` `[100]` and the numbers in the evidence. After a tagged row is added the same check passes.

```ruby
    it "M3 passes when the baseline equals the total (nothing was passed since connecting)" do
      connect_with(100)
      stub_total(100)

      expect(run_check.status).to eq("pass")
    end
```

A baseline equal to the total means nothing passed a threshold since connecting, so no row is needed.

```ruby
    it "M3 names every missing threshold in ascending order: baseline 0, total 1500, only 100 recorded gives [1000, 1337]" do
      connection = connect_with(0)
      add_row(connection, 100, created_ago: 1.hour, tagged: true)
      stub_total(1500)

      result = run_check

      expect(result.status).to eq("fail")
      expect(result.evidence["missing"]).to eq([ 1000, 1337 ])
    end
```

Baseline 0, total 1500 and only 100 recorded: `missing` is `[1000, 1337]`, ascending.

```ruby
    it "reports both rules in one fail when a row is overdue and another threshold has no row" do
      connection = connect_with(0)
      add_row(connection, 100, created_ago: 20.minutes)
      stub_total(1500)

      result = run_check

      expect(result.status).to eq("fail")
      expect(result.evidence).to include("overdue" => [ { "threshold" => 100, "age_minutes" => 20 } ], "missing" => [ 1000, 1337 ])
    end
  end
```

Both rules together: 100 is overdue, and 1000 and 1337 have no rows. One fail carries both lists.

```ruby
  describe "errors: the check could not judge (M4)" do
    before { connect_with(98) }

    {
```

A group for Kit problems. The `before` connects with baseline 98 and nothing is stubbed yet.

```ruby
      "429 without Retry-After" => [ { status: 429, body: "" }, 429, "rate_limited" ],
      "429 with Retry-After" => [ { status: 429, body: "", headers: { "Retry-After" => "30" } }, 429, "rate_limited" ],
      "503" => [ { status: 503, body: "" }, 503, "unavailable" ],
      "a timeout" => [ :timeout, nil, "timeout" ],
      "a 401 (token_health owns the auth signal)" => [ :unauthorized, 401, "unauthorized" ],
      "a body that drifted" => [ { status: 200, body: { pagination: {} }.to_json }, 200, "shape_drift" ]
    }.each do |name, (answer, http_status, reason)|
```

A table of six Kit answers with the expected status and reason word: 429 twice, 503, a timeout, a 401 and a body that drifted. The `:unauthorized` marker is resolved inside the example, because the fixture path cannot be built inside the table.

```ruby
      it "gives error, never pass, for #{name}, after exactly one request, with only a status, a class and a reason in the evidence" do
        answer = { status: 401, body: kit_body("account_get.401").to_json } if answer == :unauthorized
        stub = stub_request(:get, KitOauthHelpers::TOTAL_URL)
        answer == :timeout ? stub.to_timeout : stub.to_return(**answer)

        result = run_check

        expect(result.status).to eq("error")
        expect(stub).to have_been_requested.once
        expect(result.evidence).to include("http_status" => http_status, "reason" => reason)
        expect(result.evidence.keys - %w[http_status error_class reason paths]).to eq([])
        expect(result.evidence.to_json).not_to include("API key is invalid")
      end
    end
```

One example per row. The result is an error after exactly one request, with the right status and reason, and only the keys `http_status`, `error_class`, `reason` and `paths`. The expression `keys - %w[...]` is the keys that are not in the allowed list, and it must be empty. Kit's message text must not appear.

```ruby
    it "gives error with reason not_connected when there is no connection, and sends nothing" do
      KitConnection.delete_all

      result = run_check

      expect(result).to have_attributes(status: "error", evidence: { "reason" => "not_connected", "error_class" => "Kit::NotConnected" })
      expect(kit_requests).not_to have_been_made
    end
```

No connection: an error with the exact evidence and no request.

```ruby
    it "gives error with reason connection_lost, and sends nothing, when the connection is lost" do
      KitConnection.update_all(status: "lost")

      result = run_check

      expect(result.status).to eq("error")
      expect(result.evidence).to include("reason" => "connection_lost", "error_class" => "Kit::ConnectionLost")
      expect(kit_requests).not_to have_been_made
    end
  end
```

A lost connection: an error, reason `connection_lost`, and no request. This is the new reason word in `Base#kit_failure`.

```ruby
  # AC-032, the whole chain through RunCheckJob and the incident recorder.
  describe "through RunCheckJob (M5, AC-032)" do
```

The whole chain through the job and the incident recorder.

```ruby
    it "fails twice with one open incident that names threshold 100 in its title and note, then closes it with cause pending after the tag lands" do
      connection = connect_with(98)
      row = add_row(connection, 100, created_ago: 0.seconds)
      stub_total(100)

      travel 11.minutes
      2.times { RunCheckJob.perform_now("milestone_correctness") }

      expect(CheckRun.where(check_id: "milestone_correctness").pluck(:status)).to eq(%w[fail fail])
      incident = Incident.open_now.sole
      expect(incident.check_id).to eq("milestone_correctness")
      expect(incident.title).to eq("Milestone 100 is not tagged")
      expect(incident.note).to include("milestone 100 was reached 11 minutes ago and has no tag yet")

      row.update!(tagged_at: Time.current)
      RunCheckJob.perform_now("milestone_correctness")

      expect(CheckRun.where(check_id: "milestone_correctness").order(:ran_at, :id).last.status).to eq("pass")
      expect(incident.reload).to have_attributes(cause: "pending")
      expect(incident.closed_at).to be_present
    end
```

M5: a row is created, 11 minutes pass (`travel 11.minutes` moves the frozen clock on), and the check runs twice. Both runs fail, and there is one open incident with the title "Milestone 100 is not tagged" and a note that says the milestone was reached 11 minutes ago. Then the row is tagged, the check runs again and passes, and the incident closes with cause `pending`.

```ruby
    it "names the threshold in the title and note of a missing row, too (Milestone 100 has no record)" do
      connect_with(98)
      stub_total(100)

      RunCheckJob.perform_now("milestone_correctness")

      incident = Incident.open_now.sole
      expect(incident.title).to eq("Milestone 100 has no record")
      expect(incident.note).to include("Kit reports 100 subscribers but milestone 100 was never recorded")
    end
  end
end
```

A missing row, too: the title is "Milestone 100 has no record" and the note says Kit reports 100 subscribers but the milestone was never recorded.

### src/spec/canary/checks/token_health_spec.rb
<!-- sha: ee2d2b279dc5 -->

Specs for the `token_health` check. The real `TokenManager` and the real `KitConnection` run; only Kit is faked, with WebMock and the real captured fixtures. Every token is a short fake string.

```ruby
require "rails_helper"
```

`require "rails_helper"` loads Rails and the spec setup.

```ruby
# Slice 4 Part B (CON-days-since-003 section 1.1 row token_health, CON-001 section 1.2 and section 7, QA-05 on the check
# side, CAP-002 review resolutions 10, 12 and 19). The check asks the token manager for a fresh token (it never forces a
# refresh), calls GET /v4/account with it, and judges what it finds. The real TokenManager and the real KitConnection
# run here; only Kit is stubbed, with WebMock and the real fixtures. Every token is a short fake string.
RSpec.describe Canary::Checks::TokenHealth do
  include_context "fake kit env"
```

The comment ties the examples to the contracts: the check asks for a fresh token and never forces a refresh, calls `GET /v4/account`, and judges what it finds. `include_context "fake kit env"` sets fake Kit credentials and WebMock.

```ruby
  let(:now) { Time.utc(2026, 12, 2, 10, 0, 0) }

  before { travel_to(now) }
```

`now` is a fixed time and `travel_to` freezes the clock at it for each example, so token expiry times (`now + 30.hours`) are exact.

```ruby
  EVIDENCE_KEYS = %w[http_status step status expires_at refreshed refresh_reuse_accepted_before refresh_reuse_accepted_after on_trial].freeze
```

`EVIDENCE_KEYS` lists the eight keys the evidence must have, as a frozen array made with `%w[...]` (a shortcut for an array of strings). The first example compares the real keys to it, so a key cannot appear or vanish unnoticed.

```ruby
  def run_check(**options) = described_class.new(timeout_s: 60, **options).call
```

`run_check` builds the check with a 60 second timeout and runs it with `.call`. `**options` lets an example pass a clock or a token source. The endless-method form `def name = expression` is Ruby 3's one-line method.

```ruby
  def account_stub(token: "access-old", **answer)
    answer = { status: 200, body: kit_body("account_get").to_json } if answer.empty?
    stub_request(:get, KitOauthHelpers::ACCOUNT_URL).with(headers: { "Authorization" => "Bearer #{token}" }).to_return(**answer)
  end
```

`account_stub` stubs `GET /v4/account`. It matches only a request with a given `Bearer` token, so an example can prove which token was sent. With no answer given it returns the real captured account body with status 200.

```ruby
  def refresh_answer(access: "access-new-1", refresh: "refresh-new-1") = oauth_response(kit_oauth_body("oauth_token.refresh", access: access, refresh: refresh))
  def probe_answer = oauth_response(kit_oauth_body("oauth_token.refresh_reused", access: "access-new-2", refresh: "refresh-new-2"))
```

Two builders for token-URL answers from the captured fixtures with fake tokens put in: `refresh_answer` is the refresh itself, and `probe_answer` is the second request that tests whether Kit accepts the same refresh token again.

```ruby
  def stored_run(after:, status: "pass", at: now - 1.hour)
    CheckRun.create!(check_id: "token_health", status: status, ran_at: at, evidence: { "refresh_reuse_accepted_after" => after })
  end
```

`stored_run` writes an earlier `CheckRun` row for `token_health`, with a chosen reuse flag, status and time. The check reads the newest such row to know what the flag was last time.

```ruby
  describe "a healthy token (T1, T2)" do
```

The healthy cases.

```ruby
    it "T1 makes one account call with the stored token and no token request when 30 hours are left, and passes with exactly the documented evidence" do
      make_connection(expires_at: now + 30.hours, refresh_reuse_accepted: true)
      stub = account_stub
      tokens = stub_token_url(refresh_answer)

      result = run_check

      expect(result.status).to eq("pass")
      expect(tokens).to be_empty
      expect(stub).to have_been_requested.once
      expect(result.evidence.keys).to match_array(EVIDENCE_KEYS)
      expect(result.evidence).to include(
        "http_status" => 200, "step" => "account", "status" => "active", "refreshed" => false, "on_trial" => true,
        "expires_at" => (now + 30.hours).iso8601, "refresh_reuse_accepted_before" => true, "refresh_reuse_accepted_after" => true
      )
      expect(result.evidence.to_json).not_to include("access-old", "refresh-old", "Parikshit", "owner@example.com")
    end
```

T1: with 30 hours left, there is no refresh, so there is exactly one account call with the stored token and no request to the token URL (`tokens` is the list of posts the stub received, and it must be empty). The evidence must have exactly the eight keys and the documented values, and its JSON must hold none of the tokens, the account name or the owner's email.

```ruby
    it "T2 refreshes and probes when 23 hours are left (two token requests with the same spent token), then calls the account with the NEW token" do
      make_connection(expires_at: now + 23.hours, refresh_reuse_accepted: true)
      tokens = stub_token_url(refresh_answer, probe_answer)
      stub = account_stub(token: "access-new-2") # the probe's 200 stored its own pair last
      old_token_call = account_stub(token: "access-old")

      result = run_check

      expect(tokens.map { |post| post["refresh_token"] }).to eq(%w[refresh-old refresh-old])
      expect(old_token_call).not_to have_been_requested
      expect(stub).to have_been_requested.once
      expect(result.status).to eq("pass")
      expect(result.evidence).to include("refreshed" => true, "expires_at" => (now + 172_799).iso8601, "refresh_reuse_accepted_after" => true)
    end
  end
```

T2: with 23 hours left the manager refreshes and then probes (two token requests, both carrying the same spent refresh token `refresh-old`). The account call must then use the newest access token, not the old one (`old_token_call` must not be requested). The evidence says `refreshed` is true and the expiry is the one Kit sent last, 172,799 seconds ahead (the probe's answer is the one stored last).

```ruby
  describe "the refresh-token reuse flag (T3, CON-001 section 1.2)" do
```

The group for the reuse flag, whether Kit accepts a second use of a refresh token.

```ruby
    def flag_after_run(stored:, probe:, previous: nil)
      make_connection(expires_at: now + 23.hours, refresh_reuse_accepted: stored)
      stored_run(after: previous) unless previous.nil?
      stub_token_url(refresh_answer, probe)
      account_stub(token: probe == probe_answer ? "access-new-2" : "access-new-1")
      run_check
    end
```

`flag_after_run(stored:, probe:, previous:)` is a helper that sets up a connection with a stored flag, an optional earlier run, the refresh answer and the probe answer, and then runs the check. The ternary on `probe == probe_answer` chooses which access token the account stub should expect.

```ruby
    it "T3 fails when the probe turns true into false, with both values in the evidence" do
      result = flag_after_run(stored: true, probe: invalid_grant_response)

      expect(result.status).to eq("fail")
      expect(result.evidence).to include("refresh_reuse_accepted_before" => true, "refresh_reuse_accepted_after" => false, "step" => "account")
    end
```

T3: the probe answers `invalid_grant`, so the flag goes from true to false. The check fails, and the evidence holds both values.

```ruby
    it "T3 turns the flag change into an incident whose note says it is probably Kit's change" do
      make_connection(expires_at: now + 23.hours, refresh_reuse_accepted: true)
      stub_token_url(refresh_answer, invalid_grant_response)
      account_stub(token: "access-new-1")

      RunCheckJob.perform_now("token_health")

      incident = Incident.open_now.sole
      expect(incident.title).to eq("Kit's refresh token rules changed")
      expect(incident.note).to include("probably Kit's change")
    end
```

The same change through `RunCheckJob.perform_now`, which records the run and opens an incident. `Incident.open_now.sole` is the one open incident. Its title is "Kit's refresh token rules changed" and its note says "probably Kit's change".

```ruby
    it "T3 passes when the probe keeps true, and when the flag goes from unknown (nil) to a value for the first time" do
      expect(flag_after_run(stored: true, probe: probe_answer).status).to eq("pass")

      KitConnection.delete_all
      first = flag_after_run(stored: nil, probe: probe_answer)
      expect(first.status).to eq("pass")
      expect(first.evidence).to include("refresh_reuse_accepted_before" => nil, "refresh_reuse_accepted_after" => true)
    end
```

No change is a pass. The second half deletes the connection and starts again with an unknown flag (`nil`): going from unknown to a value for the first time is not a change.

```ruby
    it "T3 fails when the stored flag is unchanged during this run but differs from what the previous run recorded (another caller refreshed in between)" do
      make_connection(expires_at: now + 30.hours, refresh_reuse_accepted: false)
      stored_run(after: true)
      account_stub

      result = run_check

      expect(result.status).to eq("fail")
      expect(result.evidence).to include("refresh_reuse_accepted_before" => true, "refresh_reuse_accepted_after" => false)
    end
```

The stored flag did not change during this run, but it differs from what the previous run recorded, because another caller refreshed in between. The check still fails: it compares against the last recorded value, not only its own start.

```ruby
    it "T3 passes when the flag equals what the previous run recorded, and ignores an earlier run that ended in error" do
      make_connection(expires_at: now + 30.hours, refresh_reuse_accepted: false)
      stored_run(after: false, at: now - 2.hours)
      stored_run(after: true, status: "error", at: now - 1.hour)
      account_stub

      expect(run_check.status).to eq("pass")
    end
  end
```

Two earlier runs exist: an old one with `false` and a newer one that ended in `error` with `true`. The error run must be ignored, so `false` equals the current flag and the check passes.

```ruby
  describe "a lost or missing connection (T4)" do
```

A group for dead or absent logins.

```ruby
    it "T4 fails with status lost and step refresh when Kit answers invalid_grant to the refresh, marks the row lost, and sends one request only" do
      connection = make_connection(expires_at: now + 23.hours)
      tokens = stub_token_url(invalid_grant_response)

      result = run_check

      expect(result.status).to eq("fail")
      expect(result.evidence).to include("status" => "lost", "step" => "refresh")
      expect(connection.reload.status).to eq("lost")
      expect(tokens.size).to eq(1)
      expect(result.evidence.to_json).not_to include("provided authorization grant", "refresh-old")
    end
```

T4: Kit answers `invalid_grant` to the refresh. The check fails with `status` lost and `step` refresh, the stored row is marked lost, and exactly one token request was sent. The evidence must not hold Kit's description or the old refresh token.

```ruby
    it "T4 fails again with no Kit request at all on the second run, because the row is lost already" do
      make_connection(status: "lost", expires_at: now + 23.hours)

      result = run_check

      expect(result.status).to eq("fail")
      expect(result.evidence).to include("status" => "lost", "step" => "refresh")
      expect(kit_requests).not_to have_been_made
    end
```

Second run on a row that is already lost: it fails the same way and sends no Kit request at all.

```ruby
    it "T4 gives error with reason not_connected, and sends nothing, when there is no connection" do
      result = run_check

      expect(result).to have_attributes(status: "error", evidence: { "reason" => "not_connected", "error_class" => "Kit::NotConnected" })
      expect(kit_requests).not_to have_been_made
    end
  end
```

No connection at all: an error (the check cannot judge), not a fail, with the exact evidence hash, and nothing sent.

```ruby
  describe "what Kit can answer (T5)" do
    before { make_connection(expires_at: now + 30.hours) }
```

A group for the other ways Kit can answer. A `before` stores a connection with 30 hours left.

```ruby
    it "T5 fails with http_status 401 and the step account, and keeps Kit's message out, when GET /v4/account answers the real 401 body" do
      account_stub(status: 401, body: kit_body("account_get.401").to_json)

      result = run_check

      expect(result.status).to eq("fail")
      expect(result.evidence).to include("http_status" => 401, "step" => "account")
      expect(result.evidence.to_json).not_to include("API key is invalid")
    end
```

A real 401 body from the account endpoint is a fail with `http_status` 401 and `step` account. The evidence must not contain Kit's message text.

```ruby
    it "T5 fails with step refresh when the token URL itself answers 401" do
      KitConnection.update_all(expires_at: now + 23.hours)
      stub_request(:post, KitOauthHelpers::TOKEN_URL).to_return(status: 401, body: "")

      result = run_check

      expect(result.status).to eq("fail")
      expect(result.evidence).to include("http_status" => 401, "step" => "refresh")
    end

    {
```

A 401 from the token URL itself is also a fail, but with `step` refresh. `update_all` changes the expiry without callbacks, to make a refresh due.

```ruby
      "429 without Retry-After" => [ { status: 429, body: "" }, "rate_limited", 429 ],
      "429 with Retry-After 30" => [ { status: 429, body: "", headers: { "Retry-After" => "30" } }, "rate_limited", 429 ],
      "503" => [ { status: 503, body: "" }, "unavailable", 503 ],
      "a timeout" => [ :timeout, "timeout", nil ]
    }.each do |name, (answer, reason, http_status)|
```

A table of four failures on the account call and the reason word each should produce: 429 with and without `Retry-After`, 503 and a timeout.

```ruby
      it "T5 gives error, never fail and never pass, for #{name} on the account call" do
        stub = stub_request(:get, KitOauthHelpers::ACCOUNT_URL)
        answer == :timeout ? stub.to_timeout : stub.to_return(**answer)

        result = run_check

        expect(result.status).to eq("error")
        expect(result.evidence).to include("reason" => reason, "http_status" => http_status, "step" => "account")
      end
    end
```

One generated example per row. All four are errors, never a fail and never a pass, because Kit being busy says nothing about the login. The evidence has the reason, the status (or `nil` for a timeout) and `step` account.

```ruby
    it "T5 gives error with the failing paths when the account body drifted (plan.on_trial renamed)" do
      account_stub(status: 200, body: drifted_account_body.to_json)

      result = run_check

      expect(result.status).to eq("error")
      expect(result.evidence).to include("reason" => "shape_drift")
      expect(result.evidence["paths"]).to include("/account/plan/on_trial")
    end
```

An account body whose `plan.on_trial` was renamed is a shape drift. The evidence holds the reason and the JSON path that failed, and no values.

```ruby
    it "T8 (AC-003 support) fails and opens one incident when the stored access token was revoked and the account call answers 401" do
      KitConnection.current.update!(access_token: "revoked")
      account_stub(token: "revoked", status: 401, body: kit_body("account_get.401").to_json)

      RunCheckJob.perform_now("token_health")

      incident = Incident.open_now.sole
      expect(incident.check_id).to eq("token_health")
      expect(incident.title).to eq("Kit refused the access token")
      expect([ incident.note, incident.evidence ].to_json).not_to include("revoked")
    end
  end
```

T8: the stored access token was revoked, so the account call answers 401. Running through `RunCheckJob` fails the check and opens exactly one incident titled "Kit refused the access token". Neither the note nor the evidence may contain the word `revoked`, which stands for the token.

```ruby
  describe "the time budget (T7)" do
```

The time budget group.

```ruby
    it "T7 gives error TimeBudget and makes no account request when too little of the timeout is left after the token step" do
      make_connection(expires_at: now + 30.hours)
      seconds = [ 0 ] # the fake clock; the token step moves it 50 s ahead, so 10 s of the 60 s are left
      clock = -> { Time.at(seconds.first).utc }
      slow_tokens = Object.new
      slow_tokens.define_singleton_method(:fresh_token) do
        seconds[0] = 50
        "access-old"
      end
      stub = account_stub

      result = described_class.new(timeout_s: 60, token_source: slow_tokens, clock: clock).call

      expect(result.status).to eq("error")
      expect(result.evidence["error_class"]).to eq("TimeBudget")
      expect(stub).not_to have_been_requested
    end
  end
```

T7: a fake clock array `seconds` and a fake token source whose `fresh_token` moves the clock 50 seconds ahead, so only 10 of the 60 seconds remain, which is less than one Kit call may take. The check must give an error named `TimeBudget` and must not make the account request. `Object.new` with `define_singleton_method` builds a one-off object with one method, and the lambda `clock` reads the array, so the example controls time without sleeping.

```ruby
  describe "privacy" do
```

The privacy group.

```ruby
    it "keeps every token, Kit's wording and the account name out of the stored evidence, the incident and the log" do
      make_connection(expires_at: now + 30.hours)
      account_stub(status: 401, body: { errors: [ "Kit-said-LEAKWORD owner@example.org token tok-fake-0001" ] }.to_json)

      log = captured_log { 2.times { RunCheckJob.perform_now("token_health") } }

      stored = [ CheckRun.pluck(:evidence), Incident.pluck(:title, :note, :evidence), log ].to_json
      expect(stored).not_to include("LEAKWORD", "owner@example.org", "tok-fake-0001", "access-old", "refresh-old", "Bearer")
      expect(Incident.open_now.count).to eq(1)
    end
  end
end
```

Kit answers 401 with a body containing a made-up word, an email and a token-like string. The job is run twice. Everything stored (evidence, incident title, note and evidence, and the whole log) must contain none of them, and the two runs must produce one open incident, not two.

### src/spec/config/queue_spec.rb
<!-- sha: c6819f751d1c -->

Specs for the development queue setup from SPEC section 5.4, and for the Puma plugin condition. See [Solid Queue](../02-rails.md#solid-queue-and-the-dev-queue-database).

```ruby
require "rails_helper"
require "open3"
require "json"

# SPEC section 5.4: Solid Queue runs inside Puma in development, on its own SQLite file, so jobs work under init.sh.
RSpec.describe "Development queue setup" do
  it "gives development its own queue database with the queue migrations path" do
    queue = ActiveRecord::Base.configurations.configs_for(env_name: "development", name: "queue")

    expect(queue).not_to be_nil
    expect(queue.database).to eq("storage/development_queue.sqlite3")
    expect(queue.migrations_paths).to eq("db/queue_migrate")
  end
```

Loads Rails, `open3` (to run a command and capture its output) and `json`. The first example asks Active Record for the development `queue` database settings: it must exist, with the right file name and migrations path.

```ruby
  it "uses the Solid Queue adapter and its queue database in development" do
    code = "puts({ adapter: Rails.application.config.active_job.queue_adapter, connects_to: Rails.application.config.solid_queue.connects_to }.to_json)"
    out, err, status = Open3.capture3({ "RAILS_ENV" => "development" }, "bin/rails", "runner", code, chdir: Rails.root.to_s)

    expect(status).to be_success, err
    settings = JSON.parse(out.lines.last)
    expect(settings["adapter"]).to eq("solid_queue")
    expect(settings["connects_to"]).to eq({ "database" => { "writing" => "queue" } })
  end
```

The second example starts a real `bin/rails runner` in development mode, because the spec itself runs in test mode and cannot see development settings. The runner prints the adapter and the `connects_to` setting as JSON. We check that they are `solid_queue` and the `queue` database. `capture3` gives the output, the error output and the exit status.

```ruby
  it "uses the :test adapter under test, so specs never run a real queue" do
    expect(Rails.application.config.active_job.queue_adapter).to eq(:test)
  end
```

Under test, the adapter is `:test`, so specs never run a real queue.

```ruby
  describe "config/puma.rb plugin condition" do
    # Records the DSL calls puma.rb makes, so we run the real file without starting Puma.
    let(:recorder_class) do
      Class.new do
        attr_reader :calls

        def initialize = @calls = []

        def method_missing(name, *args) = @calls << [ name, *args ]

        def respond_to_missing?(*) = true
      end
    end

    def plugins_for(env)
      saved = ENV.to_h.slice("RAILS_ENV", "SOLID_QUEUE_IN_PUMA")
      %w[RAILS_ENV SOLID_QUEUE_IN_PUMA].each { |key| ENV.delete(key) }
      env.each { |key, value| ENV[key] = value }
      recorder = recorder_class.new
      recorder.instance_eval(Rails.root.join("config/puma.rb").read, "config/puma.rb")
      recorder.calls.select { |name, *| name == :plugin }.map { |_, plugin| plugin }
    ensure
      %w[RAILS_ENV SOLID_QUEUE_IN_PUMA].each { |key| ENV.delete(key) }
      saved.each { |key, value| ENV[key] = value }
    end
```

`recorder_class` (a `let`, so it exists only inside these examples) builds a tiny class that records every method called on it. `method_missing` catches any call and stores it. We run the real `config/puma.rb` text through `instance_eval` on a recorder, so no Puma starts, and then look at which `plugin` calls were made. `plugins_for` sets `RAILS_ENV` and `SOLID_QUEUE_IN_PUMA` first, and in `ensure` puts the old values back, so one example cannot leak into the next.

```ruby
    it "loads the solid_queue plugin in development without any flag" do
      expect(plugins_for("RAILS_ENV" => "development")).to include(:solid_queue)
    end

    it "loads the solid_queue plugin when RAILS_ENV is not set at all (the Rails default is development)" do
      expect(plugins_for({})).to include(:solid_queue)
    end

    it "loads the solid_queue plugin in production when SOLID_QUEUE_IN_PUMA is set" do
      expect(plugins_for("RAILS_ENV" => "production", "SOLID_QUEUE_IN_PUMA" => "1")).to include(:solid_queue)
    end

    it "does not load it in production when the flag is anything but 1" do
      expect(plugins_for("RAILS_ENV" => "production", "SOLID_QUEUE_IN_PUMA" => "0")).not_to include(:solid_queue)
      expect(plugins_for("RAILS_ENV" => "production", "SOLID_QUEUE_IN_PUMA" => "")).not_to include(:solid_queue)
    end

    it "does not load it in production without the flag" do
      expect(plugins_for("RAILS_ENV" => "production")).not_to include(:solid_queue)
    end
  end
end
```

Five examples cover the condition: development without the flag loads the plugin; no `RAILS_ENV` at all (the Rails default) loads it; production with the flag set to `1` loads it; production with the flag set to `0` or to an empty string does not; production without the flag does not.

### src/spec/jobs/tag_milestone_job_spec.rb
<!-- sha: 8c9b6f47ed41 -->

Specs for `TagMilestoneJob`: how it finds or creates the tag, what it stores, the retry schedule for Kit's rate limits and outages (AC-032), the errors it must not retry, and what it keeps out of the log. Kit is WebMock only and every token is fake.

```ruby
require "rails_helper"
```

`require "rails_helper"` loads Rails and the spec setup.

```ruby
# Slice 3 (CAP-004), AC-032 first half, SPEC section 5.3: the job that tags the subscriber who reached a milestone.
# Kit is WebMock only. Every connection has 30 hours left, so fresh_token never refreshes and the token URL is never hit.
RSpec.describe TagMilestoneJob, type: :job do
  include_context "fake kit env"
```

`type: :job` gives the group Active Job's test helpers. `fake kit env` is a shared setup with a fake Kit client and WebMock switched on. The comment says every connection has 30 hours left, so `fresh_token` never refreshes and the token URL is never needed.

```ruby
  let(:now) { Time.utc(2026, 12, 2, 10, 0, 0) }
  let(:connection) { milestone_connection(baseline: 98) }
  # The clock moves first, so the connection's 30 hours are counted from the fake now.
  before { travel_to(now) }
  let!(:milestone) { Milestone.create!(kit_connection_id: connection.id, threshold: 100, kit_subscriber_id: MilestoneHelpers::SUBSCRIBER_ID) }
```

Three definitions. `now` is a fixed instant. `connection` is a stored connection with baseline 98. The `before { travel_to(now) }` is written before the `let!` on purpose, with a comment: `let!` runs its block before each example in the order written, so the clock must move first, otherwise the connection's 30 hours would be counted from the real clock and look expired against the fake `now`. `let!` (with a bang) builds the milestone row eagerly instead of on first use.

```ruby
  describe "tagging" do
```

A group for the normal flow.

```ruby
    it "J1 uses the tag that is already listed (no create) and stores tagged_at from Kit's answer" do
      stub_tags_list(tags_body([ "other", "milestone-reader" ]))
      create = stub_tag_create
      tag = stub_request(:post, tag_subscriber_url(tag_id: MilestoneHelpers::TAG_ID + 1)).to_return(status: 201, body: kit_body("tags_tag_subscriber").to_json)

      described_class.perform_now(milestone.id)

      expect(create).not_to have_been_requested
      expect(tag).to have_been_requested.once
      expect(milestone.reload.tagged_at).to eq(Time.iso8601(kit_body("tags_tag_subscriber").dig("subscriber", "tagged_at")))
    end
```

J1: the list already holds `milestone-reader` as its second tag, so the job must use that tag's id and must not call the create. The stubs are named (`create`, `tag`) so the example can check afterwards whether each was requested. The stored `tagged_at` must equal Kit's time parsed with `Time.iso8601`.

```ruby
    it "J2 creates the tag once, with the manifest name, when the real list holds only days-since-canary, then tags" do
      list = stub_tags_list(kit_body("tags_list"))
      create = stub_tag_create
      stub_tag_subscriber

      described_class.perform_now(milestone.id)

      expect(list).to have_been_requested.once
      expect(create.with(body: { "name" => "milestone-reader" }.to_json)).to have_been_requested.once
      expect(a_request(:post, tag_subscriber_url)).to have_been_made.once
      expect(milestone.reload.tagged_at).to eq(Time.utc(2026, 12, 2, 10, 0, 6))
    end
```

J2: the real captured list holds only `days-since-canary`, so the tag does not exist. The job must create it once, sending exactly `{"name":"milestone-reader"}` (`.with(body: ...)` narrows a stub to requests with that body), then tag. The stored time must be the fixed `10:00:06`.

```ruby
    it "matches the tag name without regard to case or outer spaces, and uses the lowest id when two match" do
      stub_tags_list(tags_body([ "other", " Milestone-Reader ", "milestone-reader" ]))
      lowest = stub_tag_subscriber(tag_id: MilestoneHelpers::TAG_ID + 1)

      described_class.perform_now(milestone.id)

      expect(lowest).to have_been_requested.once
      expect(a_request(:post, MilestoneHelpers::TAGS_URL)).not_to have_been_made
    end
```

The name match ignores case and outer spaces, and the lowest id wins. Of the two matching tags, the second (id `TAG_ID + 1`) is the lower id, so only that tagging URL is requested and nothing is created.

```ruby
    it "J3 carries on when the create answers 422 but a second list now has the tag (a parallel job made it)" do
      stub_tags_list(kit_body("tags_list"), tags_body([ "milestone-reader" ]))
      stub_request(:post, MilestoneHelpers::TAGS_URL).to_return(status: 422, body: kit_body("subscribers_create.422").to_json) # built, no real capture
      tag = stub_tag_subscriber

      described_class.perform_now(milestone.id)

      expect(tag).to have_been_requested.once
      expect(milestone.reload.tagged_at).to be_present
    end
```

J3: the list shows no tag, the create answers 422, but a second list now holds the tag (another job made it). `stub_tags_list` is given two bodies, answered in order. The job must carry on and tag. The comment says the 422 body is built, not a real capture.

```ruby
    it "J3 raises Unprocessable and tags nobody when the create answers 422 and the tag is still absent" do
      stub_tags_list(kit_body("tags_list"))
      stub_request(:post, MilestoneHelpers::TAGS_URL).to_return(status: 422, body: kit_body("subscribers_create.422").to_json)
      tag = stub_tag_subscriber

      expect { described_class.perform_now(milestone.id) }.to raise_error(Kit::Unprocessable)

      expect(tag).not_to have_been_requested
      expect(milestone.reload.tagged_at).to be_nil
    end
```

J3 again, other side: the 422 is real, because the tag is still absent from the second list, so the job raises `Kit::Unprocessable`, tags nobody and leaves `tagged_at` empty.

```ruby
    it "J4 raises TagListIncomplete and creates nothing when the first page says there is a next page and lacks the tag" do
      stub_tags_list(tags_body([ "other" ], has_next_page: true))
      create = stub_tag_create

      expect { described_class.perform_now(milestone.id) }.to raise_error(Milestones::Tagger::TagListIncomplete)

      expect(create).not_to have_been_requested
      expect(milestone.reload.tagged_at).to be_nil
    end
```

J4: the first page of tags says `has_next_page` and lacks our tag. Creating the tag could make a duplicate, so the job raises `TagListIncomplete` and never calls create.

```ruby
    it "stores the current time, and logs only a class name, when Kit's tagged_at is not an ISO 8601 time" do
      stub_tagging(tagged_at: "yesterday-ish")

      log = captured_log { described_class.perform_now(milestone.id) }

      expect(milestone.reload.tagged_at).to eq(now)
      expect(log).to include("Milestones::Tagger")
      expect(log).not_to include("yesterday-ish")
    end
  end
```

If Kit's `tagged_at` is not a time (`"yesterday-ish"`), the job stores the current time instead, and the log names the module `Milestones::Tagger` but never repeats Kit's value. `captured_log` collects everything written to the logger inside its block.

```ruby
  describe "idempotence" do
```

A group for repeated runs.

```ruby
    it "J5 makes no Kit call for a row that is already tagged, and returns quietly for a row that is gone" do
      milestone.update!(tagged_at: now - 1.hour)

      described_class.perform_now(milestone.id)
      described_class.perform_now(milestone.id + 1000)

      expect(kit_requests).not_to have_been_made
      expect(milestone.reload.tagged_at).to eq(now - 1.hour)
    end
  end
```

J5: a row that already has `tagged_at` is skipped with no Kit call and its time is unchanged, and a row id that does not exist returns quietly. That is what makes a hand re-run harmless.

```ruby
  # AC-032, first half: Kit answers the tag request with an error on every try. KitRetry makes one try and three
  # retries, so four requests in all. The queue is not drained by a block: each retry is read from the test adapter
  # (its time is in :at) and run by hand at that time, so the wait of every retry can be checked.
  describe "retries on a rate limit or an outage (J6)" do
    # The tag exists already, so the only call that can fail is the tag request.
    before { stub_tags_list(tags_body([ "milestone-reader" ])) }
```

AC-032, first half. The comment explains the method: Kit fails on every try, `KitRetry` makes one try and three retries, and the specs do not drain the queue with a block. Each retry is read from the test adapter, where its run time is stored in `:at`, and is executed by hand at that time, so the wait of every retry can be checked.

```ruby
    def enqueued = ActiveJob::Base.queue_adapter.enqueued_jobs
```

`enqueued` is a short name for the list of jobs in the test queue. The `before` above it stubs the tag list so only the tag request can fail.

```ruby
    # Try 1, then each retry in turn. Returns [waits in seconds, the error the last try raised].
    def run_all_tries
      described_class.perform_now(milestone.id)
      waits = []
      raised = nil
      3.times do
        entry = enqueued.last
        waits << (entry[:at] - Time.current.to_f).round
        travel_to(Time.at(entry[:at]).utc)
        begin
          ActiveJob::Base.execute(entry)
        rescue Kit::Error => e
          raised = e
        end
      end
      [ waits, raised ]
    end

    {
```

`run_all_tries` performs try 1, then three times reads the newest queued retry, records how many seconds from now it is due (`entry[:at]` is a Unix time, so `.round` gives whole seconds), moves the clock to that time with `travel_to`, and runs it with `ActiveJob::Base.execute`. A `begin ... rescue Kit::Error => e` keeps the last error. It returns the waits and the error, so the examples can compare both.

```ruby
      "429 with no Retry-After header" => [ { status: 429, body: "" }, [ 60, 60, 60 ], Kit::RateLimited ],
      "429 with Retry-After 30" => [ { status: 429, body: "", headers: { "Retry-After" => "30" } }, [ 30, 30, 30 ], Kit::RateLimited ],
      "503" => [ { status: 503, body: "" }, [ 5, 10, 20 ], Kit::Unavailable ],
      "a timeout" => [ :timeout, [ 5, 10, 20 ], Kit::Unavailable ]
    }.each do |name, (answer, expected_waits, error_class)|
```

A table of four failures with the waits expected: a 429 with no header waits 60 s each time (the client default), a 429 with `Retry-After: 30` waits 30 s, and a 503 or a timeout waits 5, 10 and 20 s. Each row is `[answer, waits, error class]`.

```ruby
      it "AC-032 (429/503): after #{name} on every try it sends 4 requests, waits #{expected_waits.join(', ')} s, raises #{error_class} and leaves tagged_at nil" do
        stub = stub_request(:post, tag_subscriber_url)
        answer == :timeout ? stub.to_timeout : stub.to_return(**answer)

        waits, raised = run_all_tries

        expect(a_request(:post, tag_subscriber_url)).to have_been_made.times(4)
        expect(waits).to eq(expected_waits)
        expect(raised).to be_a(error_class)
        expect(enqueued.size).to eq(3) # no fifth try is queued
        expect(milestone.reload.tagged_at).to be_nil
      end
    end
```

One example per row. It must send exactly 4 requests in all, wait the expected times, raise the right error after the last try, queue no fifth try (`enqueued.size` is 3, one retry per failed try but the last) and leave `tagged_at` empty.

```ruby
    it "recovers when the second try works: tagged_at is stored and no more retries are queued" do
      stub_request(:post, tag_subscriber_url).to_return({ status: 503, body: "" }, { status: 201, body: kit_body("tags_tag_subscriber").to_json })

      described_class.perform_now(milestone.id)
      travel_to(Time.at(enqueued.last[:at]).utc)
      ActiveJob::Base.execute(enqueued.last)

      expect(milestone.reload.tagged_at).to be_present
      expect(enqueued.size).to eq(1)
    end
  end
```

Recovery: the first try answers 503 and the second 201. After the retry runs, `tagged_at` is stored and no further retry is queued.

```ruby
  describe "errors that waiting cannot fix (J7)" do
```

A group for errors that must not be retried.

```ruby
    it "tries exactly once, queues no retry and raises, for Unauthorized, ConnectionLost, NotConnected and ShapeDrift" do
      stub_tags_list(tags_body([ "milestone-reader" ]))
      drift = kit_body("tags_tag_subscriber").deep_dup.tap { |b| b["subscriber"]["id"] = "not-an-int" }
      answers = {
        Kit::Unauthorized => -> { stub_request(:post, tag_subscriber_url).to_return(status: 401, body: kit_body("account_get.401").to_json) },
        Kit::ShapeDrift => -> { stub_request(:post, tag_subscriber_url).to_return(status: 201, body: drift.to_json) },
        Kit::ConnectionLost => -> { connection.update!(status: "lost") },
        Kit::NotConnected => -> { connection.destroy }
      }

      answers.each do |error_class, arrange|
        arrange.call
        expect { described_class.perform_now(milestone.id) }.to raise_error(error_class)
        expect(ActiveJob::Base.queue_adapter.enqueued_jobs).to be_empty, error_class.name
        connection.update!(status: "active") if error_class == Kit::ConnectionLost
      end
      expect(a_request(:post, tag_subscriber_url)).to have_been_made.times(2) # the first two only; the last two never reached Kit
    end
```

J7: for each of four errors, the job raises at once and queues nothing. Each error is arranged by a small lambda, `-> { ... }`: a 401, a body of the wrong shape (the subscriber id as text), a lost connection and no connection at all. `answers.each do |error_class, arrange|` loops over the hash. At the end only two requests were sent to Kit, because the last two errors fail before any call.

```ruby
    it "J8 keeps the token and Kit's text out of the whole log, whichever way a run ends" do
      stub_tags_list(tags_body([ "milestone-reader" ]))
      stub_request(:post, tag_subscriber_url).to_return(status: 422, body: { errors: [ "Kit-said-LEAKWORD owner@example.org" ] }.to_json)

      log = captured_log do
        expect { described_class.perform_now(milestone.id) }.to raise_error(Kit::Unprocessable)
      end

      expect(log).not_to include("access-old", "LEAKWORD", "owner@example.org", "Bearer")
    end
  end
```

J8: Kit answers 422 with text that includes a made-up word and an email. The job raises, and the whole log must contain neither the token, `Bearer`, the word nor the email. This is why the job re-raises Kit errors with a fixed message. That re-raise now lives in `KitRetry`, which this job includes.

```ruby
  # Review I2: a burst (100, 1000, 1337) queues three of these jobs, and Solid Queue runs three worker threads. The jobs
  # must not run side by side, or each could list no tag and create it. The test adapter does not enforce the limit, so
  # the settings are asserted here and the one-create rule is asserted on jobs run one after the other.
  describe "one tag creation across a burst (I2)" do
    it "runs one at a time, under one shared key, so a parallel create cannot happen" do
      expect(described_class.concurrency_limit).to eq(1)
      expect(described_class.concurrency_key.call(milestone.id)).to eq("kit_milestone_tag")
      expect(described_class.concurrency_key.call(milestone.id + 1)).to eq("kit_milestone_tag")
    end

    it "asks Kit to create the tag at most once across the three jobs of a burst" do
      rows = [ 1000, 1337 ].map { |t| Milestone.create!(kit_connection_id: connection.id, threshold: t, kit_subscriber_id: MilestoneHelpers::SUBSCRIBER_ID) } << milestone
      empty = tags_body([])
      stub_request(:get, MilestoneHelpers::TAGS_URL).to_return({ status: 200, body: empty.to_json }, { status: 200, body: tags_body([ "milestone-reader" ]).to_json })
      create = stub_tag_create
      stub_tag_subscriber

      rows.each { |row| described_class.perform_now(row.id) }

      expect(create).to have_been_requested.once
      expect(rows.map { |row| row.reload.tagged_at }).to all(be_present)
    end
  end

  it "does not defer its enqueue to after a transaction commit, like the other jobs" do
    expect(described_class.enqueue_after_transaction_commit).to be(false)
  end
end
```

The job must have `enqueue_after_transaction_commit` set to `false`, like the other jobs, so it is queued at once.

The new `describe` block answers a review finding: three jobs of one burst must not each create the tag. The first example reads the job class. `concurrency_limit` is what `limits_concurrency to: 1` stored, and `concurrency_key` is the lambda, which is called with two different row ids and must answer the same text both times. The test queue adapter ignores these settings, so reading them is the only way to check them here. In the second example `rows` is three milestones (the one made at the top, plus 1000 and 1337; `<<` adds the third to the array). Kit's tag list is stubbed with two answers in a row: first no tags, then one tag called `milestone-reader`. The three jobs are run one after the other with `perform_now`. The first finds no tag and creates it. The other two list again, find it, and do not create. `have_been_requested.once` proves the create was sent one time, and `all(be_present)` that every row got its `tagged_at`.

### src/spec/lib/kit/client_spec.rb
<!-- sha: f27cc0517117 -->

The spec for `Kit::Client#account`. It covers every row of the CON-001 section 2.1 error table that the account call can meet (invariants I-03 and I-04). It uses WebMock to stub the network, with response bodies taken from the real captures. See [WebMock](../02-rails.md#rspec).

```ruby
require "rails_helper"
```

Loads Rails. The comment says what the spec checks. `let` defines a value that is built when first used: a fake token that only exists in specs, a client built from it, and the URL.

```ruby
# CON-001 section 1.1 (the request) and section 2.1 (the error mapping), for the one method Slice 0 needs.
RSpec.describe Kit::Client do
  let(:token) { "tok_SPEC_ONLY_not_a_real_token" }
  let(:client) { described_class.new(access_token: token) }
  let(:url) { "https://api.kit.com/v4/account" }
```

The examples for `Kit::Client`, as before.

```ruby
  describe "#account" do
    it "sends GET /v4/account with the Bearer token and returns the real body" do
      stub = stub_request(:get, url)
        .with(headers: { "Authorization" => "Bearer #{token}", "Accept" => "application/json" })
        .to_return(status: 200, body: kit_body("account_get").to_json, headers: { "Content-Type" => "application/json" })

      account = client.account

      expect(stub).to have_been_requested.once
      expect(account.dig("account", "id")).to eq(kit_body("account_get").dig("account", "id"))
      expect(client.last_status).to eq(200)
    end
```

`describe "#account"` groups the examples for that method. This first example stubs `GET /v4/account` and demands that the request has the Bearer header and `Accept` header. It returns the real `account_get` body and checks that the client gives back the real account id, that the request happened exactly once, and that `last_status` is 200.

```ruby
    it "logs every call through Kit::Timing: method, path, status, duration, and no token" do
      log = StringIO.new
      logged_client = described_class.new(access_token: token, logger: Logger.new(log))
      stub_request(:get, url).to_return(status: 200, body: kit_body("account_get").to_json)

      logged_client.account

      expect(log.string).to include("kit GET /v4/account status=200")
      expect(log.string).to match(/duration_ms=\d+(\.\d+)?/)
      expect(log.string).not_to include(token)
      expect(log.string).not_to include("Authorization")
    end
```

Builds a client with its own logger, makes a call, and reads the log back. The line must say `kit GET /v4/account status=200`, have a `duration_ms=` number, and contain neither the token nor `Authorization`. This proves the client really has `Kit::Timing` in its chain: take `f.use Kit::Timing` out of `client.rb` and the example fails.

```ruby
    it "raises Kit::Unavailable for any other Faraday failure, such as an SSL error" do
      stub_request(:get, url).to_raise(Faraday::SSLError.new("certificate verify failed"))
      expect { client.account }.to raise_error(Kit::Unavailable, /SSLError/)
    end
```

A `Faraday::SSLError` (a bad certificate) is not a timeout or a refused connection, but it still raises `Unavailable`, with the error class in the message.

```ruby
    it "never puts the token in an error message, for any failure" do
      cases = {
        401 => { body: { errors: [ "bad" ] }.to_json }, 403 => { body: "{}" }, 422 => { body: { errors: [ "x" ] }.to_json },
        429 => { body: "" }, 500 => { body: "" }, 200 => { body: "<html>" }
      }
      cases.each do |status, response|
        stub_request(:get, url).to_return(status: status, **response)
        expect { client.account }.to raise_error(Kit::Error) { |e| expect(e.message).not_to include(token) }
      end
      stub_request(:get, url).to_raise(Faraday::SSLError.new("boom"))
      expect { client.account }.to raise_error(Kit::Error) { |e| expect(e.message).not_to include(token) }
    end
```

Runs the call against a 401, 403, 422, 429, 500, a 200 with an HTML body and an SSL error. Each raises a `Kit::Error`, and none of the messages contains the token.

```ruby
    it "clamps retry_after to 1..3600 seconds" do
      { "0" => 1, "-5" => 1, "99999" => 3600, "30" => 30 }.each do |header, expected|
        stub_request(:get, url).to_return(status: 429, body: "", headers: { "Retry-After" => header })
        expect { client.account }.to raise_error(Kit::RateLimited) { |e| expect(e.retry_after).to eq(expected) }
      end
    end
```

A `Retry-After` of 0 or -5 becomes 1, 99999 becomes 3600, and 30 stays 30.

```ruby
    it "uses an open timeout of 5 s and a read timeout of 10 s" do
      expect(client.connection.options.open_timeout).to eq(5)
      expect(client.connection.options.read_timeout).to eq(10)
    end
```

Checks the timeouts on the real Faraday connection: 5 seconds to connect, 10 seconds to read.

```ruby
    it "raises Kit::Unauthorized on 401 with Kit's message" do
      stub_request(:get, url).to_return(status: 401, body: kit_body("account_get.401").to_json)
      expect { client.account }.to raise_error(Kit::Unauthorized, /The API key is invalid/) { |e| expect(e.status).to eq(401) }
    end
```

A 401 with the real error body raises `Kit::Unauthorized`, with Kit's message and status 401.

```ruby
    it "raises Kit::Unprocessable on 422 with the messages joined by '; '" do
      stub_request(:get, url).to_return(status: 422, body: { errors: [ "one", "two" ] }.to_json)
      expect { client.account }.to raise_error(Kit::Unprocessable, "one; two")
    end
```

A 422 raises `Kit::Unprocessable`, and the two messages are joined with a semicolon.

```ruby
    it "raises Kit::RateLimited on 429 with retry_after from the header" do
      stub_request(:get, url).to_return(status: 429, body: "", headers: { "Retry-After" => "17" })
      expect { client.account }.to raise_error(Kit::RateLimited) { |e| expect(e.retry_after).to eq(17) }
    end
```

A 429 with `Retry-After: 17` gives a `RateLimited` error that says to wait 17 seconds.

```ruby
    it "uses 60 s as retry_after on 429 without the header (status only, body never read)" do
      stub_request(:get, url).to_return(status: 429, body: "<html>not json</html>")
      expect { client.account }.to raise_error(Kit::RateLimited) { |e| expect(e.retry_after).to eq(60) }
    end
```

A 429 with no header and an HTML body gives 60. This also proves the client never reads a 429 body.

```ruby
    it "raises Kit::Unavailable on 5xx" do
      [ 500, 502, 503 ].each do |status|
        stub_request(:get, url).to_return(status: status, body: "")
        expect { client.account }.to raise_error(Kit::Unavailable, /#{status}/)
      end
    end
```

A 500, 502 and 503 each raise `Unavailable`.

```ruby
    it "raises Kit::Unavailable on an open timeout and on a read timeout" do
      [ Net::OpenTimeout, Net::ReadTimeout ].each do |timeout|
        stub_request(:get, url).to_raise(timeout)
        expect { client.account }.to raise_error(Kit::Unavailable) { |e| expect(e.kind).to eq(:timeout), timeout.name }
      end
    end
```

Both an open timeout and a read timeout raise `Unavailable`.

```ruby
    it "raises Kit::Unavailable when the connection fails" do
      stub_request(:get, url).to_raise(Faraday::ConnectionFailed.new("refused"))
      expect { client.account }.to raise_error(Kit::Unavailable) { |e| expect(e.kind).to eq(:no_answer) }
    end
```

A refused connection raises `Unavailable` too.

```ruby
    it "raises plain Kit::Error for a status the contract does not list (403, 404), never ShapeDrift" do
      stub_request(:get, url).to_return(status: 403, body: { errors: [ "forbidden" ] }.to_json)
      expect { client.account }.to raise_error(Kit::Error) { |e|
        expect(e.class).to eq(Kit::Error)
        expect(e.status).to eq(403)
        expect(e.message).to include("403")
      }
    end
```

A 403 is not in the contract, so it raises the plain parent `Kit::Error` with its status, and never `ShapeDrift`. The check `e.class` equals `Kit::Error` makes sure it is not a subclass.

```ruby
    it "raises Kit::ShapeDrift with the failing paths when a 200 body misses a listed field" do
      drifted = kit_body("account_get").deep_dup
      drifted["account"].delete("plan_type")
      stub_request(:get, url).to_return(status: 200, body: drifted.to_json)

      expect { client.account }.to raise_error(Kit::ShapeDrift) { |e|
        expect(e.paths).to include("/account")
        expect(e.message).to include("/account")
      }
    end
```

Takes the real body, deletes `plan_type` from it, and returns it with a 200. The client must raise `ShapeDrift` and name `/account` as the path that failed. `deep_dup` copies the hash so the original is not changed.

```ruby
    it "raises Kit::ShapeDrift when the 200 body is not JSON" do
      stub_request(:get, url).to_return(status: 200, body: "<html>maintenance</html>")
      expect { client.account }.to raise_error(Kit::ShapeDrift)
    end
```

An HTML page with a 200 is also drift.

```ruby
    it "accepts new fields Kit adds (schemas are lower bounds)" do
      richer = kit_body("account_get").deep_dup
      richer["account"]["brand_new_field"] = 1
      stub_request(:get, url).to_return(status: 200, body: richer.to_json)
      expect { client.account }.not_to raise_error
    end
  end
```

Adds a field Kit never sent. This must not raise: schemas are lower bounds, so only a missing or retyped field is drift.

Slice 4 change: Slice 4 adds the five new client methods: the method, path and query each sends, parsing with its schema and the error classes.

Review fix 11 change: the timeout examples also assert `kind`: `:timeout` for an open or read timeout and `:no_answer` for a refused connection.

```ruby
  # Slice 4 (CAP-005): the methods the canary checks call. Each one sends the request of CON-001 section 1.1,
  # parses through its schema, and maps every row of section 2.1 to its error class.
  describe "canary methods" do
    let(:json) { { "Content-Type" => "application/json" } }
    let(:endpoint_list_body) { kit_body("webhook_endpoints_create").fetch("webhook_endpoint").slice("id", "url", "events", "status") }
```

A group for the five methods the canary checks call (Slice 4). `json` is a JSON content-type header. `endpoint_list_body` takes the real create-endpoint fixture and keeps only the four fields a list entry has, because the real list capture was empty.

```ruby
    # name => [http method, request url, call, fixture name, error-free call result check]
    let(:specs) do
      {
        subscriber_total: [ :get, "https://api.kit.com/v4/subscribers?include_total_count=true&per_page=1", -> { client.subscriber_total }, "subscribers_list.total_count" ],
        subscribers: [ :get, "https://api.kit.com/v4/subscribers", -> { client.subscribers }, "subscribers_list" ],
        tags: [ :get, "https://api.kit.com/v4/tags", -> { client.tags }, "tags_list" ],
        webhook_endpoints: [ :get, "https://api.kit.com/v4/webhook_endpoints", -> { client.webhook_endpoints }, "webhook_endpoints_list" ],
        create_subscriber: [ :post, "https://api.kit.com/v4/subscribers", -> { client.create_subscriber(email: "x@example.com", first_name: "Canary") }, "subscribers_create" ]
      }
    end
```

The table of endpoints the `Client` examples loop over.

```ruby
    it "sends each request with the Bearer token and returns the parsed real body" do
      specs.each do |name, (verb, url, call, fixture)|
        status = verb == :post ? 201 : 200
        stub = stub_request(verb, url).with(headers: { "Authorization" => "Bearer #{token}" })
          .to_return(status: status, body: kit_body(fixture).to_json, headers: json)

        result = call.call

        expect(stub).to have_been_requested.once, "#{name} did not send #{verb} #{url}"
        expect(client.last_status).to eq(status)
        expect(result).to be_a(name == :subscriber_total ? Integer : Hash)
        WebMock.reset!
      end
    end
```

For each entry of the `specs` table (method name, verb, URL, the call and its fixture) it stubs the request so it only matches with the Bearer token, answering 201 for a POST and 200 otherwise with the real fixture. It calls the method, then checks the stub was requested once (the message names the method if not), `last_status` equals the status, and the result is an Integer for `subscriber_total` and a Hash for the others. `WebMock.reset!` clears the stubs between rows.

```ruby
    it "returns pagination.total_count from subscriber_total" do
      stub_request(:get, "https://api.kit.com/v4/subscribers?include_total_count=true&per_page=1")
        .to_return(status: 200, body: kit_body("subscribers_list.total_count").to_json)

      expect(client.subscriber_total).to eq(kit_body("subscribers_list.total_count").dig("pagination", "total_count"))
    end
```

Stubs the subscribers URL with `include_total_count=true&per_page=1` and the total-count fixture. `subscriber_total` must equal the fixture's `pagination.total_count`, so it asks for the count with one row and reads that field.

```ruby
    it "sends the after cursor from subscribers(after:)" do
      stub = stub_request(:get, "https://api.kit.com/v4/subscribers").with(query: { "after" => "NDQxMjIwNjEwMw==" })
        .to_return(status: 200, body: kit_body("subscribers_list").to_json)

      client.subscribers(after: "NDQxMjIwNjEwMw==")

      expect(stub).to have_been_requested.once
    end
```

Stubs the subscribers URL only for the query `after=<cursor>`. Calling `subscribers(after: cursor)` must hit that stub exactly once, proving the cursor is sent as the `after` query parameter.

```ruby
    it "sends the JSON body of create_subscriber and returns the subscriber" do
      stub = stub_request(:post, "https://api.kit.com/v4/subscribers")
        .with(body: { "email_address" => "x@example.com", "first_name" => "Canary" }.to_json, headers: { "Content-Type" => "application/json" })
        .to_return(status: 201, body: kit_body("subscribers_create").to_json)

      result = client.create_subscriber(email: "x@example.com", first_name: "Canary")

      expect(stub).to have_been_requested.once
      expect(result.dig("subscriber", "id")).to eq(kit_body("subscribers_create").dig("subscriber", "id"))
    end
```

Stubs a POST to the subscribers URL that only matches a JSON body of the email address and first name and a JSON content type. The call must hit the stub once and the result's subscriber id must equal the fixture's, so both the request body and the parsing are checked.

```ruby
    it "returns the endpoints of webhook_endpoints when the list holds one" do
      body = { "webhook_endpoints" => [ endpoint_list_body ], "pagination" => { "has_next_page" => false } }
      stub_request(:get, "https://api.kit.com/v4/webhook_endpoints").to_return(status: 200, body: body.to_json)

      expect(client.webhook_endpoints["webhook_endpoints"].first).to include("id" => 6030, "status" => "active")
    end
```

Builds a list body with one endpoint and no next page, stubs the endpoints URL, and checks the first entry is endpoint 6030 and `active`.

```ruby
    it "raises ShapeDrift with the missing key in the path when a listed field goes (every method)" do
      drifts = {
        subscriber_total: ->(b) { b["pagination"].delete("total_count") },
        subscribers: ->(b) { b.delete("pagination") },
        tags: ->(b) { b["tags"].first.delete("name") },
        webhook_endpoints: ->(b) { b["webhook_endpoints"] = [ { "id" => 1, "url" => "u", "events" => [] } ] },
        create_subscriber: ->(b) { b["subscriber"].delete("state") }
      }
      specs.each do |name, (verb, url, call, fixture)|
        body = kit_body(fixture).deep_dup
        drifts.fetch(name).call(body)
        stub_request(verb, url).to_return(status: verb == :post ? 201 : 200, body: body.to_json)

        expect { call.call }.to raise_error(Kit::ShapeDrift) { |e| expect(e.paths).not_to be_empty }
        WebMock.reset!
      end
    end
```

A table `drifts` says, for each method, what to remove from a copy of its real fixture: the total count, the whole pagination object, a tag's name, a webhook endpoint's status and a subscriber's state. For each method it deep-copies the fixture, applies the change, stubs the answer and expects `Kit::ShapeDrift` whose `paths` list is not empty, so a missing field is named and not ignored.

```ruby
    it "maps every CON-001 section 2.1 row on every new method" do
      specs.each do |name, (verb, url, call, _fixture)|
        stub_request(verb, url).to_return(status: 401, body: kit_body("account_get.401").to_json)
        expect { call.call }.to raise_error(Kit::Unauthorized, /invalid/), "#{name} 401"

        stub_request(verb, url).to_return(status: 422, body: kit_body("subscribers_create.422").to_json)
        expect { call.call }.to raise_error(Kit::Unprocessable, /Email address can't be blank; Email address is invalid/), "#{name} 422"

        stub_request(verb, url).to_return(status: 429, body: "<html>", headers: { "Retry-After" => "17" })
        expect { call.call }.to raise_error(Kit::RateLimited) { |e| expect(e.retry_after).to eq(17) }

        stub_request(verb, url).to_return(status: 429, body: "")
        expect { call.call }.to raise_error(Kit::RateLimited) { |e| expect(e.retry_after).to eq(60) }

        stub_request(verb, url).to_return(status: 503, body: "")
        expect { call.call }.to raise_error(Kit::Unavailable, /503/), "#{name} 503"

        stub_request(verb, url).to_raise(Faraday::TimeoutError)
        expect { call.call }.to raise_error(Kit::Unavailable), "#{name} timeout"

        stub_request(verb, url).to_raise(Faraday::ConnectionFailed.new("refused"))
        expect { call.call }.to raise_error(Kit::Unavailable), "#{name} refused"

        stub_request(verb, url).to_return(status: 200, body: "<html>maintenance</html>")
        expect { call.call }.to raise_error(Kit::ShapeDrift) { |e| expect(e.paths).to eq([ "" ]) }
        WebMock.reset!
      end
    end
```

For each method, in turn: a 401 gives `Unauthorized` with Kit's text; a 422 gives `Unprocessable` with both of Kit's messages joined; a 429 with `Retry-After: 17` gives `RateLimited` with 17; a 429 without the header gives 60; a 503 gives `Unavailable` mentioning 503; a timeout and a refused connection give `Unavailable`; a 200 with an HTML body gives `ShapeDrift` whose only path is the empty string. The message after each `expect` names the method and case if it fails.

```ruby
    it "counts every call in Kit::RateCounter, so rate_budget has something to read" do
      store = ActiveSupport::Cache::MemoryStore.new
      allow(Rails).to receive(:cache).and_return(store)
      freeze_time do
        stub_request(:get, "https://api.kit.com/v4/tags").to_return(status: 200, body: kit_body("tags_list").to_json)

        3.times { client.tags }

        expect(Kit::RateCounter.counts_for_last_hour.values.sum).to eq(3)
      end
    end
  end
```

Swaps `Rails.cache` for a memory store and freezes time. After three `tags` calls to a stubbed URL the counter's total for the last hour must be 3.

The `#create_webhook_endpoint (D-19)` group, placed just before the `Kit::NotConnected` group. Its comment says why it is careful: the answer holds a signing secret, so no error may repeat it. The group shares three `let`s: the Kit URL, our target URL, and `created`, the real captured create body with its redacted secret swapped for the fake text `whsec_SPEC_ONLY_secret` (`deep_dup` copies the nested hashes first so the shared fixture stays unchanged, and `tap` hands the copy to the block and returns it).

```ruby
  # D-19: create a webhook endpoint through the OAuth connection. The request body is the captured one (url, events);
  # the 201 is inferred in the fixture (DIS-days-since-005). The body carries the signing secret, so no error may repeat it.
  describe "#create_webhook_endpoint (D-19)" do
    let(:endpoint_url) { "https://api.kit.com/v4/webhook_endpoints" }
    let(:target) { "https://rails.pprasai.io/webhooks/kit" }
    let(:created) { kit_body("webhook_endpoints_create").deep_dup.tap { |b| b["webhook_endpoint"]["secret"] = "whsec_SPEC_ONLY_secret" } }

```

The first example stubs `POST /v4/webhook_endpoints` and demands the exact body (`url` and a one-item `events` list, the captured request shape), the Bearer header and the JSON content type. It then checks the returned id 6030 and the secret. `have_been_requested.once` proves one call was made.

```ruby
    it "sends POST /v4/webhook_endpoints with the captured request shape and returns the validated body" do
      stub = stub_request(:post, endpoint_url)
        .with(body: { "url" => target, "events" => [ "subscriber.created" ] }.to_json, headers: { "Authorization" => "Bearer #{token}", "Content-Type" => "application/json" })
        .to_return(status: 201, body: created.to_json)

      body = client.create_webhook_endpoint(target_url: target, event_name: "subscriber.created")

      expect(stub).to have_been_requested.once
      expect(body.dig("webhook_endpoint", "id")).to eq(6030)
      expect(body.dig("webhook_endpoint", "secret")).to eq("whsec_SPEC_ONLY_secret")
    end

    it "raises Kit::Unprocessable with Kit's message on the captured 422" do
      stub_request(:post, endpoint_url).to_return(status: 422, body: kit_body("webhook_endpoints_create.422").to_json)

      expect { client.create_webhook_endpoint(target_url: target, event_name: "subscriber.created") }
        .to raise_error(Kit::Unprocessable, /events must include/)
    end
```

Two error cells. The real captured 422 (`events must include at least one event type`) becomes `Kit::Unprocessable` carrying that text. A 401 becomes `Kit::Unauthorized` and a 503 becomes `Kit::Unavailable`. They prove the new method uses the shared `ErrorMapping`.

```ruby

    it "raises Kit::Unauthorized on 401 and Kit::Unavailable on 503" do
      stub_request(:post, endpoint_url).to_return(status: 401, body: kit_body("account_get.401").to_json)
      expect { client.create_webhook_endpoint(target_url: target, event_name: "subscriber.created") }.to raise_error(Kit::Unauthorized)
      stub_request(:post, endpoint_url).to_return(status: 503, body: "")
      expect { client.create_webhook_endpoint(target_url: target, event_name: "subscriber.created") }.to raise_error(Kit::Unavailable)
    end

    it "raises Kit::ShapeDrift naming the path, and the error text never holds the secret value" do
      drifted = created.deep_dup.tap { |b| b["webhook_endpoint"]["id"] = "6030" }
      stub_request(:post, endpoint_url).to_return(status: 201, body: drifted.to_json)

      expect { client.create_webhook_endpoint(target_url: target, event_name: "subscriber.created") }.to raise_error(Kit::ShapeDrift) { |e|
        expect(e.paths).to include("/webhook_endpoint/id")
        expect(e.message).not_to include("whsec_SPEC_ONLY_secret")
        expect(e.detail.to_s).not_to include("whsec_SPEC_ONLY_secret") if e.respond_to?(:detail)
      }
```

The drift example turns the id into the text `"6030"`, and the schema wants an integer, so `Kit::ShapeDrift` is raised. The example checks that the failing path `/webhook_endpoint/id` is named and that neither the message nor the detail holds the secret. If someone removes `secret: true` from the client, the schema error would quote values and this example would fail.

```ruby

    it "does not write the secret to the call log" do
      log = StringIO.new
      logged = described_class.new(access_token: token, logger: Logger.new(log))
      stub_request(:post, endpoint_url).to_return(status: 201, body: created.to_json)

      logged.create_webhook_endpoint(target_url: target, event_name: "subscriber.created")

      expect(log.string).to include("kit POST /v4/webhook_endpoints status=201")
      expect(log.string).not_to include("whsec_SPEC_ONLY_secret")
    end
```

The last example builds a client with its own `Logger` writing to a `StringIO`, makes the create call and reads the log back. It must show the timing line `kit POST /v4/webhook_endpoints status=201` and must not contain the secret.

```ruby
  describe "Kit::NotConnected" do
    it "is a Kit::Error, so a check can rescue every Kit failure in one line" do
      expect(Kit::NotConnected.ancestors).to include(Kit::Error)
    end
  end
end
```

One example: `Kit::NotConnected` has `Kit::Error` among its ancestors, so one `rescue Kit::Error` catches every Kit failure.

```ruby
# CON-001 section 2.1 on the token URL (I-04): the same mapping as Kit::Client, plus invalid_grant. The 401 bodies on
# the token URL are built here, because no real capture of one exists (sprint review, resolution 5).
RSpec.describe Kit::OAuth do
  include_context "fake kit env"
```

The same status rules, run against `Kit::OAuth`. `url` is the token URL. `log` is a string buffer that the `oauth` object logs into. `calls` is a table of the three token calls (exchange, refresh, probe) as lambdas, so each example loops over all three and none can be forgotten.

```ruby
  let(:url) { KitOauthHelpers::TOKEN_URL }
  let(:log) { StringIO.new }
  let(:oauth) { described_class.new(logger: Logger.new(log)) }
  let(:calls) do
    {
      exchange_code: -> { oauth.exchange_code(code: "abc-code-123") },
      refresh: -> { oauth.refresh(refresh_token: "refresh-old") },
      refresh_again: -> { oauth.refresh_again(refresh_token: "refresh-old") }
    }
  end
```

Shared setup: the token URL, a log to read, the OAuth object, and a table of the three calls so each example can run against all of them.

```ruby
  it "raises Kit::InvalidGrant with Kit's description as the message on every call, from the real 400 fixture" do
    stub_request(:post, url).to_return(invalid_grant_response)
    description = kit_body("oauth_token.invalid_grant").fetch("error_description")

    calls.each_value { |call| expect { call.call }.to raise_error(Kit::InvalidGrant, description) { |e| expect(e.status).to eq(400) } }
  end
```

Stubs a 400 with the real `invalid_grant` capture and reads Kit's `error_description` from the fixture. For all three calls the raised `Kit::InvalidGrant` must carry exactly that description as its message and status 400.

```ruby
  it "raises a plain Kit::Error, with no body text, for a 400 that is not invalid_grant" do
    bodies = {
      "Kit error shape (built, no real capture)" => { errors: [ "planted-body-text" ] }.to_json,
      "another OAuth error (built, no real capture)" => { error: "invalid_client", error_description: "planted-body-text" }.to_json,
      "not JSON" => "<html>planted-body-text</html>"
    }
    bodies.each_value do |body|
      stub_request(:post, url).to_return(status: 400, body: body)
      calls.each_value do |call|
        expect { call.call }.to raise_error(Kit::Error) { |e|
          expect(e).not_to be_a(Kit::InvalidGrant)
          expect(e.message).to eq("Kit answered 400, which the contract does not list")
        }
      end
    end
  end
```

Three other 400 bodies are tried: Kit's error list, another OAuth error (`invalid_client`) and an HTML page, each holding the planted text. For every body and every call the error must be a `Kit::Error` but not an `InvalidGrant`, and its message must be exactly the fixed unlisted-status sentence, so the body text is never repeated.

```ruby
  it "raises Kit::Unauthorized with a fixed message for a 401, whatever the body (built, no real capture)" do
    [ { error: "invalid_client", error_description: "planted-body-text" }.to_json, kit_body("account_get.401").to_json, "" ].each do |body|
      stub_request(:post, url).to_return(status: 401, body: body)
      calls.each_value { |call| expect { call.call }.to raise_error(Kit::Unauthorized, "Kit refused the client credentials") }
    end
  end
```

Tries three 401 bodies (an OAuth error with planted text, Kit's usual 401 body and an empty one). For every call the error is `Unauthorized` with the one fixed message "Kit refused the client credentials", so no body text leaks.

```ruby
  it "maps 429 with and without Retry-After, 5xx, timeouts and refused connections" do
    stub_request(:post, url).to_return(status: 429, body: "", headers: { "Retry-After" => "30" })
    expect { calls[:refresh].call }.to raise_error(Kit::RateLimited) { |e| expect(e.retry_after).to eq(30) }
    stub_request(:post, url).to_return(status: 429, body: "")
    expect { calls[:refresh].call }.to raise_error(Kit::RateLimited) { |e| expect(e.retry_after).to eq(60) }
    stub_request(:post, url).to_return(status: 502, body: "")
    expect { calls[:refresh].call }.to raise_error(Kit::Unavailable, /502/)
    stub_request(:post, url).to_raise(Faraday::TimeoutError)
    expect { calls[:refresh].call }.to raise_error(Kit::Unavailable) { |e| expect(e.kind).to eq(:timeout) }
    stub_request(:post, url).to_raise(Faraday::ConnectionFailed.new("refused"))
    expect { calls[:refresh].call }.to raise_error(Kit::Unavailable) { |e| expect(e.kind).to eq(:no_answer) }
  end
```

Uses the refresh call. A 429 with `Retry-After: 30` gives `RateLimited` with 30; one without gives 60; a 502 gives `Unavailable` mentioning 502; a Faraday timeout gives `Unavailable` of kind `:timeout`; a refused connection gives kind `:no_answer`.

```ruby
  it "raises Kit::ShapeDrift listing /expires_in when a 200 has expires_in as a string (seeded violation)" do
    stub_request(:post, url).to_return(oauth_response(kit_oauth_body.merge("expires_in" => "172800")))

    calls.each_value { |call| expect { call.call }.to raise_error(Kit::ShapeDrift) { |e| expect(e.paths).to include("/expires_in") } }
  end
```

Makes a 200 whose `expires_in` is the string "172800" instead of a number, which breaks the schema. All three calls must raise `ShapeDrift` whose paths include `/expires_in`. This is a seeded violation: it shows the schema check really catches a wrong type.

```ruby
  it "keeps token values out of a shape drift: the message, the paths and the log hold none of them (new 31)" do
    marker = "planted-marker-9f3a"
    stub_request(:post, url).to_return(oauth_response(kit_oauth_body.merge("access_token" => 12_345, "refresh_token" => marker, "token_type" => marker)))

    captured = captured_log do
      expect { calls[:refresh].call }.to raise_error(Kit::ShapeDrift) do |e|
        expect(e.paths).to include("/access_token")
        expect([ e.message, e.paths, e.shape ].flatten.join(" ")).not_to include(marker, "12345")
      end
    end

    expect(captured + log.string).not_to include(marker)
  end
```

Builds a 200 where `access_token` is a number, and `refresh_token` and `token_type` hold a planted marker. `captured_log` collects the Rails log while the refresh raises `ShapeDrift`. The paths include `/access_token`, and the message, paths and shape text hold neither the marker nor the number. The final line checks the Rails log and the OAuth object's own log do not hold the marker either.

```ruby
  it "logs the token call as POST /v4/oauth/token status=200 and never the secret, the code or a token (I-10)" do
    stub_request(:post, url).to_return(oauth_response(kit_oauth_body("oauth_token", access: "access-secret-1", refresh: "refresh-secret-1")))

    oauth.exchange_code(code: "abc-code-123")

    expect(log.string).to match(%r{kit POST /v4/oauth/token status=200 duration_ms=\d})
    expect(log.string).not_to include("fake-client-secret-ZZZ", "abc-code-123", "access-secret-1", "refresh-secret-1", "fake-client-id")
  end
```

Does a code exchange with recognisable fake tokens. The log must have a line matching `kit POST /v4/oauth/token status=200 duration_ms=<digit>` and none of the client secret, the code, either token or the client id.

```ruby
  it "uses an open timeout of 5 s and a read timeout of 10 s, and sends no Bearer header" do
    options = oauth.connection.options

    expect([ options.open_timeout, options.read_timeout ]).to eq([ 5, 10 ])
    expect(oauth.connection.headers.keys).not_to include("Authorization")
  end
end
```

Reads the options of the OAuth Faraday connection. The open and read timeouts must be 5 and 10 seconds, and the default headers must not include `Authorization`.

**Slice 3 additions.** The tables of the canary-method examples got two new rows each, and a new group tests the two tag calls.

- In the `specs` table (one row per method: the verb, the URL, a lambda that calls it and the fixture name), two rows were added: `create_tag` (`POST /v4/tags`, fixture `tags_create`) and `tag_subscriber` (`POST /v4/tags/26586596/subscribers/4412185600`, fixture `tags_tag_subscriber`). The table drives the generated examples for 401, 422, 429, 503, a timeout and a refused connection, so both new methods get all of them for free.
- In the `drifts` table (what to remove from a copy of the real fixture to make the answer drift), two rows were added. `create_tag` deletes the `tag` key. `tag_subscriber` changes the subscriber id from a number to a string. Both must make the client raise `Kit::ShapeDrift` with at least one failing path.

```ruby
  # Slice 3 (CAP-004): the two calls that tag a subscriber. The 401, 422, 429, 503, timeout, refused and drift cells of
  # both are in the "canary methods" tables above (create_tag and tag_subscriber are rows there). The 422 has no real
  # capture for tags, so those cells use the subscribers_create.422 fixture: built, no real capture.
  describe "tag methods (Slice 3)" do
    it "sends POST /v4/tags with the JSON name and the Bearer token, and returns the tags_create body" do
      stub = stub_request(:post, "https://api.kit.com/v4/tags")
        .with(body: { "name" => "milestone-reader" }.to_json, headers: { "Authorization" => "Bearer #{token}", "Content-Type" => "application/json" })
        .to_return(status: 201, body: kit_body("tags_create").to_json)

      expect(client.create_tag(name: "milestone-reader")).to eq(kit_body("tags_create"))
      expect(stub).to have_been_requested.once
    end
```

The comment says where the failure cells live and admits that the 422 body is built, not captured. The first example stubs `POST /v4/tags` so that it only matches a request with exactly the JSON body `{"name":"milestone-reader"}` and a Bearer token and a JSON content type. It checks that the client returns the fixture body unchanged and that the stub was used once. `.with(body:, headers:)` is how WebMock narrows a stub, and a request that does not match raises, which fails the example.

```ruby
    it "sends POST /v4/tags/26586596/subscribers/4412185600 with an empty JSON body and returns the tags_tag_subscriber body" do
      stub = stub_request(:post, "https://api.kit.com/v4/tags/26586596/subscribers/4412185600")
        .with(body: "{}", headers: { "Authorization" => "Bearer #{token}" })
        .to_return(status: 201, body: kit_body("tags_tag_subscriber").to_json)

      expect(client.tag_subscriber(tag_id: 26_586_596, subscriber_id: 4_412_185_600)).to eq(kit_body("tags_tag_subscriber"))
      expect(stub).to have_been_requested.once
    end
```

The same for tagging. The URL carries both ids, the body is the two characters `{}` and the answer is the fixture. The subscriber id is over four billion, which proves the client does not squeeze it into 32 bits.

```ruby
    it "refuses a tag id or subscriber id that is not an integer before anything is sent (path injection guard)" do
      [ "1/../x", "12abc", "", nil, "1\n/x", 1.5 ].each do |bad|
        expect { client.tag_subscriber(tag_id: bad, subscriber_id: 1) }.to raise_error(ArgumentError), "tag_id #{bad.inspect}"
        expect { client.tag_subscriber(tag_id: 1, subscriber_id: bad) }.to raise_error(ArgumentError), "subscriber_id #{bad.inspect}"
      end
      expect(a_request(:any, /.*/)).not_to have_been_made
    end
```

The guard against a bad id changing the URL. Six hostile values are tried in both places: a path with a slash and dots, digits followed by letters, an empty string, `nil`, a string with a newline and a slash, and a float. Each must raise `ArgumentError` from `path_id` before the request is built. The last line asserts no request of any kind (`:any`, any URL) was made. The second argument to `raise_error(...)` here is a failure message, and `bad.inspect` shows the value that slipped through if one does.

```ruby
    it "accepts the ids as numeric strings, the way a job argument may arrive" do
      stub = stub_request(:post, "https://api.kit.com/v4/tags/7/subscribers/9").to_return(status: 201, body: kit_body("tags_tag_subscriber").to_json)

      client.tag_subscriber(tag_id: "7", subscriber_id: "9")

      expect(stub).to have_been_requested.once
    end
```

Digits in a string are fine (`Integer("7", 10)` is 7), because ids can reach the client as text from a job argument.

```ruby
    it "accepts a 200 from create_tag too, because the answer for an existing name is not captured" do
      stub_request(:post, "https://api.kit.com/v4/tags").to_return(status: 200, body: kit_body("tags_create").to_json)

      expect(client.create_tag(name: "milestone-reader").dig("tag", "id")).to eq(26_586_596)
    end
  end
```

Kit might answer 200 and not 201 for a tag name that exists already. This was never captured, so the client accepts any 2xx and returns the body. `dig("tag", "id")` reads the nested id.

### src/spec/lib/kit/timing_spec.rb
<!-- sha: 608840429b3a -->

The spec for `Kit::Timing` (invariant I-10: a log line has method, path, status and duration, and never a token). It builds a real Faraday connection with our middleware and a `StringIO` as the log, so it can read back exactly what was written.

```ruby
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
```

`let(:log)` is an in-memory string that the logger writes to. `build_connection` makes a Faraday connection that sends an `Authorization` header with the fake token, uses `Kit::Timing`, and talks through the normal HTTP adapter (WebMock catches it).

```ruby
  it "logs method, path, status and duration_ms for a successful call" do
    stub_request(:get, "https://api.kit.com/v4/account?secret_looking=1").to_return(status: 200, body: "{}")
    build_connection.get("/v4/account?secret_looking=1")

    line = log.string
    expect(line).to include("GET", "/v4/account", "status=200")
    expect(line).to match(/duration_ms=\d+(\.\d+)?/)
  end
```

A call with a query string. The log must contain `GET`, the path, `status=200` and a `duration_ms=` number (a regular expression checks the number).

```ruby
  it "never writes the token, the Authorization header or the query string" do
    stub_request(:get, "https://api.kit.com/v4/account?secret_looking=1").to_return(status: 200, body: "{}")
    build_connection.get("/v4/account?secret_looking=1")

    expect(log.string).not_to include(token)
    expect(log.string).not_to include("Authorization")
    expect(log.string).not_to include("secret_looking")
  end
```

The log must not contain the token, the word `Authorization` or the query string. This is the privacy rule, tested directly.

```ruby
  it "logs the failure class when the call raises, and lets the error through" do
    stub_request(:get, "https://api.kit.com/v4/account").to_raise(Net::ReadTimeout)
    expect { build_connection.get("/v4/account") }.to raise_error(Faraday::TimeoutError)

    expect(log.string).to include("GET", "/v4/account", "status=error", "TimeoutError")
    expect(log.string).not_to include(token)
  end
```

When the call raises a read timeout, the error still reaches the caller, and the log says `status=error` with the error class. The token is again absent.

```ruby
  it "logs a 4xx the same way as a 2xx" do
    stub_request(:get, "https://api.kit.com/v4/account").to_return(status: 401, body: "{}")
    build_connection.get("/v4/account")
    expect(log.string).to include("status=401")
  end
end
```

A 401 is logged like any other response, with `status=401`.

### src/spec/models/milestone_spec.rb
<!-- sha: f405a417cedc -->

Specs for the `Milestone` model: what a valid row looks like, the unique index, the validations, the `untagged` scope and the columns it must not have.

```ruby
require "rails_helper"
```

`require "rails_helper"` loads Rails and the spec setup. The comment ties the model to the architecture document: one row per connection and threshold, ids and times only.

```ruby
# AS section 4 (Milestone) and CON-days-since-003 section 2.4: one row per (connection, threshold), ids and times only.
RSpec.describe Milestone do
```

`RSpec.describe Milestone` opens a group for the model.

```ruby
  def build_row(**attributes)
    described_class.new({ kit_connection_id: 1, threshold: 100, kit_subscriber_id: 4_412_185_600 }.merge(attributes))
  end
```

`build_row` is a helper that makes an unsaved `Milestone` with sensible defaults, and lets a call change any of them with `**attributes`. `described_class` is RSpec's name for the class named in `describe`. `.merge(attributes)` puts the caller's values over the defaults.

```ruby
  it "saves a row with a connection id, a threshold and a subscriber id, and leaves tagged_at empty" do
    row = build_row
    row.save!

    expect(row.reload).to have_attributes(threshold: 100, tagged_at: nil)
    expect(row.created_at).to be_present
  end
```

Saves a row and reloads it from the database. `have_attributes(threshold: 100, tagged_at: nil)` checks several attributes at once, and `be_present` checks `created_at` was filled in by Rails.

```ruby
  it "refuses a second row for the same connection and threshold (the unique index), and lets another connection have it" do
    build_row.save!

    expect { described_class.insert!({ kit_connection_id: 1, threshold: 100, kit_subscriber_id: 2 }) }.to raise_error(ActiveRecord::RecordNotUnique)
    expect(build_row(kit_connection_id: 2)).to be_valid
    expect(build_row(threshold: 1000)).to be_valid
  end
```

The unique index. `insert!` skips validations and goes straight to SQL, so a duplicate can only be stopped by the database, and the example expects `ActiveRecord::RecordNotUnique`. The next two lines show that a different connection or a different threshold is allowed. `be_valid` calls `valid?` on the object.

```ruby
  it "refuses a threshold that is 0, negative or not a whole number, and a missing subscriber or connection" do
    expect(build_row(threshold: 0)).not_to be_valid
    expect(build_row(threshold: -5)).not_to be_valid
    expect(build_row(threshold: 1.5)).not_to be_valid
    expect(build_row(kit_subscriber_id: nil)).not_to be_valid
    expect(build_row(kit_connection_id: nil)).not_to be_valid
  end
```

The validations: a threshold of 0, a negative one and 1.5 are all refused, and so are a missing subscriber id and a missing connection id. `not_to be_valid` is the opposite of `be_valid`.

```ruby
  it "has an untagged scope that returns only the rows whose tagged_at is nil" do
    open_row = build_row.tap(&:save!)
    build_row(threshold: 1000, tagged_at: Time.current).save!

    expect(described_class.untagged).to eq([ open_row ])
  end
```

The `untagged` scope. One row has no `tagged_at`, the other has one, and `Milestone.untagged` must return only the first. `.tap(&:save!)` saves the row and returns it, so the line both saves and assigns. `eq([ open_row ])` compares to an array with one row.

```ruby
  it "has no column that could hold an email, a name, a payload or a body: only ids, the threshold and times" do
    expect(described_class.column_names).to match_array(%w[id kit_connection_id threshold kit_subscriber_id tagged_at created_at updated_at])
  end
end
```

A privacy guard. The model's column list must be exactly the ids, the threshold and times. If anyone adds an email, name or payload column later, this example fails. `match_array` compares lists ignoring order.

### src/spec/rails_helper.rb
<!-- sha: 018296d43d8f -->

The setup file every Rails spec loads. The RSpec generator made it, and we changed two lines. See [RSpec](../02-rails.md#rspec).

```ruby
# This file is copied to spec/ when you run 'rails generate rspec:install'
require 'spec_helper'
ENV['RAILS_ENV'] ||= 'test'
require_relative '../config/environment'
# Prevent database truncation if the environment is production
abort("The Rails environment is running in production mode!") if Rails.env.production?
# Uncomment the line below in case you have `--require rails_helper` in the `.rspec` file
# that will avoid rails generators crashing because migrations haven't been run yet
# return unless Rails.env.test?
require 'rspec/rails'
```

The first lines load RSpec's settings, set `RAILS_ENV` to `test` when it is not set, load the Rails app, and refuse to run if the app is in production, so a test can never wipe real data.

```ruby
# Add additional requires below this line. Rails is not loaded until this point!
require 'webmock/rspec'
```

**Our change.** Loads WebMock. From here on, any real network call from a spec fails, unless a test stubs it. That keeps specs from talking to Kit by accident.

```ruby
# Requires supporting ruby files with custom matchers and macros, etc, in
```

Rails' comment about `spec/support`.

```ruby
# spec/support/ and its subdirectories. Files matching `spec/**/*_spec.rb` are
# run as spec files by default. This means that files in spec/support that end
# in _spec.rb will both be required and run as specs, causing the specs to be
# run twice. It is recommended that you do not name files matching this glob to
# end with _spec.rb. You can configure this pattern with the --pattern
# option on the command line or in ~/.rspec, .rspec or `.rspec-local`.
#
# The following line is provided for convenience purposes. It has the downside
# of increasing the boot-up time by auto-requiring all files in the support
# directory. Alternatively, in the individual `*_spec.rb` files, manually
# require only the support files necessary.
#
Rails.root.glob('spec/support/**/*.rb').sort_by(&:to_s).each { |f| require f }
```

**Our change.** The line was commented out. It now loads every file in `spec/support/`, which is how `FixtureHelpers` becomes available.

```ruby
# Ensures that the test database schema matches the current schema file.
# If there are pending migrations it will invoke `db:test:prepare` to
# recreate the test database by loading the schema.
# If you are not using ActiveRecord, you can remove these lines.
begin
  ActiveRecord::Migration.maintain_test_schema!
rescue ActiveRecord::PendingMigrationError => e
  abort e.to_s.strip
end
```

Makes sure the test database matches the schema, and stops with a message if a migration is pending.

```ruby
RSpec.configure do |config|
  # Remove this line if you're not using ActiveRecord or ActiveRecord fixtures
  config.fixture_paths = [
    Rails.root.join('spec/fixtures')
  ]

  # If you're not using ActiveRecord, or you'd prefer not to run each of your
  # examples within a transaction, remove the following line or assign false
  # instead of true.
  config.use_transactional_fixtures = true

  # You can uncomment this line to turn off ActiveRecord support entirely.
  # config.use_active_record = false

  # RSpec Rails uses metadata to mix in different behaviours to your tests,
  # for example enabling you to call `get` and `post` in request specs. e.g.:
  #
  #     RSpec.describe UsersController, type: :request do
  #       # ...
  #     end
  #
  # The different available types are documented in the features, such as in
  # https://rspec.info/features/8-0/rspec-rails
  #
  # You can also infer these behaviours automatically by location, e.g.
  # /spec/models would pull in the same behaviour as `type: :model` but this
  # behaviour is considered legacy and will be removed in a future version.
  #
  # To enable this behaviour uncomment the line below.
  # config.infer_spec_type_from_file_location!

  # Filter lines from Rails gems in backtraces.
  config.filter_rails_from_backtrace!
  # arbitrary gems may also be filtered via:
  # config.filter_gems_from_backtrace("gem name")
end
```

RSpec settings: where fixtures live, whether each example runs inside a database transaction that is rolled back, and a cleaner backtrace. The remaining lines are comments.

Review fix 6 change: a `config.before` hook runs `ActionController::Base.cache_store.clear` before every example, so the admin rate limit counts never leak from one example to the next.

### src/spec/requests/board_spec.rb
<!-- sha: b7925174f4af -->

The specs for the public page: invariant I-08 and the HTML halves of AC-001, 002, 004, 007 and 040. They parse the page with Nokogiri and read it by class name, which the view sets for that purpose.

```ruby
require "rails_helper"

# CON-days-since-003 I-08, AS QA-08 and the HTML halves of AC-001, AC-002, AC-004, AC-007, AC-040: the public board
# shows both signs, every check row, the timeline, the month block, "how this works" and the footer.
RSpec.describe "The public board", type: :request do
  before { travel_to(BoardRequests::NOW) }

  def sign(page, name) = page.at_css(%(section.sign[data-sign="#{name}"]))
  def check_row(page, id) = page.at_css(%(li.check[data-check-id="#{id}"]))
  def text_of(node) = node.text.squish

  # AC-051: the owner classifies a closed pending incident through the real admin route (basic auth and the CSRF
  # token the admin page gives), and the board moves the sign, in the page and in the JSON, to the same value.
```

`travel_to` freezes the clock for every example. Three small helpers find a sign, a check row and the squished text of a node. `/up` still answers 200.

```ruby
  describe "the owner classifies a pending incident (AC-051, C-5)" do
    around do |example|
      saved = ActionController::Base.allow_forgery_protection
      ActionController::Base.allow_forgery_protection = true
      begin
        with_env("ADMIN_PASSWORD" => "spec-board-pw") { example.run }
      ensure
        ActionController::Base.allow_forgery_protection = saved
      end
    end

    it "moves the ours sign from the launch date to the incident close time, and the page and the JSON agree" do
      auth = { "Authorization" => ActionController::HttpAuthentication::Basic.encode_credentials("admin", "spec-board-pw") }
      closed = Time.utc(2026, 12, 3, 8, 0, 0)
      incident = make_closed_incident(check_id: "contract_drift", cause: "pending", opened_at: closed - 12.minutes, closed_at: closed)

      get "/incidents.json"
      before = board_json
      expect(before.dig("signs", "ours", "reset_at")).to eq(Time.utc(2026, 11, 30).iso8601)
      expect(before.dig("signs", "ours", "days")).to eq(3)

      get "/admin", headers: auth
      token = response.body[/name="authenticity_token" value="([^"]+)"/, 1]
      expect(token).to be_present
      patch "/admin/incidents/#{incident.id}", params: { cause: "ours", human_minutes: 12 }.to_json,
                                                headers: auth.merge("Content-Type" => "application/json", "X-CSRF-Token" => token)
      expect(response).to have_http_status(:ok)

      get "/incidents.json"
      after = board_json
      get "/"
      node = board_page.at_css(%(section.sign[data-sign="ours"]))

      expect(after.dig("signs", "ours", "reset_at")).to eq(closed.iso8601)
      expect(after.dig("signs", "ours", "days")).to eq(0)
      expect(after.dig("signs", "kit", "reset_at")).to eq(before.dig("signs", "kit", "reset_at"))
      expect(node.at_css(".sign-days").text.to_i).to eq(after.dig("signs", "ours", "days"))
      expect(node.at_css("time")["datetime"]).to eq(closed.iso8601)
      expect(after["incidents"].first).to include("cause" => "ours", "human_minutes" => 12)
      expect(board_page.at_css(".incident-cause").text.strip).to eq("us")
      expect(board_page.at_css(".incident-human").text.strip).to eq("12 min")
    end
  end
```

AC-051 as one chain through the real routes. The `around` hook turns CSRF protection on, because the test environment has it off, and sets a throwaway admin password with `with_env`, then puts both back. The example saves a closed `pending` incident, reads `/incidents.json` (the ours sign still counts from the launch date, 3 days), gets `/admin` with basic auth to read the CSRF token out of the form, and sends `PATCH /admin/incidents/:id` with cause `ours`, 12 human minutes, the auth header and the token in `X-CSRF-Token`. It then reads the JSON and the page again. The ours sign must now reset at the incident's `closed_at` with 0 days, the Kit sign must not move, the page sign and the JSON must agree, the first incident must show cause `ours` and 12 minutes in both, and the page must say "us" and "12 min".

```ruby
  it "answers GET /up with 200" do
    get "/up"
    expect(response).to have_http_status(:ok)
  end
```

`/up` still answers 200.

```ruby
  describe "with the seeds and one run of each check (I-08)" do
    before do
      load_seeds
      Canary::Manifest.checks.each_with_index do |check, index|
        make_run(check.id, status: %w[pass fail error pass pass pass].fetch(index), ran_at: Time.utc(2026, 12, 3, 3, index, 0), duration_ms: [ 45, 1200, 3, 80, 7, 15 ].fetch(index))
      end
      get "/"
    end
```

Setup for the main group: load the seeds, give each of the six checks a different run (pass, fail, error and three passes, with different durations), then GET `/`.

```ruby
    it "answers 200 with a title, both sign titles and a whole number on each" do
      page = board_page

      expect(response).to have_http_status(:ok)
      expect(page.at_css("title").text).to eq("Days Since")
      expect(text_of(sign(page, "kit").at_css("h2"))).to eq("Days since Kit surprised us")
      expect(text_of(sign(page, "ours").at_css("h2"))).to eq("Days since we surprised ourselves")
      %w[kit ours].each { |name| expect(sign(page, name).at_css(".sign-days").text).to match(/\A\d+\z/) }
      expect(text_of(sign(page, "kit").at_css(".sign-since"))).to eq("since 29 Nov 2026")
      expect(text_of(sign(page, "ours").at_css(".sign-since"))).to eq("since 30 Nov 2026")
    end
```

Both sign titles are exact, each shows a whole number, and the "since" dates are 29 Nov (the seed's close) and 30 Nov (the launch date).

```ruby
    it "lists six check rows in manifest order with the status word, a time and a duration" do
      page = board_page
      rows = page.css("li.check")

      expect(rows.map { |row| row["data-check-id"] }).to eq(Canary::Manifest.checks.map(&:id))
      expect(rows.map { |row| row.at_css(".check-status").text.strip }).to eq(%w[pass fail error pass pass pass])
      expect(text_of(check_row(page, "contract_drift").at_css("time"))).to eq("3 Dec 2026, 03:00 UTC")
      expect(check_row(page, "contract_drift").at_css("time")["datetime"]).to eq("2026-12-03T03:00:00Z")
      expect(rows.map { |row| row.at_css(".check-duration").text.strip }).to eq([ "45 ms", "1.2 s", "3 ms", "80 ms", "7 ms", "15 ms" ])
      expect(rows.map { |row| row.at_css(".check-priority").text.strip }).to eq(%w[must must must must must should])
    end
```

Six rows in manifest order with status words, the time as text and as a `datetime`, the durations ("1.2 s") and the priorities.

```ruby
    it "shows the seed entry with Kit and found while building, and the month block" do
      page = board_page
      incident = page.css("li.incident").find { |item| text_of(item.at_css(".incident-title")) == "Kit accepted the same refresh token twice" }

      expect(incident).not_to be_nil
      expect(text_of(incident.at_css(".incident-cause"))).to eq("Kit")
      expect(text_of(incident)).to include("found while building")
      expect(text_of(incident.at_css(".incident-fix"))).to eq("15 min")
      expect(text_of(incident.at_css(".incident-human"))).to eq("15 min")
      expect(text_of(page.at_css(".month-label"))).to eq("December 2026")
    end
```

The first seed entry: with two seeds the newest is listed first, so `find` picks the entry by its title, and `not_to be_nil` fails if it is missing. Then cause Kit, "found while building", 15 min to fix and 15 human minutes. The month block.

```ruby
    it "explains how it works: the counter rules, the burst sentence and where the JSON is" do
      how = text_of(board_page.at_css("section.how"))

      expect(how).to include("Kit causes reset the Kit sign")
      expect(how).to include("our code and infrastructure reset ours")
      expect(how).to include("investigating")
      expect(how).to include("cause pending")
      expect(how).to include("milestone reader")
      expect(how).to include("/incidents.json")
      expect(how).to match(/whole UTC days/)
      %w[contract_drift webhook_round_trip signature_replay token_health milestone_correctness rate_budget].each { |id| expect(how).to include(id) }
    end
```

"How this works" holds the counter rules, the burst sentence, the six check ids and the JSON address.

```ruby
    it "puts the header and the footer outside main, so they are the banner and contentinfo landmarks, with one h1" do
      page = board_page

      expect(page.css("body > header, body > footer").map(&:name)).to eq(%w[header footer])
      expect(page.css("main header, main footer")).to be_empty
      expect(page.css("main").size).to eq(1)
      expect(page.css("h1").size).to eq(1)
      expect(page.at_css("body > header h1")).to be_present
    end
```

The landmark example. `body > header, body > footer` finds only a header and a footer that are direct children of `<body>`, and they must be the two, in that order. No header or footer may sit inside `<main>`, there is exactly one `main` and one `h1`, and the `h1` is in the banner.

```ruby
    it "shows no duration for a run that has none, and does not invent 0 ms" do
      CheckRun.where(check_id: "contract_drift").update_all(duration_ms: nil)
      get "/"
      row = check_row(board_page, "contract_drift")

      expect(row.at_css("time.check-time")).to be_present
      expect(row.at_css(".check-duration")).to be_nil
      expect(row.text).not_to include("0 ms")
    end
```

A run with no duration (`update_all(duration_ms: nil)` writes the column directly) still shows its time, shows no `.check-duration` element and never the text "0 ms".

```ruby
    it "ends with the footer: independent, not made by Kit" do
      expect(text_of(board_page.at_css("footer"))).to eq("Days Since is independent, not made by Kit.")
    end
  end
```

The footer: "independent, not made by Kit" (I-08).

```ruby
  describe "a fresh install: the seeds and no check run (AC-002)" do
    before do
      load_seeds
      get "/"
    end

    it "says not run yet on every row, shows no time and no pass, and still shows the signs and the seed entry" do
      page = board_page
      rows = page.css("li.check")

      expect(rows.size).to eq(6)
      expect(rows.map { |row| row.at_css(".check-status").text.strip }).to eq([ "not run yet" ] * 6)
      expect(rows.flat_map { |row| row.css("time").to_a }).to be_empty
      expect(rows.map { |row| text_of(row) }.join(" ")).not_to match(/\bpass\b/)
      expect(page.css("section.sign").size).to eq(2)
      expect(page.css("li.incident .incident-title").map { |title| text_of(title) }).to include("Kit accepted the same refresh token twice", "Kit's token lifetime is not what its docs say")
    end
  end
```

AC-002. With the seeds and no run, all six rows say "not run yet", none has a time and none says pass, and the signs and both seed entries still show (`include` with two titles checks both).

```ruby
  describe "no incident at all (the empty state)" do
    it "says No incidents yet., shows an empty month and counts both signs from the launch date" do
      Incident.delete_all

      get "/"
      page = board_page

      expect(text_of(page.at_css(".timeline-empty"))).to eq("No incidents yet.")
      expect(page.css("li.incident")).to be_empty
      expect(text_of(page.at_css(".month-incidents"))).to eq("0")
      expect(text_of(page.at_css(".month-median"))).to eq("no fixes yet")
      expect(text_of(page.at_css(".month-human"))).to eq("0 min")
      expect(%w[kit ours].map { |name| [ sign(page, name).at_css(".sign-days").text, sign(page, name).at_css(".sign-state").text.strip ] }).to eq([ %w[3 ok] ] * 2)
    end
  end
```

The empty state: no incident at all. "No incidents yet.", zero incidents in the month, "no fixes yet", zero minutes, and both signs count from the launch date.

```ruby
  describe "rendered states (QA-08 b to d)" do
    it "puts investigating on both signs, with their numbers, for an open incident with no cause" do
      make_open_incident(cause: nil)

      get "/"
      page = board_page

      %w[kit ours].each do |name|
        expect(sign(page, name).at_css(".sign-state").text.strip).to eq("investigating")
        expect(sign(page, name).at_css(".sign-days").text).to eq("3")
      end
      expect(text_of(page.at_css("li.incident .incident-cause"))).to eq("investigating")
      expect(text_of(page.at_css("li.incident .incident-fix"))).to eq("still open")
    end

    it "puts investigating on the Kit sign only for an open Kit incident" do
      make_open_incident(cause: "kit")

      get "/"
      page = board_page

      expect(sign(page, "kit").at_css(".sign-state").text.strip).to eq("investigating")
      expect(sign(page, "ours").at_css(".sign-state").text.strip).to eq("ok")
    end

    it "labels a closed pending incident cause pending, and a closed Kit one Kit with its time to fix" do
      make_closed_incident(check_id: "rate_budget", cause: "pending", opened_at: BoardRequests::NOW - 5.hours, closed_at: BoardRequests::NOW - 4.hours)
      make_closed_incident(check_id: "webhook_round_trip", cause: "kit", opened_at: BoardRequests::NOW - 9.hours, closed_at: BoardRequests::NOW - 7.hours - 55.minutes)

      get "/"
      page = board_page
      rows = page.css("li.incident")

      expect(rows.map { |row| text_of(row.at_css(".incident-cause")) }).to eq([ "cause pending", "Kit" ])
      expect(text_of(rows.last.at_css(".incident-fix"))).to eq("1 h 5 min")
      expect(text_of(rows.first.at_css(".incident-human"))).to eq("not recorded yet")
    end
  end
```

QA-08 cases (b), (c) and (d) as rendered: investigating on both signs, Kit only, and the labels "cause pending" and "Kit" with a time to fix of "1 h 5 min".

```ruby
  describe "the Kit connection (AC-010, AC-012 board phrases; the connection lost example name feeds AC-012's -e)" do
    it "shows Kit not connected, and one plain sentence about the checks, when there is no connection" do
      allow(Canary::KitAccess).to receive(:connection_state).and_return(nil)

      get "/"

      expect(text_of(board_page.at_css("p.connection"))).to include("Kit not connected")
      expect(text_of(board_page.at_css("p.connection"))).to include("report error")
    end

    it "shows Kit connection lost in the token_health row instead of its status when the connection is lost" do
      allow(Canary::KitAccess).to receive(:connection_state).and_return({ status: "lost" })
      make_run("token_health", status: "pass")

      get "/"
      page = board_page

      expect(text_of(check_row(page, "token_health"))).to include("Kit connection lost")
      expect(check_row(page, "token_health").at_css(".check-status").text.strip).to eq("Kit connection lost")
      expect(page.css("p.connection")).to be_empty
    end

    it "shows neither phrase when the connection is active" do
      allow(Canary::KitAccess).to receive(:connection_state).and_return({ status: "active" })

      get "/"

      expect(response.body).not_to include("Kit not connected")
      expect(response.body).not_to include("Kit connection lost")
    end
  end
```

The connection phrases. "Kit not connected" with a sentence about checks, "Kit connection lost" in the `token_health` row in place of its status, and neither phrase when active. One description contains "connection lost" so AC-012's `-e` filter selects it.

```ruby
  describe "accessibility structure (AC-007)" do
    it "has lang en, one h1, a name on each sign with title, number and state, and a datetime on every time tag" do
      load_seeds
      Canary::Manifest.checks.each { |check| make_run(check.id) }
      make_open_incident(cause: "kit")

      get "/"
      page = board_page

      expect(response.body).to include('<html lang="en"')
      expect(page.css("h1").size).to eq(1)
      expect(sign(page, "kit")["aria-label"]).to eq("Days since Kit surprised us: 4 days, investigating")
      expect(sign(page, "ours")["aria-label"]).to eq("Days since we surprised ourselves: 3 days, ok")
      expect(page.css("time").size).to be > 6
      expect(page.css("time").map { |node| node["datetime"] }).to all(match(BoardHelpers::TIME_FORMAT))
    end
  end
```

AC-007 structure: `lang="en"`, one `h1`, a name on each sign with title, number and state, and a `datetime` on every `<time>`. The Kit sign says 4 days because the seed closed on 29 Nov.

```ruby
  describe "no inline code, and the policy header" do
    before do
      load_seeds
      make_open_incident(cause: nil)
      get "/"
    end

    it "sends a Content-Security-Policy with default-src none and no unsafe-inline or unsafe-eval" do
      policy = response.headers["Content-Security-Policy"]

      expect(policy).to include("default-src 'none'")
      expect(policy).to include("style-src 'self'")
      expect(policy).not_to include("unsafe-inline")
      expect(policy).not_to include("unsafe-eval")
    end

    it "has no script, style element, style attribute or on-event attribute, and no long dash" do
      body = response.body

      expect(body).not_to match(/<script/i)
      expect(body).not_to match(/<style/i)
      expect(body).not_to match(/\sstyle\s*=/i)
      expect(body).not_to match(/\son[a-z]+\s*=/i)
      expect(body).not_to include("–")
      expect(body).not_to include("—")
    end
  end
```

The policy header has `default-src 'none'` and neither `unsafe-inline` nor `unsafe-eval`. The body has no `<script`, `<style`, `style=` or `on...=` and no long dash.

```ruby
  describe "caching (Scope 2, review R8)" do
    before { load_seeds }

    it "sends max-age=0, public, must-revalidate, an ETag and no cookie" do
      get "/"

      expect(response.headers["Cache-Control"]).to eq("max-age=0, public, must-revalidate")
      expect(response.headers["ETag"]).to be_present
      expect(response.headers["Set-Cookie"]).to be_nil
    end

    it "answers 304 to a repeat request with If-None-Match, and 200 once a visible CheckRun lands" do
      get "/"
      etag = response.headers["ETag"]

      get "/", headers: { "If-None-Match" => etag }
      expect(response).to have_http_status(:not_modified)

      make_run("contract_drift", status: "fail", ran_at: BoardRequests::NOW - 3.minutes, duration_ms: 99)
      get "/", headers: { "If-None-Match" => etag }
      expect(response).to have_http_status(:ok)
      expect(response.headers["ETag"]).not_to eq(etag)
    end

    it "answers 200 on the next UTC day, because the days change" do
      get "/"
      etag = response.headers["ETag"]

      travel_to(Time.utc(2026, 12, 4, 0, 0, 1))
      get "/", headers: { "If-None-Match" => etag }

      expect(response).to have_http_status(:ok)
    end
  end
```

Caching: the header, an ETag, no cookie. A repeat request with `If-None-Match` gets 304. A new `CheckRun` that looks different gets 200. The next UTC day gets 200 because the days change.

```ruby
  describe "routes (review item 40)" do
    it "answers HEAD / and HEAD /incidents.json with 200, no body and the same Cache-Control" do
      [ "/", "/incidents.json" ].each do |path|
        head path

        expect(response).to have_http_status(:ok), path
        expect(response.body).to eq("")
        expect(response.headers["Cache-Control"]).to eq("max-age=0, public, must-revalidate")
      end
    end

    it "answers 404 to /nope and /incidents" do
      %w[/nope /incidents].each do |path|
        get path

        expect(response).to have_http_status(:not_found), path
      end
    end

    it "answers GET / with Accept: application/json as 200 text/html" do
      get "/", headers: { "Accept" => "application/json" }

      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq("text/html")
    end

    it "keeps /up at 200" do
      get "/up"
      expect(response).to have_http_status(:ok)
    end
  end
```

Routes: HEAD gives 200 with an empty body and the same header, `/nope` and `/incidents` are 404, and `Accept: application/json` on `/` still gets `text/html`.

```ruby
  describe "text from incidents is escaped (review item 39)" do
    let(:attack) { "<script>alert(1)</script>" }
    let(:other) { %("><img src=x onerror=alert(1)>) }

    it "shows the markup as text in the title, the note and the evidence, and creates no element from it" do
      make_closed_incident(cause: "kit", title: attack, note: other, evidence: { "path" => attack, other => 1 })

      get "/"
      page = board_page

      expect(response.body).to include("&lt;script&gt;alert(1)&lt;/script&gt;")
      expect(response.body).not_to include("<script")
      expect(response.body).not_to include("<img src=x")
      expect(page.css("script")).to be_empty
      expect(page.css("img")).to be_empty
      expect(page.css("[onerror]")).to be_empty
      expect(text_of(page.at_css(".incident-title"))).to eq(attack)
    end

    it "links github_issue_url only when it starts with https://github.com/, and shows anything else as text" do
      make_closed_incident(check_id: "rate_budget", cause: "kit", github_issue_url: "javascript:alert(1)",
                           opened_at: BoardRequests::NOW - 9.hours, closed_at: BoardRequests::NOW - 8.hours)
      make_closed_incident(check_id: "webhook_round_trip", cause: "kit", github_issue_url: "https://github.com/kit/days-since/issues/7")

      get "/"
      page = board_page

      links = page.css("li.incident a").map { |a| a["href"] }
      expect(links).to eq([ "https://github.com/kit/days-since/issues/7" ])
      expect(response.body).not_to match(/href="javascript:/i)
      expect(text_of(page.css("li.incident").last)).to include("javascript:alert(1)")
    end
  end
```

XSS. An incident whose title, note and evidence hold `<script>` and an `onerror` image. The body holds the escaped forms and creates no element from them (the spec checks the parsed document, because the escaped text still contains the letters `onerror=`). A `javascript:` issue address is shown as text and not linked, and an `https://github.com/` address is linked.

```ruby
  describe "the board is open to every browser (review R14)" do
    let(:safari15) { "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/15.6 Safari/605.1.15" }

    it "answers 200 to an old Safari, while /admin keeps its modern-browser gate" do
      get "/", headers: { "User-Agent" => safari15 }
      expect(response).to have_http_status(:ok)

      get "/admin", headers: { "User-Agent" => safari15, "Authorization" => ActionController::HttpAuthentication::Basic.encode_credentials("admin", "dev") }
      expect(response).to have_http_status(:not_acceptable)
    end
  end
```

An old Safari 15 gets 200 on the board and 406 on `/admin`, which proves the board is open to all browsers and `ApplicationController` is unchanged.

```ruby
  describe "the policy stays on the board (review R7)" do
    it "sends no Content-Security-Policy on /up or on /admin" do
      get "/up"
      expect(response.headers["Content-Security-Policy"]).to be_nil

      get "/admin", headers: { "Authorization" => ActionController::HttpAuthentication::Basic.encode_credentials("admin", "dev") }
      expect(response).to have_http_status(:ok)
      expect(response.headers["Content-Security-Policy"]).to be_nil
    end
  end
```

The policy stays on the board: `/up` and `/admin` send no Content-Security-Policy.

```ruby
  describe "the Kit connection keeps its details off the page" do
    it "shows nothing of expires_at, baseline_total or refresh_reuse_accepted" do
      allow(Canary::KitAccess).to receive(:connection_state).and_return(
        { status: "active", expires_at: Time.utc(2027, 1, 1), baseline_total: 150, refresh_reuse_accepted: true }
      )

      get "/"

      expect(response.body).not_to match(/baseline_total|expires_at|refresh_reuse|2027-01-01/)
      expect(response.body).not_to match(/\b150\b/)
    end
  end
end
```

An active connection with an expiry, a baseline of 150 and a reuse flag shows none of them on the page.

### src/spec/requests/milestone_flow_spec.rb
<!-- sha: bec1b44aee5b -->

The end-to-end spec for the milestone feature (AC-031): a real signed webhook is posted, the jobs run, a milestone is recorded and Kit is asked to create the tag and tag the subscriber. Kit is WebMock only, and the delivery is the real captured one.

```ruby
require "rails_helper"
```

`require "rails_helper"` loads Rails and the spec setup.

```ruby
# Slice 3 (CAP-004), AC-031: the whole milestone path through the front door. A signed subscriber.created delivery is
# posted, the stored event is processed, Milestones::Detector reads Kit's total, records the milestone, and
# TagMilestoneJob creates the tag once and tags the subscriber. Kit is WebMock only; the delivery is the real capture.
RSpec.describe "Milestone flow (AC-031)", type: :request do
  include_context "fake kit env"
```

`type: :request` gives the group `post`, `response` and the Active Job helpers. The comment lists the whole path from the signed delivery to the tag.

```ruby
  let(:raw_body) { created_raw_body }
  let(:subscriber_id) { JSON.parse(raw_body).dig("events", 0, "data", "subscriber", "id") }
```

`raw_body` is the real captured delivery body, and `subscriber_id` reads the subscriber id out of it with `JSON.parse(...).dig(...)`, a safe way to walk nested hashes and arrays. Lazy `let`s mean each is computed only when an example asks.

```ruby
  # Posts the delivery and runs the two jobs that matter. only: keeps the delayed RunCheckJob out of the run, because
  # it would add Kit calls and an incident that this example is not about.
  def deliver_and_process
    perform_enqueued_jobs(only: [ ProcessDeliveryJob, TagMilestoneJob ]) do
      post "/webhooks/kit", params: raw_body, headers: webhook_headers(raw_body)
    end
  end
```

`deliver_and_process` posts the delivery with a valid signature (`webhook_headers`) inside `perform_enqueued_jobs(only: [...])`, which runs exactly those two jobs at once and leaves the rest queued. The comment says why `only:` is used: the delayed `RunCheckJob` would add Kit calls and an incident that this example is not about.

```ruby
  def stub_tag_flow(total)
    stub_total(total)
    list = stub_tags_list(kit_body("tags_list")) # the real list: only days-since-canary, no milestone-reader
    create = stub_tag_create
    tag = stub_tag_subscriber(subscriber_id: subscriber_id)
    [ list, create, tag ]
  end
```

`stub_tag_flow(total)` stubs the whole Kit side: the subscriber total, the real tag list (which holds only `days-since-canary`, so the milestone tag is absent), the tag create and the tagging. It returns the three request stubs so the example can count them.

```ruby
  it "records milestone 100 with its time, creates the milestone-reader tag once and tags the delivery's subscriber, and does nothing more when the delivery repeats" do
    milestone_connection(baseline: 98)
    _list, create, tag = stub_tag_flow(100)

    deliver_and_process

    expect(response).to have_http_status(:ok)
    row = Milestone.sole
    expect(row).to have_attributes(threshold: 100, kit_subscriber_id: subscriber_id)
    expect(row.created_at).to be_within(1.minute).of(Time.current)
    expect(row.tagged_at).to eq(Time.utc(2026, 12, 2, 10, 0, 6))
    expect(create.with(body: { "name" => "milestone-reader" }.to_json)).to have_been_requested.once
    expect(tag).to have_been_requested.once
    expect(RunCheckJob).to have_been_enqueued.with("milestone_correctness")

    deliver_and_process # QA-03: the same event id is a no-op

    expect(Milestone.count).to eq(1)
    expect(create).to have_been_requested.once
    expect(tag).to have_been_requested.once
    expect(WebhookEvent.count).to eq(1)
  end
```

AC-031: the baseline is 98 and the total is 100. After one delivery the response is 200, one `Milestone` exists for the delivery's own subscriber, its time is near now, its `tagged_at` is Kit's time, the tag was created once with the right name and the subscriber was tagged once. A delayed correctness run is queued. Then the same delivery is posted again (QA-03: the same Kit event id is a no-op): there is still one milestone, one create and one tag, and one stored event.

```ruby
  it "records no milestone and makes no tag call when the baseline is already 100" do
    milestone_connection(baseline: 100)
    _list, create, tag = stub_tag_flow(100)

    deliver_and_process

    expect(Milestone.count).to eq(0)
    expect(create).not_to have_been_requested
    expect(tag).not_to have_been_requested
    expect(WebhookEvent.sole.processed_at).to be_present
  end
end
```

With a baseline of 100 and a total of 100 nothing is recorded and Kit is never asked to create or tag, but the event is still marked processed.

### src/spec/services/milestones/detector_spec.rb
<!-- sha: 36f5434988d2 -->

Specs for `Milestones::Detector` (AC-030): the milestone rule, errors, privacy and the two-events-at-once guarantee. Kit is faked with WebMock, and the total is usually handed straight in so that the examples test the rule, not HTTP.

```ruby
require "rails_helper"
```

`require "rails_helper"` loads the Rails test setup.

```ruby
# Slice 3 (CAP-004), AC-030: Milestones::Detector, the real CON-days-since-003 section 2.4 rule, I-10 and QA-04.
# A milestone is recorded for every manifest threshold m with baseline < m <= the Kit total, once, and only the insert
# that wins the unique index enqueues the tag job. Kit is WebMock only. Totals are mostly handed in through client:
# (a FixedTotal), so the examples are about the rule and not about HTTP.
RSpec.describe Milestones::Detector, type: :job do
  include_context "fake kit env"
```

`type: :job` is only there so the group gets Active Job's test helpers (`have_been_enqueued`, `enqueued_jobs`, `perform_enqueued_jobs`). `include_context "fake kit env"` loads a shared setup with fake Kit client id and secret and WebMock on, so nothing real is touched.

```ruby
  # A client that only knows the total. A plain object, not a double, because the threaded examples share it.
  FixedTotal = Struct.new(:total) do
    def subscriber_total = total
  end
```

`FixedTotal` is a tiny stand-in for the Kit client that only knows `subscriber_total`. `Struct.new(:total) do ... end` makes a class with one field and lets the block add a method. It is a real object, not a test double, because the threaded examples below share it, and doubles do not work across threads. `def subscriber_total = total` is a one-line method.

```ruby
  let(:now) { Time.utc(2026, 12, 2, 10, 0, 0) }
  let(:thresholds) { Canary::Manifest.milestones }
```

`let` defines a value that is made on first use in each example. `now` is a fixed instant, and `thresholds` reads the real manifest, so the specs follow the contract and not a copy of its numbers.

```ruby
  before { travel_to(now) }
```

`travel_to` freezes the clock at `now` for each example, so `created_at` and the 11-minute delay can be compared exactly.

```ruby
  # One connection with the given baseline; any earlier one is removed so a loop can start again.
  def connect_with(baseline, **attributes)
    KitConnection.delete_all
    milestone_connection(baseline: baseline, **attributes)
  end
```

`connect_with(baseline)` replaces any stored connection with one at that baseline. `KitConnection.delete_all` first lets a loop in a property example start again.

```ruby
  def detect(total, event: make_subscriber_event, **options)
    described_class.call(event, client: FixedTotal.new(total), **options)
  end
```

`detect(total, event:)` calls the real detector with a `FixedTotal`. `event: make_subscriber_event` is a default that is evaluated each call, so each call gets a fresh event unless one is passed.

```ruby
  def recorded = Milestone.order(:threshold).pluck(:threshold)
```

`recorded` is the sorted list of thresholds that have a row. `pluck` returns plain values.

```ruby
  describe "recording (D1 to D6)" do
```

A group for the normal recording rules.

```ruby
    it "D1 records milestone 100 with the event's subscriber when the total goes from 98 to 100, and queues one tag job and one delayed correctness run" do
      connection = connect_with(98)

      detect(100)

      row = Milestone.sole
      expect(row).to have_attributes(kit_connection_id: connection.id, threshold: 100, kit_subscriber_id: MilestoneHelpers::SUBSCRIBER_ID, tagged_at: nil)
      expect(row.created_at).to be_within(1.second).of(now)
      expect(row.updated_at).to be_within(1.second).of(now)
      expect(TagMilestoneJob).to have_been_enqueued.exactly(:once).with(row.id)
      expect(RunCheckJob).to have_been_enqueued.exactly(:once).with("milestone_correctness").at(now + 11.minutes)
    end
```

D1, the main case. A baseline of 98 and a total of 100 records milestone 100 for this event's subscriber, with `tagged_at` empty. The times must equal the frozen `now`, which proves the explicit timestamps work. One tag job is queued with the row id, and one `milestone_correctness` run is queued exactly 11 minutes later (`.at(now + 11.minutes)`). `Milestone.sole` returns the only row or raises.

```ruby
    it "D2 (I-10) gives a baseline of 150 no row for 100, at totals 150, 999 and 1000, and the 1000 row appears at 1000" do
      connect_with(150)

      detect(150)
      detect(999)
      expect(recorded).to eq([])

      detect(1000)
      expect(recorded).to eq([ 1000 ])
    end
```

D2 is the baseline rule: with a baseline of 150, totals of 150 and 999 give nothing, and 1000 gives a row for 1000 only. A baseline above 100 never earns 100.

```ruby
    it "D2 does not record a threshold equal to the baseline, and does record it for a baseline one below" do
      connect_with(100)
      detect(100)
      expect(recorded).to eq([])

      connect_with(99)
      detect(100)
      expect(recorded).to eq([ 100 ])
    end
```

The boundary: a baseline of exactly 100 earns no row at a total of 100, and a baseline of 99 does. The comparison is strictly greater.

```ruby
    it "D3 records nothing, queues nothing and makes one Kit read when the total is below the next threshold" do
      connect_with(98)
      reader = instance_double(Kit::Client, subscriber_total: 99)

      described_class.call(make_subscriber_event, client: reader)

      expect(reader).to have_received(:subscriber_total).once
      expect(Milestone.count).to eq(0)
      expect(enqueued_jobs).to be_empty
    end
```

D3: a total of 99 is below the next threshold. `instance_double(Kit::Client, subscriber_total: 99)` is a strict test double that only allows methods the real class has. The detector makes exactly one read and records and queues nothing.

```ruby
    it "D4 records one row per threshold for a burst (50 to 1500), all with this event's subscriber, and queues three tag jobs and one correctness run" do
      connect_with(50)

      detect(1500)

      expect(Milestone.order(:threshold).pluck(:threshold, :kit_subscriber_id)).to eq(thresholds.sort.map { |m| [ m, MilestoneHelpers::SUBSCRIBER_ID ] })
      expect(enqueued_jobs.count { |job| job[:job] == TagMilestoneJob }).to eq(3)
      expect(enqueued_jobs.count { |job| job[:job] == RunCheckJob }).to eq(1)
    end
```

D4, a burst: a list that jumps from 50 to 1500 passes 100, 1000 and 1337 at once. The expected pairs are built from the manifest, and all three rows carry this event's subscriber. Three tag jobs are queued, and only one correctness run, not three.

```ruby
    it "D5 makes no Kit call and does not touch the token manager when every threshold is at or below the baseline" do
      connect_with(1337)
      allow(Kit::TokenManager).to receive(:fresh_token)

      described_class.call(make_subscriber_event)

      expect(kit_requests).not_to have_been_made
      expect(Kit::TokenManager).not_to have_received(:fresh_token)
    end
```

D5: with a baseline of 1337 nothing is pending, so there is no Kit call and the token manager is not asked for a token. `allow(...).to receive(:fresh_token)` and `not_to have_received` prove that.

```ruby
    it "D5 makes no Kit call either when every pending threshold already has its row" do
      connection = connect_with(50)
      thresholds.each { |m| Milestone.create!(kit_connection_id: connection.id, threshold: m, kit_subscriber_id: 1, tagged_at: now) }

      described_class.call(make_subscriber_event)

      expect(kit_requests).not_to have_been_made
    end
```

D5, second case: every threshold already has a row, so again no Kit call happens. This is what keeps a busy list cheap once the milestones are done.

```ruby
    it "D5 raises nothing and sends nothing for a lost connection when nothing is pending" do
      connect_with(1337, status: "lost")

      expect { described_class.call(make_subscriber_event) }.not_to raise_error
      expect(kit_requests).not_to have_been_made
    end
```

D5, third case: a connection marked lost would normally raise, but with nothing pending the detector never needs a token, so it stays quiet and sends nothing.

```ruby
    it "D6 (sequential repeat) adds no row and no job when a second event reads the same total after the row exists" do
      connect_with(98)

      detect(100)
      detect(100, event: make_subscriber_event(subscriber_id: 7))

      expect(Milestone.sole.kit_subscriber_id).to eq(MilestoneHelpers::SUBSCRIBER_ID)
      expect(enqueued_jobs.count { |job| job[:job] == TagMilestoneJob }).to eq(1)
      expect(enqueued_jobs.count { |job| job[:job] == RunCheckJob }).to eq(1)
    end
```

D6: a second event that reads the same total after the row exists adds no row and queues no more jobs. The first event's subscriber stays on the row.

```ruby
    it "D11 keeps a row that was recorded and re-tags nothing when the total later falls (a deletion)" do
      connect_with(98)
      detect(1000)
      first_jobs = enqueued_jobs.size

      detect(150, event: make_subscriber_event(subscriber_id: 8))

      expect(recorded).to eq([ 100, 1000 ])
      expect(enqueued_jobs.size).to eq(first_jobs)
    end
```

D11: the total later falls (someone deletes subscribers). The recorded rows stay and nothing is tagged again.

```ruby
    it "reads the total with the connection's own access token when no client is handed in" do
      connect_with(98)
      stub = stub_request(:get, KitOauthHelpers::TOTAL_URL).with(headers: { "Authorization" => "Bearer access-old" })
        .to_return(status: 200, body: total_body(100).to_json)

      described_class.call(make_subscriber_event)

      expect(stub).to have_been_requested.once
      expect(recorded).to eq([ 100 ])
    end
  end
```

With no client passed in, the detector builds the real one from the stored token. The stub only matches a request carrying `Authorization: Bearer access-old`, so the example proves the right token was sent.

```ruby
  describe "errors (D8)" do
    before { connect_with(98) }

    {
```

A group for failures. A `before` connects with baseline 98.

```ruby
      "429" => [ { status: 429, body: "" }, Kit::RateLimited ],
      "503" => [ { status: 503, body: "" }, Kit::Unavailable ],
      "a timeout" => [ :timeout, Kit::Unavailable ],
      "a body without total_count (seeded drift)" => [ { status: 200, body: { subscribers: [], pagination: { has_next_page: false, end_cursor: nil, per_page: 1 } }.to_json }, Kit::ShapeDrift ]
    }.each do |name, (answer, error_class)|
```

A table of four Kit failures: 429, 503, a timeout and a 200 answer with no `total_count` (a seeded shape drift). Each is a hash entry of name to `[answer, error class]`, and the block parameters `|name, (answer, error_class)|` unpack the pair.

```ruby
      it "raises #{error_class} and records nothing when the total call answers #{name}" do
        stub = stub_request(:get, KitOauthHelpers::TOTAL_URL)
        answer == :timeout ? stub.to_timeout : stub.to_return(**answer)

        expect { described_class.call(make_subscriber_event) }.to raise_error(error_class)

        expect(Milestone.count).to eq(0)
        expect(enqueued_jobs).to be_empty
      end
    end
```

One generated example per row: the error escapes unchanged, so `ProcessDeliveryJob` can retry, and nothing is written and nothing queued. `to_timeout` makes WebMock raise a timeout. `to_return(**answer)` spreads the hash into keywords.

```ruby
    it "raises Kit::NotConnected when there is no connection, and Kit::ConnectionLost, with no Kit call, when the connection is lost" do
      KitConnection.update_all(status: "lost")
      expect { described_class.call(make_subscriber_event) }.to raise_error(Kit::ConnectionLost)
      KitConnection.delete_all
      expect { described_class.call(make_subscriber_event) }.to raise_error(Kit::NotConnected)

      expect(kit_requests).not_to have_been_made
    end
```

A lost connection raises `Kit::ConnectionLost` with no Kit call, and no connection at all raises `Kit::NotConnected`.

```ruby
    it "logs one line with ids only and does nothing else for an event with no subscriber id" do
      reader = instance_double(Kit::Client, subscriber_total: 100)
      event = WebhookEvent.create!(kit_event_id: "evt-no-subscriber", event_type: "subscriber.created", delivery_id: 1, subscriber_id: nil)

      log = captured_log { described_class.call(event, client: reader) }

      expect(reader).not_to have_received(:subscriber_total)
      expect(Milestone.count).to eq(0)
      expect(log.lines.grep(/evt-no-subscriber/).size).to eq(1)
      expect(log).not_to match(/\b100\b|1000|1337/) # threshold-free
    end
  end
```

An event with no subscriber id: the double must not be asked for a total, no row is written, and exactly one log line mentions the event id. The last line checks that the log holds no threshold numbers.

```ruby
  describe "privacy (D12)" do
```

A privacy group.

```ruby
    it "writes no token, no Kit body and no name to the whole log across a record, a skip and a failed read" do
      connect_with(98)
      stub_request(:get, KitOauthHelpers::TOTAL_URL).to_return({ status: 200, body: total_body(100).to_json }, { status: 503, body: "internal Kit-said-LEAKWORD" })
      silent = WebhookEvent.create!(kit_event_id: "evt-silent", event_type: "subscriber.created", delivery_id: 1, subscriber_id: nil)

      log = captured_log do
        described_class.call(make_subscriber_event) # records 100
        described_class.call(silent) # skipped: no subscriber id
        expect { described_class.call(make_subscriber_event(subscriber_id: 9)) }.to raise_error(Kit::Unavailable)
      end

      expect(log).not_to include("access-old", "refresh-old", "Bearer", "LEAKWORD", "Canary", "canary@example.com")
    end
  end
```

Runs a record, a skip and a failed read inside `captured_log`, which collects everything written to the Rails logger. The failed read answers a 503 whose body contains a made-up word. Afterwards the log must hold no token, no `Bearer`, no part of Kit's body and no name.

```ruby
  # AC-030 and the two-thread rule of CON-003 section 2.4 (QA-04). These groups run without the wrapping test
  # transaction, because a thread has its own database connection and cannot see rows that a still-open transaction
  # has not committed. They clean up by hand. D7 and its guard are plain examples, so a run that leaves out the property
  # examples still has the race check. D10 carries its own :property tag.
  describe "two events at once" do
    self.use_transactional_tests = false

    after do
      Milestone.delete_all
      KitConnection.delete_all
      WebhookEvent.delete_all
      clear_enqueued_jobs
    end
```

A group for real concurrency. `self.use_transactional_tests = false` turns off the usual wrapping test transaction, because a thread has its own database connection and cannot see rows a still-open transaction has not committed. The group has no `:property` tag on purpose. D7 is a plain race check, and a fast run that leaves out the property examples (`--tag ~property`) must still run it. Only D10 below carries the tag. The `after` block deletes everything by hand.

```ruby
    # Runs each block in its own thread, released together, inside the Rails executor. A thread that is stuck fails the
    # example after 20 s instead of hanging the run.
    def run_together(blocks)
      gate = Queue.new
      threads = blocks.map do |block|
        Thread.new do
          gate.pop
          Rails.application.executor.wrap { block.call }
        end
      end
      blocks.size.times { gate << :go }
      threads.each { |thread| raise "a detector thread did not finish in 20 s" unless thread.join(20) }
    end
```

`run_together` starts one thread per block, makes them all wait on a `Queue`, releases them together, and joins them. `Rails.application.executor.wrap` gives each thread a proper Rails context. `thread.join(20)` returns `nil` after 20 seconds, so a stuck thread fails the example instead of hanging the run.

```ruby
    it "D7 records exactly one row and queues exactly one tag job when two events read the same total at once (10 rounds)" do
      10.times do |round|
        Milestone.delete_all
        clear_enqueued_jobs
        connect_with(98)
        events = [ make_subscriber_event(subscriber_id: 1), make_subscriber_event(subscriber_id: 2) ]

        run_together(events.map { |event| -> { described_class.call(event, client: FixedTotal.new(100)) } })

        expect(Milestone.count).to eq(1), "round #{round}"
        expect(enqueued_jobs.count { |job| job[:job] == TagMilestoneJob }).to eq(1), "round #{round}"
        WebhookEvent.delete_all
      end
    end
```

D7: two events read the same total at the same moment, ten times over. Each round must produce exactly one row and exactly one tag job. The unique index decides the winner, and only the winner queues a job.

```ruby
    it "D7 guard: a check-then-insert version of the same step queues the tag job twice, so the example above can tell" do
      connect_with(98)
      ready = Queue.new
      release = Queue.new
      naive = lambda do |connection_id|
        next if Milestone.exists?(kit_connection_id: connection_id, threshold: 100)

        ready << :checked # both threads have looked and seen nothing before either one inserts
        release.pop
        Milestone.insert_all([ { kit_connection_id: connection_id, threshold: 100, kit_subscriber_id: 1 } ])
        TagMilestoneJob.perform_later(0)
      end
      connection_id = KitConnection.current.id
      threads = 2.times.map { Thread.new { Rails.application.executor.wrap { naive.call(connection_id) } } }
      2.times { ready.pop }
      2.times { release << :go }
      threads.each { |thread| raise "a guard thread did not finish in 20 s" unless thread.join(20) }

      expect(Milestone.count).to eq(1) # the index still keeps one row ...
      expect(enqueued_jobs.count { |job| job[:job] == TagMilestoneJob }).to eq(2) # ... but both threads queued the job
    end
```

D7 guard: proof that the example above could fail. A deliberately naive version first checks `exists?` and then inserts, and both threads look before either inserts. The index still keeps one row, but both queue the job, so two tag jobs are found. That is the bug the real detector avoids. `thread.join(20)` answers `nil` when a thread is still running after 20 seconds, so the line raises on `nil` and a stuck thread fails the example instead of letting it carry on and report a wrong count.

```ruby
    # AC-030, two threads: the same oracle as the single-thread property, with the events split over two threads.
    it "D10 property (AC-030, Random.new(1), 15 cases): two threads give the same rows and one tag request per row", :property do
      rng = Random.new(1)
      15.times do |case_number|
        baseline = rng.rand(0..1500)
        totals = Array.new(rng.rand(2..6)) { baseline + rng.rand(0..1400) }.sort
        Milestone.delete_all
        WebhookEvent.delete_all
        clear_enqueued_jobs
        WebMock.reset!
        connect_with(baseline)
        stub_tags_list(tags_body([ MilestoneHelpers::MANIFEST_TAG ]))
        stub_request(:post, %r{/v4/tags/\d+/subscribers/\d+}).to_return(status: 201, body: kit_body("tags_tag_subscriber").to_json)
        events = totals.each_index.map { |i| make_subscriber_event(subscriber_id: 100 + i) }
        halves = totals.each_index.partition(&:even?)

        run_together(halves.map { |indexes| -> { indexes.each { |i| described_class.call(events[i], client: FixedTotal.new(totals[i])) } } })
        perform_enqueued_jobs(only: TagMilestoneJob)

        expected = thresholds.select { |m| baseline < m && m <= totals.max }.sort
        expect(recorded).to eq(expected), "case #{case_number}: baseline #{baseline} totals #{totals}"
        expect(a_request(:post, %r{/v4/tags/\d+/subscribers/\d+})).to have_been_made.times(expected.size)
      end
    end
  end
```

D10: a property example for two threads. A seeded random generator (`Random.new(1)`, so every run is the same) picks 15 baselines and totals. The events are split over two threads, the tag jobs are run, and the rows must equal the thresholds above the baseline and at most the highest total, with exactly one tag request per row.

```ruby
  # AC-030, the property: for any baseline and any non-decreasing totals, a row exists for m exactly when
  # baseline < m <= the last total, and each row is tagged exactly once. 200 cases from a fixed seed.
  describe "the milestone rule as a property", :property do
    let(:fixed_baselines) { [ 0, 1, 98, 99, 100, 101, 150, 999, 1000, 1336, 1337, 5000 ] }
```

The main property group, tagged `:property`. `fixed_baselines` lists edge values that must always be tried, around 100, 1000 and 1337.

```ruby
    it "AC-030 holds for 200 cases (Random.new(1)): rows are exactly the thresholds in (baseline, last total], one tag request each, none at or below the baseline" do
      rng = Random.new(1)
      baselines = fixed_baselines + Array.new(188) { rng.rand(0..2000) }
      tag_any = %r{/v4/tags/\d+/subscribers/\d+}

      baselines.each_with_index do |baseline, case_number|
        connect_with(baseline)
        Milestone.delete_all
        WebMock.reset!
        clear_enqueued_jobs
        stub_tags_list(tags_body([ MilestoneHelpers::MANIFEST_TAG ]))
        stub_request(:post, tag_any).to_return(status: 201, body: kit_body("tags_tag_subscriber").to_json)
        totals = Array.new(rng.rand(1..6)) { rng.rand(0..5000) }.sort
        events = totals.each_index.map { |i| WebhookEvent.create!(kit_event_id: "p#{case_number}-#{i}", event_type: "subscriber.created", delivery_id: 1, subscriber_id: 500 + i) }

        perform_enqueued_jobs(only: TagMilestoneJob) do
          events.each_with_index { |event, i| described_class.call(event, client: FixedTotal.new(totals[i])) }
        end

        expected = thresholds.select { |m| baseline < m && m <= totals.last }.sort
        context = "case #{case_number}: baseline #{baseline}, totals #{totals}"
        expect(recorded).to eq(expected), context
        expect(a_request(:post, tag_any)).to have_been_made.times(expected.size), context
        expect(Milestone.untagged.count).to eq(0), context
        expect(Milestone.where("threshold <= ?", baseline).count).to eq(0), context
      end
    end
  end
end
```

AC-030: 200 cases (12 fixed edges and 188 random ones from a fixed seed). For each case the events arrive with growing totals, and the tag jobs run. The rows must be exactly the thresholds in (baseline, last total], each tagged exactly once, nothing left untagged, and no row at or below the baseline. The message `context` is printed on failure, so a failing case can be rebuilt from its numbers.

### src/spec/spec_helper.rb
<!-- sha: f5a836d73c93 -->

RSpec's own settings file, as generated. It sets how `expect` and mocks behave. Most of its options are commented out. We changed two lines near the top of the `RSpec.configure` block, both added in Slice 2 and explained after the code: `filter_run_excluding :live` and `fail_if_no_examples`.

```ruby
# This file was generated by the `rails generate rspec:install` command. Conventionally, all
# specs live under a `spec` directory, which RSpec adds to the `$LOAD_PATH`.
# The generated `.rspec` file contains `--require spec_helper` which will cause
# this file to always be loaded, without a need to explicitly require it in any
# files.
#
# Given that it is always loaded, you are encouraged to keep this file as
# light-weight as possible. Requiring heavyweight dependencies from this file
# will add to the boot time of your test suite on EVERY test run, even for an
# individual file that may not need all of that loaded. Instead, consider making
# a separate helper file that requires the additional dependencies and performs
# the additional setup, and require it from the spec files that actually need
# it.
#
# See https://rubydoc.info/gems/rspec-core/RSpec/Core/Configuration
RSpec.configure do |config|
  # Live specs call the real Kit; only script/live_checks.sh runs them (SPEC section 5.4).
  config.filter_run_excluding :live
  # A run that selects no example at all (a typo in -e, a wrong path) fails instead of passing on nothing.
  config.fail_if_no_examples = true
  # rspec-expectations config goes here. You can use an alternate
  # assertion/expectation library such as wrong or the stdlib/minitest
  # assertions if you prefer.
  config.expect_with :rspec do |expectations|
    # This option will default to `true` in RSpec 4. It makes the `description`
    # and `failure_message` of custom matchers include text for helper methods
    # defined using `chain`, e.g.:
    #     be_bigger_than(2).and_smaller_than(4).description
    #     # => "be bigger than 2 and smaller than 4"
    # ...rather than:
    #     # => "be bigger than 2"
    expectations.include_chain_clauses_in_custom_matcher_descriptions = true
  end

  # rspec-mocks config goes here. You can use an alternate test double
  # library (such as bogus or mocha) by changing the `mock_with` option here.
  config.mock_with :rspec do |mocks|
    # Prevents you from mocking or stubbing a method that does not exist on
    # a real object. This is generally recommended, and will default to
    # `true` in RSpec 4.
    mocks.verify_partial_doubles = true
  end

  # This option will default to `:apply_to_host_groups` in RSpec 4 (and will
  # have no way to turn it off -- the option exists only for backwards
  # compatibility in RSpec 3). It causes shared context metadata to be
  # inherited by the metadata hash of host groups and examples, rather than
  # triggering implicit auto-inclusion in groups with matching metadata.
  config.shared_context_metadata_behavior = :apply_to_host_groups

# The settings below are suggested to provide a good initial experience
# with RSpec, but feel free to customize to your heart's content.
=begin
  # This allows you to limit a spec run to individual examples or groups
  # you care about by tagging them with `:focus` metadata. When nothing
  # is tagged with `:focus`, all examples get run. RSpec also provides
  # aliases for `it`, `describe`, and `context` that include `:focus`
  # metadata: `fit`, `fdescribe` and `fcontext`, respectively.
  config.filter_run_when_matching :focus

  # Allows RSpec to persist some state between runs in order to support
  # the `--only-failures` and `--next-failure` CLI options. We recommend
  # you configure your source control system to ignore this file.
  config.example_status_persistence_file_path = "spec/examples.txt"

  # Limits the available syntax to the non-monkey patched syntax that is
  # recommended. For more details, see:
  # https://rspec.info/features/3-12/rspec-core/configuration/zero-monkey-patching-mode/
  config.disable_monkey_patching!

  # Many RSpec users commonly either run the entire suite or an individual
  # file, and it's useful to allow more verbose output when running an
  # individual spec file.
  if config.files_to_run.one?
    # Use the documentation formatter for detailed output,
    # unless a formatter has already been configured
    # (e.g. via a command-line flag).
    config.default_formatter = "doc"
  end

  # Print the 10 slowest examples and example groups at the
  # end of the spec run, to help surface which specs are running
  # particularly slow.
  config.profile_examples = 10

  # Run specs in random order to surface order dependencies. If you find an
  # order dependency and want to debug it, you can fix the order by providing
  # the seed, which is printed after each run.
  #     --seed 1234
  config.order = :random

  # Seed global randomization in this process using the `--seed` CLI option.
  # Setting this allows you to use `--seed` to deterministically reproduce
  # test failures related to randomization by passing the same `--seed` value
  # as the one that triggered the failure.
  Kernel.srand config.seed
=end
end
```

RSpec settings. Two lines are ours. `config.filter_run_excluding :live` leaves out every example tagged `:live`, because those call the real Kit and only `script/live_checks.sh` may run them. `config.fail_if_no_examples = true` makes a run that selects no example at all (a typo in `-e`, a wrong path) fail instead of passing on nothing. The `=begin ... =end` block at the end is the generated advice, switched off.

### src/spec/support/fixtures.rb
<!-- sha: d645d5205dba -->

A helper that reads the real Kit captures from `fixtures/external/kit/`. Those files are locked: we never edit them, and specs never invent a Kit response. A module of methods can be added to every spec with `config.include`. See [fixtures](../03-kit.md#the-real-captures-we-test-against).

```ruby
# Reads the real Kit captures from fixtures/external/kit/ (locked; never edit them).
```

The comment explains where the folder is looked for, in this order: the `FIXTURES_DIR` variable (CI sets it), `/fixtures` (the folder `./rd` mounts into Docker) and `../fixtures` relative to `src/` (a plain checkout).

```ruby
# Where the folder is: FIXTURES_DIR, else /fixtures (the Docker mount), else ../fixtures from src/.
module FixtureHelpers
  def fixtures_dir
    candidates = [ ENV["FIXTURES_DIR"], "/fixtures", Rails.root.join("../fixtures").to_s ].compact_blank
    dir = candidates.find { |path| File.directory?(File.join(path, "external", "kit")) }
    dir or raise "No fixtures folder found. Tried: #{candidates.join(', ')}"
  end
```

`fixtures_dir` lists the candidates, drops empty ones with `compact_blank`, and picks the first that has `external/kit` inside. `dir or raise "..."` returns `dir` when it is set and raises a clear error that lists what was tried when it is not.

```ruby
  # The whole capture: { "_capture" => {...}, "body" => {...} }
  def kit_fixture(name)
    JSON.parse(File.read(File.join(fixtures_dir, "external", "kit", "#{name}.json")))
  end
```

`kit_fixture(name)` reads one JSON file and parses it. A capture has a `_capture` part (when and how it was captured) and a `body` part (what Kit sent).

```ruby
  # Just the response body Kit sent.
  def kit_body(name)
    kit_fixture(name).fetch("body")
  end
end
```

`kit_body(name)` gives only the `body`. `fetch("body")` raises if it is missing, where `["body"]` would quietly give `nil`.

```ruby
RSpec.configure { |config| config.include FixtureHelpers }
```

Adds these methods to every spec file.

### src/spec/support/milestone_helpers.rb
<!-- sha: 01b2a48a2a2c -->

Shared helpers for the Slice 3 specs: a connection with a baseline, the WebMock stubs for the Kit tag calls and a stored webhook event. Every body is a real captured fixture with the smallest possible change, and every token is a fake string.

```ruby
# Helpers for the Slice 3 specs (milestones and the two checks that read them): a connection with a baseline, the Kit
```

A comment that says what the file is for. A fixture is a real Kit answer saved to disk, so the specs are tied to what Kit really sends, not to what we guess.

```ruby
# stubs the tag flow talks to, and a stored event. Every stub body is a real fixture with the smallest override.
# Nothing here reads .env and every token is a fake string.
module MilestoneHelpers
```

`module MilestoneHelpers` is a module of helper methods. At the bottom of the file, `RSpec.configure` includes it in every example group, so all specs can call these methods by name.

```ruby
  TAGS_URL = "https://api.kit.com/v4/tags".freeze
  MANIFEST_TAG = "milestone-reader".freeze
  TAG_ID = 26_586_596
  SUBSCRIBER_ID = 4_412_185_600
```

Four constants. `TAGS_URL` is the Kit tags endpoint. `MANIFEST_TAG` is the tag name the manifest holds. `TAG_ID` and `SUBSCRIBER_ID` are ids taken from the real captures. `26_586_596` uses underscores as digit separators, which Ruby ignores. `SUBSCRIBER_ID` is over four billion, so the specs also prove nothing truncates it to 32 bits. `.freeze` stops a string from being changed by accident.

```ruby
  # A connection that is not due for a refresh (30 hours left), so fresh_token makes no Kit call.
  def milestone_connection(baseline:, **attributes)
    make_connection(**{ baseline_total: baseline, expires_at: 30.hours.from_now }.merge(attributes))
  end
```

`milestone_connection(baseline:, **attributes)` builds a stored Kit connection with the given baseline total through `make_connection`. It sets 30 hours left on the token, so `fresh_token` has no reason to refresh and the specs do not need a token URL stub. `**attributes` collects any other keyword (for example `status: "lost"`), and the `**{ ... }.merge(attributes)` spreads the merged hash back into keywords, with the caller's values winning.

```ruby
  def total_body(total)
    kit_body("subscribers_list.total_count").deep_merge("pagination" => { "total_count" => total })
  end

  def stub_total(total)
    stub_request(:get, KitOauthHelpers::TOTAL_URL).to_return(status: 200, body: total_body(total).to_json)
  end
```

`total_body(total)` takes the captured one-subscriber list body and replaces only `pagination.total_count` using `deep_merge`, which merges nested hashes instead of replacing the whole inner hash. `stub_total` turns that into a WebMock stub for the subscribers URL: any GET to it answers 200 with that body.

```ruby
  # The real tags_list body with the given names, ids counting up from TAG_ID.
  def tags_body(names, has_next_page: false)
    body = kit_body("tags_list").deep_dup
    body["tags"] = names.each_with_index.map { |name, i| { "id" => TAG_ID + i, "name" => name, "created_at" => "2026-11-29T13:58:42Z" } }
    body["pagination"]["has_next_page"] = has_next_page
    body
  end
```

`tags_body(names, has_next_page:)` takes the real tags list and swaps in the given names. `names.each_with_index.map { |name, i| ... }` builds one tag hash per name, with ids counting up from `TAG_ID`. `deep_dup` copies the fixture first so one example cannot change another's data. `has_next_page` controls whether Kit says the list has another page.

```ruby
  def stub_tags_list(*bodies)
    stub_request(:get, TAGS_URL).to_return(*bodies.map { |body| { status: 200, body: body.to_json } })
  end
```

`stub_tags_list(*bodies)` stubs `GET /v4/tags`. The star collects several bodies, and `to_return(*list)` makes WebMock answer them in order, one per call and then the last again. Specs use two bodies to model a tag that appears between two lists.

```ruby
  def stub_tag_create(name: MANIFEST_TAG, status: 201)
    body = kit_body("tags_create").deep_merge("tag" => { "name" => name })
    stub_request(:post, TAGS_URL).to_return(status: status, body: body.to_json)
  end
```

`stub_tag_create` stubs the `POST /v4/tags` call with the captured create body and a chosen name and status, which lets a spec answer 422 as well as 201.

```ruby
  def tag_subscriber_url(tag_id: TAG_ID, subscriber_id: SUBSCRIBER_ID)
    "#{TAGS_URL}/#{tag_id}/subscribers/#{subscriber_id}"
  end
```

`tag_subscriber_url` builds the URL for tagging one subscriber with `#{}` interpolation. The ids are plain numbers because the client has already turned them into integers.

```ruby
  def stub_tag_subscriber(tag_id: TAG_ID, subscriber_id: SUBSCRIBER_ID, tagged_at: "2026-12-02T10:00:06Z")
    body = kit_body("tags_tag_subscriber").deep_merge("subscriber" => { "id" => subscriber_id, "tagged_at" => tagged_at })
    stub_request(:post, tag_subscriber_url(tag_id: tag_id, subscriber_id: subscriber_id)).to_return(status: 201, body: body.to_json)
  end
```

`stub_tag_subscriber` stubs that URL with a 201 and the captured body, setting the subscriber id and the `tagged_at` Kit reports. The default time is a fixed string, so specs can compare to it exactly.

```ruby
  # The stubs of the happy path: the tag exists already, and tagging answers 201.
  def stub_tagging(subscriber_id: SUBSCRIBER_ID, tagged_at: "2026-12-02T10:00:06Z")
    stub_tags_list(tags_body([ MANIFEST_TAG ]))
    stub_tag_subscriber(subscriber_id: subscriber_id, tagged_at: tagged_at)
  end
```

`stub_tagging` is the happy path in one call: the tag already exists in the list, and tagging answers 201.

```ruby
  def make_subscriber_event(subscriber_id: SUBSCRIBER_ID, kit_event_id: SecureRandom.uuid)
    WebhookEvent.create!(kit_event_id: kit_event_id, event_type: "subscriber.created", delivery_id: 1, subscriber_id: subscriber_id)
  end
```

`make_subscriber_event` stores a `subscriber.created` webhook event row (ids only) and returns it, with a random UUID as the Kit event id unless one is given. Detector specs hand this row in as the event.

```ruby
  # The Kit-side call counts of one example, for "exactly one tag request".
  def tag_requests = a_request(:post, %r{\Ahttps://api\.kit\.com/v4/tags/\d+/subscribers/\d+\z})
  def kit_requests = a_request(:any, /api\.kit\.com/)
end
```

Two WebMock request matchers, as one-line methods. `tag_requests` matches any call that tags a subscriber, and `kit_requests` matches any call to `api.kit.com`. Specs read them as `expect(kit_requests).not_to have_been_made` to prove that no Kit call happened. The regular expression `%r{...}` form lets the slashes in the URL stay unescaped.

```ruby
RSpec.configure { |config| config.include MilestoneHelpers }
```

Includes the module into every example group.

### src/spec/tasks/kit_milestone_probe_spec.rb
<!-- sha: f57353aaa384 -->

Specs for the rake task `kit:milestone_probe` (AC-033), the live proof only the owner runs. Here it is driven with WebMock and fake tokens, so nothing real is touched.

```ruby
require "rake"
require "rails_helper"
```

`require "rake"` loads the rake library, and `require "rails_helper"` loads Rails.

```ruby
# AC-033 (live, should): kit:milestone_probe is built here and only ever run by the owner. These examples drive it with
# WebMock and fake tokens, so nothing real is touched. The task must refuse unless LIVE_MILESTONE_OK=1, tag only a
# subscriber whose first name is Canary and whose state is active, and print four key=value lines and no token.
RSpec.describe "kit:milestone_probe" do
  include_context "fake kit env"
```

The comment lists the three rules under test: the task refuses unless `LIVE_MILESTONE_OK=1`, it tags only a subscriber whose first name is Canary and whose state is active, and it prints four `key=value` lines and no token.

```ruby
  before(:all) { Rails.application.load_tasks unless Rake::Task.task_defined?("kit:milestone_probe") }

  before { milestone_connection(baseline: 98) }
```

`before(:all)` runs once. `Rails.application.load_tasks` registers the rake tasks (unless they are already defined). A normal `before` stores a connection with baseline 98.

```ruby
  def run_task(env = {})
    task = Rake::Task["kit:milestone_probe"]
    task.reenable
    output = StringIO.new
    original = $stdout
    $stdout = output
    status = nil
    begin
      with_env(env) { task.invoke }
    rescue SystemExit => e
      status = e.status
    ensure
      $stdout = original
    end
    [ output.string, status ]
  end
```

`run_task(env)` runs the task and returns its printed text and exit status. It calls `task.reenable` so the same task can be invoked again, swaps `$stdout` for a `StringIO` to capture what `puts` prints, and wraps the call in `with_env` (a helper that sets environment variables for a block). `exit 1` inside a task raises `SystemExit`, which is caught and its `status` returned. The `ensure` puts the real `$stdout` back whatever happens.

```ruby
  # The captured subscribers_list body holds no subscribers (the account is empty), so one is written by hand with the
  # fields the probe reads. The envelope (pagination) is the captured one.
  def subscribers_body(first_name: "Canary", state: "active", has_next_page: false)
    body = kit_body("subscribers_list").deep_dup
    body["subscribers"] = [ { "id" => MilestoneHelpers::SUBSCRIBER_ID, "first_name" => first_name, "state" => state, "created_at" => "2026-11-29T13:58:45Z" } ]
    body["pagination"]["has_next_page"] = has_next_page
    body
  end
```

The captured subscribers list holds no subscribers (the account is empty), so one is written by hand with the fields the probe reads plus the required `created_at`. The captured envelope is kept, so the shape check still passes. The comment says so.

```ruby
  def stub_subscribers(body) = stub_request(:get, "https://api.kit.com/v4/subscribers").to_return(status: 200, body: body.to_json)
```

`stub_subscribers` stubs the subscribers endpoint with that body.

```ruby
  it "refuses without LIVE_MILESTONE_OK=1, exits 1 and sends nothing to Kit" do
    out, status = run_task("LIVE_MILESTONE_OK" => nil)

    expect(out).to include("LIVE_MILESTONE_OK=1")
    expect(status).to eq(1)
    expect(kit_requests).not_to have_been_made
  end
```

Without the variable the task prints a message naming `LIVE_MILESTONE_OK=1`, exits with 1 and sends nothing to Kit. `with_env` given `nil` removes the variable.

```ruby
  it "refuses for any other value than 1" do
    _out, status = run_task("LIVE_MILESTONE_OK" => "yes")

    expect(status).to eq(1)
    expect(kit_requests).not_to have_been_made
  end
```

Any other value, such as `yes`, is also a refusal. Only the exact string `1` counts.

```ruby
  it "prints total_count, subscriber_id, tag_id and tagged_at after tagging the first active canary, and never a token" do
    stub_total(2)
    stub_subscribers(subscribers_body)
    stub_tags_list(tags_body([ "milestone-reader" ]))
    tag = stub_tag_subscriber

    out, status = run_task("LIVE_MILESTONE_OK" => "1")

    expect(status).to be_nil
    expect(out.lines.map(&:chomp)).to eq([ "total_count=2", "subscriber_id=#{MilestoneHelpers::SUBSCRIBER_ID}", "tag_id=#{MilestoneHelpers::TAG_ID}", "tagged_at=2026-12-02T10:00:06Z" ])
    expect(tag).to have_been_requested.once
    expect(out).not_to include("access-old", "refresh-old", "Bearer", "@")
  end
```

With the opt-in and a Canary subscriber on the first page, the task prints exactly four lines in order and tags the subscriber once. The output must hold no token, no `Bearer` and no `@`.

```ruby
  it "exits 1 with 'no canary subscriber' and tags nobody when the first page holds no active Canary (even when there is a next page)" do
    stub_total(2)
    stub_subscribers(subscribers_body(first_name: "Reader", has_next_page: true))
    tag = stub_tag_subscriber

    out, status = run_task("LIVE_MILESTONE_OK" => "1")

    expect(status).to eq(1)
    expect(out).to include("no canary subscriber")
    expect(tag).not_to have_been_requested
    expect(a_request(:post, /api\.kit\.com/)).not_to have_been_made
  end
```

The first page has no active Canary (the first name is Reader), even though there is a next page. The task prints that there is no canary subscriber, exits 1 and sends no POST at all, so it never tags a real reader.

```ruby
  it "does not tag a Canary whose state is not active" do
    stub_total(2)
    stub_subscribers(subscribers_body(state: "cancelled"))

    out, status = run_task("LIVE_MILESTONE_OK" => "1")

    expect(status).to eq(1)
    expect(out).to include("no canary subscriber")
  end
```

A Canary who is `cancelled` is not tagged either.

```ruby
  it "exits 1 and prints the error class, not Kit's words, when a Kit call fails" do
    stub_request(:get, KitOauthHelpers::TOTAL_URL).to_return(status: 429, body: "")

    out, status = run_task("LIVE_MILESTONE_OK" => "1")

    expect(status).to eq(1)
    expect(out).to include("Kit::RateLimited")
    expect(out).not_to include("access-old")
  end
end
```

If a Kit call fails (a 429 on the total), the task prints the class name `Kit::RateLimited` and exits 1, and shows no token.

### src/spec/tasks/kit_register_webhook_spec.rb
<!-- sha: e4196a659f9b -->

Specs for the rake task `kit:register_webhook` (decision D-19), which the owner runs once against the real Kit. Here it is driven with WebMock and a fake token, so nothing real is touched. The examples cover the four promises of the task: it refuses without the owner's go, it creates nothing twice, it prints the secret exactly once, and it never logs the secret.

```ruby
require "rake"
require "rails_helper"

# D-19: kit:register_webhook creates the webhook endpoint through the OAuth connection, because the endpoint made with
# the API key (6030) is invisible to the OAuth token. Only the owner runs it. These examples use WebMock and a fake
# token, so nothing real is touched. It must refuse without REGISTER_WEBHOOK_OK=1, create nothing when an endpoint for
# the same url and event already exists, and print the secret once (labelled) and never log it.
```

The two `require`s load Rake and Rails. The comment gives the aim. `RSpec.describe "kit:register_webhook"` names the group with a string because there is no class.

```ruby
RSpec.describe "kit:register_webhook" do
  let(:list_url) { "https://api.kit.com/v4/webhook_endpoints" }
  let(:target) { "https://rails.pprasai.io/webhooks/kit" }
  let(:secret) { "whsec_SPEC_ONLY_secret" }
  let(:env) { { "REGISTER_WEBHOOK_OK" => "1", "PUBLIC_BASE_URL" => "https://rails.pprasai.io" } }
  let(:created) { kit_body("webhook_endpoints_create").deep_dup.tap { |b| b["webhook_endpoint"].merge!("id" => 7001, "secret" => secret) } }
  let(:log) { StringIO.new }
```

Shared test data. `list_url` is the one Kit address both calls use (GET lists, POST creates). `target` is what the task must register. `secret` is a fake. `env` holds the two settings the task reads. `created` is the real captured create body with the id changed to 7001 and the fake secret put in (`merge!` changes the nested hash in place; the copy was made with `deep_dup` first). `log` is a `StringIO`, an in-memory file, that will collect every log line.

```ruby
  before(:all) { Rails.application.load_tasks unless Rake::Task.task_defined?("kit:register_webhook") }

  before do
    WebMock.disable_net_connect!
    client = Kit::Client.new(access_token: "tok_SPEC_ONLY_fake", logger: Logger.new(log))
    allow(Canary::KitAccess).to receive(:client).and_return(client)
    allow(Rails.logger).to receive(:info).and_wrap_original { |m, *a, &b| log.puts(a.first || b&.call); m.call(*a, &b) }
  end
```

`before(:all)` loads the rake tasks once. The `before` block turns real network off (`disable_net_connect!`), builds a real `Kit::Client` with a fake token and our `log` as its logger, and makes `Canary::KitAccess.client` return it, so no stored connection is needed. The last line wraps `Rails.logger.info` so that everything the app logs while the task runs is also copied into `log`. `and_wrap_original` runs the original method after our code, which keeps normal logging working.

```ruby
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
```

`run_task` runs the task and returns what it printed and its exit status. It swaps `$stdout` for a `StringIO` (and puts it back in `ensure`, which always runs), calls `with_env` to set the environment variables for the block, and catches `SystemExit`, the error that `exit 1` raises, so the example sees the code instead of ending. `task.reenable` lets the same task run again in the next example.

```ruby
  def stub_list(endpoints)
    body = kit_body("webhook_endpoints_list").deep_dup.merge("webhook_endpoints" => endpoints)
    stub_request(:get, list_url).to_return(status: 200, body: body.to_json)
  end

  def stub_create = stub_request(:post, list_url).to_return(status: 201, body: created.to_json)
```

Two stub helpers. `stub_list` takes the captured list body and swaps in the endpoints the example wants. `stub_create` answers the POST with 201 and the `created` body. The one-line `def ... = expression` form is Ruby's endless method.

```ruby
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
```

The refusal examples. With no `REGISTER_WEBHOOK_OK`, or any value that is not exactly `1`, the task prints a message that names the variable, exits with 1 and makes no request to api.kit.com. `a_request(...)` with `not_to have_been_made` is WebMock's way to say nothing was sent.

```ruby
  it "refuses when PUBLIC_BASE_URL is missing or not https, and sends nothing" do
    [ nil, "", "http://rails.pprasai.io" ].each do |bad|
      out, status = run_task(env.merge("PUBLIC_BASE_URL" => bad))

      expect(status).to eq(1), bad.inspect
      expect(out).to include("PUBLIC_BASE_URL")
    end
    expect(a_request(:any, /api\.kit\.com/)).not_to have_been_made
  end
```

A missing, empty or non-https `PUBLIC_BASE_URL` also stops the task before any request. The loop covers three bad values, and the failure message includes the value (`bad.inspect`) so a failing one can be found.

```ruby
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
```

The happy path. The task must list once and then create once, and the create body must be exactly the captured shape with the target `https://rails.pprasai.io/webhooks/kit`. The second example also asks Rails to recognise `POST /webhooks/kit` (`recognize_path`), so if the route is renamed this example fails, and it proves a trailing slash on the base does not produce `//webhooks`.

```ruby
  it "prints the id, the target url, the event, the status and the labelled secret, and nothing else from Kit" do
    stub_list([])
    stub_create

    out, = run_task

    expect(out).to include("endpoint_id=7001", "target_url=#{target}", "event=subscriber.created", "status=active")
    expect(out).to match(/^SECRET \(copy into the VPS \.env as KIT_WEBHOOK_SECRET, shown once\): #{secret}$/)
    expect(out).not_to include("Webhook 1", "creator", "tok_SPEC_ONLY_fake")
    expect(out.scan(secret).length).to eq(1)
  end
```

The output rules. The four `key=value` lines are there, and the secret appears in one line that starts with `SECRET (copy into the VPS .env as KIT_WEBHOOK_SECRET, shown once): `. `out.scan(secret).length` is 1, so the secret is printed once. The task must not print Kit's other fields (the name `Webhook 1`, the source `creator`) or the token.

```ruby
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
```

Idempotency. When the list already holds an endpoint with our url and event, here with id 6999, the task prints its four lines and the words `already registered`, makes no create request and prints no secret line. In the second example the existing endpoints have another url or another event, so they do not count and the task creates.

```ruby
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
```

Two safety examples. When the list has a next page the task refuses to create, because a match could be on the unread page. And after a normal run the collected log holds neither the secret nor the token.

```ruby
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
```

The three failure examples. A 422 whose message contains `whsec_LEAK` must print only the class `Kit::Unprocessable` and the status 422, so Kit's words never reach the screen. A create answer without a `secret` is a `Kit::ShapeDrift`: the task prints the class and tells the owner to run it again, and exits with 1. A missing connection (`Kit::NotConnected`) prints `not connected` and exits with 1, with no stack trace.


### src/spec/tasks/kit_ping_spec.rb
<!-- sha: b7e326d40c1e -->

The spec for `bin/rails kit:ping`. The client is replaced by a stand-in here, because the spec is about what the task prints, not about Kit. Most examples use that stand-in; the one about the token also runs the real client against WebMock. The real call is checked by running the task by hand.

```ruby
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
```

Loads Rails and Rake. `let` values: a fake token that must never be printed, the task object, and the account id from the real capture. `before(:all)` loads the app's rake tasks once. The plain `before` allows the task to run again (`reenable`) and fakes `KIT_TEST_ACCESS_TOKEN` in the environment.

```ruby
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
```

A helper that runs the task with standard output swapped for a string, catches `SystemExit` (what `exit 1` raises) and returns both what was printed and the exit status. It always puts standard output back in the `ensure` part.

```ruby
  it "prints the HTTP status and the account id" do
    client = instance_double(Kit::Client, account: kit_body("account_get"), last_status: 200)
    expect(Kit::Client).to receive(:new).with(hash_including(access_token: token)).and_return(client)

    out, status = run_task
    expect(out).to eq("kit:ping GET /v4/account: HTTP 200, account id #{account_id}\n")
    expect(status).to be_nil
  end
```

With a stand-in client that returns the real account body and status 200, the task must print exactly one line with the status and the real account id, and must not exit.

```ruby
  it "never prints the token" do
    client = instance_double(Kit::Client, account: kit_body("account_get"), last_status: 200)
    allow(Kit::Client).to receive(:new).and_return(client)
    out, = run_task
    expect(out).not_to include(token)
  end
```

The output must not contain the token.

```ruby
  it "prints the typed error and exits 1 on 401, still without the token" do
    client = instance_double(Kit::Client)
    allow(client).to receive(:account).and_raise(Kit::Unauthorized.new("The API key is invalid", status: 401))
    allow(Kit::Client).to receive(:new).and_return(client)

    out, status = run_task
    expect(out).to eq("kit:ping GET /v4/account: Kit::Unauthorized (HTTP 401): The API key is invalid\n")
    expect(out).not_to include(token)
    expect(status).to eq(1)
  end
```

A client that raises `Kit::Unauthorized` makes the task print the class, status and message, exit with code 1, and still not show the token.

```ruby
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
```

This time the real `Kit::Client` runs, with WebMock answering 401, then 500, then a read timeout. In each case the output starts with `kit:ping GET /v4/account: Kit::`, exits 1 and never contains the token.

```ruby
  it "prints the typed error without a status when there was none (timeout)" do
    client = instance_double(Kit::Client)
    allow(client).to receive(:account).and_raise(Kit::Unavailable, "Kit did not answer: TimeoutError")
    allow(Kit::Client).to receive(:new).and_return(client)

    out, status = run_task
    expect(out).to eq("kit:ping GET /v4/account: Kit::Unavailable: Kit did not answer: TimeoutError\n")
    expect(status).to eq(1)
  end
```

An error with no status (a timeout) prints without the "HTTP" part.

```ruby
  it "says what is missing when KIT_TEST_ACCESS_TOKEN is not set, and exits 1" do
    allow(ENV).to receive(:[]).with("KIT_TEST_ACCESS_TOKEN").and_return(nil)
    expect(Kit::Client).not_to receive(:new)

    out, status = run_task
    expect(out).to eq("kit:ping needs KIT_TEST_ACCESS_TOKEN in the environment (see .env.example)\n")
    expect(status).to eq(1)
  end
end
```

With no token in the environment, the task explains what is needed, never builds a client, and exits 1.

### src/spec/support/webhook_signing.rb
<!-- sha: b087e9cb14bc -->

Helpers that sign a delivery the way Kit does, so specs can play Kit. See [how a delivery is signed](../03-kit.md#webhooks-how-a-delivery-is-signed-slice-1).

```ruby
  def sign_delivery(raw_body, secret: TEST_SECRET, t: Time.now.to_i)
    "t=#{t},v1=#{OpenSSL::HMAC.hexdigest('SHA256', secret, "#{t}.#{raw_body}")}"
  end
```

Returns the `X-Kit-Signature` value: `t=`, the time, `,v1=`, and the HMAC-SHA256 of `"<t>.<body>"` as hex. `TEST_SECRET` is `test_webhook_secret`. Specs use this secret and never a value from `.env`.

`webhook_headers` builds the four headers of a Kit delivery (User-Agent `Kit-Webhooks/2.0`, content type, `X-Kit-Delivery`, signature) and lets a spec swap any of them. `created_raw_body` and `tag_added_raw_body` read the real captured bodies from the fixtures. `build_delivery` makes a body from a list of `{id:, type:, subscriber_id:}` hashes, for specs that need many events.

```ruby
RSpec.configure do |config|
  config.include WebhookSigning

  config.around do |example|
    ...
  end
end
```

`config.include` adds the helpers to every spec. `config.around` wraps every example. It saves the two secret variables, sets `KIT_WEBHOOK_SECRET` to the test secret, deletes `KIT_WEBHOOK_SECRET_PREVIOUS`, runs the example, and restores the originals in an `ensure` (which runs even when the example fails). This matters because `./rd` loads `.env`, so the real secret is in the test process. No spec may depend on it or print it.

### src/spec/support/time_helpers.rb
<!-- sha: 68c8e999e900 -->

Adds Rails' `travel_to` and `travel` to every spec (`ActiveSupport::Testing::TimeHelpers`) and calls `travel_back` after each example so a fake clock never leaks into the next one. See [time travel in specs](../02-rails.md#time-travel-in-specs).

### src/spec/lib/webhooks/signature_spec.rb
<!-- sha: 93832e99d193 -->

Tests `Webhooks::Signature` on its own (CON-days-since-002 I-02). The helper `verify(header, body, now:)` wraps the call. The examples, in groups:

- **The test vector.** `sign_delivery` over the 307-byte fixture body at `t=1795961459` must equal the fixed header from the contract, and `verify` must accept it. A changed fixture would fail the length check.
- **One byte changes.** A different character in the body, in `t`, or in the secret each give `:bad_signature`.
- **Malformed headers.** A table of bad headers (`v0`, uppercase hex, the redacted capture, 63 and 65 digits, no `t`, 8 or 12 digit `t`, a trailing newline, empty, `nil`). The loop `{...}.each do |label, header| it "..." do ... end end` creates one example per row. Each must give `:bad_signature` and not raise. One more example reads the schema file and checks its pattern is the one we copied into the code, and another proves a bad header with an old `t` is `bad_signature`, not `stale`.
- **Leading zero.** A header with `t=01795961459`, signed over those exact digits, verifies.
- **The window.** Exactly 300 seconds old or ahead is `:ok`, 301 either way is `:stale`, and a stale delivery with a wrong `v1` is `:stale` without any compare being called (`expect(...).not_to receive(:secure_compare)`).
- **Constant-time compare.** `expect(ActiveSupport::SecurityUtils).to receive(:secure_compare).at_least(:once).and_call_original` fails if the code is changed to use `==`.
- **Rotation.** With `KIT_WEBHOOK_SECRET_PREVIOUS` set, a signature from the previous secret passes and one from a third secret fails. With it unset or blank, the previous secret fails.
- **Empty secret.** With the secret unset, empty or blank, nothing verifies, not even a delivery signed with the empty string.

Slice 4 change: Slice 4 adds tests for `sign`: it reproduces the CON-002 section 5 vector and refuses a blank secret.

### src/spec/requests/webhooks_signature_spec.rb
<!-- sha: 21875485ee5b -->

The request spec for `POST /webhooks/kit`. It sends real requests through the whole Rails stack (`type: :request`). It covers every row of the contract's response table, and it is the check for AC-020 and AC-025. Example names that contain `malformed` or `too_large` are picked by the acceptance check's `-e` filter.

```ruby
  before do
    WebMock.disable_net_connect!
    Rails.logger.broadcast_to(Logger.new(log_io))
  end

  after do
    Rails.logger.stop_broadcasting_to(Rails.logger.broadcasts.last)
    expect(WebMock).not_to have_requested(:any, /.*/)
  end
```

Before each example, network calls are blocked and a second logger writing into a `StringIO` is attached to the Rails logger, so the spec sees the whole Rails log. After each example the logger is detached and the spec asserts that no HTTP request was made at all (I-06: no Kit call in the request).

Helpers: `deliver` posts a raw body with signed headers, `expect_refused(status, error)` checks status, body, that the body matches the `RESPONSE` schema, zero rows and zero jobs, and `expect_still_working` posts a fresh valid delivery to prove the endpoint still answers 200 after a refusal.

The groups:

- **Frozen clock.** Every example runs with `freeze_time`, so "now" is one value and a `t` of now plus or minus 301 cannot flip across a second boundary (the replay example calls `travel_back` first, because it moves the clock itself). The capture logger is kept in a `let`, and that exact logger is detached afterwards.
- **A valid delivery.** One row with exactly the fixture's values, one job whose arguments are `[[event id]]`. The same delivery again gives `duplicates: 1`, no new row, no new job. A mix of seen and new ids enqueues only the new one. A repeated id inside one body counts as a duplicate. An event with `data: {}` stores `subscriber_id` `nil`. A `created` value that is not a date stores `nil` and still gives 200. The real tag-added capture is accepted. 100 events are accepted.
- **An enqueue that fails, and a delivery that arrives again.** The job setting `enqueue_after_transaction_commit` must be `false`. With `perform_later` stubbed to raise, the rows are rolled back and the answer is 500 (the example sets `show_exceptions` to `:all` for it, because a spec normally re-raises an unexpected error). A repeated delivery 4 minutes later queues nothing, 6 minutes later queues the still-unprocessed id again, and an old but processed row is not queued.
- **Refusals.** Missing, empty and wrong `v1`: 401 `bad_signature`. `t` 301 seconds old or ahead: 401 `stale`. A replay at 300 seconds (with `travel_to`) gives 200 with `duplicates: 1`, and at 301 seconds gives 401 `stale`. A stale body that is not JSON is `stale`, not 400, which proves the signature is checked before parsing.
- **Order of work.** An oversized body with a wrong signature is 413, so size comes first. Two spies prove that `JSON.parse` and `ActiveSupport::JSON.decode` are never called for an unsigned, stale or wrong-signature body, and that for a valid delivery `Signature.verify` is called before `JSON.parse` (`.ordered`). Note that the fixture is read before the spy starts, because loading a fixture itself calls `JSON.parse`.
- **malformed.** A table of bodies (not JSON, a list, scalars, empty events, bad id, string subscriber id, no `delivery_id`, nesting 200 deep, invalid UTF-8). Each is 400 `malformed`, with no rows, no job, a log line that contains the delivery number and none of `Canary2`, `first_name`, `email_address`, `canary@example.com` or `"events"`. Then 101 events, and a check that a hostile `X-Kit-Delivery` (empty, letters, a newline, an email, 40 digits, missing) is logged as `unknown`.
- **too_large.** A signed body of 1 MiB plus 1 byte is 413. A body of exactly 1 MiB is not refused for size (it fails later as malformed), which proves the boundary. A body with no `Content-Length` (sent in chunks) is also 413: `rack-test` always adds a length, so the example builds the request by hand with `Rack::MockRequest.env_for`, deletes `CONTENT_LENGTH`, sets `Transfer-Encoding: chunked` and calls `Rails.application.call(env)`. Another example proves the body is never read when `Content-Length` already says it is too big (`expect_any_instance_of(ActionDispatch::Request).not_to receive(:raw_post)`).
- **The Rails log.** After a valid delivery and several refusals, the whole log holds none of the sensitive words. This is the example that fails without the `process_action` override.
- **Secrets and content types.** The previous secret is accepted. With no secret set, a delivery signed with `""` is 401. The same bytes sent as `text/plain` or `application/x-www-form-urlencoded` still verify, which proves the HMAC input is the raw bytes. An old-Chrome user agent gets 200 when signed and 401 JSON (not an HTML 406) when unsigned.

### src/spec/requests/csrf_spec.rb
<!-- sha: f4214142c9c1 -->

Proves that CSRF protection is skipped for the webhook action and nowhere else (I-09). The test environment turns forgery protection off, so an `around` hook turns it on for each example and restores it after. The first example checks it really is on, so the next ones are not trivially true.

A token-less, correctly signed `POST /webhooks/kit` must still give 200. For the other half, the admin route does not exist until Slice 4, so the file defines a small `CsrfProbeController < ApplicationController` and uses `with_routing` to draw `PATCH /admin/incidents/:id` to it for one example. A POST with `_method=patch` (Rack turns it into a PATCH) and valid basic auth but no token must give 422. When the admin controller arrives in Slice 4 the example moves to the real route.

Slice 4 change: Slice 4 replaces the probe controller with the real example: a token-less POST with `_method=patch` and valid basic auth to `/admin/incidents/:id` gets 422 and the incident is unchanged.

Review fix 5 change: both CSRF examples now assert the exception class, `ActionController::InvalidAuthenticityToken`, read from the `process_action.action_controller` notification (amendment 41), so a 422 from some other cause cannot pass. A new example sends a JSON PATCH with no `X-CSRF-Token` and expects the same class (amendment 38).

Evaluator fix change: a new group, "the order of the checks", proves the password is asked before the token. With the forgery check on, a PATCH with no password and no token gets 401, and so does one with a wrong password. The right password and no token gets 422 with `InvalidAuthenticityToken`. The right password with the token read from the `/admin` page gets 200 and classifies the incident. In every refused case the incident is unchanged and, for the 401 cases, no token exception was raised at all.

### src/spec/jobs/process_delivery_job_spec.rb
<!-- sha: 3503e1450765 -->

Tests `ProcessDeliveryJob` and idempotency (I-05, QA-03) and holds the property test for AC-021. The handlers are replaced with spies (`allow(Milestones::Detector).to receive(:call) { ... }`), which record each call. The job is the thing under test, not the handlers.

- **Dispatch.** `subscriber.created` calls the detector then the round trip, once, with the row (`.ordered`). A tag event calls neither. An unknown type calls neither, is kept, and is logged once per type per run. An id with no row is ignored.
- **Running twice** calls the handlers zero more times, because of the `processed_at` guard.
- **A handler that raises.** The job raises, `processed_at` stays `nil` for that event and the next one, and no handler runs for the second event. After the fault is removed a re-run calls the detector once for each, and a third run calls nothing. In Slice 1 another example checked that the job has no `retry_on`; Part B replaced it (see below).
- **Through the endpoint.** The same delivery posted twice, and one event id arriving in two different deliveries, each give one row and one handler call.
- **The property test** (tagged `:property`). `Random.new(1)` is a random generator with a fixed seed that only this test uses (passed to `rand` and `sample`), so the run is the same every time and the global generator is left alone. It runs 250 cases. Each case makes a pool of 10 ids with a fixed type each, builds 1 to 8 deliveries of 1 to 5 events drawn from the pool (so ids repeat inside and across deliveries), posts each signed, and performs the queued jobs after every post or, half of the time, all at the end. Checks: one row per distinct id, the `received` totals add up to the number of distinct ids, `duplicates` equals events sent minus distinct ids, and each `subscriber.created` id has exactly one detector call and one round-trip call, while other types have none. A plain `250.times` loop does the job of a property-testing library.

Review fix 1 change: the property test now runs 200 cases (it was more), each with 1 to 5 deliveries, from `Random.new(1)`. That keeps the case count above the brief's 200 and the run time down.

**Part B change: the job now retries, for two errors only.** The old example "does not retry by itself" (the job's `rescue_handlers` list is empty) was replaced by four examples, because the frozen contract (CON-days-since-001 section 7) says the job retries when Kit does not answer, and `KitRetry` now does that.

```ruby
    it "retries Kit rate limit and outage errors only, nothing else (KitRetry)" do
      expect(described_class.rescue_handlers.map(&:first)).to contain_exactly("Kit::RateLimited", "Kit::Unavailable")
    end
```

`rescue_handlers` is the list of `rescue_from` rules a job class holds, each as a pair of the error class name and a handler. `map(&:first)` takes the names. The job must handle exactly `Kit::RateLimited` and `Kit::Unavailable`, which are the two errors waiting can heal. `contain_exactly` ignores order but not extra or missing names.

```ruby
    it "queues a retry, and leaves the event unprocessed, when the Detector raises Kit::RateLimited or Kit::Unavailable" do
      [ Kit::RateLimited.new("slow down", retry_after: 30), Kit::Unavailable.new("Kit answered 503", status: 503) ].each do |error|
        event = make_event
        allow(Milestones::Detector).to receive(:call).and_raise(error)

        expect { described_class.perform_now([ event.kit_event_id ]) }.not_to raise_error

        expect(event.reload.processed_at).to be_nil
        expect(described_class).to have_been_enqueued.with([ event.kit_event_id ])
        clear_enqueued_jobs
      end
    end
```

For each of the two errors the detector is replaced by a stub that raises it (`allow(...).to receive(:call).and_raise(error)`). Running the job must not raise, because `KitRetry` caught the error. The event stays unprocessed (`processed_at` is `nil`), and one new run of the same job with the same event ids is queued. `clear_enqueued_jobs` empties the test queue between the two loops.

```ruby
    it "does not retry any other error: it raises, so the job lands in the failed table" do
      event = make_event
      allow(Milestones::Detector).to receive(:call).and_raise(Kit::Unauthorized.new("no", status: 401))

      expect { described_class.perform_now([ event.kit_event_id ]) }.to raise_error(Kit::Unauthorized)
      expect(described_class).not_to have_been_enqueued
    end
```

A 401 is not healed by waiting, so the error escapes and nothing is queued. In production that puts the job in Solid Queue's failed table, where /admin shows it.

```ruby
    # Review M2: Kit's 401 text can hold a name or an email, and Active Job writes the error message to the log.
    it "keeps Kit's error text out of the log and out of the raised error, as TagMilestoneJob does" do
      event = make_event
      allow(Milestones::Detector).to receive(:call).and_raise(Kit::Unauthorized.new("Kit-said-LEAKWORD owner@example.org", status: 401))

      log = captured_log do
        expect { described_class.perform_now([ event.kit_event_id ]) }.to raise_error(Kit::Unauthorized) { |error| expect(error.message).not_to include("LEAKWORD") }
      end

      expect(log).not_to include("LEAKWORD", "owner@example.org")
    end
```

The Detector is replaced by a stub that raises a `Kit::Unauthorized` whose message holds a made-up word and an email, the way a real 401 body could. `captured_log` collects everything written to the Rails log while the block runs. The job must still raise a `Kit::Unauthorized` (so it reaches the failed table), but `raise_error(...) { |error| ... }` also gets the error that was raised, and its message must not hold the word. After the block the log must hold neither the word nor the email. This is the same promise `TagMilestoneJob` had, now shared through `KitRetry`.

```ruby
    it "runs only the rows that are still unprocessed when a retry comes (the first event is not handled twice)" do
      first = make_event
      second = make_event
      attempts = 0
      allow(Milestones::Detector).to receive(:call) do |event|
        calls << [ :detector, event.kit_event_id ]
        raise Kit::Unavailable.new("Kit answered 503", status: 503) if event == second && (attempts += 1) == 1
      end

      described_class.perform_now([ first.kit_event_id, second.kit_event_id ]) # first done, second raised and queued a retry
      described_class.perform_now([ first.kit_event_id, second.kit_event_id ]) # the retry

      expect(calls.select { |kind, _| kind == :detector }.map(&:last)).to eq([ first.kit_event_id, second.kit_event_id, second.kit_event_id ])
      expect([ first, second ].map { |e| e.reload.processed_at }).to all(be_present)
    end
```

This is what makes the retry safe. Two events arrive together. The stub raises 503 for the second event on its first attempt only (`attempts += 1` counts the tries, and `&&` makes the raise conditional). The first run handles the first event and marks it processed, then fails on the second. The second run is the retry with the same ids, and it must skip the first event, which is already processed, and handle only the second. The recorded calls must read first, second, second: three handler calls, not four. At the end both events are processed. `calls` is a list the spec fills in so the order of calls can be compared. `all(be_present)` checks every item in a list.

### src/spec/performance/webhook_latency_spec.rb
<!-- sha: 92d0f82e00ce -->

The latency check, AS QA-01 and AC-022. The first example builds 50 deliveries of 100 events each with fresh UUIDs (so every post inserts 100 real rows, about 14 KB each), posts them one by one, and times each with `Process.clock_gettime(Process::CLOCK_MONOTONIC)`, a clock that never jumps. It checks every answer is 200 with `received: 100`, prints p50, p95 and max, and asserts p95 under 1 second and max under 10. The numbers are for the Docker container's SQLite, not the VPS. Jobs are not performed.

The limits are `let` values, not constants, so they do not leak into other specs. The two helpers `percentile` (nearest rank: `sorted[(fraction * n).ceil - 1]`) and `verdict` are shared. The second example is the proof that the check can fail: it replaces `Webhooks::Ingest.call` with a stub that sleeps 1.1 seconds, posts 3 deliveries, and asserts the verdict is `:fail`. That is cheap (about 4 seconds), unlike a stub sleeping per insert, which would take two minutes.

### src/spec/architecture/privacy_spec.rb
<!-- sha: a9c953d7fbb6 -->

QA-07 and I-07: no email, name, fields, payload or raw body is stored. `forbidden_column?` holds the rule (a name matching `email`, `payload`, `raw_body` or `first_name`, or exactly `fields`) so the real check and its self-test use the same code. One example checks that the parameter log filter hides `first_name`, `fields` and an email key. One example scans every column of every table in the database. One checks the rule on sample names. One pins `webhook_events` to exactly the contract's columns plus `id` and the timestamps. The last posts the real fixture (which holds `canary@example.com` and `Canary2`, and the example first asserts that) and checks that the stored rows, as JSON, hold neither, nor anything that looks like an email. The part of QA-07 that scans `CheckRun.evidence` is added in Slice 4, when that table exists.

Slice 4 change: Slice 4 adds a scan: it runs two checks against stubbed Kit answers that echo an email and a token, and looks through every stored `CheckRun`, incident evidence, note and title. The only email-shaped text allowed is `x@example.com`.

Review fix 2 change: the endpoint list stub is now realistic (`webhook_endpoints_body`), so the 422 path really runs. A new example (amended test 23) makes Kit answer 422 with a message that holds an email and a token-looking string. It then asserts that none of that text, and not the message, is in any `CheckRun` or `Incident` evidence or note, in the logs, or on the admin page. (`/incidents.json` does not exist until Slice 5, so the admin page body stands in for it.)

**Slice 5 additions.** Two parts were added for AC-053. Part (a) extends the existing scenario so that the public pages are read after it. Part (b) is a new group. See [the board](../04-our-app.md#the-public-board-slice-5).

```ruby
      # AC-053, the page half (a): the public board and the public JSON, read after that scenario, hold no email
      # and no token.
      [ "/", "/incidents.json" ].each do |path|
        get path
        expect(response).to have_http_status(:ok), path
        expect(emails_in(response.body)).to eq([]), path
        expect(response.body).not_to include(token), path
      end
    end
  end
```

The first comment line says what part (a) is: the public board and the JSON are read after the canary scenario above has stored its rows, and neither may hold an email or a token. `[ "/", "/incidents.json" ].each do |path|` loops over the two public addresses, like a `for...of` over an array in TypeScript. `get path` makes the request through the whole Rails stack, because this is a request spec. `expect(response).to have_http_status(:ok), path` checks for 200, and the second argument after the comma is the failure message, so a red run names the address. `emails_in` is the file's own helper that returns every email-shaped text in a string, and `eq([])` means none. `not_to include(token)` checks the secret itself is nowhere in the body. The two `end` lines close the loop and the scenario's example.

```ruby
  # AC-053, the page half (b). The scenario above stores no email at all, so on its own it proves little about
  # what the board shows. Here an incident goes through the model (before_save masks it) with an email and a token
  # in the evidence and the note, and the board must show only the masked forms (sprint review item 37).
  describe "what the board shows of a stored incident (AC-053)" do
    it "shows x@example.com and <redacted> in the evidence block, and neither the email nor the token anywhere" do
      Incident.create!(
        check_id: "contract_drift", title: "Kit changed an answer", cause: "kit", opened_at: Time.utc(2026, 12, 2, 3), closed_at: Time.utc(2026, 12, 2, 4),
        last_failed_at: Time.utc(2026, 12, 2, 3), note: "Bearer tok_LEAK_1a2b owner@example.org",
        evidence: { "reason" => "owner@example.org rejected", "access_token" => "tok_LEAK_1a2b" }
      )

      get "/"
      page = Nokogiri::HTML(response.body)
      html = response.body
      get "/incidents.json"
      json = response.body

      shown = page.at_css("li.incident details pre").text
      expect(shown).to include("x@example.com")
      expect(shown).to include("<redacted>")
      [ html, json ].each do |body|
        expect(body).not_to include("owner@example.org")
        expect(body).not_to include("tok_LEAK_1a2b")
        expect(emails_in(body)).to eq([])
      end
      expect(JSON.parse(json).fetch("incidents").flat_map(&:keys)).not_to include("evidence")
    end
  end
end
```

Part (b). The three comment lines explain why it exists: the scenario above stores no email at all, so it proves little about what the board would show. This group stores a dirty incident on purpose. `describe ... do` opens a named group and `it ... do` one example. `Incident.create!` saves a row through the model, so the model's `before_save` masks the evidence and the note on the way in. The note has a bearer token and an email, and the evidence has an email in a sentence and an `access_token` key. `get "/"` and then `Nokogiri::HTML(response.body)` turn the page into a document you can query. The next two lines keep the raw HTML text and read `/incidents.json`. `page.at_css("li.incident details pre").text` finds the evidence block of the first incident and takes its text. The `include` lines say the block shows the masked forms `x@example.com` and `<redacted>`. The `[ html, json ].each` loop then checks both bodies: the real email address is absent, the token is absent, and `emails_in` finds nothing that is not the masked form. The last `expect` parses the JSON and checks that no incident has an `evidence` key at all, because the JSON schema has none. The final `end` lines close the example, the group and the file's top-level `describe`.

**Slice 3 and Part B addition.** A new group at the end checks that the new table and the two new checks keep to ids, thresholds and times.

```ruby
  describe "what milestones and the two Part B checks store (QA-07)" do
    include_context "fake kit env"

    it "gives the milestones table no personal column, and only the columns the migration made" do
      columns = ActiveRecord::Base.connection.columns("milestones").map(&:name)

      expect(columns.select { |name| forbidden_column?(name) }).to eq([])
      expect(columns).to match_array(%w[id kit_connection_id threshold kit_subscriber_id tagged_at created_at updated_at])
    end
```

The first example reads the real column list of the `milestones` table from the database. `forbidden_column?` is the helper this spec already uses for the other tables (it flags names like email or name). No column may be flagged, and the list must be exactly the seven the migration made, so a new personal column cannot slip in later.

```ruby
    it "stores no email, token or Kit wording from a failing token_health or milestone_correctness run, in CheckRun, Incident or the log" do
      connection = milestone_connection(baseline: 98)
      echo = { errors: [ "Kit-said-LEAKWORD owner@example.org token tok-fake-0001" ] }.to_json
      stub_request(:get, KitOauthHelpers::ACCOUNT_URL).to_return(status: 401, body: echo)
      stub_request(:get, KitOauthHelpers::TOTAL_URL).to_return(status: 503, body: echo)
      Milestone.create!(kit_connection_id: connection.id, threshold: 100, kit_subscriber_id: 4_412_185_600, created_at: 30.minutes.ago)

      log = captured_log do
        RunCheckJob.perform_now("token_health")
        RunCheckJob.perform_now("milestone_correctness")
      end

      stored = [ CheckRun.all.map { |r| [ r.evidence, r.status ] }, Incident.all.map { |i| [ i.evidence, i.note, i.title ] }, log ].to_json
      expect(CheckRun.pluck(:check_id, :status)).to contain_exactly([ "token_health", "fail" ], [ "milestone_correctness", "fail" ])
      [ "owner@example.org", "tok-fake-0001", "LEAKWORD", "access-old", "4412185600" ].each { |needle| expect(stored).not_to include(needle), needle }
      expect(emails_in(stored)).to eq([])
    end
  end
```

The second example makes both checks fail on purpose and then looks at everything they could have stored. Kit's answers to both calls carry a text with a made-up word, an email and a token-like string (`echo`). A milestone 30 minutes old makes rule 1 of the correctness check fail even though its Kit call answers 503. Both jobs run inside `captured_log`. The example then joins every stored `CheckRun`, every `Incident` (evidence, note and title) and the whole log into one JSON string and asserts that none of five needles appears: the email, the token-like text, the made-up word, the fake access token and the subscriber id `4412185600`. `emails_in` is a helper from this spec that finds anything shaped like an email address. The check statuses must be exactly one fail for each check, which proves the example really exercised both failure paths and did not pass quietly.

### src/spec/canary/checks/contract_drift_spec.rb
<!-- sha: d5ae5c9e9151 -->

Tests for `ContractDrift` (AC-041): a clean run passes, a renamed field fails with its path, new fields are not drift, errors and drift are told apart, each endpoint is called once, the time budget holds, and the whole story runs through `RunCheckJob`. In RSpec, `describe` groups examples, `it "..."` is one example, `expect(x).to eq(y)` is one check, and `let` defines a value built on first use. See [testing with RSpec](../02-rails.md).

```ruby
require "rails_helper"
```

Loads the Rails test setup.

```ruby
# AC-041 (AS QA-06, CON-days-since-003 I-05): a changed Kit response opens one incident with the missing path,
# keeps it open through the repeats, and closes it as cause pending on the next normal run.
```

A comment (AC-041): a changed Kit answer opens one incident with the missing path, keeps it open through repeats, and closes it as `pending` on the next normal run.

```ruby
RSpec.describe Canary::Checks::ContractDrift do
```

The check under test.

```ruby
  let(:check) { described_class.new(client: spec_client, timeout_s: 60) }
  let(:ids) { %w[kit.account.get kit.subscribers.list kit.subscribers.list_total kit.tags.list kit.webhook_endpoints.list] }
```

`check` is built with a spec client and a 60 second limit. `ids` lists the five GET endpoints in order.

```ruby
  def endpoint_evidence(result, id) = result.evidence.fetch("endpoints").find { |e| e["id"] == id }
```

`endpoint_evidence` finds the evidence entry of one endpoint.

```ruby
  it "passes when all five GET endpoints return their real fixtures, and lists each with status 200 and no paths" do
    stub_kit_gets

    result = check.call

    expect(result.status).to eq("pass")
    expect(result.evidence["endpoints"].map { |e| e["id"] }).to eq(ids)
    expect(result.evidence["endpoints"]).to all(include("result" => "pass", "http_status" => 200, "paths" => []))
  end
```

Example 1. All five endpoints return their real fixtures: the result is a pass, every endpoint is listed in order, with status 200 and no failing paths.

```ruby
  it "fails with the missing path when plan.on_trial is renamed, naming the endpoint, the status and the key" do
    stub_kit_gets("kit.account.get" => { status: 200, body: drifted_account_body })

    result = check.call

    expect(result.status).to eq("fail")
    account = endpoint_evidence(result, "kit.account.get")
    expect(account).to include("result" => "drift", "http_status" => 200)
    expect(account["paths"]).to include("/account/plan/on_trial")
    expect(account["paths"].join).not_to include("creator") # values are never kept, only paths
    expect(ids - [ "kit.account.get" ]).to all(satisfy { |id| endpoint_evidence(result, id)["result"] == "pass" })
  end
```

Example 2. When `plan.on_trial` is renamed the run fails. The account entry says `drift`, status 200 and the path `/account/plan/on_trial`. Only paths are kept, never values. The other four endpoints pass.

```ruby
  it "does not call a new field Kit added drift (schemas are lower bounds)" do
    richer = kit_body("account_get").deep_dup
    richer["account"]["brand_new_field"] = { "x" => 1 }
    stub_kit_gets("kit.account.get" => { status: 200, body: richer })

    expect(check.call.status).to eq("pass")
  end
```

Example 3. A new field that Kit adds is not drift, because the schemas are lower bounds.

```ruby
  it "reports two drifted endpoints in one run, in one result" do
    tags = kit_body("tags_list").deep_dup
    tags["tags"].first.delete("name")
    stub_kit_gets("kit.account.get" => { status: 200, body: drifted_account_body }, "kit.tags.list" => { status: 200, body: tags })

    result = check.call

    expect(result.status).to eq("fail")
    drifted = result.evidence["endpoints"].select { |e| e["result"] == "drift" }.map { |e| e["id"] }
    expect(drifted).to eq(%w[kit.account.get kit.tags.list])
  end
```

Example 4. Two drifted endpoints (account and tags) are both reported in one result.

```ruby
  it "lets drift win over an error in the same run, and still checks the endpoints after the failing one" do
    stub_kit_gets("kit.account.get" => { status: 200, body: drifted_account_body }, "kit.subscribers.list" => { status: 429, body: "" })

    result = check.call

    expect(result.status).to eq("fail")
    expect(endpoint_evidence(result, "kit.subscribers.list")).to include("result" => "error", "http_status" => 429, "reason" => "rate_limited")
    expect(endpoint_evidence(result, "kit.subscribers.list_total")["result"]).to eq("pass")
    expect(endpoint_evidence(result, "kit.webhook_endpoints.list")["result"]).to eq("pass")
  end
```

Example 5. Drift wins over an error in the same run (status `fail`), and the endpoints after the failing one are still checked.

```ruby
  it "makes a 401 on one endpoint an error for that endpoint only (token_health owns the auth signal)" do
    stub_kit_gets("kit.tags.list" => { status: 401, body: kit_body("account_get.401") })

    result = check.call

    expect(result.status).to eq("error")
    expect(endpoint_evidence(result, "kit.tags.list")).to include("result" => "error", "http_status" => 401, "error_class" => "Kit::Unauthorized")
    expect(endpoint_evidence(result, "kit.account.get")["result"]).to eq("pass")
    expect(result.evidence["error_class"]).to eq("Kit::Unauthorized")
  end
```

Example 6. A 401 on one endpoint is an error for that endpoint only. The overall status is `error` and the class is `Kit::Unauthorized`. The token check owns the auth signal.

```ruby
  it "records a 200 that is not JSON as drift with an empty path, not as an exception" do
    stub_kit_gets("kit.subscribers.list" => { status: 200, body: "<html>maintenance</html>" })

    result = check.call

    expect(result.status).to eq("fail")
    expect(endpoint_evidence(result, "kit.subscribers.list")).to include("result" => "drift", "http_status" => 200, "paths" => [ "" ])
  end
```

Example 7. A 200 that is not JSON (a maintenance page) is drift with an empty path, not an exception.

```ruby
  it "calls each endpoint exactly once, with no retry, even on a 503 (sprint review, resolution 6)" do
    stub_kit_gets("kit.tags.list" => { status: 503, body: "" })

    check.call

    ids.each { |id| expect(a_request(:get, CanaryHelpers::ENDPOINTS.fetch(id).first)).to have_been_made.once }
  end
```

Example 8. Each endpoint is called exactly once, with no retry, even on a 503.

```ruby
  describe "the time budget (sprint review, resolution 7)" do
```

A group for the time budget.

```ruby
    # A client whose every call takes 15 s on the clock and times out.
```

A comment: the fake client's every call takes 15 seconds on the clock and times out.

```ruby
    let(:slow_client) do
      Class.new do
        def initialize(spec) = @spec = spec
        %i[account subscribers subscriber_total tags webhook_endpoints].each do |name|
          define_method(name) do |*|
            @spec.travel(15.seconds)
            raise Kit::Unavailable.new("Kit did not answer: TimeoutError", kind: :timeout)
          end
        end
      end.new(self)
    end
```

`slow_client` is an anonymous class. For each of the five methods it moves the clock 15 seconds and raises `Kit::Unavailable` of kind `timeout`. The `kind` is what the check reads to say `timeout`.

```ruby
    it "stops starting Kit calls when less than the worst case of one call is left, and says which were not checked" do
      freeze_time do
        result = described_class.new(client: slow_client, timeout_s: 60).call

        expect(result.status).to eq("error")
        expect(result.evidence["endpoints"].map { |e| e["result"] }).to eq(%w[error error error error not_checked])
        expect(result.evidence["endpoints"].last).to include("id" => "kit.webhook_endpoints.list", "reason" => "time budget")
        expect(result.evidence["endpoints"].first).to include("reason" => "timeout", "http_status" => nil)
      end
    end
```

Example 9. The check stops starting calls when less than the worst case of one call is left. The first four are errors, the last is `not_checked` with the reason `time budget`, and the first says `timeout` with no status.

```ruby
    it "still reports a drift found before the budget ran out as fail" do
      stub_kit_gets("kit.account.get" => { status: 200, body: drifted_account_body })
      client = spec_client
      allow(client).to receive(:subscribers) do
        travel(50.seconds)
        raise Kit::Unavailable.new("Kit did not answer: TimeoutError", kind: :timeout)
      end

      freeze_time do
        result = described_class.new(client: client, timeout_s: 60).call

        expect(result.status).to eq("fail")
        expect(result.evidence["endpoints"].map { |e| e["result"] }).to eq(%w[drift error not_checked not_checked not_checked])
      end
    end
```

Example 10. A drift found before the budget ran out still gives `fail`: drift, then an error, then three `not_checked`.

```ruby
  end
```

`end` closes the budget group.

```ruby
  describe "through RunCheckJob (the AC-041 sequence)" do
```

A group for the whole sequence through `RunCheckJob`.

```ruby
    before { allow(Canary::KitAccess).to receive(:client).and_return(spec_client) }
```

Before each example, the Kit access seam answers with the spec client.

```ruby
    it "opens one incident on the first drift, keeps it through two repeats, and closes it as pending on the fourth run" do
      days = (0..3).map { |n| Time.utc(2026, 12, 2, 3, 0, 0) + n.days }

      3.times do |n|
        travel_to(days[n])
        stub_kit_gets("kit.account.get" => { status: 200, body: drifted_account_body })
        RunCheckJob.perform_now("contract_drift")

        incident = Incident.sole
        expect(Incident.count).to eq(1), "run #{n + 1}"
        expect(incident).to have_attributes(cause: nil, closed_at: nil, last_failed_at: days[n], opened_at: days[0])
        expect(incident.evidence.dig("endpoints", 0, "paths")).to include("/account/plan/on_trial")
        expect(incident.evidence.dig("endpoints", 0, "http_status")).to eq(200)
      end
      expect(CheckRun.count).to eq(3)

      travel_to(days[3])
      stub_kit_gets
      RunCheckJob.perform_now("contract_drift")

      expect(CheckRun.count).to eq(4)
      expect(CheckRun.order(:ran_at).map(&:status)).to eq(%w[fail fail fail pass])
      expect(Incident.count).to eq(1)
      incident = Incident.sole
      expect(incident).to have_attributes(cause: "pending", closed_at: CheckRun.order(:ran_at).last.ran_at, last_failed_at: days[2])
      expect(incident.evidence["endpoints"].first["result"]).to eq("drift") # evidence stays the first failing run
      expect(incident.note).to start_with("contract_drift failed at 2026-12-02T03:00:00Z:")
    end
```

Example 11 (the AC-041 sequence). Three days of drift: each run writes a `CheckRun`, and there is always one incident, still open, with the first opened time, the latest failure time and the path in its evidence. On the fourth day Kit is normal: there are four runs (`fail fail fail pass`), one incident, closed with cause `pending` at the last run's time, `last_failed_at` from the third day, the evidence from the first failure and a note that starts with the check, the time and a colon.

```ruby
  end
end
```

The last two `end`s close the group and the describe block.

### src/spec/canary/checks/rate_budget_spec.rb
<!-- sha: 829dd63e9319 -->

Tests for `RateBudget` (AC-045): counts of 10, 299, 300 and 301 give pass, pass, fail, fail; old calls are ignored; no calls gives a peak of 0; a null cache store is an error; no request is made. In RSpec, `describe` groups examples, `it "..."` is one example, `expect(x).to eq(y)` is one check, and `let` defines a value built on first use. See [testing with RSpec](../02-rails.md).

```ruby
require "rails_helper"
```

Loads the Rails test setup.

```ruby
# AC-045 (Should): the busiest minute of the last hour stays under 300 Kit calls (CON-days-since-001 section 7).
RSpec.describe Canary::Checks::RateBudget do
```

A comment and the check under test.

```ruby
  let(:store) { ActiveSupport::Cache::MemoryStore.new }
  let(:now) { Time.utc(2026, 12, 2, 3, 40, 30) }
```

A memory store and a fixed time.

```ruby
  before { allow(Rails).to receive(:cache).and_return(store) }
```

Before each example `Rails.cache` is that store.

```ruby
  # The store expires entries by the clock, so the counts must be written and read at the same frozen time.
  around { |example| travel_to(now) { example.run } }
```

`around` wraps each example. `travel_to(now)` freezes the clock, because the store expires entries by the clock, so counts must be written and read at the same time.

```ruby
  def calls_in_minute(count, at:)
    count.times { Kit::RateCounter.record(now: at) }
  end
```

`calls_in_minute` records a number of calls at a given time.

```ruby
  def run = described_class.new(timeout_s: 30).call
```

`run` builds the check with a 30 second limit and calls it.

```ruby
  { 10 => "pass", 299 => "pass", 300 => "fail", 301 => "fail" }.each do |calls, status|
    it "gives #{status} for #{calls} calls in the busiest minute" do
      calls_in_minute(calls, at: now - 5.minutes)
      calls_in_minute(3, at: now - 20.minutes)

      result = run

      expect(result.status).to eq(status)
      expect(result.evidence).to eq("peak_per_minute" => calls)
    end
  end
```

A loop makes four examples from a hash: 10 and 299 calls pass, 300 and 301 fail. Each example also adds 3 calls in an older minute, to show the check looks at the busiest minute. The evidence is the peak.

```ruby
  it "passes with peak 0 when there were no calls" do
    result = run

    expect(result.status).to eq("pass")
    expect(result.evidence).to eq("peak_per_minute" => 0)
  end
```

Example: with no calls, the result is a pass with peak 0.

```ruby
  it "ignores calls older than an hour" do
    calls_in_minute(400, at: now - 61.minutes)
    calls_in_minute(7, at: now - 59.minutes)

    expect(run.evidence).to eq("peak_per_minute" => 7)
  end
```

Example: 400 calls 61 minutes ago are ignored, 7 calls 59 minutes ago count.

```ruby
  it "counts the minute that is running now" do
    calls_in_minute(5, at: now)

    expect(run.evidence).to eq("peak_per_minute" => 5)
  end
```

Example: the minute that is running now is counted.

```ruby
  it "records an error, never a vacuous pass, when the cache store keeps nothing (NullStore)" do
    allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::NullStore.new)

    result = run

    expect(result.status).to eq("error")
    expect(result.evidence).to include("error_class" => "RateCounterUnavailable", "reason" => "rate counter not available here")
  end
```

Example: with a null store the result is an error with the class name `RateCounterUnavailable` and a plain reason, never a vacuous pass.

```ruby
  it "needs no Kit connection and makes no request" do
    run

    expect(a_request(:any, /.*/)).not_to have_been_made
  end
```

Example: the check makes no request at all (`a_request(:any, /.*/)` is WebMock's way to ask about any call).

```ruby
end
```

`end` closes the describe block.

### src/spec/canary/checks/signature_replay_spec.rb
<!-- sha: 4e3c25b025ab -->

Tests for `SignatureReplay`: four probes at our own webhook URL (forged, stale, replayed, fresh) with the exact headers section 9 describes, the pass and fail rules, the error cases, the time budget and the body copy. In RSpec, `describe` groups examples, `it "..."` is one example, `expect(x).to eq(y)` is one check, and `let` defines a value built on first use. See [testing with RSpec](../02-rails.md).

```ruby
require "rails_helper"
```

Loads the Rails test setup.

```ruby
# CON-days-since-003 section 1.1, sprint review resolution 9: four probes at our own /webhooks/kit. A forged, a
# stale and a replayed delivery must get 401, a fresh correctly signed one must get 200. No Kit call, no token.
```

A comment: four probes at our own `/webhooks/kit`. A forged, a stale and a replayed delivery must get 401. A fresh signed one must get 200. No Kit call and no token.

```ruby
RSpec.describe Canary::Checks::SignatureReplay do
```

The check under test.

```ruby
  let(:base_url) { "https://rails.example.test" }
  let(:url) { "#{base_url}/webhooks/kit" }
  let(:now) { Time.utc(2026, 12, 2, 3, 20, 0) }
  let(:secret) { WebhookSigning::TEST_SECRET }
  let(:env) { { "PUBLIC_BASE_URL" => base_url, "KIT_WEBHOOK_SECRET" => secret } }
```

Fixed values: the base URL, the full URL, the time, the test secret and an environment hash for the check.

```ruby
  let(:body) { kit_fixture("webhooks/subscriber_created").fetch("raw_body") }
  let(:seen) { [] }
```

`body` is the raw body of the real captured delivery. `seen` collects the requests our stub gets.

```ruby
  around { |example| travel_to(now) { example.run } }
```

Every example runs with the clock frozen at `now`.

```ruby
  # Answers each probe with the next status of the list and records what it was sent.
```

A comment for `stub_server`.

```ruby
  def stub_server(statuses, codes: %w[bad_signature stale stale])
    answers = statuses.each_with_index.map do |status, index|
      payload = status == 200 ? { received: 1, duplicates: 0 } : { error: codes.fetch(index, "bad_signature") }
      ->(request) { seen << request; { status: status, body: payload.to_json, headers: { "Content-Type" => "application/json" } } }
    end
    stub_request(:post, url).to_return(*answers)
  end
```

`stub_server` answers each probe with the next status of the list. A 200 gets a small success body, any other status gets an error code (from `codes`). Each answer is a lambda, so it also saves the request it was sent.

```ruby
  def run(overrides = {}) = with_env(env.merge(overrides)) { described_class.new(timeout_s: 60).call }
```

`run` runs the check with the environment (and any overrides) set.

```ruby
  def header_parts(request)
    match = Webhooks::Signature::HEADER.match(request.headers["X-Kit-Signature"])
    { t: match[1].to_i, v1: match[2] }
  end
```

`header_parts` reads the `t` and `v1` values out of the signature header with the real header pattern.

```ruby
  def signature_for(t) = OpenSSL::HMAC.hexdigest("SHA256", secret, "#{t}.#{body}")
```

`signature_for` computes the right signature for a time and the fixed body.

```ruby
  describe "the probes" do
```

A group for the probes.

```ruby
    it "sends forged, stale, replayed, fresh in that order, each built the way section 9 says" do
      stub_server([ 401, 401, 401, 200 ])

      run

      expect(seen.size).to eq(4)
      forged, stale, replayed, fresh = seen.map { |request| header_parts(request) }
      # forged: a well-formed header whose v1 is wrong
      expect(forged[:t]).to eq(now.to_i)
      expect(forged[:v1]).not_to eq(signature_for(forged[:t]))
      # stale: correct signature, 310 s old
      expect(stale).to eq(t: now.to_i - 310, v1: signature_for(now.to_i - 310))
      # replayed: correct signature, 600 s old
      expect(replayed).to eq(t: now.to_i - 600, v1: signature_for(now.to_i - 600))
      # fresh: correct signature, now
      expect(fresh).to eq(t: now.to_i, v1: signature_for(now.to_i))
    end
```

Example 1. Four requests are sent in order. The forged one has a well-formed header with a wrong signature. The stale one is correct but 310 seconds old, the replayed one 600 seconds old, and the fresh one is correct and current.

```ruby
    it "posts the fixture body byte for byte, as JSON, with the delivery id header, to PUBLIC_BASE_URL/webhooks/kit" do
      stub_server([ 401, 401, 401, 200 ])

      run

      expect(seen.map(&:body).uniq).to eq([ body ])
      expect(seen.map { |r| r.headers["Content-Type"] }.uniq).to eq([ "application/json" ])
      expect(seen.map { |r| r.headers["X-Kit-Delivery"] }.uniq.first).to match(/\A[0-9]{1,12}\z/)
      expect(seen.map { |r| r.headers["User-Agent"] }.uniq).to eq([ "Kit-Webhooks/2.0" ])
    end
```

Example 2. Every probe posts the fixture body byte for byte as JSON, with a numeric delivery id header and the Kit user agent, to the base URL plus `/webhooks/kit`.

```ruby
    it "passes with 401, 401, 401, 200 and lists each status with the error code from the body" do
      stub_server([ 401, 401, 401, 200 ], codes: %w[bad_signature stale stale])

      result = run

      expect(result.status).to eq("pass")
      expect(result.evidence["probes"]).to eq(
        [ { "name" => "forged", "status" => 401, "error" => "bad_signature" },
          { "name" => "stale", "status" => 401, "error" => "stale" },
          { "name" => "replayed", "status" => 401, "error" => "stale" },
          { "name" => "fresh", "status" => 200, "error" => nil } ]
      )
    end
```

Example 3. With answers 401, 401, 401, 200 the result is a pass, and the evidence lists each probe with its status and error code.

```ruby
  end
```

`end` closes the group.

```ruby
  describe "a wrong answer" do
```

A group for a wrong answer.

```ruby
    it "fails when the forged probe is accepted with 200, and lists all four statuses" do
      stub_server([ 200, 401, 401, 200 ])

      result = run

      expect(result.status).to eq("fail")
      expect(result.evidence["probes"].map { |p| p["status"] }).to eq([ 200, 401, 401, 200 ])
    end
```

Example 4. If the forged probe is accepted with 200 the run fails, and all four statuses are listed.

```ruby
    it "fails when the fresh probe is refused" do
      stub_server([ 401, 401, 401, 401 ], codes: %w[bad_signature stale stale bad_signature])

      expect(run.status).to eq("fail")
    end
```

Example 5. If the fresh probe is refused the run fails.

```ruby
    it "keeps no body, only the status and the error code" do
      stub_server([ 401, 401, 401, 200 ])

      expect(run.evidence.to_json).not_to include("Canary2", "canary@example.com", secret)
    end
```

Example 6. The evidence keeps no body, no email and no secret, only the statuses and the error codes.

```ruby
  end
```

`end` closes the group.

```ruby
  describe "an error" do
```

A group for errors.

```ruby
    it "is error when a probe answers 5xx" do
      stub_server([ 401, 401, 503 ])

      result = run

      expect(result.status).to eq("error")
      expect(result.evidence["probes"][2]).to include("name" => "replayed", "status" => 503)
    end
```

Example 7. A 5xx on a probe is an error, and the evidence names the probe.

```ruby
    it "is error when the connection is refused, and names the probe" do
      stub_request(:post, url).to_raise(Errno::ECONNREFUSED)

      result = run

      expect(result.status).to eq("error")
      expect(result.evidence).to include("error_class" => "Errno::ECONNREFUSED")
      expect(result.evidence["probes"].first).to include("name" => "forged", "status" => nil)
    end
```

Example 8. A refused connection is an error that names the class and the first probe.

```ruby
    it "is error on a timeout" do
      stub_request(:post, url).to_raise(Net::ReadTimeout)

      result = run

      expect(result.status).to eq("error")
      expect(result.evidence["error_class"]).to eq("Net::ReadTimeout")
    end
```

Example 9. A timeout is an error with the class `Net::ReadTimeout`.

```ruby
    it "is error, and sends no request, when KIT_WEBHOOK_SECRET is unset or blank" do
      [ nil, "", "   " ].each do |value|
        result = run("KIT_WEBHOOK_SECRET" => value)

        expect(result.status).to eq("error")
        expect(result.evidence).to include("error_class" => "NotConfigured", "setting" => "KIT_WEBHOOK_SECRET")
      end
      expect(a_request(:any, /.*/)).not_to have_been_made
    end
```

Example 10. A missing, empty or blank webhook secret is an error that names the setting, and no request is sent.

```ruby
    it "is error when PUBLIC_BASE_URL is unset, and sends no request" do
      result = run("PUBLIC_BASE_URL" => nil)

      expect(result.status).to eq("error")
      expect(result.evidence).to include("setting" => "PUBLIC_BASE_URL")
      expect(a_request(:any, /.*/)).not_to have_been_made
    end
```

Example 11. A missing public base URL is an error that names the setting, and no request is sent.

```ruby
    it "stops starting probes when less than one probe's worst case is left of the time budget" do
      ticks = { at: now }
      slow = lambda do |_|
        ticks[:at] += 55
        nil
      end
      stub_server([ 401, 401, 401, 200 ])

      result = with_env(env) { described_class.new(timeout_s: 60, clock: -> { ticks[:at] }, sleeper: slow).call }
      # one probe ran and consumed no clock time here, so all four run: the clock only moves when we say so
      expect(result.status).to eq("pass")

      ticks[:at] = now + 55
      seen.clear
      stub_server([ 401, 401, 401, 200 ])
      late = with_env(env) { described_class.new(timeout_s: 60, clock: -> { ticks[:at] += 20 }, sleeper: slow).call }

      expect(late.status).to eq("error")
      expect(late.evidence["probes"].map { |p| p["status"] }).to include(nil)
    end
```

Example 12. The time budget. A fake clock and sleeper are given to the check. First the clock does not move, so all four probes run and the result is a pass. Then the clock jumps 20 seconds per reading, so the budget runs out: the result is an error and some probes have no status.

```ruby
  end
```

`end` closes the group.

```ruby
  describe "the body" do
```

A group for the body.

```ruby
    it "is a byte-for-byte copy of the real captured delivery (the drift guard)" do
      copy = Rails.root.join("config/canary/subscriber_created.raw.json").binread

      expect(copy).to eq(body.b)
    end
```

Example 13. The copy of the delivery under `config/canary/` equals the real captured body byte for byte. This is the drift guard for the copy.

```ruby
  end
```

`end` closes the group.

```ruby
  it "uses open and read timeouts of 2 s and 5 s, so four probes fit in 60 s" do
    expect(described_class::OPEN_TIMEOUT).to eq(2)
    expect(described_class::READ_TIMEOUT).to eq(5)
  end
```

Example 14. The open timeout is 2 seconds and the read timeout 5, so four probes fit in 60 seconds.

```ruby
end
```

`end` closes the describe block.

### src/spec/canary/checks/webhook_round_trip_spec.rb
<!-- sha: fba0ce99c391 -->

Tests for `WebhookRoundTrip` (AC-024 and AC-044): the happy path, no event, the endpoint states, the template settings, Kit errors (429, 503, timeouts, a 422 with no stored message, a shape error with its paths, a 401), and the unconnected default. In RSpec, `describe` groups examples, `it "..."` is one example, `expect(x).to eq(y)` is one check, and `let` defines a value built on first use. See [testing with RSpec](../02-rails.md).

```ruby
require "rails_helper"
```

Loads the Rails test setup.

```ruby
# AC-024 (CON-days-since-003 section 1.1, sprint review resolution 8): the Kit webhook endpoint is active, and a
# subscriber we create makes Kit send us subscriber.created. The check never keeps the email.
```

A comment (AC-024): the Kit webhook endpoint is active, and a subscriber we create makes Kit send us `subscriber.created`. The check never keeps the email.

```ruby
RSpec.describe Canary::Checks::WebhookRoundTrip do
```

The check under test.

```ruby
  let(:endpoint_url) { "https://api.kit.com/v4/webhook_endpoints" }
  let(:create_url) { "https://api.kit.com/v4/subscribers" }
  let(:created_id) { kit_body("subscribers_create").dig("subscriber", "id") }
  let(:now) { Time.utc(2026, 12, 2, 3, 10, 0) }
```

The two Kit URLs, the id of the subscriber the real create fixture returns, and a fixed time.

```ruby
  # A clock the sleeper moves, so no example waits for real.
  let(:ticks) { { at: now } }
```

A clock the sleeper moves, so no example waits for real.

```ruby
  let(:clock) { -> { ticks[:at] } }
  let(:on_sleep) { ->(_seconds) { } }
  let(:sleeper) { ->(seconds) { ticks[:at] += seconds; on_sleep.call(seconds) } }
```

The clock reads `ticks`, the sleeper adds the seconds to `ticks`, and `on_sleep` is a hook an example can fill in.

```ruby
  let(:check) { described_class.new(client: spec_client, clock: clock, sleeper: sleeper, timeout_s: 180) }
```

The check gets all three and a 180 second limit.

```ruby
  let(:env) { { "KIT_WEBHOOK_ENDPOINT_ID" => "6030", "CANARY_EMAIL_TEMPLATE" => "canary+{n}@example.com" } }
```

The environment: endpoint id 6030 and an email template with `{n}`.

```ruby
  def stub_endpoints(status: "active", id: 6030) = stub_request(:get, endpoint_url).to_return(status: 200, body: webhook_endpoints_body(status: status, id: id).to_json)
```

`stub_endpoints` answers the endpoint list with a realistic body.

```ruby
  def stub_create(status: 201, body: kit_body("subscribers_create")) = stub_request(:post, create_url).to_return(status: status, body: body.to_json)
```

`stub_create` answers the subscriber create.

```ruby
  def run = with_env(env) { check.call }
```

`run` runs the check with the environment set.

```ruby
  around { |example| travel_to(now) { example.run } }
```

Every example runs with the clock frozen at `now`.

```ruby
  describe "the happy path" do
```

A group for the happy path.

```ruby
    let(:on_sleep) do
      calls = 0
      lambda do |_seconds|
        calls += 1
        WebhookEvent.create!(kit_event_id: "evt-1", event_type: "subscriber.created", subscriber_id: created_id) if calls == 2
      end
    end
```

Here `on_sleep` counts the polls and, on the second one, saves the `subscriber.created` event for the new subscriber, as the webhook controller would.

```ruby
    it "passes when the event arrives on the second poll, and keeps ids and times but never the email" do
      stub_endpoints
      stub_create

      result = run

      expect(result.status).to eq("pass")
      expect(result.evidence).to include("endpoint_id" => 6030, "endpoint_status" => "active", "subscriber_id" => created_id, "wait_seconds" => 4)
      expect(result.evidence.to_json).not_to include("@")
      expect(a_request(:post, create_url).with { |req| JSON.parse(req.body) == { "email_address" => "canary+#{now.to_i}@example.com", "first_name" => "Canary" } }).to have_been_made.once
    end
```

Example 1. The check passes when the event arrives on the second poll. The evidence keeps ids and times (wait of 4 seconds) and never an email. The create request is the exact JSON with the numbered address and first name `Canary`.

```ruby
  end
```

`end` closes the group.

```ruby
  describe "no event" do
```

A group for no event.

```ruby
    it "fails after 120 s on the stubbed clock, inside the manifest limit of 180 s" do
      stub_endpoints
      stub_create

      result = run

      expect(result.status).to eq("fail")
      expect(result.evidence).to include("failure" => "no_event", "wait_seconds" => 120, "subscriber_id" => created_id, "endpoint_status" => "active")
      expect(2 * described_class::KIT_CALL_BUDGET_S + described_class::WAIT_SECONDS).to be <= 180
    end
```

Example 2. With no event the check fails after 120 seconds on the fake clock (`no_event`). The time for two Kit calls plus the wait fits in the 180 second limit.

```ruby
    it "ignores an event of another type, another subscriber, or one that existed before the check started" do
      stub_endpoints
      stub_create
      WebhookEvent.create!(kit_event_id: "old", event_type: "subscriber.created", subscriber_id: created_id, created_at: now - 1.minute)
      WebhookEvent.create!(kit_event_id: "tag", event_type: "subscriber.tag_add", subscriber_id: created_id)
      WebhookEvent.create!(kit_event_id: "other", event_type: "subscriber.created", subscriber_id: created_id + 1)

      result = run

      expect(result.status).to eq("fail")
      expect(result.evidence).to include("failure" => "no_event", "wait_seconds" => 120, "subscriber_id" => created_id)
    end
```

Example 3. Events of another type, for another subscriber, or older than the check start are ignored: the result is still `no_event`.

```ruby
  end
```

`end` closes the group.

```ruby
  describe "the endpoint" do
```

A group for the endpoint.

```ruby
    it "fails with the endpoint status when it is not active, and creates no subscriber" do
      stub_endpoints(status: "disabled")

      result = run

      expect(result.status).to eq("fail")
      expect(result.evidence).to include("failure" => "endpoint_not_active", "endpoint_id" => 6030, "endpoint_status" => "disabled")
      expect(a_request(:post, create_url)).not_to have_been_made
    end
```

Example 4. An endpoint that is not active fails with its status, and no subscriber is created.

```ruby
    it "fails when endpoint 6030 is not listed, and creates no subscriber" do
      stub_endpoints(id: 7777)

      result = run

      expect(result.status).to eq("fail")
      expect(result.evidence).to include("failure" => "endpoint_missing", "endpoint_id" => 6030)
      expect(a_request(:post, create_url)).not_to have_been_made
    end
```

Example 5. An endpoint 6030 that is not in the list fails with `endpoint_missing`, and no subscriber is created.

```ruby
    it "is an error, naming the setting, when KIT_WEBHOOK_ENDPOINT_ID is unset, and calls Kit not at all" do
      result = with_env(env.merge("KIT_WEBHOOK_ENDPOINT_ID" => nil)) { check.call }

      expect(result.status).to eq("error")
      expect(result.evidence).to include("error_class" => "NotConfigured", "setting" => "KIT_WEBHOOK_ENDPOINT_ID")
      expect(a_request(:any, /api\.kit\.com/)).not_to have_been_made
    end
```

Example 6. With no endpoint id set the result is an error that names the setting, and Kit is not called.

```ruby
  end
```

`end` closes the group.

```ruby
  describe "the template (development leaves it unset)" do
```

A group for the template (development leaves it unset).

```ruby
    it "is an error 'not configured here' and creates nothing when CANARY_EMAIL_TEMPLATE is unset, after the endpoint read" do
      stub_endpoints

      result = with_env(env.merge("CANARY_EMAIL_TEMPLATE" => nil)) { check.call }

      expect(result.status).to eq("error")
      expect(result.evidence).to include("error_class" => "NotConfigured", "setting" => "CANARY_EMAIL_TEMPLATE", "reason" => "not configured here", "endpoint_status" => "active")
      expect(a_request(:get, endpoint_url)).to have_been_made.once
      expect(a_request(:post, create_url)).not_to have_been_made
    end
```

Example 7. With no template the result is an error 'not configured here' that names the setting. The endpoint is read once and nothing is created.

```ruby
    it "is an error, and sends no request, when the template has no {n}" do
      stub_endpoints

      result = with_env(env.merge("CANARY_EMAIL_TEMPLATE" => "canary@example.com")) { check.call }

      expect(result.status).to eq("error")
      expect(result.evidence).to include("setting" => "CANARY_EMAIL_TEMPLATE")
      expect(a_request(:post, create_url)).not_to have_been_made
    end
```

Example 8. A template with no `{n}` is an error, and no request is sent.

```ruby
  end
```

`end` closes the group.

```ruby
  describe "Kit errors (AC-044)" do
```

A group for Kit errors (AC-044).

```ruby
    [ [ 429, "rate_limited" ], [ 503, "unavailable" ] ].each do |status, reason|
```

A loop over two cases, 429 and 503, each with its reason code.

```ruby
      it "makes #{status} on the endpoint list an error" do
        stub_request(:get, endpoint_url).to_return(status: status, body: "")

        result = run

        expect(result.status).to eq("error")
        expect(result.evidence).to include("http_status" => status, "reason" => reason)
        expect(a_request(:post, create_url)).not_to have_been_made
      end
```

Example 9 (twice). That status on the endpoint list is an error with the status and the reason, and no subscriber is created.

```ruby
      it "makes #{status} on the subscriber create an error" do
        stub_endpoints
        stub_request(:post, create_url).to_return(status: status, body: "")

        result = run

        expect(result.status).to eq("error")
        expect(result.evidence).to include("http_status" => status, "reason" => reason)
      end
```

Example 10 (twice). That status on the subscriber create is an error with the status and the reason.

```ruby
    end
```

`end` closes the loop.

```ruby
    it "makes a timeout on the endpoint list an error" do
      stub_request(:get, endpoint_url).to_raise(Faraday::TimeoutError)

      expect(run.evidence).to include("reason" => "timeout", "error_class" => "Kit::Unavailable")
    end
```

Example 11. A timeout on the endpoint list is an error with reason `timeout`.

```ruby
    it "makes a timeout on the create an error" do
      stub_endpoints
      stub_request(:post, create_url).to_raise(Faraday::TimeoutError)

      result = run

      expect(result.status).to eq("error")
      expect(result.evidence).to include("reason" => "timeout")
    end
```

Example 12. A timeout on the create is an error with reason `timeout`.

```ruby
    it "makes a 422 from the create a fail with a fixed reason code, and keeps neither Kit's message nor a token" do
      stub_endpoints
      stub_request(:post, create_url).to_return(status: 422, body: { errors: [ "Email address is invalid" ] }.to_json)

      result = run

      expect(result.status).to eq("fail")
      expect(result.evidence).to include("failure" => "rejected", "http_status" => 422)
      expect(result.evidence.keys).not_to include("message")
      expect(result.evidence.to_json).not_to include("Email address is invalid")
      expect(result.evidence.to_json).not_to include(CanaryHelpers::TOKEN)
    end
```

Example 13. A 422 on the create is a `fail` with the fixed reason `rejected` and the status. There is no `message` key, and neither Kit's text nor the token is in the evidence.

```ruby
    it "names the failing JSON paths when the endpoint list is not the shape we recorded" do
      body = webhook_endpoints_body
      body["webhook_endpoints"].first.delete("url")
      body["webhook_endpoints"].first.delete("events")
      stub_request(:get, endpoint_url).to_return(status: 200, body: body.to_json)

      result = run

      expect(result.status).to eq("error")
      expect(result.evidence).to include("reason" => "shape_drift", "error_class" => "Kit::ShapeDrift")
      expect(result.evidence["paths"]).to include("/webhook_endpoints/0/url", "/webhook_endpoints/0/events")
      expect(a_request(:post, create_url)).not_to have_been_made
    end
```

Example 14. When the endpoint list lacks `url` and `events`, the result is an error with reason `shape_drift`, and the evidence lists the failing paths (`/webhook_endpoints/0/url` and `/webhook_endpoints/0/events`). Nothing is created.

```ruby
    it "makes a 401 an error for this check (token_health owns the auth signal)" do
      stub_request(:get, endpoint_url).to_return(status: 401, body: kit_body("account_get.401").to_json)

      result = run

      expect(result.status).to eq("error")
      expect(result.evidence).to include("reason" => "unauthorized")
    end
```

Example 15. A 401 is an error for this check, with reason `unauthorized`.

```ruby
  end
```

`end` closes the group.

```ruby
  describe "no Kit connection yet (Part A)" do
```

A group for the state before Kit is connected.

```ruby
    it "records an error that says not connected, because the default client is the KitAccess seam" do
      result = with_env(env) { described_class.new(clock: clock, sleeper: sleeper, timeout_s: 180).call }

      expect(result.status).to eq("error")
      expect(result.evidence).to include("error_class" => "Kit::NotConnected", "reason" => "not_connected")
    end
```

Example 16. With the default client (the seam from `KitAccess`) the check records an error that says not connected.

```ruby
  end
```

`end` closes the group.

```ruby
end
```

`end` closes the describe block.

**Slice 5 additions.** A board group was added for the last clause of AC-024: the board shows the failing check.

```ruby
  # AC-024's last clause: "the board SHALL show the check as failing". Run through RunCheckJob, so the CheckRun and
  # the incident are the real rows, then read the public page and the public JSON.
  describe "on the public board", type: :request do
    it "shows the webhook_round_trip row as fail on the page and in the JSON, with one open incident and both signs investigating" do
      allow(Canary::KitAccess).to receive(:client).and_return(spec_client)
      stub_endpoints(status: "disabled")

      with_env(env) { RunCheckJob.perform_now("webhook_round_trip") }
      get "/"
      row = board_page.at_css('li.check[data-check-id="webhook_round_trip"]')
      page_signs = board_page.css("section.sign .sign-state").map { |node| node.text.strip }
      get "/incidents.json"
      json = board_json

      expect(row.at_css(".check-status").text.strip).to eq("fail")
      expect(page_signs).to eq(%w[investigating investigating])
      expect(json.fetch("checks").find { |c| c["id"] == "webhook_round_trip" }).to include("status" => "fail")
      expect(json.fetch("incidents").map { |i| [ i["check_id"], i["state"] ] }).to eq([ %w[webhook_round_trip open] ])
      expect(json.fetch("signs").values.map { |s| s["state"] }).to eq(%w[investigating investigating])
    end
  end
```

The two comment lines say what it does: run the check through `RunCheckJob`, so the `CheckRun` and the incident are the real rows, then read the public page and JSON. `describe "on the public board", type: :request do` opens a nested group. The `type: :request` tag gives this group the request-spec helpers (`get`, `response`), even though the file is a check spec. `allow(Canary::KitAccess).to receive(:client).and_return(spec_client)` swaps the one place checks get a Kit client for the spec's fake client. `stub_endpoints(status: "disabled")` makes Kit's fake answer say the webhook endpoint is disabled, so the round trip fails. `with_env(env) { RunCheckJob.perform_now("webhook_round_trip") }` runs the job right now (`perform_now`, not queued) with the check's settings in the environment for the block. Next, `get "/"` reads the page, and `board_page` (a helper) parses the last response into a document. `at_css('li.check[data-check-id="webhook_round_trip"]')` finds that check's row, and the `css(...).map` line collects the two sign states. `get "/incidents.json"` and `board_json` read the JSON. The five `expect` lines: the row says `fail`, both signs say `investigating` (an open incident with no cause touches both), the JSON check row has status `fail`, the JSON incident list is exactly one open incident for this check, and the JSON sign states agree with the page.

### src/spec/canary/incident_recorder_spec.rb
<!-- sha: 3694f879bfec -->

Tests for `Canary::IncidentRecorder` (AC-050): each row of the lifecycle table, the race, older runs, the transaction mode, and a property test of 200 generated histories against a small reference model. In RSpec, `describe` groups examples, `it "..."` is one example, `expect(x).to eq(y)` is one check, and `let` defines a value built on first use. See [testing with RSpec](../02-rails.md).

```ruby
require "rails_helper"
```

Loads the Rails test setup.

```ruby
# CON-days-since-003 section 2.1 and I-05 (AS QA-06): one incident per failure, closed by recovery, never
# reopened. The plain examples follow the lifecycle table row by row; the property example checks the same rules
# on generated histories against a small reference model that shares no code with the recorder.
```

A comment: one incident per failure, closed by recovery, never reopened. The plain examples follow the lifecycle table row by row. The property example checks the same rules on generated histories against a small reference model that shares no code with the recorder.

```ruby
RSpec.describe Canary::IncidentRecorder do
```

The module under test.

```ruby
  let(:t0) { Time.utc(2026, 12, 2, 3, 0, 4) }
  let(:drift_evidence) { { "endpoints" => [ { "id" => "kit.account.get", "result" => "drift", "http_status" => 200, "paths" => [ "/account/plan/on_trial" ] } ] } }
```

`t0` is a fixed start time, and `drift_evidence` is evidence of one drifted endpoint.

```ruby
  def run!(status, at, check_id: "contract_drift", evidence: nil)
    evidence ||= { "marker" => "run-at-#{at.to_i}" }
    CheckRun.create!(check_id: check_id, status: status, evidence: evidence, duration_ms: 5, ran_at: at)
  end
```

`run!` saves a `CheckRun` with a status, a time and (by default) evidence that names the time.

```ruby
  def record(status, at, **opts) = described_class.record(run!(status, at, **opts))
```

`record` saves a run and hands it to the recorder. `**opts` passes extra keywords through.

```ruby
  describe "the section 2.1 rows" do
```

A group for the rows of the table in CON-003 section 2.1.

```ruby
    it "opens an incident on the first failure: cause null, evidence and note from that run" do
      run = run!("fail", t0, evidence: drift_evidence)

      described_class.record(run)

      incident = Incident.sole
      expect(incident).to have_attributes(check_id: "contract_drift", cause: nil, closed_at: nil, opened_at: t0, last_failed_at: t0, found_while_building: false)
      expect(incident.evidence).to eq(drift_evidence)
      expect(incident.note).to eq(Canary::NoteTemplates.note(run))
      expect(incident.title).to eq(Canary::NoteTemplates.title(run))
    end
```

Example 1. The first failure opens an incident: cause empty, open, opened and last failed at the run time, not found while building, the evidence copied from the run, and the note and title equal to what `NoteTemplates` builds.

```ruby
    it "opens an incident for status error just like for fail" do
      record("error", t0, evidence: { "error_class" => "Kit::Unavailable" })

      expect(Incident.sole).to have_attributes(cause: nil, closed_at: nil)
      expect(Incident.sole.note).to include("the check could not run: Kit::Unavailable")
```

Example 2. A status `error` opens an incident just like `fail`, and the note says the check could not run.

```ruby
    end

    it "keeps one row on a repeat failure and updates last_failed_at, not the evidence" do
      record("fail", t0, evidence: { "marker" => "first" })
      record("fail", t0 + 1.day, evidence: { "marker" => "second" })

      incident = Incident.sole
      expect(incident.last_failed_at).to eq(t0 + 1.day)
      expect(incident.opened_at).to eq(t0)
      expect(incident.evidence).to eq("marker" => "first")
    end
```

Example 3. A repeat failure keeps one row and moves `last_failed_at`, but keeps the first evidence.

```ruby
    it "closes an open incident with a null cause as pending, at the passing run's time, with the derived ttf" do
      record("fail", t0)
      record("pass", t0 + 90.minutes)

      incident = Incident.sole
      expect(incident).to have_attributes(cause: "pending", closed_at: t0 + 90.minutes, state: "closed", ttf_minutes: 90)
    end
```

Example 4. A pass closes an open incident at the passing run's time. An empty cause becomes `pending`, the state is `closed` and the time to fix is 90 minutes.

```ruby
    it "closes an open incident that already has a cause and keeps the cause" do
      record("fail", t0)
      Incident.sole.update!(cause: "kit", classified_at: t0 + 1.minute)
      record("pass", t0 + 1.hour)

      expect(Incident.sole).to have_attributes(cause: "kit", closed_at: t0 + 1.hour)
    end
```

Example 5. An incident that already has a cause (the owner classified it) keeps it when it is closed.

```ruby
    it "opens a new row for a failure after a close and leaves the closed row unchanged" do
      record("fail", t0)
      record("pass", t0 + 1.hour)
      closed = Incident.sole.attributes

      record("fail", t0 + 1.day)

      expect(Incident.count).to eq(2)
      expect(Incident.find(closed["id"]).attributes).to eq(closed)
      expect(Incident.open_now.sole).to have_attributes(opened_at: t0 + 1.day, cause: nil)
    end
```

Example 6. After a close, a new failure opens a new row and the closed row is not changed.

```ruby
    it "does nothing for a pass when no incident is open" do
      expect { record("pass", t0) }.not_to change(Incident, :count)
    end
```

Example 7. A pass with nothing open changes nothing.

```ruby
    it "only touches the incident of its own check id" do
      record("fail", t0, check_id: "contract_drift")
      record("pass", t0 + 1.hour, check_id: "rate_budget")

      expect(Incident.sole).to have_attributes(check_id: "contract_drift", closed_at: nil)
    end
```

Example 8. A run only touches the incident of its own check id.

```ruby
    it "returns what it did, for the rake task and the job to print" do
      expect(record("fail", t0)).to have_attributes(action: :opened, incident: Incident.sole)
      expect(record("fail", t0 + 1.hour)).to have_attributes(action: :kept)
      expect(record("pass", t0 + 2.hours)).to have_attributes(action: :closed)
      expect(record("pass", t0 + 3.hours)).to have_attributes(action: :none, incident: nil)
    end
```

Example 9. The recorder returns what it did (`opened`, `kept`, `closed`, `none`), which the job and the rake task print.

```ruby
  end
```

`end` closes the group.

```ruby
  it "opens exactly one incident for three failures in a row: fail, error, fail (I-05)" do
    record("fail", t0)
    record("error", t0 + 1.day, evidence: { "error_class" => "X" })
    record("fail", t0 + 2.days)

    expect(Incident.count).to eq(1)
    expect(Incident.sole.last_failed_at).to eq(t0 + 2.days)
  end
```

Example 10 (I-05). Fail, error, fail in a row make exactly one incident.

```ruby
  it "does not reopen or touch a closed incident, ever, when a later run fails" do
    record("fail", t0)
    record("pass", t0 + 1.hour)
    before = Incident.sole.attributes

    record("error", t0 + 2.hours, evidence: { "error_class" => "X" })

    expect(Incident.find(before["id"]).attributes).to eq(before)
  end
```

Example 11. A closed incident is never reopened or touched by a later failure.

```ruby
  it "survives the race: another writer opened the incident between our lookup and our insert" do
    record("fail", t0)
    first = Incident.sole
    open_scope = Incident.open_now
    calls = 0
    allow(Incident).to receive(:open_now) do
      calls += 1
      calls == 1 ? Incident.none : open_scope
    end

    result = nil
    expect { result = record("fail", t0 + 1.hour) }.not_to raise_error

    expect(Incident.count).to eq(1)
    expect(Incident.sole).to have_attributes(id: first.id, last_failed_at: t0 + 1.hour)
    expect(result.action).to eq(:kept)
  end
```

Example 12. The race. The first lookup is made to answer "nothing open" (`Incident.none`) although one is open, as if another writer had opened it just after our look. The insert is refused by the database index, and the recorder falls back to keeping the open one. No error, one row, `last_failed_at` moved.

```ruby
  describe "a run that is older than the incident" do
```

A group for runs that are older than the incident.

```ruby
    it "does not close an open incident when the passing run is older than its last failure" do
      record("fail", t0 + 1.hour)

      result = record("pass", t0)

      expect(result.action).to eq(:none)
      expect(Incident.sole).to have_attributes(closed_at: nil, cause: nil, last_failed_at: t0 + 1.hour)
      expect(Incident.sole.ttf_minutes).to be_nil
    end
```

Example 13. A passing run older than the last failure does not close the incident: the result is `none`, it stays open, and there is no time to fix.

```ruby
    it "never moves last_failed_at backwards on an older failing run" do
      record("fail", t0)
      record("fail", t0 + 2.hours)

      result = record("error", t0 + 1.hour)

      expect(result.action).to eq(:none)
      expect(Incident.sole.last_failed_at).to eq(t0 + 2.hours)
    end
```

Example 14. An older failing run does not move `last_failed_at` backwards.

```ruby
    it "accepts a run at exactly the same time as the last failure" do
      record("fail", t0)

      expect(record("fail", t0).action).to eq(:kept)
      expect(record("pass", t0).action).to eq(:closed)
      expect(Incident.sole.ttf_minutes).to eq(0)
    end
```

Example 15. A run at exactly the same time as the last failure is accepted (it is not earlier).

```ruby
    it "never gives a negative time to fix" do
      record("fail", t0 + 3.hours)
      record("pass", t0 + 1.hour)
      record("pass", t0 + 4.hours)

      expect(Incident.sole.ttf_minutes).to eq(60)
    end
```

Example 16. A late pass is ignored, a later pass closes it, and the time to fix is 60 minutes, never negative.

```ruby
  end
```

`end` closes the group.

```ruby
  # The "is one open?" lookup and the insert run inside one transaction, and SQLite takes the write lock when a
  # transaction begins, so two writers cannot interleave there. The RecordNotUnique fallback below is the guard
  # behind that guard.
```

A comment: the lookup and the insert are in one transaction, and SQLite takes the write lock when a transaction begins, so two writers cannot interleave. The fallback above is the guard behind that guard.

```ruby
  it "starts every write transaction with the write lock (default_transaction_mode: immediate)" do
    expect(ActiveRecord::Base.connection_db_config.configuration_hash[:default_transaction_mode].to_s).to eq("immediate")
  end
```

Example 17. The database config says `default_transaction_mode: immediate`, so the comment above is true. (Rails 8 does this by default. It is written in `database.yml` so it stays.)

```ruby
  it "does not name the agent notifier at all (Slice 6 adds it)" do
    source = Rails.root.join("app/services/canary/incident_recorder.rb").read

    expect(source).not_to include("Agent::")
  end
```

Example 18. The recorder's source text does not name `Agent::`: the notifier is Slice 6.

```ruby
  # AC-050. A reference model: for each check id it keeps a list of incident hashes and applies the section 2.1
  # rules in the plainest way. After every step the database must equal the model.
```

A comment (AC-050): the reference model keeps a list of incidents per check and applies the rules in the plainest way. At the end of each history the database must equal the model.

```ruby
  describe "property: generated histories", :property do
```

A nested group tagged `:property`, so a run can select or skip property tests by tag.

```ruby
    def model_apply(model, step, at, ref_evidence)
      list = model[step[:check_id]] ||= []
      open_one = list.find { |i| i[:closed_at].nil? }
      case step[:op]
      when :fail, :error
        if open_one
          open_one[:last_failed_at] = at
        else
          list << { opened_at: at, closed_at: nil, cause: nil, last_failed_at: at, evidence: ref_evidence }
        end
      when :pass
        if open_one
          open_one[:closed_at] = at
          open_one[:cause] ||= "pending"
        end
      end
    end
```

`model_apply` is the reference model. A failure or error either moves `last_failed_at` of the open incident or adds a new one. A pass closes the open one and sets the cause to `pending` if it was empty. It uses plain hashes and no code from the recorder.

```ruby
    # Picks an existing incident from the model by the step's pick number and sets its cause.
    def classify(model, step, at)
      all = model.flat_map { |check_id, list| list.map { |incident| [ check_id, incident ] } }
      return nil if all.empty?

      check_id, incident = all[(step[:pick] * all.size).floor]
      incident[:cause] = step[:cause]
      incident[:classified_at] = at
      [ check_id, incident ]
    end
```

`classify` picks an existing incident by the step's `pick` number and gives it a cause, in the model.

```ruby
    it "keeps every section 2.1 rule over 200 generated histories" do
```

The property example. 200 histories (the brief wants 200 or more), each from a generator seeded with `Random.new(1)`, so the same histories run every time.

```ruby
      rng = Random.new(1)

      200.times do |case_number|
        Incident.delete_all
        CheckRun.delete_all
        model = {}
        now = Time.utc(2026, 12, 1)
        steps = IncidentHistories.generate(rng, max_steps: 24)
```

Each history starts with empty tables and a fresh model, and a fixed start time. `max_steps: 24` keeps a history short enough that all 200 run in about 40 seconds.

```ruby
        steps.each_with_index do |step, index|
          now += step[:minutes].minutes
          travel_to(now)
```

Each step moves the clock forward by the step's minutes and freezes it there (`travel_to`).

```ruby
          if step[:op] == :classify
            check_id, target = classify(model, step, now)
            Incident.find_by!(check_id: check_id, opened_at: target[:opened_at]).update!(cause: step[:cause], classified_at: now) if target
          else
            evidence = { "marker" => "case-#{case_number}-step-#{index}" }
            model_apply(model, step, now, evidence)
            described_class.record(CheckRun.create!(check_id: step[:check_id], status: step[:op].to_s, evidence: evidence, ran_at: now))
          end
```

A classify step sets the cause on the real row and in the model. Any other step saves a `CheckRun` and calls the recorder, and applies the same step to the model.

```ruby
        end
```

`end` closes the step loop.

```ruby
        # One comparison pass per history: the writes above are the cost, so the reads happen once, here.
        # At most one open incident per check id, asked straight from the database.
        open_counts = Incident.open_now.group(:check_id).count
        expect(open_counts.values.max.to_i).to be <= 1, "case #{case_number}"
```

At the end of the history, one query asks for open incidents per check. No check may have more than one.

```ruby
        # The database equals the model, per check id. The model sets opened_at and closed_at once and never
        # reopens, so equality at the end also proves a closed row never changed and was never reopened.
        rows_by_check = Incident.order(:opened_at, :id).to_a.group_by(&:check_id)
        expect(rows_by_check.keys.sort).to eq(model.select { |_, list| list.any? }.keys.sort), "case #{case_number}"
        model.each do |check_id, list|
          rows = rows_by_check.fetch(check_id, [])
          expect(rows.size).to eq(list.size), "case #{case_number}: incident count for #{check_id}"
          rows.zip(list).each do |row, expected|
            actual = [ row.opened_at, row.closed_at, row.cause, row.last_failed_at, row.evidence ]
            wanted = [ expected[:opened_at], expected[:closed_at], expected[:cause], expected[:last_failed_at], expected[:evidence] ]
            expect(actual).to eq(wanted), "case #{case_number}: #{check_id} (opened_at, closed_at, cause, last_failed_at, evidence)"
          end
        end
```

Then one query loads all rows. The set of check ids must equal the model's, each check must have the same number of rows, and every row must match the model on opened time, closed time, cause, last failed time and evidence. The model sets the opened and closed times once and never reopens, so this one comparison also proves that a closed row never changed. Reading once per history, not after every step, is what keeps the run fast.

```ruby
      end
    end
  end
end
```

The `end`s close the loop, the example, the group and the describe block.

### src/spec/canary/manifest_spec.rb
<!-- sha: 44bf7640e2af -->

Tests for `Canary::Manifest` (AC-042): the shipped manifest equals the CON-003 sample, every kind of bad manifest is refused with a message that names the check or endpoint, every scheduled check is a Solid Queue task, a boot refusal keeps the last good manifest, and the time budgets add up. In RSpec, `describe` groups examples, `it "..."` is one example, `expect(x).to eq(y)` is one check, and `let` defines a value built on first use. See [testing with RSpec](../02-rails.md).

```ruby
require "rails_helper"
require "tmpdir"
require "fileutils"
```

Three `require` lines. `tmpdir` and `fileutils` give the examples a throwaway folder.

```ruby
# AC-042 (AS QA-09, CON-days-since-003 I-02 and I-03): a broken manifest stops the app and says why, and with a
# valid manifest every scheduled check is a Solid Queue recurring task.
```

A comment: a broken manifest stops the app and says why, and with a good one every scheduled check is a recurring task.

```ruby
RSpec.describe Canary::Manifest do
```

The class under test.

```ruby
  let(:shipped_path) { Rails.root.join("config/app_manifest.yml") }
  let(:shipped) { YAML.safe_load_file(shipped_path) }
  let(:six_ids) { %w[contract_drift webhook_round_trip signature_replay token_health milestone_correctness rate_budget] }
```

Three `let` values: the path of the shipped manifest, its parsed content and the six expected ids.

```ruby
  # The manifest the build ships, as written in CON-days-since-003 section 5 (copied here so the spec does not
  # reach outside src/). Only launch_date may differ: SPEC section 5.3 sets it to the first deploy date.
```

A comment: the sample from the contract is copied here so the spec does not reach outside `src/`. Only `launch_date` may differ, since SPEC section 5.3 sets it to the first deploy date.

```ruby
  let(:con003_sample) do
    {
      "version" => 1,
      "app" => { "name" => "Milestone Confetti", "milestone_tag" => "milestone-reader" },
      "endpoints" => %w[kit.account.get kit.subscribers.list kit.subscribers.list_total kit.tags.list kit.webhook_endpoints.list],
      "events" => [ "subscriber.created" ],
      "milestones" => [ 100, 1000, 1337 ],
      "checks" => [
        { "id" => "contract_drift", "class" => "Canary::Checks::ContractDrift", "priority" => "must", "triggers" => [ "schedule" ], "schedule" => "every day at 3am", "timeout_s" => 60 },
        { "id" => "webhook_round_trip", "class" => "Canary::Checks::WebhookRoundTrip", "priority" => "must", "triggers" => [ "schedule" ], "schedule" => "every day at 3:10am", "timeout_s" => 180 },
        { "id" => "signature_replay", "class" => "Canary::Checks::SignatureReplay", "priority" => "must", "triggers" => [ "schedule" ], "schedule" => "every day at 3:20am", "timeout_s" => 60 },
        { "id" => "token_health", "class" => "Canary::Checks::TokenHealth", "priority" => "must", "triggers" => [ "schedule" ], "schedule" => "every hour", "timeout_s" => 60 },
        { "id" => "milestone_correctness", "class" => "Canary::Checks::MilestoneCorrectness", "priority" => "must", "triggers" => [ "schedule", "event" ], "schedule" => "every day at 3:30am", "timeout_s" => 60 },
        { "id" => "rate_budget", "class" => "Canary::Checks::RateBudget", "priority" => "should", "triggers" => [ "schedule" ], "schedule" => "every hour at minute 40", "timeout_s" => 30 }
      ]
    }
  end
```

`con003_sample` is that sample as a Ruby hash: the app, the five endpoints, the event, the milestones and the six checks.

```ruby
  # Writes a variant of the shipped manifest to a temp file and loads it. The block edits a deep copy.
```

A comment for `load_variant`.

```ruby
  def load_variant(contracts_dir: nil)
    data = shipped.deep_dup
    yield data
    Dir.mktmpdir do |dir|
      path = File.join(dir, "app_manifest.yml")
      File.write(path, data.to_yaml)
      options = contracts_dir ? { contracts_dir: contracts_dir } : {}
      described_class.load(path, **options)
    end
  end
```

`load_variant` copies the shipped data (`deep_dup`), lets the example change the copy (`yield data`), writes it to a temp file with `to_yaml` and loads that file. A bad variant raises `Invalid`; a good one returns a manifest. `Dir.mktmpdir` removes the folder afterwards.

```ruby
  def check_entry(data, id) = data["checks"].find { |c| c["id"] == id }
```

`check_entry` finds one check hash by id.

```ruby
  describe "the shipped manifest" do
```

A group for the shipped file.

```ruby
    it "loads, validates and has exactly the six section 1.1 ids" do
      manifest = described_class.load(shipped_path)

      expect(manifest.checks.map(&:id)).to eq(six_ids)
      expect(manifest.checks.map(&:priority)).to eq(%w[must must must must must should])
    end
```

Example 1. The shipped manifest loads, has exactly the six ids in order, and the right priorities (five `must`, one `should`).

```ruby
    it "equals the CON-003 section 5 sample, except that launch_date is the first deploy date" do
      data = shipped.deep_dup
      launch = data["app"].delete("launch_date")

      expect(data).to eq(con003_sample)
      expect(launch).to match(/\A20\d\d-\d\d-\d\d\z/)
      expect(Date.iso8601(launch)).to be >= Date.new(2026, 11, 30)
    end
```

Example 2. The shipped data, minus `launch_date`, equals the contract sample. The launch date must look like a date and be on or after 2026-11-30.

```ruby
    it "answers the readers the other slices use" do
      manifest = described_class.load(shipped_path)

      expect(manifest.app["name"]).to eq("Milestone Confetti")
      expect(manifest.milestone_tag).to eq("milestone-reader")
      expect(manifest.milestones).to eq([ 100, 1000, 1337 ])
      expect(manifest.events).to eq([ "subscriber.created" ])
      expect(manifest.launch_date).to be_a(Date)
      expect(manifest.check("rate_budget").timeout_s).to eq(30)
      expect(manifest.event_triggered_ids).to eq([ "milestone_correctness" ])
      expect(manifest.get_endpoint_ids).to eq(manifest.endpoints)
      expect { manifest.check("nope") }.to raise_error(KeyError, /nope/)
    end
```

Example 3. The readers other slices use give the right answers: app name, tag, milestones, events, a real `Date`, a check's time limit, the event-triggered ids, the GET endpoints, and a `KeyError` for an unknown check.

```ruby
    it "is the manifest the running app loaded at boot" do
      expect(described_class.current.checks.map(&:id)).to eq(six_ids)
      expect(described_class.checks.map(&:id)).to eq(six_ids)
    end
```

Example 4. The manifest the running app loaded at boot has the six ids.

```ruby
  end
```

`end` closes the group.

```ruby
  describe "refusals name the check id or the endpoint" do
```

A group where every refusal must name the check id or the endpoint.

```ruby
    it "refuses an unknown check id" do
      expect { load_variant { |d| check_entry(d, "rate_budget")["id"] = "delivery_reconciliation" } }
        .to raise_error(described_class::Invalid, /delivery_reconciliation/)
    end
```

Example 5. An unknown id (`delivery_reconciliation`) is refused. `expect { ... }.to raise_error(Class, /regex/)` checks both the class and the message.

```ruby
    it "refuses a scheduled check with no schedule" do
      expect { load_variant { |d| check_entry(d, "token_health").delete("schedule") } }
        .to raise_error(described_class::Invalid, /check token_health/)
    end
```

Example 6. A scheduled check with no schedule is refused, naming the check.

```ruby
    it "refuses a class outside Canary::Checks, such as Kernel" do
      expect { load_variant { |d| check_entry(d, "token_health")["class"] = "Kernel" } }
        .to raise_error(described_class::Invalid, /check token_health/)
    end
```

Example 7. A class outside `Canary::Checks`, such as `Kernel`, is refused.

```ruby
    it "refuses an endpoint written as a URL" do
      expect { load_variant { |d| d["endpoints"][0] = "https://api.kit.com/v4/account" } }
        .to raise_error(described_class::Invalid, %r{endpoint https://api\.kit\.com/v4/account})
    end
```

Example 8. An endpoint written as a URL is refused: endpoints are ids from `endpoints.json`.

```ruby
    it "refuses a class that does not exist" do
      expect { load_variant { |d| check_entry(d, "contract_drift")["class"] = "Canary::Checks::DoesNotExist" } }
        .to raise_error(described_class::Invalid, /check contract_drift: class Canary::Checks::DoesNotExist does not exist/)
    end
```

Example 9. A class that does not exist is refused.

```ruby
    it "refuses a class that exists but is not a Canary::Checks::Base" do
      expect { load_variant { |d| check_entry(d, "contract_drift")["class"] = "Canary::Manifest" } }
        .to raise_error(described_class::Invalid, /check contract_drift: class Canary::Manifest is not a Canary::Checks::Base/)
    end
```

Example 10. A class that exists but is not a check (`Canary::Manifest`) is refused.

```ruby
    it "refuses a class that does not match its id" do
      expect { load_variant { |d| check_entry(d, "contract_drift")["class"] = "Canary::Checks::RateBudget" } }
        .to raise_error(described_class::Invalid, /check contract_drift: class must be Canary::Checks::ContractDrift/)
    end
```

Example 11. A class that does not match its id is refused: `contract_drift` must be `Canary::Checks::ContractDrift`.

```ruby
    it "refuses an endpoint id that is not in endpoints.json" do
      expect { load_variant { |d| d["endpoints"] << "kit.broadcasts.list" } }
        .to raise_error(described_class::Invalid, /endpoint kit\.broadcasts\.list: not in endpoints\.json/)
    end
```

Example 12. An endpoint id not in `endpoints.json` is refused.

```ruby
    it "refuses an endpoint whose schema file is missing" do
      Dir.mktmpdir do |dir|
        FileUtils.cp_r(Rails.root.join("config/contracts").to_s + "/.", dir)
        File.delete(File.join(dir, "account_get.schema.json"))

        expect { load_variant(contracts_dir: Pathname.new(dir)) { |_d| } }
          .to raise_error(described_class::Invalid, /endpoint kit\.account\.get: schema file account_get\.schema\.json is missing/)
      end
    end
```

Example 13. An endpoint whose schema file is missing is refused. The example copies the contracts folder to a temp folder and deletes one file there, never in the real folder.

```ruby
    it "refuses missing, duplicated, extra and renamed check ids (exactly the six)" do
      expect { load_variant { |d| d["checks"].delete_if { |c| c["id"] == "rate_budget" } } }
        .to raise_error(described_class::Invalid, /check rate_budget: missing/)
      expect { load_variant { |d| d["checks"] << d["checks"].first.deep_dup } }
        .to raise_error(described_class::Invalid, /check contract_drift: listed 2 times/)
      expect { load_variant { |d| d["checks"] << d["checks"].first.deep_dup.merge("id" => "extra_check") } }
        .to raise_error(described_class::Invalid, /check extra_check/)
      expect { load_variant { |d| check_entry(d, "contract_drift")["id"] = "contract_drifts" } }
        .to raise_error(described_class::Invalid, /contract_drifts.*|check contract_drift: missing/m)
    end
```

Example 14. Missing, duplicated, extra and renamed ids are each refused, so exactly six checks must exist.

```ruby
    it "refuses a schedule Fugit cannot read, naming the check" do
      expect { load_variant { |d| check_entry(d, "signature_replay")["schedule"] = "every purple moon" } }
        .to raise_error(described_class::Invalid, /check signature_replay: schedule "every purple moon"/)
    end
```

Example 15. A schedule that Fugit cannot read (`every purple moon`) is refused with the schedule in the message.

```ruby
    it "accepts an event-only check with no schedule" do
      manifest = load_variant do |d|
        entry = check_entry(d, "milestone_correctness")
        entry["triggers"] = [ "event" ]
        entry.delete("schedule")
      end

      expect(manifest.check("milestone_correctness")).not_to be_scheduled
      expect(manifest.recurring_tasks.keys).not_to include("canary_check_milestone_correctness")
    end
```

Example 16. A check that runs only on an event may have no schedule, and gets no recurring task.

```ruby
    it "refuses a GET endpoint that contract_drift has no call for (no silent skip)" do
      stub_const("Canary::Checks::ContractDrift::CALLS", Canary::Checks::ContractDrift::CALLS.except("kit.tags.list"))

      expect { described_class.load(shipped_path) }
        .to raise_error(described_class::Invalid, /endpoint kit\.tags\.list: a GET endpoint with no drift call/)
    end
```

Example 17. A GET endpoint with no call in `ContractDrift::CALLS` is refused, so a check cannot silently skip an endpoint. `stub_const` swaps the constant for this example only.

```ruby
    it "accepts a non-GET endpoint id and leaves it out of the drift list" do
      manifest = load_variant { |d| d["endpoints"] << "kit.subscribers.create" }

      expect(manifest.endpoints).to include("kit.subscribers.create")
      expect(manifest.get_endpoint_ids).not_to include("kit.subscribers.create")
    end
```

Example 18. A non-GET endpoint is accepted and left out of the drift list.

```ruby
    it "reports every problem in one error, not only the first" do
      expect do
        load_variant do |d|
          d["endpoints"] << "kit.broadcasts.list"
          check_entry(d, "contract_drift")["class"] = "Canary::Checks::DoesNotExist"
          check_entry(d, "signature_replay")["schedule"] = "every purple moon"
          d["checks"].delete_if { |c| c["id"] == "rate_budget" }
        end
      end.to raise_error(described_class::Invalid) { |error|
        expect(error.message).to include("kit.broadcasts.list", "contract_drift", "signature_replay", "rate_budget")
      }
    end
```

Example 19. Several problems at once are all in one error message, not just the first.

```ruby
    it "refuses a file that is not YAML or not a mapping" do
      Dir.mktmpdir do |dir|
        path = File.join(dir, "m.yml")
        File.write(path, "- just\n- a list\n")
        expect { described_class.load(path) }.to raise_error(described_class::Invalid, /not a mapping/)
        File.write(path, "a: [unclosed")
        expect { described_class.load(path) }.to raise_error(described_class::Invalid, /cannot read it/)
        expect { described_class.load(File.join(dir, "missing.yml")) }.to raise_error(described_class::Invalid, /cannot read it/)
      end
    end
```

Example 20. A file that is not a mapping, one that is not YAML, and one that does not exist are each refused with a clear message.

```ruby
  end
```

`end` closes the group.

```ruby
  describe "recurring tasks (ADR-04, QA-09)" do
    let(:manifest) { described_class.load(shipped_path) }
```

A group for the recurring tasks (ADR-04, QA-09).

```ruby
    it "has one task per scheduled check, with the check id as its argument and a schedule Fugit reads as a cron" do
      tasks = manifest.recurring_tasks

      expect(tasks.keys).to eq(six_ids.map { |id| "canary_check_#{id}" })
      tasks.each do |key, task|
        id = key.delete_prefix("canary_check_")
        expect(task).to include("class" => "RunCheckJob", "args" => [ id ])
        expect(Fugit.parse(task["schedule"])).to be_a(Fugit::Cron), key
      end
      expect(tasks.values.map { |t| t["schedule"] }).to include("every hour at minute 40", "every day at 3:10am")
    end
```

Example 21. One task per scheduled check, named `canary_check_<id>`, with the right class, the check id as its argument, and a schedule Fugit reads as cron.

```ruby
    it "drops the task of a check that is removed (the manifest object, without the boot refusal)" do
      data = shipped.deep_dup
      data["checks"].delete_if { |c| c["id"] == "rate_budget" }

      expect(described_class.new(data).recurring_tasks.keys).not_to include("canary_check_rate_budget")
    end
```

Example 22. If a check is removed from the data, its task disappears (using `new`, which skips the boot refusal).

```ruby
    it "reaches Solid Queue: config/recurring.yml is exactly what the manifest generates (the generated-file path, A-AS-03)" do
      expect(Rails.root.join("config/recurring.yml").read).to eq(manifest.recurring_yaml)
    end
```

Example 23. The saved `config/recurring.yml` is exactly what the manifest generates.

```ruby
    it "reaches Solid Queue: its own configuration reads every scheduled check as a production task Solid Queue can build" do
      # The test database has no solid_queue tables (they live in the queue database in production), so the
      # RecurringTask rows cannot be built here. Solid Queue's own reader of the file is used, and the two things
      # RecurringTask validates are checked by hand: a schedule Fugit reads as a cron, and a class that exists.
      allow(Rails).to receive(:env).and_return(ActiveSupport::StringInquirer.new("production"))
      configuration = SolidQueue::Configuration.new(recurring_schedule_file: Rails.root.join("config/recurring.yml"), only_recurring: true)

      tasks = configuration.send(:recurring_tasks_config)
      expect(tasks.keys.map(&:to_s)).to include(*six_ids.map { |id| "canary_check_#{id}" }, "clear_solid_queue_finished_jobs")
      scheduled = tasks.select { |key, _| key.to_s.start_with?("canary_check_") }
      expect(scheduled.size).to eq(6)
      scheduled.each do |key, task|
        expect(task[:class].constantize).to be < ApplicationJob
        expect(Fugit.parse(task[:schedule])).to be_a(Fugit::Cron), key.to_s
      end
      expect(scheduled.values.flat_map { |task| task[:args] }).to match_array(six_ids)
    end
```

Example 24. Solid Queue's own reader sees every scheduled check as a production task. The test database has no queue tables, so the task rows cannot be built; the example uses Solid Queue's reader and checks by hand the two things a task needs: a schedule Fugit reads, and a class that exists. `allow(Rails).to receive(:env)` makes the code think it is production for this example only.

```ruby
    it "is not scheduled in development or test (only the production block exists)" do
      expect(YAML.safe_load(Rails.root.join("config/recurring.yml").read).keys).to eq([ "production" ])
    end
  end
```

Example 25. The generated file has only a `production` block, so a development server never calls Kit every hour.

```ruby
  describe "boot refusal" do
```

A group for the boot refusal.

```ruby
    it "raises Invalid naming the bad id when the boot hook meets a bad manifest" do
      Dir.mktmpdir do |dir|
        path = File.join(dir, "app_manifest.yml")
        data = shipped.deep_dup
        check_entry(data, "token_health")["class"] = "Canary::Checks::Nope"
        File.write(path, data.to_yaml)

        expect { described_class.boot!(path: path) }.to raise_error(described_class::Invalid, /token_health/)
      end
    end
```

Example 26. The boot method raises `Invalid` naming the bad id when it meets a bad manifest.

```ruby
    it "keeps the last good manifest when a boot attempt fails" do
      before = described_class.current
      expect { described_class.boot!(path: "/nonexistent/app_manifest.yml") }.to raise_error(described_class::Invalid)

      expect(described_class.current).to equal(before)
    end
```

Example 27. A failed boot attempt keeps the last good manifest (`equal` checks it is the very same object).

```ruby
    it "has an initializer that runs Manifest.boot! after the app is initialised, and has no environment knob" do
      captured = nil
      allow(Rails.application.config).to receive(:after_initialize) { |&block| captured = block }
      initializer = Rails.root.join("config/initializers/canary_manifest.rb")
      load initializer

      expect(captured).to be_a(Proc)
      expect(Canary::Manifest).to receive(:boot!).once
      captured.call(Rails.application)
      expect(initializer.read).not_to match(/ENV/)
    end
```

Example 28. The initializer runs `Manifest.boot!` once after initialisation, and the file mentions no environment variable. The example captures the block given to `after_initialize`, loads the initializer, runs the block and expects `boot!` to be called.

```ruby
  end
```

`end` closes the group.

```ruby
  describe "time budgets (sprint review, resolution 7)" do
```

A group for time budgets (sprint review resolution 7).

```ruby
    it "gives every check room for at least one Kit call, and the two multi-call checks room for all of theirs" do
      manifest = described_class.load(shipped_path)
      call = Canary::Checks::Base::KIT_CALL_BUDGET_S

      expect(call).to eq(Kit::Client::OPEN_TIMEOUT + Kit::Client::READ_TIMEOUT)
      expect(manifest.checks.map(&:timeout_s)).to all(be >= call)
      # webhook_round_trip: two Kit calls, then waits up to 120 s for the event
      expect(2 * call + Canary::Checks::WebhookRoundTrip::WAIT_SECONDS).to be <= manifest.check("webhook_round_trip").timeout_s
      # signature_replay: four own-URL posts, each limited by its own open and read timeouts
      probe = Canary::Checks::SignatureReplay::OPEN_TIMEOUT + Canary::Checks::SignatureReplay::READ_TIMEOUT
      expect(4 * probe).to be <= manifest.check("signature_replay").timeout_s
    end
  end
```

Example 29. Every check has room for at least one Kit call. `webhook_round_trip` has room for two calls and the 120 second wait. `signature_replay` has room for four posts, each limited by its own timeouts.

```ruby
end
```

`end` closes the describe block.

### src/spec/canary/note_templates_spec.rb
<!-- sha: a38aeb3e721d -->

Tests for `Canary::NoteTemplates`: the fixed frame for every check and status, the approved summaries, no email, no token, no exception message and no long dash in public text. In RSpec, `describe` groups examples, `it "..."` is one example, `expect(x).to eq(y)` is one check, and `let` defines a value built on first use. See [testing with RSpec](../02-rails.md).

```ruby
require "rails_helper"
```

Loads the Rails test setup.

```ruby
# CON-days-since-003 section 2.2: the note frame is fixed; the summary comes from a per-check template. No LLM,
# no network. These notes are public text on the board, so no email, no token, no exception message, no long dash.
```

A comment: the note frame is fixed and the summary comes from a template per check. The notes are public text on the board, so no email, no token, no exception message and no long dash may appear.

```ruby
RSpec.describe Canary::NoteTemplates do
```

`RSpec.describe Canary::NoteTemplates` says which module is under test.

```ruby
  let(:ran_at) { Time.utc(2026, 12, 2, 3, 0, 4) }
```

`ran_at` is one fixed time, so the expected text never changes.

```ruby
  let(:frame) { /\A(?<id>\w+) failed at 2026-12-02T03:00:04Z: (?<summary>[^\n]+)\. Evidence below\. Cause not yet classified\.\z/ }
```

`frame` is a regular expression for the whole note, with named groups. `\A` and `\z` mean start and end of the text.

```ruby
  def run(check_id, status, evidence) = CheckRun.new(check_id: check_id, status: status, evidence: evidence, ran_at: ran_at)
```

`run` is a helper that builds a `CheckRun` in memory (`new`, not saved) from an id, a status and evidence.

```ruby
  let(:drift) do
    { "endpoints" => [
      { "id" => "kit.account.get", "result" => "drift", "http_status" => 200, "paths" => [ "/account/plan", "/account/plan/on_trial" ] },
      { "id" => "kit.tags.list", "result" => "pass", "http_status" => 200, "paths" => [] }
    ] }
  end
```

`drift` is evidence of one drifted endpoint (with two failing paths) and one passing endpoint.

```ruby
  let(:cases) do
    {
      "contract_drift" => [ "fail", drift ],
      "webhook_round_trip" => [ "fail", { "failure" => "no_event", "endpoint_id" => 6030, "subscriber_id" => 4_412_185_600, "wait_seconds" => 120 } ],
      "webhook_round_trip (disabled)" => [ "fail", { "failure" => "endpoint_not_active", "endpoint_id" => 6030, "endpoint_status" => "disabled" } ],
      "webhook_round_trip (missing)" => [ "fail", { "failure" => "endpoint_missing", "endpoint_id" => 6030 } ],
      "webhook_round_trip (422)" => [ "fail", { "failure" => "rejected", "http_status" => 422 } ],
      "signature_replay" => [ "fail", { "probes" => [ { "name" => "forged", "status" => 200 }, { "name" => "stale", "status" => 401 }, { "name" => "replayed", "status" => 401 }, { "name" => "fresh", "status" => 200 } ] } ],
      "rate_budget" => [ "fail", { "peak_per_minute" => 312 } ],
      "token_health (lost)" => [ "fail", { "http_status" => nil, "step" => "refresh", "status" => "lost" } ],
      "token_health (401)" => [ "fail", { "http_status" => 401, "step" => "account", "status" => "active" } ],
      "token_health (flag)" => [ "fail", { "http_status" => 200, "step" => "account", "refresh_reuse_accepted_before" => true, "refresh_reuse_accepted_after" => false } ],
      "milestone_correctness (overdue)" => [ "fail", { "overdue" => [ { "threshold" => 1000, "age_minutes" => 40 }, { "threshold" => 100, "age_minutes" => 25 } ], "missing" => [] } ],
      "milestone_correctness (missing)" => [ "fail", { "overdue" => [], "missing" => [ 1000, 1337 ], "total_count" => 1500 } ],
      "contract_drift (error)" => [ "error", { "error_class" => "Kit::RateLimited" } ]
    }
  end
```

`cases` is one example of evidence for each check and each status, including a 422 evidence with a status and no message. Every spec below uses it. In Part B the single `token_health` entry became three (a lost login, a 401 and a changed reuse flag), and `milestone_correctness` got two (an overdue tag and a missing record). The label is the check id plus a note in brackets, and the loops below take `label.split.first` to get the check id, so the note does not matter to them.

```ruby
  it "renders the CON-003 frame for every fail and error of every check, and the second error summary names only the class" do
    cases.each do |label, (status, evidence)|
      check_id = label.split.first
      note = described_class.note(run(check_id, status, evidence))

      expect(note).to match(frame), "#{label}: #{note}"
      expect(note).not_to match(/[–—]/), "#{label}: long dash"
      expect(note).not_to match(/@|Bearer|api_key|<redacted>/), label
    end
  end
```

Example 1. Every case must match the frame, hold no long dash, and no `@`, `Bearer`, `api_key` or `<redacted>`. The `, label` after each `expect` is the message printed when a case fails, so you know which one.

```ruby
  it "follows the stated summary for contract_drift: the endpoint, then the paths with the missing key" do
    note = described_class.note(run("contract_drift", "fail", drift))

    expect(note).to eq("contract_drift failed at 2026-12-02T03:00:04Z: Kit's kit.account.get response is missing or changed /account/plan, /account/plan/on_trial. Evidence below. Cause not yet classified.")
  end
```

Example 2. The `contract_drift` note must equal the stated text exactly: the endpoint, then the paths with the missing key.

```ruby
  it "uses the approved summaries for the other checks (Ambiguity 18)" do
    expect(described_class.note(run("webhook_round_trip", "fail", cases["webhook_round_trip"].last))).to include("no subscriber.created for subscriber 4412185600 within 120 s")
    expect(described_class.note(run("webhook_round_trip", "fail", cases["webhook_round_trip (disabled)"].last))).to include("endpoint 6030 is disabled")
    expect(described_class.note(run("webhook_round_trip", "fail", cases["webhook_round_trip (missing)"].last))).to include("endpoint 6030 is not listed")
    expect(described_class.note(run("signature_replay", "fail", cases["signature_replay"].last))).to include("our webhook endpoint answered 200, 401, 401, 200, expected 401, 401, 401, 200")
    expect(described_class.note(run("rate_budget", "fail", cases["rate_budget"].last))).to include("peak 312 Kit calls in one minute, limit 300")
  end
```

Example 3. The approved summaries of the other checks (sprint review ambiguity 18): the round trip with no event, a disabled and a missing endpoint, the replay statuses and the rate peak.

```ruby
  it "names the exception class and nothing from its message for status error" do
    evidence = { "error_class" => "RuntimeError", "message" => "secret stuff a@b.co" }

    note = described_class.note(run("rate_budget", "error", evidence))

    expect(note).to include("the check could not run: RuntimeError")
    expect(note).not_to include("secret stuff")
  end
```

Example 4. For status `error` the note names the exception class and nothing from the exception message, even if the evidence holds one.

```ruby
  it "falls back to a plain summary for a check id that has no template" do
    expect(described_class.note(run("some_other_check", "fail", {}))).to include("the some_other_check check reported fail")
  end
```

Example 5 (changed in Part B). Every check has a template now, so the fallback is tested with an invented check id, `some_other_check`. It still gets the plain default sentence "the some_other_check check reported fail".

```ruby
  it "gives a short human title for each case, never empty and never an email" do
    cases.each do |label, (status, evidence)|
      title = described_class.title(run(label.split.first, status, evidence))

      expect(title).to be_present, label
      expect(title).not_to match(/@/), label
    end
    expect(described_class.title(run("contract_drift", "fail", drift))).to eq("kit.account.get changed")
    expect(described_class.title(run("webhook_round_trip", "fail", cases["webhook_round_trip"].last))).to eq("No webhook within 120 s")
  end
```

Example 6. Every title is present and has no `@`, and two exact titles are checked.

```ruby
  it "renders opened_at as ISO 8601 UTC with a Z, whatever the zone of the time" do
    zoned = run("rate_budget", "fail", { "peak_per_minute" => 300 }).tap { |r| r.ran_at = Time.new(2026, 12, 2, 8, 45, 4, "+05:45") }

    expect(described_class.note(zoned)).to include("failed at 2026-12-02T03:00:04Z")
  end
```

Example 7. The time is shown as UTC with a `Z` even when the run time was given in another zone (`+05:45`). `tap` runs a block on an object and returns the object.

```ruby
end
```

`end` closes the describe block.

**Part B addition.** Two examples pin the exact public wording of the two new checks. The first is for a 401 at the refresh step.

```ruby
  # Review M5: a 401 at the refresh step comes from the token URL, so Kit refused the client credentials or the refresh
  # token, not the access token. The public text must not name the wrong fault.
  it "words a token_health 401 at the refresh step as a refusal of the client credentials or refresh token" do
    refresh = run("token_health", "fail", { "http_status" => 401, "step" => "refresh", "status" => "active" })

    expect(described_class.title(refresh)).to eq("Kit refused the client credentials or the refresh token")
    expect(described_class.note(refresh)).to include("Kit refused the client credentials or the refresh token with HTTP 401")
    expect(described_class.note(refresh)).not_to include("access token")
  end
```

The check keeps the name of the step that failed in its evidence. Here a `token_health` run has HTTP 401 and `"step" => "refresh"`, so the answer came from Kit's token URL. The title must say that Kit refused the client credentials or the refresh token. The note must carry the same words with the status. The last line makes sure the words "access token" are not in the note at all, because that would blame the wrong thing. The example is written by hand with its own evidence hash, so the shared `cases` table did not need a new row.

The second example is the wording of everything else.

```ruby
  # Part B (AC-032 needs the threshold in the title and the note). The smallest threshold is in the title; the summary
  # lists all of them. The wording is public text, so it is pinned here.
  it "words the token_health and milestone_correctness incidents the way the sprint review fixed them" do
    lost = described_class.note(run("token_health", "fail", cases["token_health (lost)"].last))
    flag = described_class.note(run("token_health", "fail", cases["token_health (flag)"].last))
    overdue = run("milestone_correctness", "fail", cases["milestone_correctness (overdue)"].last)
    missing = run("milestone_correctness", "fail", cases["milestone_correctness (missing)"].last)

    expect(described_class.title(run("token_health", "fail", cases["token_health (lost)"].last))).to eq("Kit connection lost")
    expect(lost).to include("Kit refused the stored login and it needs to be connected again")
    expect(described_class.title(run("token_health", "fail", cases["token_health (401)"].last))).to eq("Kit refused the access token")
    expect(described_class.note(run("token_health", "fail", cases["token_health (401)"].last))).to include("Kit refused the access token with HTTP 401")
    expect(described_class.title(run("token_health", "fail", cases["token_health (flag)"].last))).to eq("Kit's refresh token rules changed")
    expect(flag).to include("Kit's refresh token reuse changed from accepted to refused, probably Kit's change")
    expect(described_class.title(overdue)).to eq("Milestone 100 is not tagged")
    expect(described_class.note(overdue)).to include("milestone 100 was reached 25 minutes ago and has no tag yet and milestone 1000 was reached 40 minutes ago and has no tag yet")
    expect(described_class.title(missing)).to eq("Milestone 1000 has no record")
    expect(described_class.note(missing)).to include("Kit reports 1500 subscribers but milestones 1000 and 1337 were never recorded")
  end
```

Incident titles and notes are public text on the board, so the exact words are written down here and a change to them must be a change to this example. `cases["token_health (lost)"].last` takes the evidence half of a `[status, evidence]` pair. The `run` helper builds a `CheckRun` in memory. The example checks each of the three `token_health` titles and the sentences that go with them, and the two `milestone_correctness` titles. The overdue case holds the rows in the order 1000 then 100, but the title names the smallest threshold, 100, and the note lists both in ascending order, joined by `to_sentence` (hence the "and" between the two clauses). The missing case names two thresholds with "milestones 1000 and 1337 were", the plural wording.

### src/spec/db/seeds_spec.rb
<!-- sha: f887fe3a62fe -->

Tests for `db/seeds.rb` (CON-days-since-003 I-09): the two DIS-001 entries are created once and is valid against the public schema; running the seeds again changes nothing. In RSpec, `describe` groups examples, `it "..."` is one example, `expect(x).to eq(y)` is one check, and `let` defines a value built on first use. See [testing with RSpec](../02-rails.md).

```ruby
require "rails_helper"
```

Loads the Rails test setup.

```ruby
# CON-days-since-003 I-09: the seeds create the DIS-001 incidents once. Running them again changes nothing.
RSpec.describe "db/seeds.rb" do
```

A comment and the describe: the seeds create the DIS-001 incidents once.

```ruby
  let(:seeds) { Rails.root.join("db/seeds.rb") }
  let(:schema) { JSONSchemer.schema(Rails.root.join("config/contracts/incident.schema.json")) }
```

`seeds` is the path of the file. `schema` is the public `INCIDENT` schema.

```ruby
  # The public field names of the INCIDENT schema (Slice 5 owns the real mapping).
  def to_public_hash(incident)
    {
      "id" => incident.id, "check_id" => incident.check_id, "title" => incident.title, "state" => incident.state,
      "cause" => incident.cause, "opened_at" => incident.opened_at.utc.iso8601, "closed_at" => incident.closed_at&.utc&.iso8601,
      "ttf_minutes" => incident.ttf_minutes, "human_minutes" => incident.human_minutes,
      "found_while_building" => incident.found_while_building, "note" => incident.note, "github_issue_url" => incident.github_issue_url
    }
  end
```

`to_public_hash` maps an incident to the public field names, as in the model spec.

```ruby
  def run_seeds = silence_stream { load seeds }
```

`run_seeds` runs the seeds file with `load` and hides what it prints.

```ruby
  def silence_stream
    original = $stdout
    $stdout = StringIO.new
    yield
  ensure
    $stdout = original
  end
```

`silence_stream` swaps `$stdout` for an in-memory buffer and puts it back in `ensure`, which runs even if the block raises. A spec must leave global state as it found it.

```ruby
  it "creates the CON-003 section 5 entry, closed, cause kit, found while building, and it validates against INCIDENT" do
    run_seeds

    incident = Incident.find_by!(found_while_building: true, title: "Kit accepted the same refresh token twice")
    expect(to_public_hash(incident).except("id")).to eq(
      "check_id" => "token_health", "title" => "Kit accepted the same refresh token twice", "state" => "closed", "cause" => "kit",
      "opened_at" => "2026-11-29T14:00:00Z", "closed_at" => "2026-11-29T14:15:00Z", "ttf_minutes" => 15, "human_minutes" => 15,
      "found_while_building" => true, "note" => "Kit's docs say refresh tokens are single-use; a reused one returned 200.", "github_issue_url" => nil
    )
    expect(schema.validate(to_public_hash(incident)).to_a).to eq([])
  end
```

Example 1. After one run the seeded entry exists, with the exact values the contract gives (closed, cause `kit`, found while building, 15 minutes), and it validates against `INCIDENT`.

```ruby
  it "creates the token lifetime entry, opened at the first token response, and it validates against INCIDENT" do
    run_seeds

    incident = Incident.find_by!(found_while_building: true, title: "Kit's token lifetime is not what its docs say")
    expect(to_public_hash(incident).except("id")).to eq(
      "check_id" => "token_health", "title" => "Kit's token lifetime is not what its docs say", "state" => "closed", "cause" => "kit",
      "opened_at" => "2026-11-29T14:06:31Z", "closed_at" => "2026-11-29T14:15:00Z", "ttf_minutes" => 8, "human_minutes" => 10,
      "found_while_building" => true, "note" => "Kit's docs show 7200 and 172800 seconds for a token's life; the first token response said 172799.", "github_issue_url" => nil
    )
    expect(schema.validate(to_public_hash(incident)).to_a).to eq([])
  end

```

Example 2 (added for D-4). The second entry: opened at 14:06:31, the capture time of the first token response, closed at 14:15:00, 8 whole minutes to fix (`ttf_minutes` rounds down from 8 min 29 s), 10 human minutes. The note repeats only the docs and the fixture. It validates against `INCIDENT`.

```ruby
  it "leaves one row of each entry after running twice" do
    2.times { run_seeds }

    expect(Incident.where(found_while_building: true).group(:title).count.values.uniq).to eq([ 1 ])
  end
```

Example 3. Running the seeds twice still leaves one row per entry.

```ruby
  it "leaves an unrelated incident alone" do
    other = Incident.create!(check_id: "contract_drift", title: "kit.account.get changed", opened_at: Time.utc(2026, 12, 2), last_failed_at: Time.utc(2026, 12, 2))
    before = other.attributes

    run_seeds

    expect(other.reload.attributes).to eq(before)
  end
```

Example 4. An unrelated incident is not changed.

```ruby
  it "does not touch a seeded incident the owner has classified since" do
    run_seeds
    incident = Incident.find_by!(found_while_building: true)
    incident.update!(human_minutes: 40)

    run_seeds

    expect(incident.reload.human_minutes).to eq(40)
  end
```

Example 5. If the owner classified the seeded incident since (here, set 40 minutes), a new run of the seeds does not undo it.

```ruby
  it "creates exactly two incidents (I-09)" do
    run_seeds

    expect(Incident.where(found_while_building: true).count).to eq(2)
  end
```

Example 6. With both entries seeded there are exactly two incidents found while building (I-09). It was skipped until the owner answered D-4; the `skip` line is gone.

```ruby
end
```

`end` closes the describe block.

### src/spec/jobs/run_check_job_spec.rb
<!-- sha: 2e90706a6227 -->

Tests for `RunCheckJob`: a pass writes one row, a check that raises becomes an error with only a class name, a check that overruns its limit is stopped (the one real sleep in the slice), a recorder failure keeps the run, an unknown id raises, and there is no `retry_on`. In RSpec, `describe` groups examples, `it "..."` is one example, `expect(x).to eq(y)` is one check, and `let` defines a value built on first use. See [testing with RSpec](../02-rails.md).

```ruby
require "rails_helper"
```

Loads the Rails test setup.

```ruby
# CON-days-since-003 section 1.2: RunCheckJob writes one CheckRun per run and hands it to the recorder.
```

A comment: the job writes one `CheckRun` per run and hands it to the recorder.

```ruby
RSpec.describe RunCheckJob do
```

The job under test.

```ruby
  let(:manifest_check) { Canary::Manifest::Check.new(id: "spec_check", class_name: "SpecChecks::Subject", priority: "must", triggers: [ "schedule" ], schedule: "every hour", timeout_s: 1) }
```

`manifest_check` is a made-up manifest entry for a check called `spec_check`.

```ruby
  def define_check(&perform)
    klass = Class.new(Canary::Checks::Base)
    klass.define_method(:perform, &perform)
    stub_const("SpecChecks::Subject", klass)
    allow(Canary::Manifest).to receive(:check).with("spec_check").and_return(manifest_check)
  end
```

`define_check` builds a new check class whose `perform` is the block the example gives (`define_method`), registers it under a name with `stub_const` (it exists only for this example), and makes the manifest answer with the made-up entry.

```ruby
  it "writes a pass as a CheckRun with the start time and an integer duration, and opens no incident" do
    define_check { pass("n" => 1) }

    freeze_time do
      run = described_class.perform_now("spec_check")

      expect(run).to have_attributes(check_id: "spec_check", status: "pass", ran_at: Time.current, evidence: { "n" => 1 })
      expect(run.duration_ms).to be_a(Integer)
    end
    expect(Incident.count).to eq(0)
  end
```

Example 1. A pass writes a `CheckRun` with the id, the status, the start time and the evidence, a whole-number duration, and opens no incident.

```ruby
  it "writes two rows for two sequential runs" do
    define_check { pass }

    2.times { described_class.perform_now("spec_check") }

    expect(CheckRun.count).to eq(2)
  end
```

Example 2. Two runs write two rows.

```ruby
  {
    "StandardError" => -> { raise StandardError, "secret detail canary@example.com" },
    "Timeout::Error" => -> { raise Timeout::Error, "took too long" }
  }.each do |name, failure|
    it "records a check that raises #{name} as an error with only the class name, and opens an incident" do
      define_check { instance_exec(&failure) }

      run = described_class.perform_now("spec_check")

      expect(run.status).to eq("error")
      expect(run.evidence["error_class"]).to eq(name)
      expect(run.evidence.to_json).not_to include("secret detail", "canary@example", "took too long")
      expect(Incident.sole).to have_attributes(check_id: "spec_check", closed_at: nil)
    end
  end
```

Two examples from one loop: a check that raises `StandardError` (with an email and a secret in its message) and one that raises `Timeout::Error`. Each becomes an error whose evidence has only the class name, none of the message text, and one open incident.

```ruby
  it "stops a check that overruns its timeout_s on the real clock (the one real sleep in the slice)" do
    define_check { sleep 2 }
    manifest_check_short = manifest_check.with(timeout_s: 1)
    allow(Canary::Manifest).to receive(:check).with("spec_check").and_return(manifest_check_short)
    stub_const("RunCheckJob::BACKSTOP_GRACE_S", 0)

    run = described_class.perform_now("spec_check")

    expect(run.status).to eq("error")
    expect(run.evidence).to include("error_class" => "Timeout::Error", "timeout_s" => 1)
    expect(Incident.count).to eq(1)
  end
```

Example 3. A check that sleeps 2 seconds with a 1 second limit is stopped by the real `Timeout` (the grace is set to 0). The run is an error with `Timeout::Error` and the limit, and an incident is opened. This is the one real sleep in the slice.

```ruby
  it "keeps the CheckRun when the recorder raises, and lets the error out" do
    define_check { fail_with("x" => 1) }
    allow(Canary::IncidentRecorder).to receive(:record).and_raise(ActiveRecord::StatementInvalid, "disk is full")

    expect { described_class.perform_now("spec_check") }.to raise_error(ActiveRecord::StatementInvalid)

    expect(CheckRun.sole.status).to eq("fail")
  end
```

Example 4. If the recorder raises, the error comes out of the job but the `CheckRun` is already saved.

```ruby
  it "raises naming the id for a check that is not in the manifest" do
    expect { described_class.perform_now("nope") }.to raise_error(KeyError, /nope/)
    expect(CheckRun.count).to eq(0)
  end
```

Example 5. An id that is not in the manifest raises `KeyError` naming it, and no row is written.

```ruby
  it "records a check class that defines no perform (Base#perform raises NotBuilt) as an error naming NotBuilt" do
    stub_const("SpecChecks::Subject", Class.new(Canary::Checks::Base))
    allow(Canary::Manifest).to receive(:check).with("spec_check").and_return(manifest_check)

    run = described_class.perform_now("spec_check")

    expect(run.status).to eq("error")
    expect(run.evidence["error_class"]).to eq("Canary::Checks::Base::NotBuilt")
  end
```

Example 6 (changed in Part B). Before Part B this ran the real `token_health`, which was an unbuilt placeholder. Now it is a real check, so the example builds its own: `Class.new(Canary::Checks::Base)` makes an anonymous check class with no `perform`, and `stub_const("SpecChecks::Subject", ...)` gives it a name for the length of the example. `allow(Canary::Manifest).to receive(:check).with("spec_check")` makes the manifest answer for the invented id `spec_check` (`manifest_check` is a `let` in this spec that builds a manifest entry pointing at that class). Running it must record an error that names `NotBuilt`, which `Base#perform` raises when a subclass forgets to define `perform`.

```ruby
  it "has no retry_on: a failed run is a result" do
    expect(described_class.rescue_handlers).to eq([])
  end
```

Example 7. The job has no `rescue_handlers`, so there is no `retry_on`: a failed run is a result and the next schedule tick is the retry.

```ruby
end
```

`end` closes the describe block.

### src/spec/lib/evidence_spec.rb
<!-- sha: 077aa2eef928 -->

Tests for `Evidence.mask`: emails, secrets in every stated form, the review gaps (encoded and non-ASCII emails, `name=value` pairs, nested JSON, camelCase and header keys, Symbols, Basic auth, plain text tokens), values that must stay, idempotence, and a property test of 250 generated texts. In RSpec, `describe` groups examples, `it "..."` is one example, `expect(x).to eq(y)` is one check, and `let` defines a value built on first use. See [testing with RSpec](../02-rails.md).

```ruby
require "rails_helper"
```

Loads the Rails test setup.

```ruby
# AS section 4 and SPEC section 5.4: Evidence.mask. Everything stored or shown as evidence passes through it.
```

A comment: everything stored or shown as evidence passes through `Evidence.mask`.

```ruby
RSpec.describe Evidence do
```

The module under test.

```ruby
  def mask(value) = described_class.mask(value)
```

`mask` is a short name for `described_class.mask`.

```ruby
  describe "emails" do
```

A group for emails.

```ruby
    it "masks an email in a string" do
      expect(mask("Kit said bob.smith+test@mail.example.org is invalid")).to eq("Kit said x@example.com is invalid")
    end
```

Example 1. An email in a sentence becomes `x@example.com`.

```ruby
    it "masks an email in a nested hash value, an array and a hash key" do
      masked = mask("list" => [ "a@b.co", { "who" => "c@d.io" } ], "e@f.com" => "x")

      expect(masked).to eq("list" => [ "x@example.com", { "who" => "x@example.com" } ], "x@example.com" => "x")
    end
```

Example 2. An email in a nested hash value, in an array and as a hash key is masked.

```ruby
    it "masks two emails that collapse to one key without raising" do
      expect(mask("a@b.co" => 1, "c@d.co" => 2).keys).to eq([ "x@example.com" ])
    end
```

Example 3. Two emails that become one key do not raise: the two keys merge.

```ruby
  end
```

`end` closes the group.

```ruby
  describe "secrets" do
```

A group for secrets.

```ruby
    it "never leaves the secret value in any of the stated forms" do
      forms = [
        "Authorization: Bearer abc123", "Bearer abc123", "api_key=abc123", "x-kit-api-key: abc123",
        "X-Kit-Api-Key: abc123", %({"secret":"abc123"}), %({"refresh_token": "abc123"}), %({"Access_Token":"abc123"})
      ]
      forms.each { |form| expect(mask(form)).not_to include("abc123"), form }
    end
```

Example 4. The secret value is gone in every stated form: Bearer text, `api_key=`, header lines and JSON text with `secret`, `refresh_token` and `Access_Token`.

```ruby
    it "uses the stated replacement text" do
      expect(mask("Bearer abc123")).to eq("Bearer <redacted>")
      expect(mask("api_key=abc123&x=1")).to eq("api_key=<redacted>&x=1")
      expect(mask("X-Kit-Api-Key: abc123")).to eq("X-Kit-Api-Key: <redacted>")
    end
```

Example 5. The replacement text is exact: `Bearer <redacted>`, `api_key=<redacted>&x=1` and `X-Kit-Api-Key: <redacted>`.

```ruby
    it "redacts the value under a secret-like key, at any depth, whatever its type" do
      masked = mask("access_token" => "abc123", "CLIENT_SECRET" => "abc123", "nested" => { "password" => 5, "api_key" => { "a" => 1 }, "Authorization" => "abc123" })

      expect(masked).to eq(
        "access_token" => "<redacted>", "CLIENT_SECRET" => "<redacted>",
        "nested" => { "password" => "<redacted>", "api_key" => "<redacted>", "Authorization" => "<redacted>" }
      )
    end
```

Example 6. The value under a secret-like key is redacted at any depth, whatever its type (a number or a hash too).

```ruby
    it "handles symbol keys" do
      expect(mask(token: "abc123", ok: 1)).to eq(token: "<redacted>", ok: 1)
    end
```

Example 7. Symbol keys work too.

```ruby
    it "leaves a key or value that only contains the word alone: token_health stays" do
      expect(mask("token_health" => "token_health", "tokens_seen" => 3, "mytoken" => "v")).to eq("token_health" => "token_health", "tokens_seen" => 3, "mytoken" => "v")
    end
```

Example 8. Names that only contain the word, such as `token_health`, `tokens_seen` and `mytoken`, are left alone.

```ruby
  end
```

`end` closes the group.

```ruby
  describe "review gaps" do
```

A group for the gaps the review found.

```ruby
    def leaks?(value, *needles) = needles.any? { |needle| mask(value).inspect.include?(needle) }
```

`leaks?` is a small helper that tells whether any needle shows up in the masked value.

```ruby
    it "masks a URL-encoded email, an upper-case email and a non-ASCII email" do
      expect(mask("GET /v4/subscribers?email_address=jo%40ex.com")).not_to include("jo%40", "ex.com")
      expect(mask("JOHN@EXAMPLE.COM")).to eq("x@example.com")
      expect(mask("jöhn@exämple.com")).to eq("x@example.com")
    end
```

Example 9. A URL-encoded email (`%40`), an upper-case email and a non-ASCII email are all masked.

```ruby
    it "masks secret-looking name=value pairs in query and form text" do
      expect(mask("https://x/cb?access_token=SEKRETVALUE1&code=ok")).not_to include("SEKRETVALUE1")
      expect(mask("client_secret=SEKRETVALUE2")).to eq("client_secret=<redacted>")
      expect(mask("password=SEKRETVALUE3&x=1")).to eq("password=<redacted>&x=1")
    end
```

Example 10. Secret-looking `name=value` pairs in query and form text are masked: `access_token=`, `client_secret=` and `password=`.

```ruby
    it "masks Bearer in any case and Authorization: Basic" do
      expect(mask("authorization: bearer SEKRETVALUE4")).not_to include("SEKRETVALUE4")
      expect(mask("Authorization: Basic YWRtaW46ZGV2ZGV2ZGV2")).to eq("Authorization: Basic <redacted>")
      expect(mask("Authorization: SEKRETVALUE9 trailing")).not_to include("SEKRETVALUE9")
    end
```

Example 11. `Bearer` in any case, `Authorization: Basic` and a bare `Authorization:` value are masked.

```ruby
    it "masks a secret inside JSON that is itself inside a JSON string (escaped quotes)" do
      nested = { "body" => { "api_secret" => "SEKRETVALUE5" }.to_json }.to_json
      expect(nested).to include('\"api_secret\"')
      expect(mask(nested)).not_to include("SEKRETVALUE5")
      expect(mask(%({"token": 12345678}))).not_to include("12345678")
    end
```

Example 12. A secret inside JSON that is itself inside a JSON string (so the quotes are escaped) is masked, and so is a numeric token.

```ruby
    it "treats camelCase and header-style hash keys as secret keys" do
      masked = mask("accessToken" => "SEKRETVALUE6", "X-Kit-Api-Key" => "SEKRETVALUE7", "refresh_token_value" => "SEKRETVALUE8", "apiKey" => "q")

      expect(masked.values).to all(eq("<redacted>"))
    end
```

Example 13. CamelCase keys (`accessToken`, `apiKey`), header-style keys (`X-Kit-Api-Key`) and `refresh_token_value` count as secret keys.

```ruby
    it "masks Symbols, as values and as keys" do
      expect(mask(a: :"jo@ex.com")).to eq(a: :"x@example.com")
      expect(mask(token: :abc)).to eq(token: "<redacted>")
      expect(mask("jo@ex.com": 1)).to eq("x@example.com": 1)
    end
```

Example 14. Symbols are masked as values and as keys.

```ruby
    it "masks a signature header and a plain-text token" do
      expect(mask("X-Kit-Signature: t=1,v1=abcdef0123456789")).not_to include("abcdef0123")
      expect(mask("the token tok_abc123def was rejected")).not_to include("tok_abc123def")
      expect(mask("token health is ok")).to eq("token health is ok")
    end
```

Example 15. A signature header and a plain-text token (`token tok_...`) are masked, and the words `token health` are not.

```ruby
    it "stays idempotent on every gap case" do
      cases = [ "a?email_address=jo%40ex.com", "jöhn@exämple.com", "x?access_token=ZZ9&y=1", "Authorization: Basic QQ9", %({"body":"{\\"api_secret\\":\\"ZZ9\\"}"}), "token tok_abc123def" ]
      cases.each { |c| once = mask(c); expect(mask(once)).to eq(once), c }
    end
```

Example 16. Masking is idempotent on every gap case: masking twice gives the same as masking once.

```ruby
  end
```

`end` closes the group.

```ruby
  describe "everything else" do
```

A group for everything else.

```ruby
    it "leaves numbers, booleans, nil and plain text alone" do
      value = { "n" => 1, "f" => 1.5, "t" => true, "z" => nil, "s" => "plain text 200 OK" }

      expect(mask(value)).to eq(value)
      expect(mask(42)).to eq(42)
      expect(mask(nil)).to be_nil
    end
```

Example 17. Numbers, booleans, `nil` and plain text are left alone.

```ruby
    it "does not change its input" do
      input = { "a" => [ "b@c.de" ] }.freeze

      expect { mask(input) }.not_to raise_error
      expect(input).to eq("a" => [ "b@c.de" ])
    end
```

Example 18. The input is not changed, even when frozen.

```ruby
    it "is idempotent" do
      input = { "k" => "Bearer abc123 and a@b.co and api_key=zzz", "token" => "q", "list" => [ "x@example.com" ] }

      once = mask(input)
      expect(mask(once)).to eq(once)
    end
```

Example 19. Masking is idempotent.

```ruby
  end
```

`end` closes the group.

```ruby
  describe "property: random text", :property do
```

A group for the property test, tagged `:property`.

```ruby
    it "never leaves an email other than x@example.com, or a planted token, in 250 generated texts" do
      rng = Random.new(1)
```

The property example: 250 generated texts. The generator is seeded with `Random.new(1)`.

```ruby
      words = %w[error status plan on_trial subscriber at the and 422 Kit said ok id]
      emails = ->(r) { "#{(0...r.rand(1..8)).map { ("a".."z").to_a[r.rand(26)] }.join}#{[ ".", "+", "-", "_" ].sample(random: r)}u#{r.rand(99)}@#{%w[mail.com a-b.org x.io].sample(random: r)}" }
      token = ->(r) { "tk#{r.rand(10**9)}Z" }
      leftover_email = /[\w.+\-]+@[\w\-]+(\.[\w\-]+)+/
```

Helpers: a word list, a lambda that makes a random email, a lambda that makes a planted token such as `tk123Z`, and a pattern that finds any email.

```ruby
      250.times do |n|
```

The loop runs 250 times.

```ruby
        planted = []
        parts = Array.new(rng.rand(1..12)) do
          case rng.rand(5)
          when 0 then emails.call(rng)
          when 1 then (planted << token.call(rng)).then { "Bearer #{planted.last}" }
          when 2 then (planted << token.call(rng)).then { "api_key=#{planted.last}" }
          when 3 then (planted << token.call(rng)).then { "X-Kit-Api-Key: #{planted.last}" }
          else words.sample(random: rng)
          end
        end
```

For each case it builds a random list of parts: an email, a Bearer token, an `api_key=` token, a header token or a plain word. It remembers each planted token.

```ruby
        text = parts.join(rng.rand(2).zero? ? " " : ", ")
```

The parts are joined with spaces or commas.

```ruby
        masked = mask("note" => text, "list" => [ text ])
        flat = JSON.generate(masked)
```

It masks a hash and a list that hold the text, and turns the result into JSON.

```ruby
        expect(flat.scan(leftover_email).size).to eq(flat.scan("x@example.com").size), "case #{n}"
        planted.each { |t| expect(flat).not_to include(t), "case #{n}" }
        expect(mask(masked)).to eq(masked), "case #{n} not idempotent"
```

Then it checks three things: every email left is `x@example.com`, no planted token is left, and masking again changes nothing.

```ruby
      end
    end
  end
end
```

The `end`s close the loop, the example, the group and the describe block.

### src/spec/lib/kit/rate_counter_spec.rb
<!-- sha: c3238ae408eb -->

Tests for `Kit::RateCounter`: it counts per minute, counts failed calls, ignores calls older than an hour, never breaks the call it wraps, logs nothing sensitive and says when it is not available. In RSpec, `describe` groups examples, `it "..."` is one example, `expect(x).to eq(y)` is one check, and `let` defines a value built on first use. See [testing with RSpec](../02-rails.md).

```ruby
require "rails_helper"
```

Loads the Rails test setup.

```ruby
# CON-001 section 7 and AS section 3: Kit::RateCounter counts calls per minute for the rate_budget check.
RSpec.describe Kit::RateCounter do
```

A comment and the class under test.

```ruby
  let(:store) { ActiveSupport::Cache::MemoryStore.new }
  let(:client) { Kit::Client.new(access_token: "tok_SPEC_ONLY", logger: Logger.new(log)) }
  let(:log) { StringIO.new }
```

`store` is a real in-memory cache, `client` is a Kit client with a fake token, and `log` collects what the client logs.

```ruby
  before { allow(Rails).to receive(:cache).and_return(store) }
```

Before each example, `Rails.cache` is replaced by that memory store (the test default is a null store that keeps nothing).

```ruby
  it "counts each call in the minute it was made" do
    stub_request(:get, "https://api.kit.com/v4/tags").to_return(status: 200, body: kit_body("tags_list").to_json)
    freeze_time do
      client.tags
      client.tags
      travel 61.seconds
      client.tags

      counts = described_class.counts_for_last_hour
      expect(counts.values).to contain_exactly(2, 1)
    end
  end
```

Example 1. Two calls and a third one 61 seconds later land in two different minutes: counts of 2 and 1. `freeze_time` stops the clock and `travel` moves it.

```ruby
  it "counts a failed call (a 503 and a timeout) as a call" do
    freeze_time do
      stub_request(:get, "https://api.kit.com/v4/tags").to_return(status: 503)
      expect { client.tags }.to raise_error(Kit::Unavailable)
      stub_request(:get, "https://api.kit.com/v4/tags").to_timeout
      expect { client.tags }.to raise_error(Kit::Unavailable)

      expect(described_class.counts_for_last_hour.values.sum).to eq(2)
    end
  end
```

Example 2. A 503 and a timeout each count as a call.

```ruby
  it "ignores calls older than an hour" do
    freeze_time do
      described_class.record(now: 61.minutes.ago)
      described_class.record(now: 59.minutes.ago)

      expect(described_class.counts_for_last_hour.values).to eq([ 1 ])
    end
  end
```

Example 3. A call 61 minutes ago is ignored, one 59 minutes ago is counted.

```ruby
  it "never breaks the Kit call it wraps when the cache raises" do
    allow(store).to receive(:write).and_raise(StandardError, "cache is down")
    stub = stub_request(:get, "https://api.kit.com/v4/tags").to_return(status: 200, body: kit_body("tags_list").to_json)

    expect { client.tags }.not_to raise_error
    expect(stub).to have_been_requested.once
    expect { described_class.record }.not_to raise_error
  end
```

Example 4. When the cache raises on write, the Kit call still works (it is made once) and `record` raises nothing. This is the `rescue StandardError` in the counter.

```ruby
  it "logs nothing and keeps no URL, header or token" do
    stub_request(:get, "https://api.kit.com/v4/tags").to_return(status: 200, body: kit_body("tags_list").to_json)
    client.tags

    expect(log.string).not_to include("SPEC_ONLY")
    expect(store.instance_variable_get(:@data).keys).to all(start_with(described_class::KEY_PREFIX))
  end
```

Example 5. The log has no token, and every cache key starts with the counter prefix: no URL, header or token is stored.

```ruby
  it "says it is not available on a NullStore (the test default), so a check cannot pass on nothing" do
    allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::NullStore.new)

    expect(described_class.available?).to be(false)
  end
```

Example 6. On a null store `available?` is false, so a check cannot pass on nothing.

```ruby
  it "says it is available on a real store" do
    expect(described_class.available?).to be(true)
  end
```

Example 7. On a real store it is true.

```ruby
end
```

`end` closes the describe block.

### src/spec/models/check_run_spec.rb
<!-- sha: 58cadd568378 -->

Tests for `CheckRun`: the status list, required fields, the columns, and masking of evidence on every way of saving. In RSpec, `describe` groups examples, `it "..."` is one example, `expect(x).to eq(y)` is one check, and `let` defines a value built on first use. See [testing with RSpec](../02-rails.md).

```ruby
require "rails_helper"
```

Loads the Rails test setup.

```ruby
# AS section 4: CheckRun is one result of one check. Written only by RunCheckJob (boundaries_spec); the model
# validates the status and masks the evidence before every save.
```

A comment: only `RunCheckJob` writes these rows (`boundaries_spec` enforces it). The model validates the status and masks evidence.

```ruby
RSpec.describe CheckRun do
```

`RSpec.describe CheckRun` is the model under test; `described_class` means `CheckRun` below.

```ruby
  def build(**attrs)
    described_class.new({ check_id: "contract_drift", status: "pass", duration_ms: 120, evidence: {}, ran_at: Time.current }.merge(attrs))
  end
```

`build` makes a valid unsaved `CheckRun` and lets each example change one field. `**attrs` takes keyword arguments and `merge` lets them win.

```ruby
  it "accepts pass, fail and error, and nothing else" do
    %w[pass fail error].each { |status| expect(build(status: status)).to be_valid }
    [ "green", "never_run", "", nil ].each { |status| expect(build(status: status)).not_to be_valid }
  end
```

Example 1. The three statuses are valid and four wrong ones (`green`, `never_run`, an empty string, `nil`) are not. `be_valid` calls `valid?`.

```ruby
  it "needs a check id and a ran_at" do
    expect(build(check_id: nil)).not_to be_valid
    expect(build(ran_at: nil)).not_to be_valid
  end
```

Example 2. A missing check id or run time makes the row invalid.

```ruby
  it "has no column that could hold an email or a body" do
    expect(described_class.column_names).to match_array(%w[id check_id status duration_ms evidence ran_at created_at updated_at])
  end
```

Example 3. The table has exactly these columns and none that could hold an email or a body. `match_array` ignores order.

```ruby
  describe "masking on save (QA-07)" do
```

A nested `describe` for masking (QA-07).

```ruby
    let(:dirty) { { "msg" => "bad: bob@mail.example.org", "headers" => { "Authorization" => "Bearer abc123" }, "line" => "api_key=abc123" } }
```

`dirty` is evidence with an email, a bearer token and an `api_key=` text.

```ruby
    def raw_evidence(run) = ActiveRecord::Base.connection.select_value("SELECT evidence FROM check_runs WHERE id = #{run.id}")
```

`raw_evidence` reads the column straight from the database with SQL, so the example sees what is really stored, not what the object holds in memory.

```ruby
    it "masks on create" do
      run = build(evidence: dirty)
      run.save!

      expect(raw_evidence(run)).not_to match(/bob@mail|abc123/)
      expect(raw_evidence(run)).to include("x@example.com").and include("<redacted>")
    end
```

Example 4. Masking on create: neither the email nor the token is in the stored text, and the placeholders are.

```ruby
    it "masks on update, and when validation is skipped" do
      run = build.tap(&:save!)

      run.update!(evidence: dirty)
      expect(raw_evidence(run)).not_to match(/bob@mail|abc123/)

      run.evidence = dirty.merge("again" => "z@y.io")
      run.save!(validate: false)
      expect(raw_evidence(run)).not_to match(/z@y\.io|abc123/)
    end
```

Example 5. Masking on update, and on `save!(validate: false)`, which skips validations. The masking is a `before_save` callback, so it still runs.

```ruby
    it "masks symbol keys too" do
      run = build(evidence: { token: "abc123", note: "q@w.er" })
      run.save!

      expect(raw_evidence(run)).not_to match(/abc123|q@w\.er/)
    end
```

Example 6. A Symbol key such as `token:` is masked too.

```ruby
  end
```

`end` closes the masking group.

```ruby
  it "keeps two rows for two runs (no uniqueness on the check id)" do
    2.times { build.save! }

    expect(described_class.where(check_id: "contract_drift").count).to eq(2)
  end
```

Example 7. Two runs of one check make two rows: a check id is not unique here.

```ruby
end
```

`end` closes the describe block.

### src/spec/models/incident_spec.rb
<!-- sha: 68fe71ceb70c -->

Tests for `Incident`: the partial unique index, the rules about cause and state, the derived state and time to fix, masking on save, and that the columns can express every state of the public `INCIDENT` schema. In RSpec, `describe` groups examples, `it "..."` is one example, `expect(x).to eq(y)` is one check, and `let` defines a value built on first use. See [testing with RSpec](../02-rails.md).

```ruby
require "rails_helper"
```

Loads the Rails test setup.

```ruby
# AS section 4 and CON-days-since-003 section 2.1: the incident record. One open incident per check id is
# enforced by a partial unique index, so even a race cannot make two.
RSpec.describe Incident do
```

A comment and the model under test: one open incident per check id, enforced by a partial unique index, so even a race cannot make two.

```ruby
  let(:opened) { Time.utc(2026, 12, 2, 3, 0, 4) }
```

`opened` is one fixed time.

```ruby
  def build(**attrs)
    described_class.new({
      check_id: "contract_drift", title: "kit.account.get changed", evidence: { "endpoint" => "kit.account.get" },
      note: "contract_drift failed at 2026-12-02T03:00:04Z: x. Evidence below. Cause not yet classified.",
      opened_at: opened, last_failed_at: opened
    }.merge(attrs))
  end
```

`build` makes a valid unsaved incident and lets each example change fields.

```ruby
  # The public field names of CON-003's INCIDENT schema. Slice 5 owns the real mapping; this guards that the
  # columns can express every INCIDENT state.
  def to_public_hash(incident)
    {
      "id" => incident.id, "check_id" => incident.check_id, "title" => incident.title, "state" => incident.state,
      "cause" => incident.cause, "opened_at" => incident.opened_at.utc.iso8601, "closed_at" => incident.closed_at&.utc&.iso8601,
      "ttf_minutes" => incident.ttf_minutes, "human_minutes" => incident.human_minutes,
      "found_while_building" => incident.found_while_building, "note" => incident.note, "github_issue_url" => incident.github_issue_url
    }
  end
```

`to_public_hash` maps the model to the field names of the public `INCIDENT` schema. Slice 5 owns the real mapping. Here it only proves that the columns can express every state.

```ruby
  describe "the partial unique index" do
```

A group for the index.

```ruby
    it "refuses two open rows for one check id" do
      build.save!

      expect { build.save! }.to raise_error(ActiveRecord::RecordNotUnique)
    end
```

Example 1. A second open row for one check raises `ActiveRecord::RecordNotUnique`. The database refuses it, not Ruby.

```ruby
    it "allows an open row beside closed ones for the same check id" do
      build(closed_at: opened + 1.hour, cause: "pending").save!
      build(closed_at: opened + 2.hours, cause: "kit").save!

      expect { build.save! }.not_to raise_error
    end
```

Example 2. Closed rows do not count: two closed rows and a new open one for the same check are fine, because the index only covers rows where `closed_at IS NULL`.

```ruby
    it "allows open rows for different check ids" do
      build.save!

      expect { build(check_id: "token_health").save! }.not_to raise_error
    end
```

Example 3. Different check ids may be open at once.

```ruby
  end
```

`end` closes the index group.

```ruby
  describe "validations (the INCIDENT schema rules)" do
```

A group for the validation rules of the schema.

```ruby
    it "refuses an open incident with cause pending" do
      expect(build(cause: "pending")).not_to be_valid
    end
```

Example 4. An open incident cannot have the cause `pending`.

```ruby
    it "refuses a closed incident with cause null" do
      expect(build(closed_at: opened + 1.hour, cause: nil)).not_to be_valid
    end
```

Example 5. A closed incident cannot have no cause.

```ruby
    it "accepts the allowed causes and refuses others" do
      %w[kit ours infra].each { |cause| expect(build(cause: cause)).to be_valid }
      expect(build(cause: "bogus")).not_to be_valid
      expect(build(closed_at: opened + 1.hour, cause: "pending")).to be_valid
    end
```

Example 6. The three real causes are accepted, `bogus` is not, and `pending` is fine once closed.

```ruby
    it "needs a check id, a title and an opened_at" do
      expect(build(check_id: nil)).not_to be_valid
      expect(build(title: "")).not_to be_valid
      expect(build(opened_at: nil)).not_to be_valid
    end
```

Example 7. A check id, a title and an opened time are required.

```ruby
  end
```

`end` closes the validation group.

```ruby
  describe "derived values" do
```

A group for derived values.

```ruby
    it "derives state from closed_at" do
      expect(build.state).to eq("open")
      expect(build(closed_at: opened + 1.hour, cause: "pending").state).to eq("closed")
    end
```

Example 8. State follows `closed_at`.

```ruby
    it "derives ttf_minutes as whole minutes, rounded down; nil while open" do
      expect(build.ttf_minutes).to be_nil
      expect(build(closed_at: opened + 15.minutes + 59.seconds, cause: "pending").ttf_minutes).to eq(15)
      expect(build(closed_at: opened + 59.seconds, cause: "pending").ttf_minutes).to eq(0)
    end

    it "never reports a negative ttf_minutes, even for a closed_at before opened_at" do
      expect(build(closed_at: opened - 5.minutes, cause: "pending").ttf_minutes).to eq(0)
    end
  end
```

Example 9. The time to fix is in whole minutes, rounded down (15 minutes 59 seconds is 15, 59 seconds is 0), and `nil` while open. The new example 9b builds an incident that closed five minutes before it opened (a clock that stepped back) and says the answer is 0, never negative, because the JSON schema only allows a non-negative integer.

```ruby
  describe "the public shape" do
```

A group for the public shape. `schema` loads the `INCIDENT` JSON schema.

```ruby
    let(:schema) { JSONSchemer.schema(Rails.root.join("config/contracts/incident.schema.json")) }

    it "validates against INCIDENT for open, closed-pending and closed-classified rows" do
      rows = [
        build(check_id: "a"), build(check_id: "b", closed_at: opened + 1.day, cause: "pending"),
        build(check_id: "c", closed_at: opened + 15.minutes, cause: "kit", human_minutes: 15, found_while_building: true)
      ]
      rows.each(&:save!)

      rows.each { |row| expect(schema.validate(to_public_hash(row)).to_a).to eq([]), row.check_id }
    end
```

Example 10. Three saved incidents (open, closed-pending, closed-classified) turned into public hashes all validate against the schema.

```ruby
    it "has no column named like an email or a body" do
      expect(described_class.column_names).to match_array(%w[
        id check_id title evidence note cause opened_at closed_at last_failed_at classified_at human_minutes
        github_issue_url found_while_building created_at updated_at
      ])
    end
```

Example 11. The table has exactly these columns and none named like an email or a body.

```ruby
  end
```

`end` closes the group.

```ruby
  describe "masking on save (QA-07)" do
```

A group for masking.

```ruby
    def raw(incident, column) = ActiveRecord::Base.connection.select_value("SELECT #{column} FROM incidents WHERE id = #{incident.id}")
```

`raw` reads one column straight from the database with SQL.

```ruby
    it "masks evidence, note and title on create and on update, even with validation off" do
      incident = build(title: "bad for a@b.co", note: "Bearer abc123 for c@d.io", evidence: { "m" => "e@f.gh", "access_token" => "abc123" })
      incident.save!
      %w[evidence note title].each { |col| expect(raw(incident, col)).not_to match(/abc123|@(?!example\.com)\w/), col }

      incident.update!(note: "api_key=abc123 and h@i.jk")
      expect(raw(incident, "note")).not_to match(/abc123|h@i\.jk/)

      incident.title = "again j@k.lm"
      incident.save!(validate: false)
      expect(raw(incident, "title")).not_to include("j@k.lm")
    end
```

Example 12. An incident with emails and tokens in its title, note and evidence is stored masked on create, on update, and when saved with validation off.

```ruby
  end
end
```

The last two `end`s close the group and the describe block.

### src/spec/requests/admin_incidents_spec.rb
<!-- sha: 3417b0e55d2e -->

Tests for the admin page and classify action (AC-052): basic auth, no-store caching, the bodies the schema refuses (and the failing path each must name), classifying, form posts and the page. In RSpec, `describe` groups examples, `it "..."` is one example, `expect(x).to eq(y)` is one check, and `let` defines a value built on first use. See [testing with RSpec](../02-rails.md).

```ruby
require "rails_helper"
```

Loads the Rails test setup.

```ruby
# AC-052 (CON-days-since-003 section 3, I-07): the owner classifies an incident with a cause and, optionally, the
# human minutes. Basic auth, schema-checked body, unknown id 404, nothing changes on a refusal.
```

A comment (AC-052): the owner classifies an incident with a cause and, optionally, the human minutes. Basic auth, schema-checked body, unknown id 404, and nothing changes on a refusal.

```ruby
RSpec.describe "Admin incidents", type: :request do
```

A request spec: it drives the real app with `get` and `patch` and reads `response`.

```ruby
  let(:password) { "spec-admin-pw" }
  let(:auth) { { "Authorization" => ActionController::HttpAuthentication::Basic.encode_credentials("admin", password) } }
  let(:json_headers) { auth.merge("Content-Type" => "application/json", "Accept" => "application/json") }
```

The password, a basic-auth header and JSON headers that add content type and accept.

```ruby
  let(:opened) { Time.utc(2026, 12, 2, 3, 0, 0) }
```

A fixed time.

```ruby
  let!(:incident) do
    Incident.create!(check_id: "contract_drift", title: "kit.account.get changed", note: "contract_drift failed at x", evidence: { "endpoints" => [ { "id" => "kit.account.get" } ] },
                     opened_at: opened, last_failed_at: opened, closed_at: opened + 15.minutes, cause: "pending")
  end
```

`let!` builds a closed incident (cause `pending`) before each example, with evidence, a note and a title.

```ruby
  around { |example| with_env("ADMIN_PASSWORD" => "spec-admin-pw") { example.run } }
```

Each example runs with `ADMIN_PASSWORD` set for the block.

```ruby
  def patch_json(body, id: incident.id, headers: json_headers)
    patch "/admin/incidents/#{id}", params: body.is_a?(String) ? body : body.to_json, headers: headers
  end
```

`patch_json` sends a PATCH to the incident with a JSON body (or a raw string).

```ruby
  def unchanged!
    expect(incident.reload.attributes).to eq(@before)
  end
```

`unchanged!` checks that the incident row is exactly as it was before.

```ruby
  before { @before = incident.attributes }
```

Before each example, the incident's attributes are saved in `@before`.

```ruby
  describe "authentication" do
```

A group for authentication.

```ruby
    it "answers 401 to GET /admin and PATCH with no Authorization header, a wrong password, or an empty one" do
      wrong = { "Authorization" => ActionController::HttpAuthentication::Basic.encode_credentials("admin", "nope") }
      empty = { "Authorization" => ActionController::HttpAuthentication::Basic.encode_credentials("admin", "") }
      other_user = { "Authorization" => ActionController::HttpAuthentication::Basic.encode_credentials("root", password) }

      [ {}, wrong, empty, other_user ].each do |headers|
        get "/admin", headers: headers
        expect(response).to have_http_status(:unauthorized)
        patch_json({ cause: "ours" }, headers: headers.merge("Content-Type" => "application/json"))
        expect(response).to have_http_status(:unauthorized)
      end
      unchanged!
    end
```

Example 1. GET `/admin` and PATCH answer 401 with no header, a wrong password, an empty one or another user name, and the incident does not change.

```ruby
    it "refuses everything in production when ADMIN_PASSWORD is unset or blank, even an empty password" do
      allow(Rails).to receive(:env).and_return(ActiveSupport::StringInquirer.new("production"))
      [ nil, "", "  " ].each do |value|
        with_env("ADMIN_PASSWORD" => value) do
          [ auth, { "Authorization" => ActionController::HttpAuthentication::Basic.encode_credentials("admin", "") } ].each do |headers|
            get "/admin", headers: headers
            expect(response).to have_http_status(:unauthorized)
          end
        end
      end
    end
```

Example 2. In production with a missing, empty or blank `ADMIN_PASSWORD`, everything is refused, even an empty password.

```ruby
    it "accepts the development default password when ADMIN_PASSWORD is unset (development and test only)" do
      with_env("ADMIN_PASSWORD" => nil) do
        get "/admin", headers: { "Authorization" => ActionController::HttpAuthentication::Basic.encode_credentials("admin", "dev") }

        expect(response).to have_http_status(:ok)
      end
    end
```

Example 3. In test with no `ADMIN_PASSWORD`, the development default password is accepted.

```ruby
    it "sends Cache-Control no-store on every /admin answer" do
      get "/admin", headers: auth
      expect(response.headers["Cache-Control"]).to include("no-store")
      get "/admin"
      expect(response.headers["Cache-Control"]).to include("no-store")
    end
```

Example 4. Every `/admin` answer, with or without credentials, sends `Cache-Control: no-store`.

```ruby
  end
```

`end` closes the group.

```ruby
  describe "a body the schema refuses (ADMIN_CLASSIFY)" do
```

A group for bodies the schema refuses (ADMIN_CLASSIFY).

```ruby
    # body => the JSON path the 422 must name
```

A comment: each body is paired with the JSON path the 422 must name.

```ruby
    {
      { cause: "pending" } => "/cause", { cause: "bogus" } => "/cause", { human_minutes: 5 } => "/cause",
      { cause: "ours", human_minutes: -1 } => "/human_minutes", { cause: "ours", human_minutes: 10_001 } => "/human_minutes",
      { cause: "ours", human_minutes: "12" } => "/human_minutes", { cause: "ours", note: "x" } => "/note"
    }.each do |body, path|
```

The hash of seven bad bodies and their expected paths: `pending` and `bogus` as a cause, minutes with no cause, minutes below 0, above 10000, a string, and an extra `note` field.

```ruby
      it "answers 422 and changes nothing for #{body.to_json}" do
        patch_json(body)

        expect(response).to have_http_status(:unprocessable_content)
        expect(JSON.parse(response.body)).to include("error" => "invalid")
        expect(JSON.parse(response.body)["paths"]).to include(path)
        unchanged!
      end
    end
```

A loop makes one example from each: the answer is 422, the body says `invalid`, its `paths` list includes the expected path (not just any array), and nothing changed.

```ruby
    it "answers 422 naming /cause for a blank cause, from a form or from JSON, and changes nothing" do
      patch "/admin/incidents/#{incident.id}", params: { cause: "", human_minutes: "" }, headers: auth
      expect(response).to have_http_status(:unprocessable_content)
      expect(JSON.parse(response.body)["paths"]).to include("/cause")

      patch_json({ cause: "" })
      expect(response).to have_http_status(:unprocessable_content)
      unchanged!
    end
```

Example 5. A blank cause, from a form or from JSON, is a 422 that names `/cause`, and nothing changes. The blank option of the cause menu posts an empty value, so this is the guard behind it.

```ruby
    it "answers 422 for a JSON body that is not an object" do
      patch_json("[1]")

      expect(response).to have_http_status(:unprocessable_content)
      unchanged!
    end
```

Example 6. A JSON body that is not an object is a 422.

```ruby
    it "answers 404 for an unknown id" do
      patch_json({ cause: "ours" }, id: incident.id + 100)

      expect(response).to have_http_status(:not_found)
      unchanged!
    end
```

Example 7. An unknown id is a 404.

```ruby
  end
```

`end` closes the group.

```ruby
  describe "classifying" do
```

A group for classifying.

```ruby
    it "sets cause, human minutes and classified_at on a closed pending incident, and leaves the times and state alone" do
      freeze_time do
        patch_json({ cause: "ours", human_minutes: 12 })

        expect(response).to have_http_status(:ok)
        incident.reload
        expect(incident).to have_attributes(cause: "ours", human_minutes: 12, classified_at: Time.current, opened_at: opened, closed_at: opened + 15.minutes, state: "closed")
      end
    end
```

Example 8. A good body sets the cause, the minutes and `classified_at` (the frozen time) and leaves the opened and closed times and the state alone.

```ruby
    %w[kit infra].each do |cause|
```

A loop over two causes.

```ruby
      it "accepts #{cause}" do
        patch_json({ cause: cause })

        expect(incident.reload.cause).to eq(cause)
      end
    end
```

Example 9 (twice). The causes `kit` and `infra` are accepted.

```ruby
    it "keeps the existing minutes when they are omitted" do
      incident.update!(human_minutes: 30)

      patch_json({ cause: "kit" })

      expect(incident.reload).to have_attributes(cause: "kit", human_minutes: 30)
    end
```

Example 10. Omitted minutes keep the existing value.

```ruby
    it "allows classifying an open incident" do
      open_incident = Incident.create!(check_id: "rate_budget", title: "Kit call rate is too high", opened_at: opened, last_failed_at: opened)

      patch_json({ cause: "infra", human_minutes: 5 }, id: open_incident.id)

      expect(open_incident.reload).to have_attributes(cause: "infra", human_minutes: 5, closed_at: nil, state: "open")
    end
```

Example 11. An open incident may be classified too.

```ruby
    it "moves no other incident" do
      other = Incident.create!(check_id: "rate_budget", title: "Kit call rate is too high", opened_at: opened, last_failed_at: opened)
      other_before = other.attributes

      patch_json({ cause: "ours", human_minutes: 12 })

      expect(other.reload.attributes).to eq(other_before)
    end
```

Example 12. No other incident changes.

```ruby
    it "takes a form post too: digits become an integer, an empty minutes field means absent, and it redirects to /admin" do
      patch "/admin/incidents/#{incident.id}", params: { cause: "kit", human_minutes: "" }, headers: auth
      expect(response).to redirect_to("/admin")
      expect(incident.reload).to have_attributes(cause: "kit", human_minutes: nil)

      patch "/admin/incidents/#{incident.id}", params: { cause: "ours", human_minutes: "45" }, headers: auth
      expect(incident.reload).to have_attributes(cause: "ours", human_minutes: 45)
    end
```

Example 13. A form post works: digits become an integer, an empty minutes field means absent, and the answer redirects to `/admin`.

```ruby
    it "ignores a form field outside cause and human_minutes, and refuses a form with a bad value with 422" do
      patch "/admin/incidents/#{incident.id}", params: { cause: "ours", title: "hijack" }, headers: auth
      expect(incident.reload).to have_attributes(cause: "ours", title: "kit.account.get changed")

      patch "/admin/incidents/#{incident.id}", params: { cause: "ours", human_minutes: "twelve" }, headers: auth
      expect(response).to have_http_status(:unprocessable_content)
    end
```

Example 14. A form field outside `cause` and `human_minutes` (here `title`) is ignored, and a form with a bad value gets a 422.

```ruby
  end
```

`end` closes the group.

```ruby
  describe "the page" do
```

A group for the page.

```ruby
    it "lists incidents newest first with title, check, state, cause, minutes and note, and no evidence or email" do
      newer = Incident.create!(check_id: "rate_budget", title: "Kit call rate is too high", note: "mail me at someone@example.org", opened_at: opened + 1.day, last_failed_at: opened + 1.day)
      incident.update!(human_minutes: 12, cause: "ours")

      get "/admin", headers: auth

      expect(response).to have_http_status(:ok)
      body = response.body
      expect(body.index(newer.title)).to be < body.index(incident.title)
      expect(body).to include("contract_drift", "closed", "ours", "12", "open")
      expect(body).not_to include("endpoints", "kit.account.get\"")
      expect(body.scan(/[\w.+-]+@[\w.-]+\.\w+/).uniq - [ "x@example.com" ]).to eq([])
    end
```

Example 15. The page lists incidents newest first with title, check, state, cause, minutes and note. It shows no evidence, and any email in the note appears only as `x@example.com`.

```ruby
    it "has a classify form for each incident that posts to PATCH /admin/incidents/:id with a CSRF token" do
      get "/admin", headers: auth

      expect(response.body).to include("/admin/incidents/#{incident.id}")
      expect(response.body).to include('name="_method" value="patch"')
      expect(response.body).to include('name="cause"').and include('name="human_minutes"')
    end
```

Example 16. Each incident has a classify form that posts a PATCH to its own URL with a hidden `_method` field and `cause` and `human_minutes` inputs.

```ruby
    it "starts the cause menu on a blank choose-a-cause option for a pending incident, so one click cannot classify it" do
      get "/admin", headers: auth

      menu = response.body[/<select[^>]*id="cause_#{incident.id}".*?<\/select>/m]
      expect(menu).to match(/<option[^>]*value=""[^>]*>Choose a cause<\/option>/)
      expect(menu).not_to match(/selected/)
    end
```

Example 17. For a pending incident the cause menu starts on the blank "Choose a cause" option and nothing is selected, so one click on Save cannot classify it.

```ruby
  end
```

`end` closes the group.

```ruby
end
```

`end` closes the describe block.

### src/spec/support/canary_helpers.rb
<!-- sha: 2f227b95aaf0 -->

Helpers for the canary specs: the five Kit GET endpoints stubbed with their real fixtures, the endpoint list with endpoint 6030, a drifted account body, and `with_env`, which sets environment variables for one block and restores them. A support file is loaded by `rails_helper` and is not a spec itself.

```ruby
# Helpers for the canary specs: the five Kit GET endpoints with their real fixtures, as WebMock stubs.
# Kit is only ever stubbed with a body from fixtures/external/kit/ (or one derived from it in the spec).
```

A comment: Kit is only ever stubbed with a body from `fixtures/external/kit/`, or one derived from it in the spec.

```ruby
module CanaryHelpers
```

`module CanaryHelpers` is a bag of methods that RSpec mixes into every example (see the last line).

```ruby
  TOKEN = "tok_SPEC_ONLY_abc123".freeze
```

`TOKEN` is a fake token used only in specs.

```ruby
  ENDPOINTS = {
    "kit.account.get" => [ "https://api.kit.com/v4/account", "account_get" ],
    "kit.subscribers.list" => [ "https://api.kit.com/v4/subscribers", "subscribers_list" ],
    "kit.subscribers.list_total" => [ "https://api.kit.com/v4/subscribers?include_total_count=true&per_page=1", "subscribers_list.total_count" ],
    "kit.tags.list" => [ "https://api.kit.com/v4/tags", "tags_list" ],
    "kit.webhook_endpoints.list" => [ "https://api.kit.com/v4/webhook_endpoints", "webhook_endpoints_list" ]
  }.freeze
```

`ENDPOINTS` maps each endpoint id to its URL and the fixture file that holds a real answer.

```ruby
  def spec_client
    Kit::Client.new(access_token: TOKEN, logger: Logger.new(nil))
  end
```

`spec_client` builds a Kit client with the fake token and a logger that writes nowhere.

```ruby
  # Stubs every GET endpoint with its real fixture. overrides is { endpoint id => { status:, body:, headers: } or :timeout }.
  def stub_kit_gets(overrides = {})
    ENDPOINTS.each do |id, (url, fixture)|
      stub_kit_get(id, overrides.fetch(id) { { status: 200, body: kit_body(fixture) } })
    end
  end
```

`stub_kit_gets` stubs every endpoint with its real fixture, unless a spec overrides one. `fetch(id) { default }` takes the override or runs the block.

```ruby
  def stub_kit_get(id, response)
    url = ENDPOINTS.fetch(id).first
    stub = stub_request(:get, url)
    return stub.to_timeout if response == :timeout

    stub.to_return(status: response[:status], body: response[:body].is_a?(String) ? response[:body] : response[:body].to_json, headers: response[:headers] || {})
  end
```

`stub_kit_get` makes one WebMock stub. `:timeout` makes it time out, otherwise it answers the given status, body (turned into JSON when it is not text) and headers.

```ruby
  # The real create-endpoint capture holds endpoint 6030 (the real list capture is empty: it was taken before the
  # endpoint existed). This is the list body Kit would send with that endpoint in it.
  def webhook_endpoints_body(status: "active", id: 6030)
    endpoint = kit_body("webhook_endpoints_create").fetch("webhook_endpoint").slice("id", "url", "events", "status")
    { "webhook_endpoints" => [ endpoint.merge("id" => id, "status" => status) ], "pagination" => kit_body("webhook_endpoints_list").fetch("pagination") }
  end
```

`webhook_endpoints_body` builds the list body Kit would send with endpoint 6030 in it. The real list capture is empty because it was taken before the endpoint existed, so the endpoint is taken from the real create capture.

```ruby
  def drifted_account_body
    body = kit_body("account_get").deep_dup
    body["account"]["plan"]["trial"] = body["account"]["plan"].delete("on_trial")
    body
  end
```

`drifted_account_body` copies the real account body (`deep_dup`) and renames `plan.on_trial` to `plan.trial`, the drift the specs use.

```ruby
  # Runs a block with some ENV values set and puts every one of them back afterwards. nil removes the variable.
  def with_env(values)
    saved = values.keys.to_h { |key| [ key, ENV.key?(key) ? ENV[key] : :absent ] }
    values.each { |key, value| value.nil? ? ENV.delete(key) : ENV[key] = value }
    yield
  ensure
    saved.each { |key, value| value == :absent ? ENV.delete(key) : ENV[key] = value }
  end
```

`with_env` sets environment variables for one block and puts each back afterwards (`ensure` runs even on an error). `nil` removes the variable. It exists so a spec never leaves `ENV` changed for the next one.

```ruby
end
```

`end` closes the module.

```ruby
RSpec.configure { |config| config.include CanaryHelpers }
```

`RSpec.configure` mixes the helpers into every example.

### src/spec/support/incident_histories.rb
<!-- sha: e87b669dc97b -->

The generator of incident histories used by the recorder's property test. It uses a random generator passed in (`Random.new(1)`), never the global one, so a failing history can be replayed.

```ruby
# A generator of incident histories, for property specs (AC-050 now; Slice 5 reuses it for the counter table).
# It only makes data: a list of steps. What the steps should do is predicted by a reference model in the spec
# that uses it, and that model shares no code with the recorder.
#
#   steps = IncidentHistories.generate(Random.new(1))
#   steps.first  # => { check_id: "token_health", op: :fail, minutes: 37, cause: nil }
#
# op is :pass, :fail, :error or :classify. For :classify, cause is "kit", "ours" or "infra" and which incident
# gets it is chosen by the spec from the incidents that exist (pick is a number in 0...1 to index with).
```

A comment: the generator only makes data (a list of steps). What the steps should do is predicted by a reference model in the spec that uses it, and that model shares no code with the recorder, so a bug cannot hide on both sides.

```ruby
module IncidentHistories
```

`module IncidentHistories`.

```ruby
  CHECK_IDS = %w[contract_drift token_health rate_budget].freeze
  OPS = %i[pass fail error classify].freeze
  CAUSES = %w[kit ours infra].freeze
```

Three constants: the check ids, the four kinds of step and the causes.

```ruby
  def self.generate(rng, max_steps: 40)
```

`generate` takes the random generator and a maximum number of steps.

```ruby
    ids = CHECK_IDS.sample(rng.rand(1..3), random: rng)
```

It picks one to three check ids with `sample`, passing `random: rng` so the choice is repeatable.

```ruby
    Array.new(rng.rand(1..max_steps)) do
      op = OPS.sample(random: rng)
      step = { check_id: ids.sample(random: rng), op: op, minutes: rng.rand(1..1440), cause: nil, pick: rng.rand }
      step[:cause] = CAUSES.sample(random: rng) if op == :classify
      step
    end
  end
```

It builds a list of one up to `max_steps` steps. Each step has a check id, a kind, the minutes to move the clock (1 to 1440), a cause and `pick`, a number below 1 that the spec uses to choose which existing incident to classify. A `classify` step gets a random cause.

```ruby
end
```

`end` closes the module.

### src/spec/tasks/canary_rake_spec.rb
<!-- sha: f5108db822ed -->

Tests for the canary rake tasks (section 1.2, resolution 13): they run checks in manifest order, print one line each and never print evidence, tokens or emails. In RSpec, `describe` groups examples, `it "..."` is one example, `expect(x).to eq(y)` is one check, and `let` defines a value built on first use. See [testing with RSpec](../02-rails.md).

```ruby
require "rails_helper"
```

Loads the Rails test setup.

```ruby
require "rake"
```

Loads Rake, the task runner.

```ruby
# CON-days-since-003 section 1.2 and sprint review resolution 13: the canary tasks run checks inline, in manifest
# order, print one line per check and never print evidence, tokens or emails.
```

A comment: the tasks run checks inline, in manifest order, print one line per check and print no evidence, token or email.

```ruby
RSpec.describe "canary rake tasks" do
```

The group is about the tasks, not a class.

```ruby
  before(:all) do
    Rails.application.load_tasks unless Rake::Task.task_defined?("canary:run_all")
  end
```

Once before all examples, the tasks are loaded if they are not yet.

```ruby
  let(:six_ids) { Canary::Manifest.checks.map(&:id) }
```

The six ids from the manifest.

```ruby
  let(:env) { { "KIT_WEBHOOK_ENDPOINT_ID" => "6030", "CANARY_EMAIL_TEMPLATE" => nil, "PUBLIC_BASE_URL" => nil } }
```

An environment with the endpoint id set and the template and base URL unset, like development.

```ruby
  before do
    allow(Canary::KitAccess).to receive(:client).and_return(spec_client)
    stub_kit_gets
    stub_request(:get, "https://api.kit.com/v4/webhook_endpoints").to_return(status: 200, body: webhook_endpoints_body.to_json)
  end
```

Before each example the Kit access seam answers with the spec client, every GET endpoint is stubbed, and the endpoint list gets a realistic body.

```ruby
  def invoke(name, *args)
    task = Rake::Task[name]
    task.reenable
    task.invoke(*args)
  end
```

`invoke` finds a task, makes it runnable again (`reenable`) and runs it.

```ruby
  def stdout_of(name, *args)
    output = StringIO.new
    original = $stdout
    $stdout = output
    with_env(env) { invoke(name, *args) }
    output.string
  ensure
    $stdout = original
  end
```

`stdout_of` swaps `$stdout` for a buffer, runs the task with the environment set, and returns what was printed. `ensure` puts the real `$stdout` back even on an error.

```ruby
  it "runs the six checks in manifest order, writes six CheckRun rows and prints six lines" do
    printed = stdout_of("canary:run_all")

    expect(CheckRun.order(:id).pluck(:check_id)).to eq(six_ids)
    lines = printed.lines
    expect(lines.size).to eq(6)
    expect(lines.map { |line| line.split.first }).to eq(six_ids)
    expect(lines.map { |line| line.split[1] }).to all(satisfy { |status| %w[pass fail error].include?(status) })
  end
```

Example 1. `canary:run_all` writes six `CheckRun` rows in manifest order and prints six lines, each starting with the id, with a status of `pass`, `fail` or `error`.

```ruby
  it "prints the status, the duration and the incident id, and no evidence, token or email" do
    printed = stdout_of("canary:run_all")

    drift = printed.lines.first
    expect(drift).to match(/\Acontract_drift\s+pass\s+\d+ms\s*\z/)
    token = printed.lines.find { |line| line.start_with?("token_health") }
    expect(token).to match(/error\s+\d+ms\s+incident #{Incident.find_by!(check_id: "token_health").id}\b/)
    expect(printed).not_to include(CanaryHelpers::TOKEN, "@", "endpoints", "{")
  end
```

Example 2. The first line is the check, `pass` and a duration. The `token_health` line is an error with a duration and its incident id. The output holds no token, no `@`, no `endpoints` and no `{`.

```ruby
  it "reports the round trip as an error 'not configured here' in development, and creates no subscriber" do
    stdout_of("canary:run", "webhook_round_trip")

    run = CheckRun.find_by!(check_id: "webhook_round_trip")
    expect(run.status).to eq("error")
    expect(run.evidence).to include("reason" => "not configured here", "setting" => "CANARY_EMAIL_TEMPLATE")
    expect(a_request(:post, "https://api.kit.com/v4/subscribers")).not_to have_been_made
  end
```

Example 3. The round trip is an error 'not configured here' when the template is unset, and no subscriber is created.

```ruby
  it "runs one check with canary:run[id]" do
    stdout_of("canary:run", "contract_drift")

    expect(CheckRun.pluck(:check_id)).to eq([ "contract_drift" ])
  end
```

Example 4. `canary:run[contract_drift]` runs only that check.

```ruby
  it "exits 1 listing the six ids for an unknown id, and runs nothing" do
    expect do
      expect { stdout_of("canary:run", "nope") }.to raise_error(SystemExit) { |error| expect(error.status).to eq(1) }
    end.to output(/nope.*#{six_ids.join(', ')}/m).to_stderr

    expect(CheckRun.count).to eq(0)
  end
```

Example 5. An unknown id exits with status 1 and prints the id and the six valid ids to stderr. Nothing runs.

```ruby
  it "exits 0 even when a check ends in error (a failing check is a result, not a task failure)" do
    expect { stdout_of("canary:run_all") }.not_to raise_error
  end
```

Example 6. The task exits 0 even when a check ends in error: a failing check is a result, not a task failure.

```ruby
  it "writes config/recurring.yml from the manifest" do
    path = Rails.root.join("config/recurring.yml")
    original = path.binread
    stdout = stdout_of("canary:write_recurring")

    expect(stdout).to match(/wrote config\/recurring.yml \(6 scheduled checks\)/)
    expect(path.binread).to eq(Canary::Manifest.recurring_yaml)
    expect(path.binread).to eq(original)
  end
```

Example 7. `canary:write_recurring` prints how many scheduled checks it wrote, and the file equals what the manifest generates (and what was there before).

```ruby
end
```

`end` closes the describe block.

### src/spec/canary/checks/error_states_spec.rb
<!-- sha: 71d82f8cf2ca -->

Tests for error states (AC-044): when Kit answers 429, 503 or not at all, a check records an error, never a pass and never nothing, with only a status, our own class name and a short reason. In RSpec, `describe` groups examples, `it "..."` is one example, `expect(x).to eq(y)` is one check, and `let` defines a value built on first use. See [testing with RSpec](../02-rails.md).

```ruby
require "rails_helper"
```

Loads the Rails test setup.

```ruby
# AC-044 (QA-06, CON-days-since-003 section 1.1, sprint review resolution 6): when Kit answers 429, 5xx or does not
# answer, a check records an error, never a pass and never nothing. Part A covers contract_drift and
# webhook_round_trip. Part B adds the token_health cells (T5 and T9 of the CAP-004 sprint): the cells themselves are in
# spec/canary/checks/token_health_spec.rb, and the board example is here.
```

A comment (AC-044): when Kit answers 429 or 5xx, or does not answer, a check records an error, never a pass and never nothing. Part A covers `contract_drift` and `webhook_round_trip`. Part B adds `token_health`: its own cells are in `spec/canary/checks/token_health_spec.rb`, and one board example for it is at the end of the board group in this file.

```ruby
# "The board shows error" is Slice 5; here the data the board will read is asserted: one CheckRun per run, status error.
```

A comment: the board is Slice 5, so here the data the board will read is checked: one `CheckRun` per run, status `error`.

```ruby
RSpec.describe "Error states of the canary checks" do
```

A plain `describe` with a text, not a class.

```ruby
  let(:client) { spec_client }
  let(:env) { { "KIT_WEBHOOK_ENDPOINT_ID" => "6030", "CANARY_EMAIL_TEMPLATE" => "canary+{n}@example.com" } }
  let(:now) { Time.utc(2026, 12, 2, 3, 0, 0) }
```

The spec client, the environment and a fixed time.

```ruby
  before { allow(Canary::KitAccess).to receive(:client).and_return(client) }
```

Before each example the Kit access seam answers with the spec client.

```ruby
  around { |example| travel_to(now) { with_env(env) { example.run } } }
```

Every example runs at that time with the environment set.

```ruby
  # Every way Kit can fail to answer properly, with the evidence each must leave.
```

A comment for the table of failures.

```ruby
  failures = {
    "429 without Retry-After" => [ { status: 429, body: "" }, 429, "rate_limited" ],
    "429 with Retry-After" => [ { status: 429, body: "", headers: { "Retry-After" => "30" } }, 429, "rate_limited" ],
    "503" => [ { status: 503, body: "" }, 503, "unavailable" ],
    "timeout" => [ :timeout, nil, "timeout" ]
  }.freeze
```

`failures` has four ways Kit can fail to answer: 429 with and without `Retry-After`, 503, and a timeout. Each has the response, the expected status and the expected reason. The timeout row expects reason `timeout` (the check reads the exception class, not its text).

```ruby
  def drift_failing(response)
    stub_kit_gets("kit.tags.list" => response == :timeout ? :timeout : response)
  end
```

`drift_failing` makes one endpoint (tags) fail in the given way.

```ruby
  def run(check_id) = RunCheckJob.perform_now(check_id)
```

`run` runs a check through `RunCheckJob`.

```ruby
  describe "contract_drift" do
```

A group for `contract_drift`.

```ruby
    failures.each do |name, (response, http_status, reason)|
```

A loop over the four failures.

```ruby
      it "records #{name} on one endpoint as an error, with a CheckRun and one incident" do
        drift_failing(response)

        check_run = run("contract_drift")

        expect(check_run.status).to eq("error")
        tags = check_run.evidence["endpoints"].find { |e| e["id"] == "kit.tags.list" }
        expect(tags).to include("result" => "error", "http_status" => http_status, "reason" => reason)
        expect(CheckRun.where(check_id: "contract_drift").count).to eq(1)
        expect(Incident.open_now.where(check_id: "contract_drift").count).to eq(1)
      end
    end
```

Example 1 (four times). Each way is recorded as an error with its status and reason on the tags endpoint, exactly one `CheckRun`, and exactly one open incident.

```ruby
    it "makes one request per endpoint on a 503 and does not retry (resolution 6)" do
      drift_failing({ status: 503, body: "" })

      run("contract_drift")

      expect(a_request(:get, "https://api.kit.com/v4/tags")).to have_been_made.once
      expect(a_request(:get, "https://api.kit.com/v4/account")).to have_been_made.once
    end
```

Example 2. A 503 gives one request per endpoint and no retry.

```ruby
    it "does not wait for Retry-After, so a 429 with a long Retry-After ends the run quickly" do
      drift_failing({ status: 429, body: "", headers: { "Retry-After" => "3600" } })

      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      run("contract_drift")

      expect(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).to be < 5
    end
```

Example 3. A 429 with `Retry-After: 3600` ends the run in under five seconds: the check never waits for it.

```ruby
  end
```

`end` closes the group.

```ruby
  # Part B (review I1): AC-044 runs this file, so the token_health cells for 429 both ways, 503 and timeout live here.
  # The connection has 30 hours left, so the only Kit call is GET /v4/account.
  describe "token_health" do
    before { milestone_connection(baseline: 98) }

    failures.each do |name, (response, http_status, reason)|
      it "records #{name} on GET /v4/account as an error, with a CheckRun and one incident" do
        stub = stub_request(:get, KitOauthHelpers::ACCOUNT_URL)
        response == :timeout ? stub.to_raise(Faraday::TimeoutError) : stub.to_return(status: response[:status], body: "", headers: response[:headers] || {})

        check_run = run("token_health")

        expect(check_run.status).to eq("error")
        expect(check_run.evidence).to include("reason" => reason, "http_status" => http_status, "step" => "account")
        expect(CheckRun.where(check_id: "token_health").count).to eq(1)
        expect(Incident.open_now.where(check_id: "token_health").count).to eq(1)
      end
    end
  end
```

A group for `token_health`, added after review. The frozen check for AC-044 runs this file only, and before this group the file held one `token_health` example (a 429 on the board). The group has four, one for each row of the `failures` table above it: 429 without `Retry-After`, 429 with it, 503 and a timeout. `before { milestone_connection(baseline: 98) }` makes a connection with 30 hours left, so the check does not refresh and the only Kit call is `GET /v4/account`. `ACCOUNT_URL` is that address from the support module. A timeout is made by `to_raise(Faraday::TimeoutError)`, any other row by `to_return`. Each example runs the check through `RunCheckJob` and expects status `error` (never `fail`, never `pass`), the reason and HTTP status of the table row, the step `account`, exactly one `CheckRun`, and exactly one open incident.

```ruby
  describe "webhook_round_trip" do
```

A group for `webhook_round_trip`.

```ruby
    failures.each do |name, (response, http_status, reason)|
```

A loop over the four failures.

```ruby
      it "records #{name} on the endpoint list as an error" do
        stub = stub_request(:get, "https://api.kit.com/v4/webhook_endpoints")
        response == :timeout ? stub.to_raise(Faraday::TimeoutError) : stub.to_return(status: response[:status], body: "", headers: response[:headers] || {})

        check_run = run("webhook_round_trip")

        expect(check_run.status).to eq("error")
        expect(check_run.evidence).to include("reason" => response == :timeout ? "timeout" : reason)
        expect(check_run.evidence["http_status"]).to eq(http_status)
        expect(Incident.open_now.where(check_id: "webhook_round_trip").count).to eq(1)
      end
```

Example 4 (four times). Each failure on the endpoint list is an error with the right reason (and `timeout` for the timeout) and one open incident.

```ruby
      it "records #{name} on the subscriber create as an error" do
        stub_request(:get, "https://api.kit.com/v4/webhook_endpoints").to_return(status: 200, body: webhook_endpoints_body.to_json)
        stub = stub_request(:post, "https://api.kit.com/v4/subscribers")
        response == :timeout ? stub.to_raise(Faraday::TimeoutError) : stub.to_return(status: response[:status], body: "", headers: response[:headers] || {})

        check_run = run("webhook_round_trip")

        expect(check_run.status).to eq("error")
        expect(check_run.evidence["http_status"]).to eq(http_status)
        expect(Incident.open_now.where(check_id: "webhook_round_trip").count).to eq(1)
      end
```

Example 5 (four times). Each failure on the subscriber create is an error with the right status and one open incident.

```ruby
    end
```

`end` closes the loop.

```ruby
    it "makes one request on a 503 of the endpoint list and does not retry" do
      stub_request(:get, "https://api.kit.com/v4/webhook_endpoints").to_return(status: 503, body: "")

      run("webhook_round_trip")

      expect(a_request(:get, "https://api.kit.com/v4/webhook_endpoints")).to have_been_made.once
    end
```

Example 6. A 503 on the endpoint list is requested once, with no retry.

```ruby
    it "makes a 422 on the create a fail with a reason code and no Kit message, one incident" do
      stub_request(:get, "https://api.kit.com/v4/webhook_endpoints").to_return(status: 200, body: webhook_endpoints_body.to_json)
      stub_request(:post, "https://api.kit.com/v4/subscribers").to_return(status: 422, body: kit_body("subscribers_create.422").to_json)

      check_run = run("webhook_round_trip")

      expect(check_run.status).to eq("fail")
      expect(check_run.evidence).to include("failure" => "rejected", "http_status" => 422)
      expect(check_run.evidence.keys).not_to include("message")
      expect(Incident.open_now.where(check_id: "webhook_round_trip").count).to eq(1)
    end
```

Example 7. A 422 on the create is a `fail` with the reason `rejected` and status 422, no `message` key, and one incident.

```ruby
  end
```

`end` closes the group.

```ruby
  describe "across every cell" do
```

A group across every cell.

```ruby
    it "never gives a pass, never a missing CheckRun, and never a second incident for a repeated error" do
      drift_failing({ status: 503, body: "" })

      3.times do
        run("contract_drift")
        travel 1.hour
      end

      expect(CheckRun.where(check_id: "contract_drift").pluck(:status)).to eq(%w[error error error])
      expect(Incident.where(check_id: "contract_drift").count).to eq(1)
    end
```

Example 8. Three runs with a 503 give three errors (never a pass) and one incident only.

```ruby
    it "keeps only the status, our own class name and a short reason: no header, token, Kit message or body" do
      stub_kit_gets("kit.tags.list" => { status: 503, body: "internal detail bearer #{CanaryHelpers::TOKEN} owner@example.org" })

      check_run = run("contract_drift")

      text = [ check_run.evidence, Incident.pluck(:evidence, :note, :title) ].to_json
      expect(text).not_to include(CanaryHelpers::TOKEN, "internal detail", "owner@example.org", "Authorization", "Bearer")
    end
```

Example 9. A 503 whose body holds the token, an email and detail text leaves none of them in the evidence, the incident evidence, note or title, and no `Authorization` or `Bearer` text.

```ruby
    it "records token_health with no Kit connection as an error, not a pass, with the reason not_connected" do
      check_run = run("token_health")

      expect(check_run.status).to eq("error")
      expect(check_run.evidence).to include("reason" => "not_connected")
    end
```

Example 10 (changed in Part B). `token_health` is a real check now, so this example no longer tests an unbuilt check. With no Kit connection stored at all, running it records an error, not a pass, and the evidence names the reason `not_connected`. `include("reason" => "not_connected")` checks that one key and value and ignores the others.

```ruby
  end
```

`end` closes the group.

```ruby
end
```

`end` closes the describe block.

**Slice 5 additions.** A board group was added for the last clause of AC-044: every Kit failure shows as `error` on the board.

```ruby
  # AC-044's last clause: the board shows error, never pass and never blank. The cells are the same Kit failures as
  # above, run for real through RunCheckJob. token_health has its own example at the end of this group.
  describe "on the public board", type: :request do
    failures.each do |name, (kit_answer, _http_status, _reason)|
      it "shows error for contract_drift and for webhook_round_trip after #{name}, on the page and in the JSON, and not run yet for the rest" do
        drift_failing(kit_answer)
        endpoints = stub_request(:get, "https://api.kit.com/v4/webhook_endpoints")
        kit_answer == :timeout ? endpoints.to_raise(Faraday::TimeoutError) : endpoints.to_return(status: kit_answer[:status], body: "", headers: kit_answer[:headers] || {})
        run("contract_drift")
        run("webhook_round_trip")

        get "/"
        words = board_page.css("li.check").to_h { |li| [ li["data-check-id"], li.at_css(".check-status").text.strip ] }
        get "/incidents.json"
        statuses = board_json.fetch("checks").to_h { |c| [ c["id"], c["status"] ] }

        expect(words).to include("contract_drift" => "error", "webhook_round_trip" => "error")
        expect(statuses).to include("contract_drift" => "error", "webhook_round_trip" => "error")
        expect(words.values_at("signature_replay", "token_health", "milestone_correctness", "rate_budget")).to eq([ "not run yet" ] * 4)
        expect(statuses.values_at("signature_replay", "token_health", "milestone_correctness", "rate_budget")).to eq([ "never_run" ] * 4)
        expect(words.values).not_to include("pass")
        expect(words.values).not_to include("")
      end
    end
  end
```

The comment says the cells are the same Kit failures as in the groups above, run for real through `RunCheckJob`. `failures.each do |name, (kit_answer, _http_status, _reason)|` loops over a hash of failure cases: the block parameters unpack each pair, and the leading underscore marks values this group does not use. Each pass of the loop makes one example named after the failure, so a new cell in `failures` is covered at once. `drift_failing(kit_answer)` makes the contract-drift check see a bad answer. `stub_request(:get, ".../webhook_endpoints")` is WebMock's way to fake a URL, and the next line either raises a timeout (`to_raise`) or returns the status, an empty body and the headers (`to_return`). `run("contract_drift")` and `run("webhook_round_trip")` run the two checks. Then `get "/"` and `board_page.css("li.check").to_h { |li| [id, status text] }` builds a hash of check id to the word on the page. The same is done for `/incidents.json` with `to_h` over the `checks` array, using the stored status. The `expect` lines: both Kit checks say `error` in both places, the other four say "not run yet" (page) and `never_run` (JSON), and no row says `pass` or is empty. This is what "never pass and never blank" means.

**Part B addition (T9).** One more example at the end of the board group, for `token_health`.

```ruby
    # T9 (Part B): the same rule for token_health. Its data cells (429 both ways, 503, timeout, drift) are in
    # token_health_spec.rb; here the last run is read back through the page and the JSON.
    it "shows error for token_health after a 429 on GET /v4/account, on the page and in the JSON" do
      milestone_connection(baseline: 98)
      stub_request(:get, KitOauthHelpers::ACCOUNT_URL).to_return(status: 429, body: "")

      run("token_health")
      get "/"
      words = board_page.css("li.check").to_h { |li| [ li["data-check-id"], li.at_css(".check-status").text.strip ] }
      get "/incidents.json"
      statuses = board_json.fetch("checks").to_h { |c| [ c["id"], c["status"] ] }

      expect(CheckRun.where(check_id: "token_health").sole.status).to eq("error")
      expect(words.fetch("token_health")).to eq("error")
      expect(statuses.fetch("token_health")).to eq("error")
    end
```

A stored connection and a 429 from the account endpoint make `token_health` record an error. `run("token_health")` runs it the way the scheduler does. `get "/"` loads the public board page and `board_page.css("li.check")` finds one list item for each check. `to_h { |li| [key, value] }` turns them into a hash from check id to the status word shown on the page. The same is done for the JSON at `/incidents.json`. The example then asserts the stored run is an error and that both the page and the JSON show the word `error`, never `pass` and never blank, which is the last clause of AC-044.

### src/spec/requests/admin_rate_limit_spec.rb
<!-- sha: 24896d87b3c8 -->

Tests for the admin rate limit (review fix 6): ten requests a minute per address, counted before the password check, in the controller's own cache store. In RSpec, `describe` groups examples, `it "..."` is one example, `expect(x).to eq(y)` is one check, and `let` defines a value built on first use. See [testing with RSpec](../02-rails.md).

```ruby
require "rails_helper"
```

Loads the Rails test setup.

```ruby
# Review fix 6: /admin is behind one shared password, so guessing it must be slow. Ten requests a minute per
# address, counted before the password is checked (a flood of wrong guesses is what is being slowed down).
# The test environment gives controllers a memory store (a null store never counts), which rails_helper empties
# before every example.
```

A comment: `/admin` is behind one shared password, so guessing it must be slow. Ten requests a minute per address are allowed, counted before the password is checked. The test environment gives controllers a memory store (a null store never counts), and `rails_helper` empties it before each example.

```ruby
RSpec.describe "Admin rate limit", type: :request do
```

A request spec for the limit.

```ruby
  let(:good) { { "Authorization" => ActionController::HttpAuthentication::Basic.encode_credentials("admin", "spec-admin-pw") } }
  let(:bad) { { "Authorization" => ActionController::HttpAuthentication::Basic.encode_credentials("admin", "nope") } }
```

Two headers: the right password and a wrong one.

```ruby
  around { |example| with_env("ADMIN_PASSWORD" => "spec-admin-pw") { travel_to(Time.utc(2026, 12, 2, 3, 0, 0)) { example.run } } }
```

Every example sets `ADMIN_PASSWORD` and freezes the clock at a fixed time.

```ruby
  it "answers 401 to ten wrong guesses in a minute, then 429 to the eleventh, even with the right password" do
    statuses = Array.new(10) { get("/admin", headers: bad) && response.status }
    expect(statuses).to all(eq(401))

    get "/admin", headers: good
    expect(response).to have_http_status(:too_many_requests)
  end
```

Example 1. Ten wrong guesses all answer 401. The eleventh request answers 429 even with the right password.

```ruby
  it "counts the owner's own PATCH requests in the same window" do
    10.times { get "/admin", headers: good }
    expect(response).to have_http_status(:ok)

    patch "/admin/incidents/1", params: { cause: "ours" }.to_json, headers: good.merge("Content-Type" => "application/json")
    expect(response).to have_http_status(:too_many_requests)
  end
```

Example 2. Ten GETs and then a PATCH: the owner's own PATCH counts in the same window, so it is answered 429.

```ruby
  it "lets requests through again once the minute has passed" do
    11.times { get "/admin", headers: bad }
    expect(response).to have_http_status(:too_many_requests)

    travel 61.seconds
    get "/admin", headers: good
    expect(response).to have_http_status(:ok)
  end
```

Example 3. After eleven requests the answer is 429, then 61 seconds later the right password works again.

```ruby
  it "does not count the webhook or the health check" do
    15.times { get "/up" }
    expect(response).to have_http_status(:ok)
    get "/admin", headers: good
    expect(response).to have_http_status(:ok)
  end
```

Example 4. The health check `/up` is not counted: fifteen calls to it do not stop `/admin`.

```ruby
end
```

`end` closes the describe block.

### src/spec/support/board_helpers.rb
<!-- sha: 5dd5a23ffefe -->

Shared helpers for the board specs: plain rows that look like an `Incident` and a `CheckRun` but touch no database, the contract schemas loaded once, and the one time format the contract shows. A module of helpers is mixed into every example with `RSpec.configure { |c| c.include ... }`. See [RSpec](../02-rails.md#rspec).

```ruby
require "json_schemer"

# Shared by the board specs (Slice 5): plain rows that look like an Incident and a CheckRun but touch no database,
# the three contract schemas loaded once, and the one time pattern CON-days-since-003 section 1 shows.
module BoardHelpers
  # Answers every reader Board::Summary asks an incident for. state and ttf_minutes are worked out the way
  # Incident works them out, so a spec row and a stored row behave the same.
  IncidentRow = Struct.new(
    :id, :check_id, :title, :cause, :opened_at, :closed_at, :human_minutes, :found_while_building,
    :note, :github_issue_url, :evidence, keyword_init: true
  ) do
    def state = closed_at ? "closed" : "open"
    def ttf_minutes = closed_at && ((closed_at - opened_at) / 60).floor
  end
```

`Struct.new(..., keyword_init: true)` makes a small class with named fields, like a Python dataclass. `IncidentRow` answers every reader `Board::Summary` asks an incident for. `state` and `ttf_minutes` are worked out the same way the real `Incident` works them out (whole minutes, rounded down), so a spec row and a stored row behave alike.

```ruby
  RunRow = Struct.new(:check_id, :status, :ran_at, :duration_ms, keyword_init: true)
  CheckRow = Struct.new(:id, :priority, keyword_init: true)

  # The six checks of the shipped manifest, as plain rows, in manifest order.
  MANIFEST_ORDER = [
    [ "contract_drift", "must" ], [ "webhook_round_trip", "must" ], [ "signature_replay", "must" ],
    [ "token_health", "must" ], [ "milestone_correctness", "must" ], [ "rate_budget", "should" ]
  ].freeze

  # CON-days-since-003 section 1: ISO-8601 UTC, whole seconds, a Z suffix.
  TIME_FORMAT = /\A\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ\z/
```

`RunRow` and `CheckRow` stand in for a `CheckRun` and a manifest check. `MANIFEST_ORDER` lists the six checks in manifest order with their priorities. `TIME_FORMAT` is the time shape CON-003 section 1 shows: whole seconds and a `Z`. It is the only guard against Rails' millisecond format, because the schema does not constrain the time strings.

```ruby
  def board_checks
    MANIFEST_ORDER.map { |id, priority| CheckRow.new(id: id, priority: priority) }
  end

  def board_incident(id:, cause:, opened_at:, closed_at: nil, **rest)
    IncidentRow.new(
      id: id, check_id: "token_health", title: "Incident #{id}", cause: cause, opened_at: opened_at, closed_at: closed_at,
      human_minutes: nil, found_while_building: false, note: "note #{id}", github_issue_url: nil, evidence: {}, **rest
    )
  end

  def build_summary(now:, launch_date: Date.new(2026, 11, 30), incidents: [], checks: board_checks, latest_runs: {}, connection: nil)
    Board::Summary.new(now: now, launch_date: launch_date, checks: checks, incidents: incidents, latest_runs: latest_runs, connection: connection)
  end
```

`board_checks` builds the six rows. `board_incident` builds an incident row with plain defaults, and callers override what they care about (`**rest` passes extra keywords on). `build_summary` calls `Board::Summary.new` with defaults, so a spec names only what matters.

```ruby
  def self.schema(name)
    @schemas ||= {}
    @schemas[name] ||= JSONSchemer.schema(Rails.root.join("config/contracts/#{name}.schema.json"))
  end

  def board_json_problems(body) = BoardHelpers.schema("board_json").validate(body).map { |e| "#{e['data_pointer']}: #{e['error']}" }
  def incident_problems(item) = BoardHelpers.schema("incident").validate(item).map { |e| "#{e['data_pointer']}: #{e['error']}" }
end

RSpec.configure { |config| config.include BoardHelpers }
```

Loads a contract schema from `config/contracts/` once and keeps it (`||=`), compiled with `json_schemer`. `board_json_problems` and `incident_problems` return a list of readable problems, so a failing spec says where the body is wrong. The last line mixes the module into every example group.

### src/spec/support/board_requests.rb
<!-- sha: 10158ee4c898 -->

Helpers for the board request specs: rows made straight in the database, and the page read back as a document. The checks are never run through Kit here. The rows are built.

```ruby
require "nokogiri"

# Helpers for the board request specs (Slice 5): incidents and check runs made straight in the database, and the
# page read back as a document. Never used for a check run through Kit: the rows are built, not fetched.
module BoardRequests
  NOW = Time.utc(2026, 12, 3, 10, 0, 0)
```

`Nokogiri` is the HTML parser Rails already uses. `NOW` is the one frozen moment the board specs use (3 Dec 2026, 10:00 UTC), so days are always the same numbers.

```ruby
  def make_open_incident(check_id: "contract_drift", cause: nil, opened_at: NOW - 2.hours, **rest)
    Incident.create!(check_id: check_id, title: "#{check_id} drifted", note: "#{check_id} failed.", cause: cause,
                     opened_at: opened_at, last_failed_at: opened_at, **rest)
  end

  def make_closed_incident(check_id: "webhook_round_trip", cause: "kit", opened_at: NOW - 5.hours, closed_at: NOW - 4.hours, **rest)
    Incident.create!({ check_id: check_id, title: "#{check_id} was down", note: "#{check_id} failed.", cause: cause,
                       opened_at: opened_at, closed_at: closed_at, last_failed_at: opened_at }.merge(rest))
  end
```

`make_open_incident` and `make_closed_incident` save an `Incident` the way the app would (so `before_save` masking runs). The defaults give a valid row, and callers override what they test.

```ruby
  def make_run(check_id, status: "pass", ran_at: NOW - 1.hour, duration_ms: 45)
    CheckRun.create!(check_id: check_id, status: status, ran_at: ran_at, duration_ms: duration_ms)
  end

  def load_seeds = load(Rails.root.join("db/seeds.rb"))

  def board_page = Nokogiri::HTML(response.body)
  def board_json = JSON.parse(response.body)
end

RSpec.configure { |config| config.include BoardRequests, type: :request }
```

`make_run` saves a `CheckRun`. `load_seeds` runs `db/seeds.rb`, the one place seed content comes from. `board_page` parses the last response as HTML and `board_json` as JSON. The module is mixed into request specs only (`type: :request`).

### src/spec/services/board/summary_spec.rb
<!-- sha: 44236fc623ad -->

The specs for `Board::Summary`: every row of the counter table (CON-003 section 2.3, QA-08, invariant I-06), the check rows, the month block, the timeline, the connection, and three property specs. Plain examples and property examples build the summary from rows in memory. Only the last group uses the database. See [property specs](../05-aeom.md#property-specs).

```ruby
require "rails_helper"

# CON-days-since-003 section 2.3 (the counter table C-1 to C-5), AS QA-08, invariant I-06. Board::Summary is pure:
# the plain examples and the property examples build it from rows in memory. Only the last group uses the database.
RSpec.describe Board::Summary do
  def t(text) = Time.iso8601(text)

  let(:launch) { Date.new(2026, 11, 30) }
  let(:now) { t("2026-12-03T10:00:00Z") }

  def summary(incidents: [], now: self.now, launch_date: launch, **rest)
    build_summary(now: now, launch_date: launch_date, incidents: incidents, **rest)
  end

  def kit_closed(id, closed) = board_incident(id: id, cause: "kit", opened_at: closed - 20.minutes, closed_at: closed)
  def ours_closed(id, closed, cause: "ours") = board_incident(id: id, cause: cause, opened_at: closed - 20.minutes, closed_at: closed)
  def open_one(id, cause) = board_incident(id: id, cause: cause, opened_at: t("2026-12-03T08:00:00Z"))
```

The helpers. `t` reads an ISO time. `summary` builds a summary with defaults, so each example names only what it changes. `kit_closed`, `ours_closed` and `open_one` build the three kinds of row the table talks about.

```ruby
  # A row-by-row reading of section 2.3 that shares no code with Board::Summary.
  def oracle(incidents, launch, at)
    %w[kit ours].to_h do |sign|
      mine = ->(cause) { sign == "kit" ? cause == "kit" : %w[ours infra].include?(cause) }
      closed_mine = incidents.select { |i| i.closed_at && mine.(i.cause) }
      reset = closed_mine.map(&:closed_at).max || Time.utc(launch.year, launch.month, launch.day)
      unclassified_open = incidents.any? { |i| i.closed_at.nil? && i.cause.nil? }
      classified_open = incidents.any? { |i| i.closed_at.nil? && mine.(i.cause) }
      days = [ (at.utc.to_date - reset.utc.to_date).to_i, 0 ].max
      [ sign, [ days, unclassified_open || classified_open ? "investigating" : "ok", reset ] ]
    end
  end
```

The oracle: the section 2.3 table written again, row by row, in the plainest way, sharing no code with `Board::Summary`. The property specs compare the two. If both were written from the same code they would agree even when wrong.

```ruby
  describe "C-1: no incident was ever classified to the sign" do
    it "counts both signs from the launch date at 00:00:00 UTC, and both are ok" do
      signs = summary.signs

      expect(signs.fetch(:kit)).to have_attributes(reset_at: t("2026-11-30T00:00:00Z"), days: 3, state: "ok")
      expect(signs.fetch(:ours)).to have_attributes(reset_at: t("2026-11-30T00:00:00Z"), days: 3, state: "ok")
    end
  end
```

C-1: with no classified incident, both signs count from the launch date at midnight UTC.

```ruby
  describe "C-2: closed incidents classified to the sign" do
    it "resets the Kit sign at the latest closed_at of the kit incidents, not the latest opened_at" do
      # Incident 2 opened last but closed first: the sign follows closed_at.
      early_close = board_incident(id: 2, cause: "kit", opened_at: t("2026-12-02T09:00:00Z"), closed_at: t("2026-12-02T09:10:00Z"))
      late_close = board_incident(id: 1, cause: "kit", opened_at: t("2026-12-01T01:00:00Z"), closed_at: t("2026-12-02T20:00:00Z"))
      old = kit_closed(3, t("2026-12-01T05:00:00Z"))

      signs = summary(incidents: [ early_close, late_close, old ]).signs

      expect(signs.fetch(:kit)).to have_attributes(reset_at: t("2026-12-02T20:00:00Z"), days: 1)
      expect(signs.fetch(:ours)).to have_attributes(reset_at: t("2026-11-30T00:00:00Z"), days: 3)
    end

    it "lets closed ours and closed infra both feed the ours sign, the latest of either winning, and leaves Kit alone" do
      signs = summary(incidents: [ ours_closed(1, t("2026-12-01T10:00:00Z")), ours_closed(2, t("2026-12-02T10:00:00Z"), cause: "infra") ]).signs
      expect(signs.fetch(:ours)).to have_attributes(reset_at: t("2026-12-02T10:00:00Z"), days: 1)
      expect(signs.fetch(:kit)).to have_attributes(reset_at: t("2026-11-30T00:00:00Z"))

      later_ours = summary(incidents: [ ours_closed(1, t("2026-12-02T10:00:00Z")), ours_closed(2, t("2026-12-01T10:00:00Z"), cause: "infra") ]).signs
      expect(later_ours.fetch(:ours).reset_at).to eq(t("2026-12-02T10:00:00Z"))
    end

    it "uses a closed_at before the launch date as it is (the seed case: the Kit sign shows 1 day on launch day)" do
      seed = kit_closed(1, t("2026-11-29T14:15:00Z"))

      signs = summary(incidents: [ seed ], now: t("2026-11-30T12:00:00Z")).signs

      expect(signs.fetch(:kit)).to have_attributes(reset_at: t("2026-11-29T14:15:00Z"), days: 1)
    end
  end
```

C-2: the Kit sign resets at the latest `closed_at`, not the latest `opened_at` (one example opens last and closes first). Closed `ours` and `infra` both feed the ours sign. The seed case: a `closed_at` before the launch date is used as it is, so the Kit sign shows 1 day on launch day.

```ruby
  describe "C-3: an open incident with no cause" do
    it "puts both signs on investigating without moving reset_at or days" do
      incidents = [ kit_closed(1, t("2026-12-01T10:00:00Z")), ours_closed(2, t("2026-12-02T10:00:00Z")) ]
      before = summary(incidents: incidents).signs

      after = summary(incidents: incidents + [ open_one(3, nil) ]).signs

      %i[kit ours].each do |sign|
        expect(after.fetch(sign).state).to eq("investigating")
        expect(after.fetch(sign).reset_at).to eq(before.fetch(sign).reset_at)
        expect(after.fetch(sign).days).to eq(before.fetch(sign).days)
      end
    end
  end
```

C-3: an open incident with no cause puts both signs on investigating and changes neither the reset time nor the days.

```ruby
  describe "C-4: an open incident classified to a sign" do
    it "puts only the Kit sign on investigating for an open kit incident" do
      signs = summary(incidents: [ open_one(1, "kit") ]).signs

      expect(signs.fetch(:kit).state).to eq("investigating")
      expect(signs.fetch(:ours).state).to eq("ok")
    end

    it "puts only the ours sign on investigating for an open infra incident, and for an open ours one" do
      %w[infra ours].each do |cause|
        signs = summary(incidents: [ open_one(1, cause) ]).signs

        expect(signs.fetch(:ours).state).to eq("investigating"), cause
        expect(signs.fetch(:kit).state).to eq("ok"), cause
      end
    end
  end
```

C-4: an open Kit incident touches only the Kit sign. An open `infra` or `ours` incident touches only ours.

```ruby
  describe "C-3 and C-4 together, and an open incident that closes" do
    it "keeps both signs investigating when an unclassified one and a classified one are open" do
      signs = summary(incidents: [ open_one(1, nil), open_one(2, "kit") ]).signs

      expect(signs.values.map(&:state)).to eq(%w[investigating investigating])
    end

    it "resets the Kit sign at its closed_at once an open kit incident closes" do
      open_kit = open_one(1, "kit")
      expect(summary(incidents: [ open_kit ]).signs.fetch(:kit)).to have_attributes(state: "investigating", reset_at: t("2026-11-30T00:00:00Z"))

      closed = board_incident(id: 1, cause: "kit", opened_at: open_kit.opened_at, closed_at: t("2026-12-03T09:00:00Z"))
      expect(summary(incidents: [ closed ]).signs.fetch(:kit)).to have_attributes(state: "ok", reset_at: t("2026-12-03T09:00:00Z"), days: 0)
    end
  end
```

Both rules together, and an open Kit incident that then closes: the sign resets at its `closed_at`.

```ruby
  describe "C-5: a closed incident with cause pending" do
    it "changes nothing until the owner classifies it, then moves the ours sign to its closed_at (AC-051)" do
      pending_row = board_incident(id: 9, cause: "pending", opened_at: t("2026-12-03T01:00:00Z"), closed_at: t("2026-12-03T02:00:00Z"))
      base = summary(incidents: [ kit_closed(1, t("2026-12-01T10:00:00Z")) ]).signs

      with_pending = summary(incidents: [ kit_closed(1, t("2026-12-01T10:00:00Z")), pending_row ]).signs
      expect(with_pending).to eq(base)

      classified = pending_row.dup.tap { |row| row.cause = "ours" }
      moved = summary(incidents: [ kit_closed(1, t("2026-12-01T10:00:00Z")), classified ]).signs
      expect(moved.fetch(:ours)).to have_attributes(reset_at: t("2026-12-03T02:00:00Z"), days: 0)
      expect(moved.fetch(:kit)).to eq(base.fetch(:kit))
    end
  end
```

C-5: a closed `pending` incident changes nothing. When the owner classifies it as `ours` (same `closed_at`), the ours sign moves to that time. That is AC-051's logic.

```ruby
  describe "QA-08 cases" do
    it "(a) no incidents: both signs count the days since the launch date" do
      expect(summary.signs.values.map { |s| [ s.days, s.state ] }).to eq([ [ 3, "ok" ], [ 3, "ok" ] ])
    end

    it "(b) one open unclassified incident: both investigating, neither resets" do
      signs = summary(incidents: [ open_one(1, nil) ]).signs

      expect(signs.values.map { |s| [ s.days, s.state, s.reset_at ] }).to eq([ [ 3, "investigating", t("2026-11-30T00:00:00Z") ] ] * 2)
    end

    it "(c) one closed kit incident: the Kit sign resets to days since its closed_at, ours does not" do
      signs = summary(incidents: [ kit_closed(1, t("2026-12-02T23:00:00Z")) ]).signs

      expect(signs.fetch(:kit)).to have_attributes(days: 1, state: "ok", reset_at: t("2026-12-02T23:00:00Z"))
      expect(signs.fetch(:ours)).to have_attributes(days: 3)
    end

    it "(d) one closed pending incident: neither resets, and the row is listed with cause pending" do
      row = board_incident(id: 1, cause: "pending", opened_at: t("2026-12-02T01:00:00Z"), closed_at: t("2026-12-02T02:00:00Z"))
      result = summary(incidents: [ row ])

      expect(result.signs.values.map(&:days)).to eq([ 3, 3 ])
      expect(result.incidents.map { |i| [ i.fetch("state"), i.fetch("cause") ] }).to eq([ %w[closed pending] ])
    end
  end
```

The four cases of QA-08, one named example each: (a) none, (b) one open unclassified, (c) one closed Kit, (d) one closed pending, which is listed with cause pending.

```ruby
  describe "the CON-days-since-003 section 5 sample, board on launch day" do
    it "gives the signs and the month of the sample exactly" do
      seed = board_incident(id: 1, cause: "kit", opened_at: t("2026-11-29T14:00:00Z"), closed_at: t("2026-11-29T14:15:00Z"), human_minutes: 15, found_while_building: true)
      # Spec-local, not a seed: it closes no later than the seed, so the Kit sign keeps the seed's closed_at.
      second = board_incident(id: 2, cause: "kit", opened_at: t("2026-11-29T13:50:00Z"), closed_at: t("2026-11-29T14:05:00Z"), human_minutes: 15, found_while_building: true)

      body = summary(incidents: [ second, seed ], now: t("2026-11-30T12:00:00Z")).to_h

      expect(body.fetch("signs")).to eq(
        "kit" => { "days" => 1, "state" => "ok", "reset_at" => "2026-11-29T14:15:00Z" },
        "ours" => { "days" => 0, "state" => "ok", "reset_at" => "2026-11-30T00:00:00Z" }
      )
      expect(body.fetch("month")).to eq("label" => "2026-11", "incidents" => 2, "median_ttf_minutes" => 15, "human_minutes" => 30)
      expect(body.fetch("generated_at")).to eq("2026-11-30T12:00:00Z")
      expect(body.fetch("launch_date")).to eq("2026-11-30")
      expect(body.fetch("checks").map { |c| c.fetch("status") }).to eq([ "never_run" ] * 6)
      expect(board_json_problems(body)).to eq([])
    end
  end
```

The sample from CON-003 section 5, "board on launch day". The seed entry plus a second closed Kit incident that is local to this spec and closes no later than the seed, so the Kit sign keeps the seed's `closed_at`. `signs` and `month` must equal the sample exactly.

```ruby
  describe "days at the edges" do
    it "gives 0 and ok when the launch date is after today, never a negative number" do
      signs = summary(launch_date: Date.new(2026, 12, 25)).signs

      expect(signs.values.map { |s| [ s.days, s.state ] }).to eq([ [ 0, "ok" ], [ 0, "ok" ] ])
      expect(summary(launch_date: Date.new(2026, 12, 25)).to_h.dig("signs", "kit", "days")).to eq(0)
    end

    it "turns 0 into 1 exactly at the next UTC midnight" do
      reset = kit_closed(1, t("2026-12-01T23:59:59Z"))

      expect(summary(incidents: [ reset ], now: t("2026-12-01T23:59:59.999Z")).signs.fetch(:kit).days).to eq(0)
      expect(summary(incidents: [ reset ], now: t("2026-12-02T00:00:00Z")).signs.fetch(:kit).days).to eq(1)
    end

    it "gives the same answer under +05:45 and under New York across a DST change" do
      zones = [ "Asia/Kathmandu", "America/New_York" ]
      # New York leaves daylight time on 2026-11-01: a reset before it and a now after it.
      reset = kit_closed(1, t("2026-10-31T23:30:00Z"))
      instants = [ t("2026-11-01T00:00:00Z"), t("2026-11-01T05:30:00Z"), t("2026-11-02T04:59:59Z"), t("2026-11-02T05:00:00Z") ]

      instants.each do |instant|
        expected = summary(incidents: [ reset ], now: instant, launch_date: Date.new(2026, 10, 1)).signs.fetch(:kit).days
        zones.each do |zone|
          Time.use_zone(zone) do
            zoned = summary(incidents: [ reset ], now: instant.in_time_zone, launch_date: Date.new(2026, 10, 1)).signs.fetch(:kit).days
            expect(zoned).to eq(expected), "#{zone} at #{instant.iso8601}"
          end
        end
      end
    end
  end
```

Days at the edges: a launch date in the future gives 0 and never a negative number. 23:59:59 on one day is 0 days and the next midnight is 1. The same answers under Kathmandu (+05:45) and New York across the change from daylight time, because the arithmetic is on UTC dates.

```ruby
  describe "an unknown cause (CON-days-since-003 section 7)" do
    it "raises instead of drawing a sign that might be wrong" do
      bogus = board_incident(id: 1, cause: "bogus", opened_at: t("2026-12-01T00:00:00Z"), closed_at: t("2026-12-01T01:00:00Z"))

      expect { summary(incidents: [ bogus ]) }.to raise_error(Board::Summary::UnknownCause, /bogus/)
    end
  end
```

An unknown cause raises (CON-003 section 7).

```ruby
  describe "the check rows" do
    it "lists one row per manifest check in manifest order, with the priority from the manifest" do
      rows = summary.checks

      expect(rows.map(&:id)).to eq(%w[contract_drift webhook_round_trip signature_replay token_health milestone_correctness rate_budget])
      expect(rows.map(&:priority)).to eq(%w[must must must must must should])
    end

    it "shows the run it is given: status, time and duration" do
      run = BoardHelpers::RunRow.new(check_id: "rate_budget", status: "pass", ran_at: t("2026-12-03T03:00:00Z"), duration_ms: 12)

      row = summary(latest_runs: { "rate_budget" => run }).checks.last

      expect(row).to have_attributes(id: "rate_budget", status: "pass", ran_at: run.ran_at, duration_ms: 12)
    end

    it "shows a check that never ran as never_run with no time and no duration" do
      row = summary.checks.first

      expect(row).to have_attributes(status: "never_run", ran_at: nil, duration_ms: nil)
    end

    it "drops a check that is not in the manifest, and ignores runs for ids the manifest does not list" do
      five = board_checks.reject { |c| c.id == "rate_budget" }
      removed_run = BoardHelpers::RunRow.new(check_id: "rate_budget", status: "pass", ran_at: now, duration_ms: 1)

      result = summary(checks: five, latest_runs: { "rate_budget" => removed_run })

      expect(result.checks.map(&:id)).to eq(five.map(&:id))
      expect(result.to_h.fetch("checks").map { |c| c.fetch("id") }).not_to include("rate_budget")
    end
  end
```

The check rows: manifest order, priority from the manifest, a never-run check as `never_run` with no time, and a check that is not in the manifest is gone, with its runs ignored (the AC-040 clause).

```ruby
  describe "this month" do
    def month_of(incidents, at: now) = summary(incidents: incidents, now: at).month

    it "labels the UTC month of now and counts by opened_at, excluding the last second of October and including the first of November" do
      before = board_incident(id: 1, cause: "kit", opened_at: t("2026-10-31T23:59:59Z"), closed_at: t("2026-11-01T00:10:00Z"))
      inside = board_incident(id: 2, cause: "kit", opened_at: t("2026-11-01T00:00:00Z"), closed_at: t("2026-11-01T00:10:00Z"))

      month = month_of([ before, inside ], at: t("2026-11-15T00:00:00Z"))

      expect(month.to_h).to include("label" => "2026-11", "incidents" => 1)
    end

    it "counts open, pending and found-while-building incidents too" do
      rows = [
        open_one(1, nil),
        board_incident(id: 2, cause: "pending", opened_at: t("2026-12-01T01:00:00Z"), closed_at: t("2026-12-01T02:00:00Z")),
        board_incident(id: 3, cause: "kit", opened_at: t("2026-12-01T03:00:00Z"), closed_at: t("2026-12-01T04:00:00Z"), found_while_building: true)
      ]

      expect(month_of(rows).fetch("incidents")).to eq(3)
    end

    it "gives the median of the closed ones: one, two (mean rounded down), three, and none" do
      closed = ->(id, minutes) { board_incident(id: id, cause: "kit", opened_at: t("2026-12-01T00:00:00Z") + id.hours, closed_at: t("2026-12-01T00:00:00Z") + id.hours + minutes.minutes) }

      expect(month_of([ closed.(1, 15) ]).fetch("median_ttf_minutes")).to eq(15)
      expect(month_of([ closed.(1, 15), closed.(2, 20) ]).fetch("median_ttf_minutes")).to eq(17)
      expect(month_of([ closed.(1, 50), closed.(2, 10), closed.(3, 30) ]).fetch("median_ttf_minutes")).to eq(30)
      expect(month_of([ open_one(1, nil) ]).fetch("median_ttf_minutes")).to be_nil
      expect(month_of([]).fetch("median_ttf_minutes")).to be_nil
    end

    it "sums human minutes and counts a missing value as 0" do
      rows = [ 12, nil, 30 ].each_with_index.map do |minutes, index|
        board_incident(id: index + 1, cause: "kit", opened_at: t("2026-12-01T00:00:00Z") + index.hours, closed_at: t("2026-12-01T00:30:00Z") + index.hours, human_minutes: minutes)
      end

      expect(month_of(rows).fetch("human_minutes")).to eq(42)
    end

    it "starts a new month at 2026-12-01T00:00:00Z with label 2026-12 and nothing counted" do
      november = board_incident(id: 1, cause: "kit", opened_at: t("2026-11-29T14:00:00Z"), closed_at: t("2026-11-29T14:15:00Z"), human_minutes: 15)

      month = month_of([ november ], at: t("2026-12-01T00:00:00Z"))

      expect(month.to_h).to eq("label" => "2026-12", "incidents" => 0, "median_ttf_minutes" => nil, "human_minutes" => 0)
    end
  end
```

The month block: a UTC month window (the last second of October is out, the first of November is in), every state counts, the median for one, two (mean rounded down, 15 and 20 give 17), three and no closed incident, nil minutes as 0, and a new month at the first second of December.

```ruby
  describe "the timeline" do
    it "builds the entries once: asking twice returns the same objects" do
      built = summary(incidents: [ board_incident(id: 1, cause: nil, opened_at: t("2026-12-01T00:00:00Z")) ])

      expect(built.timeline).to equal(built.timeline)
    end

    it "lists the newest opened_at first, a tie going to the higher id, with exactly the INCIDENT keys" do
      same = t("2026-12-02T00:00:00Z")
      rows = [
        board_incident(id: 1, cause: nil, opened_at: t("2026-12-01T00:00:00Z")),
        board_incident(id: 2, cause: nil, opened_at: same),
        board_incident(id: 3, cause: nil, opened_at: same),
        board_incident(id: 4, cause: nil, opened_at: t("2026-12-03T00:00:00Z"))
      ]

      listed = summary(incidents: rows).incidents

      expect(listed.map { |i| i.fetch("id") }).to eq([ 4, 3, 2, 1 ])
      expect(listed.first.keys).to eq(%w[id check_id title state cause opened_at closed_at ttf_minutes human_minutes found_while_building note github_issue_url])
    end

    it "keeps the evidence for the page but never puts it in the JSON rows" do
      row = board_incident(id: 1, cause: nil, opened_at: t("2026-12-01T00:00:00Z"), evidence: { "status" => 503 })
      result = summary(incidents: [ row ])

      expect(result.timeline.first.evidence).to eq("status" => 503)
      expect(result.incidents.first.keys).not_to include("evidence", "last_failed_at", "classified_at")
    end
  end
```

The timeline. The first example calls `timeline` twice and uses `equal`, which checks that both calls return the very same object, so the list is built once and kept. Then: newest first, a tie to the higher id, exactly the INCIDENT keys. The evidence stays on the page object and never enters the JSON rows.

```ruby
  describe "the connection" do
    it "maps nil, a lost connection and an active one" do
      expect(summary(connection: nil).connection).to eq(:not_connected)
      expect(summary(connection: { status: "lost" }).connection).to eq(:lost)
      expect(summary(connection: { status: "active" }).connection).to eq(:connected)
    end

    it "keeps only the status: nothing else of the connection reaches the JSON or the object" do
      state = { status: "active", expires_at: t("2026-12-04T00:00:00Z"), baseline_total: 150, refresh_reuse_accepted: true }

      result = summary(connection: state)

      expect(result.to_h.to_json).not_to match(/expires_at|baseline_total|refresh_reuse|"150"|150/)
      expect(result.instance_variables.map { |name| result.instance_variable_get(name) }.inspect).not_to include("baseline_total")
    end
  end
```

The connection: nil, lost and active map to three words, and nothing else of the connection (expiry, baseline, reuse flag) is kept or printed.

```ruby
  describe "property: the counter table over random incident sets", :property do
    def random_incidents(rng, id_from: 1)
      Array.new(rng.rand(0..8)) do |index|
        cause = [ nil, "kit", "ours", "infra", "pending" ].sample(random: rng)
        opened = Time.utc(2026, 1, 1) + rng.rand(0..(2 * 365 * 86_400))
        closed = opened + rng.rand(60..(3 * 86_400)) if cause == "pending" || (cause && rng.rand < 0.6)
        board_incident(id: id_from + index, cause: cause, opened_at: opened, closed_at: closed)
      end
    end

    it "agrees with the oracle for both signs over 500 cases, and keeps the extra rules" do
      rng = Random.new(1)

      500.times do |case_number|
        incidents = random_incidents(rng)
        launch = Date.new(2026, 1, 1) + rng.rand(0..400)
        at = Time.utc(2026, 1, 1) + rng.rand(0..(2 * 365 * 86_400))
        expected = oracle(incidents, launch, at)
        signs = build_summary(now: at, launch_date: launch, incidents: incidents).signs
        actual = signs.to_h { |name, sign| [ name.to_s, [ sign.days, sign.state, sign.reset_at ] ] }

        failure = "case #{case_number}"
        expect(actual).to eq(expected), failure
        closed_times = incidents.filter_map(&:closed_at)
        launch_start = Time.utc(launch.year, launch.month, launch.day)
        expect(signs.values.map(&:days).min).to be >= 0, failure
        expect(signs.values.map(&:reset_at)).to all(satisfy { |reset| reset == launch_start || closed_times.include?(reset) }), failure

        # C-5: a closed pending row changes nothing.
        pending_row = board_incident(id: 99, cause: "pending", opened_at: at - 1.day, closed_at: at - 1.hour)
        with_pending = build_summary(now: at, launch_date: launch, incidents: incidents + [ pending_row ]).signs
        expect(with_pending).to eq(signs), "#{failure}: pending"

        # An open incident moves states only, never reset_at or days.
        open_row = board_incident(id: 98, cause: [ nil, "kit", "ours", "infra" ].sample(random: rng), opened_at: at - 1.hour)
        with_open = build_summary(now: at, launch_date: launch, incidents: incidents + [ open_row ]).signs
        expect(with_open.transform_values { |s| [ s.days, s.reset_at ] }).to eq(signs.transform_values { |s| [ s.days, s.reset_at ] }), "#{failure}: open"
      end
    end
  end
```

Property one. 500 seeded random sets of 0 to 8 incidents, with random launch dates and times. `Random.new(1)` is passed in explicitly, so a run is repeatable and no global seed is touched. Each case compares both signs with the oracle. It also checks that days are never negative, that each reset time is the launch start or a real `closed_at`, that adding a closed pending incident changes nothing (C-5), and that adding an open one moves states only. It is pure and in memory, so it is quick.

```ruby
  describe "property: the days arithmetic", :property do
    def zones = [ "UTC", "Asia/Kathmandu", "America/New_York", "Australia/Lord_Howe", "Pacific/Kiritimati" ]

    def days_of(reset, at, zone: nil)
      row = board_incident(id: 1, cause: "kit", opened_at: reset - 1.hour, closed_at: reset)
      reset_in = zone ? reset.in_time_zone(zone) : reset
      row.closed_at = reset_in
      at_in = zone ? at.in_time_zone(zone) : at
      build_summary(now: at_in, launch_date: Date.new(2026, 1, 1), incidents: [ row ]).signs.fetch(:kit).days
    end

    it "equals the UTC date difference, never goes down, adds exactly 1 at each UTC midnight, and ignores the zone (1000 cases)" do
      rng = Random.new(1)

      1000.times do |case_number|
        reset = Time.utc(2026, 1, 1) + rng.rand(0..(300 * 86_400))
        at = if rng.rand < 0.25
          midnight = Time.utc(2026, 1, 1) + rng.rand(0..400) * 86_400
          midnight + rng.rand(-2.0..2.0)
        else
          Time.utc(2026, 1, 1) + rng.rand(0..(400 * 86_400))
        end
        failure = "case #{case_number}: reset #{reset.iso8601(3)} now #{at.iso8601(3)}"

        days = days_of(reset, at)
        expected = at >= reset ? (at.utc.to_date - reset.utc.to_date).to_i : 0
        expect(days).to eq(expected), failure

        expect(days_of(reset, at + rng.rand(0..(3 * 86_400)))).to be >= days, failure

        next_midnight = Time.utc(at.utc.year, at.utc.month, at.utc.day) + 86_400
        before = days_of(reset, next_midnight - 0.001)
        after = days_of(reset, next_midnight)
        expect(after - before).to eq(next_midnight.to_date > reset.utc.to_date ? 1 : 0), failure

        zone = zones.sample(random: rng)
        expect(days_of(reset, at, zone: zone)).to eq(days), "#{failure} in #{zone}"
      end
    end
  end
```

Property two. 1000 cases of the days arithmetic. A quarter of the times are within 2 seconds of a UTC midnight. The days equal the UTC date difference, never go down as time grows, go up by exactly 1 across each midnight, and are the same in five zones, including +05:45 and a +10:30 one.

```ruby
  describe "property: the JSON body", :property do
    it "passes BOARD_JSON and INCIDENT, is sorted, uses one time format, and counts the month right (200 cases)" do
      rng = Random.new(1)
      runs = %w[pass fail error]

      200.times do |case_number|
        incidents = Array.new(rng.rand(0..8)) do |index|
          cause = [ nil, "kit", "ours", "infra", "pending" ].sample(random: rng)
          opened = Time.utc(2026, 10, 1) + rng.rand(0..(120 * 86_400)) + rng.rand
          closed = opened + rng.rand(60..86_400) + rng.rand if cause == "pending" || (cause && rng.rand < 0.6)
          board_incident(id: index + 1, cause: cause, opened_at: opened, closed_at: closed, human_minutes: [ nil, rng.rand(0..90) ].sample(random: rng))
        end
        at = Time.utc(2026, 10, 1) + rng.rand(0..(150 * 86_400)) + rng.rand
        latest = board_checks.select { rng.rand < 0.5 }.to_h do |check|
          [ check.id, BoardHelpers::RunRow.new(check_id: check.id, status: runs.sample(random: rng), ran_at: at - rng.rand(1..86_400) - rng.rand, duration_ms: rng.rand(0..5000)) ]
        end
        body = build_summary(now: at, incidents: incidents, latest_runs: latest).to_h
        failure = "case #{case_number}"

        expect(board_json_problems(body)).to eq([]), failure
        expect(body.fetch("incidents").flat_map { |item| incident_problems(item) }).to eq([]), failure
        opened_list = body.fetch("incidents").map { |item| [ item.fetch("opened_at"), item.fetch("id") ] }
        expect(opened_list).to eq(opened_list.sort.reverse), failure

        times = [ body["generated_at"], *body["signs"].values.map { |s| s["reset_at"] }, *body["checks"].filter_map { |c| c["ran_at"] },
                  *body["incidents"].flat_map { |i| i.values_at("opened_at", "closed_at").compact } ]
        expect(times).to all(match(BoardHelpers::TIME_FORMAT)), failure

        month_start = Time.utc(at.year, at.month, 1)
        month_end = month_start.next_month
        expect(body.dig("month", "incidents")).to eq(incidents.count { |i| i.opened_at >= month_start && i.opened_at < month_end }), failure
      end
    end
  end
```

Property three. 200 cases: the JSON body passes BOARD_JSON, every incident passes INCIDENT, the list is sorted newest first, every time field matches the whole-seconds format, and the month count equals an independent count.

```ruby
  describe "the database loader" do
    let(:ran) { Time.utc(2026, 11, 30, 3, 0, 0) }

    it "reads the manifest checks and the latest CheckRun of each by ran_at, not by id" do
      CheckRun.create!(check_id: "rate_budget", status: "pass", ran_at: ran, duration_ms: 12)
      CheckRun.create!(check_id: "rate_budget", status: "fail", ran_at: ran - 2.hours, duration_ms: 99) # saved later, ran earlier
      CheckRun.create!(check_id: "not_in_manifest", status: "pass", ran_at: ran, duration_ms: 1)

      rows = described_class.build(now: ran + 1.hour).checks

      expect(rows.map(&:id)).to eq(Canary::Manifest.checks.map(&:id))
      expect(rows.find { |row| row.id == "rate_budget" }).to have_attributes(status: "pass", ran_at: ran, duration_ms: 12)
      expect(rows.count { |row| row.status == "never_run" }).to eq(5)
    end

    it "takes the launch date and the check priorities from the manifest" do
      result = described_class.build(now: ran)

      expect(result.to_h.fetch("launch_date")).to eq(Canary::Manifest.launch_date.iso8601)
      expect(result.checks.map(&:priority)).to eq(Canary::Manifest.checks.map(&:priority))
    end

    it "drops the removed check from the rows and ignores its runs when the manifest lists five (AC-040 clause)" do
      five = Canary::Manifest.current.checks.reject { |check| check.id == "rate_budget" }
      allow(Canary::Manifest.current).to receive(:checks).and_return(five)
      CheckRun.create!(check_id: "rate_budget", status: "pass", ran_at: ran, duration_ms: 1)

      expect(described_class.build(now: ran).checks.map(&:id)).to eq(five.map(&:id))
    end

    it "asks the Kit connection seam, and keeps only its status" do
      allow(Canary::KitAccess).to receive(:connection_state).and_return({ status: "lost", baseline_total: 150 })

      expect(described_class.build(now: ran).connection).to eq(:lost)
    end

    it "gives the same signs as the oracle over 20 histories played through the recorder and the owner's classify (at most a few seconds)" do
      rng = Random.new(1)

      20.times do |case_number|
        Incident.delete_all
        CheckRun.delete_all
        clock = Time.utc(2026, 11, 30)
        IncidentHistories.generate(rng, max_steps: 12).each do |step|
          clock += step[:minutes].minutes
          travel_to(clock)
          if step[:op] == :classify
            open_or_closed = Incident.order(:id).to_a
            target = open_or_closed[(step[:pick] * open_or_closed.size).floor]
            target&.update!(cause: step[:cause], classified_at: clock)
          else
            Canary::IncidentRecorder.record(CheckRun.create!(check_id: step[:check_id], status: step[:op].to_s, ran_at: clock, duration_ms: 1))
          end
        end
        travel_to(clock + 1.day)

        stored = Incident.all.to_a
        launch = Canary::Manifest.launch_date
        expected = oracle(stored, launch, Time.now.utc)
        built = described_class.build.signs.to_h { |name, sign| [ name.to_s, [ sign.days, sign.state, sign.reset_at ] ] }

        expect(built).to eq(expected), "case #{case_number}"
      end
    end
  end
end
```

The loader, which is the only part that reads the database. It takes the latest run by `ran_at` (a run saved later but run earlier loses), ignores ids the manifest does not list, takes the launch date and priorities from the manifest, and drops a removed check when the manifest is stubbed to five. The last example plays 20 random histories through `IncidentRecorder` and the owner's classify step, then checks that the signs built from the stored rows equal the oracle. `travel_to` freezes time and the global `after` hook puts it back.

### src/spec/helpers/board_helper_spec.rb
<!-- sha: aeea370b825b -->

Specs for the text formats of the board. Each runs under `Asia/Kathmandu` as `Time.zone`, to prove that every format is UTC whatever the zone is.

```ruby
require "rails_helper"

# The text formats of the board (Scope 5 of the CAP-001 sprint contract). Every one is UTC, whatever Time.zone is.
RSpec.describe BoardHelper, type: :helper do
  around { |example| Time.use_zone("Asia/Kathmandu") { example.run } }

  let(:moment) { Time.utc(2026, 11, 29, 14, 15, 0) }

  it "writes a date as 29 Nov 2026, and a date and time as 29 Nov 2026, 14:15 UTC, in UTC under another Time.zone" do
    zoned = moment.in_time_zone
    late = Time.utc(2026, 11, 29, 20, 30, 0).in_time_zone # already 30 Nov 02:15 in Kathmandu

    expect(helper.board_date(zoned)).to eq("29 Nov 2026")
    expect(helper.board_datetime(zoned)).to eq("29 Nov 2026, 14:15 UTC")
    expect(helper.board_date(late)).to eq("29 Nov 2026")
    expect(helper.board_datetime(late)).to eq("29 Nov 2026, 20:30 UTC")
  end
```

The `around` hook sets a non-UTC zone for each example and puts it back after. The first example takes a time that is already the next day in Kathmandu and checks that the date and time are still UTC.

```ruby
  it "writes the machine time of a <time> tag with a Z and no fraction" do
    expect(helper.board_iso(Time.utc(2026, 11, 29, 14, 15, 0, 900_000).in_time_zone)).to eq("2026-11-29T14:15:00Z")
  end

  it "counts days: 0 days, 1 day, 3 days" do
    expect([ 0, 1, 3 ].map { |n| helper.day_count(n) }).to eq([ "0 days", "1 day", "3 days" ])
  end
```

The `datetime` value has a `Z` and no fraction. Days are counted with the right singular and plural.

```ruby
  it "writes a time to fix as minutes, hours and minutes, or days and hours, and says still open for nil" do
    expect([ 0, 15, 59, 60, 65, 120, 1439, 1440, 1500, 3000, 4380 ].map { |m| helper.time_to_fix(m) }).to eq(
      [ "0 min", "15 min", "59 min", "1 h", "1 h 5 min", "2 h", "23 h 59 min", "1 day", "1 day 1 h", "2 days 2 h", "3 days 1 h" ]
    )
    expect(helper.time_to_fix(nil)).to eq("still open")
  end

  it "writes a duration as milliseconds under one second and seconds with one decimal above" do
    expect([ 0, 45, 999, 1000, 1234, 12_000 ].map { |ms| helper.check_duration(ms) }).to eq([ "0 ms", "45 ms", "999 ms", "1.0 s", "1.2 s", "12.0 s" ])
  end

  it "writes human minutes, and says not recorded yet for nil" do
    expect(helper.human_minutes_text(15)).to eq("15 min")
    expect(helper.human_minutes_text(0)).to eq("0 min")
    expect(helper.human_minutes_text(nil)).to eq("not recorded yet")
  end
```

Time to fix across the edges (0, 59, 60, 65 minutes, 1439, 1440, and days with hours), "still open" for nil, durations under and over a second, and human minutes with "not recorded yet" for nil.

```ruby
  it "gives each sign its fixed title and raises for a name it does not know" do
    expect(helper.sign_title(:kit)).to eq("Days since Kit surprised us")
    expect(helper.sign_title(:ours)).to eq("Days since we surprised ourselves")
    expect { helper.sign_title(:other) }.to raise_error(KeyError)
  end
```

`sign_title` gives the two fixed titles and raises `KeyError` for any other name (`raise_error(KeyError)` checks the class of the error).

```ruby
  it "gives a check row its status key and words, and says Kit connection lost only on token_health when the connection is lost" do
    token = Board::Summary::CheckRow.new(id: "token_health", priority: "must", status: "pass", ran_at: nil, duration_ms: nil)
    other = Board::Summary::CheckRow.new(id: "contract_drift", priority: "must", status: "fail", ran_at: nil, duration_ms: nil)

    expect(helper.check_status(token, :lost)).to eq([ "lost", "Kit connection lost" ])
    expect(helper.check_status(token, :connected)).to eq([ "pass", "pass" ])
    expect(helper.check_status(token, :not_connected)).to eq([ "pass", "pass" ])
    expect(helper.check_status(other, :lost)).to eq([ "fail", "fail" ])
  end
```

`check_status` is called with a row, built with `Board::Summary::CheckRow.new`, and a connection word. Only a `token_health` row with a `:lost` connection gives `["lost", "Kit connection lost"]`. The same row with `:connected` or `:not_connected` and any other row with `:lost` give the stored status and its words.

```ruby
  it "names the causes: Kit, us, infrastructure, cause pending, and investigating for an open one with none" do
    expect([ "kit", "ours", "infra", "pending", nil ].map { |cause| helper.cause_label(cause) }).to eq([ "Kit", "us", "infrastructure", "cause pending", "investigating" ])
  end

  it "names the check statuses, with not run yet for never_run, and shows an unknown one as it is" do
    expect(%w[pass fail error never_run strange].map { |status| helper.status_word(status) }).to eq([ "pass", "fail", "error", "not run yet", "strange" ])
  end

  it "writes the month label as a month name and a year" do
    expect(helper.month_name("2026-11")).to eq("November 2026")
    expect(helper.month_name("2027-01")).to eq("January 2027")
  end

  it "builds the accessible name of a sign from its title, number and state" do
    expect(helper.sign_name("Days since Kit surprised us", 1, "ok")).to eq("Days since Kit surprised us: 1 day, ok")
    expect(helper.sign_name("Days since we surprised ourselves", 0, "investigating")).to eq("Days since we surprised ourselves: 0 days, investigating")
  end
end
```

Cause names, status words (an unknown status is shown as it is), the month name and the accessible name of a sign.

### src/spec/requests/board_json_spec.rb
<!-- sha: 93f2eb097e1a -->

AC-005 and invariant I-04: `/incidents.json` passes BOARD_JSON and every item passes INCIDENT, in every board state, newest first. A request spec calls the app through the whole Rails stack, like an HTTP client. See [request specs](../02-rails.md#rspec).

```ruby
require "rails_helper"

# AC-005, CON-days-since-003 I-04: /incidents.json passes BOARD_JSON and every item passes INCIDENT, in every board
# state, newest first. The schemas are the frozen ones in config/contracts/, read with json_schemer.
RSpec.describe "GET /incidents.json", type: :request do
  before { travel_to(BoardRequests::NOW) }

  def fetch_json
    get "/incidents.json"
    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq("application/json")
    board_json
  end

  def expect_valid(body)
    expect(board_json_problems(body)).to eq([])
    expect(body.fetch("incidents").flat_map { |item| incident_problems(item) }).to eq([])
    opened = body.fetch("incidents").map { |item| [ item.fetch("opened_at"), item.fetch("id") ] }
    expect(opened).to eq(opened.sort.reverse)
    times = [ body["generated_at"], *body["signs"].values.map { |s| s["reset_at"] }, *body["checks"].filter_map { |c| c["ran_at"] },
              *body["incidents"].flat_map { |i| i.values_at("opened_at", "closed_at").compact } ]
    expect(times).to all(match(BoardHelpers::TIME_FORMAT))
  end
```

`before { travel_to(...) }` freezes time for every example. `fetch_json` gets the JSON and checks 200 and the media type. `expect_valid` is the shared check: the body passes BOARD_JSON, every item passes INCIDENT, the list is newest first, and every time matches the whole-seconds format. That last line is the only guard against `.000Z`.

```ruby
  it "with no incidents: 200, passes BOARD_JSON, an empty incidents list and six checks that never ran" do
    body = fetch_json

    expect_valid(body)
    expect(body.fetch("incidents")).to eq([])
    expect(body.fetch("checks").map { |c| c.fetch("status") }).to eq([ "never_run" ] * 6)
    expect(body.fetch("signs").transform_values { |s| [ s["days"], s["state"] ] }).to eq("kit" => [ 3, "ok" ], "ours" => [ 3, "ok" ])
  end
```

State 1, no incidents: an empty list, six checks that never ran, both signs at 3 days from the launch date.

```ruby
  it "with one open unclassified incident: both signs investigating, neither reset" do
    make_open_incident(cause: nil)

    body = fetch_json

    expect_valid(body)
    expect(body.fetch("incidents").map { |i| [ i["state"], i["cause"] ] }).to eq([ [ "open", nil ] ])
    expect(body.fetch("signs").values.map { |s| s["state"] }).to eq(%w[investigating investigating])
    expect(body.fetch("signs").values.map { |s| s["reset_at"] }).to eq([ "2026-11-30T00:00:00Z" ] * 2)
  end
```

State 2, one open unclassified incident: both signs investigating and neither reset.

```ruby
  it "with one closed Kit incident: the Kit sign resets to its closed_at" do
    make_closed_incident(cause: "kit")

    body = fetch_json

    expect_valid(body)
    expect(body.dig("signs", "kit")).to eq("days" => 0, "state" => "ok", "reset_at" => (BoardRequests::NOW - 4.hours).iso8601)
    expect(body.dig("signs", "ours", "reset_at")).to eq("2026-11-30T00:00:00Z")
  end
```

State 3, one closed Kit incident: the Kit sign resets to its `closed_at`.

```ruby
  it "with one closed pending incident: it is listed as pending and neither sign resets" do
    make_closed_incident(cause: "pending")

    body = fetch_json

    expect_valid(body)
    expect(body.fetch("incidents").map { |i| i["cause"] }).to eq([ "pending" ])
    expect(body.fetch("signs").values.map { |s| s["reset_at"] }).to eq([ "2026-11-30T00:00:00Z" ] * 2)
  end
```

State 4, one closed pending incident: listed as pending, nothing resets.

```ruby
  it "with all three together (open, closed Kit, closed pending): valid, newest first, signs as the table says" do
    now = BoardRequests::NOW
    make_closed_incident(check_id: "webhook_round_trip", cause: "kit", opened_at: now - 9.hours, closed_at: now - 8.hours)
    make_closed_incident(check_id: "rate_budget", cause: "pending", opened_at: now - 5.hours, closed_at: now - 4.hours)
    open_row = make_open_incident(check_id: "contract_drift", cause: nil)

    body = fetch_json

    expect_valid(body)
    expect(body.fetch("incidents").map { |i| i["check_id"] }).to eq(%w[contract_drift rate_budget webhook_round_trip])
    expect(body.fetch("incidents").first.fetch("id")).to eq(open_row.id)
    expect(body.dig("signs", "kit")).to include("state" => "investigating", "reset_at" => (now - 8.hours).iso8601)
    expect(body.dig("signs", "ours")).to include("state" => "investigating", "reset_at" => "2026-11-30T00:00:00Z")
  end
```

All three together, newest first, with the signs the table gives.

```ruby
  it "gives each item exactly the INCIDENT keys: no evidence, last_failed_at, classified_at or email" do
    make_closed_incident(cause: "kit", evidence: { "path" => "/x", "email_address" => "a@b.co" })

    keys = fetch_json.fetch("incidents").first.keys

    expect(keys).to match_array(%w[id check_id title state cause opened_at closed_at ttf_minutes human_minutes found_while_building note github_issue_url])
  end
```

Each item has exactly the INCIDENT keys. A stored email in the evidence cannot appear, because there is no evidence key.

```ruby
  it "sends Cache-Control max-age=0, public, must-revalidate and no cookie" do
    get "/incidents.json"

    expect(response.headers["Cache-Control"]).to eq("max-age=0, public, must-revalidate")
    expect(response.headers["Set-Cookie"]).to be_nil
  end
```

The headers: `max-age=0, public, must-revalidate` and no cookie.

```ruby
  it "agrees with the page at one frozen time: signs, states, statuses, month and titles in order" do
    now = BoardRequests::NOW
    make_closed_incident(check_id: "rate_budget", cause: "kit", opened_at: now - 9.hours, closed_at: now - 8.hours, title: "Older one")
    make_open_incident(check_id: "contract_drift", cause: nil)
    make_run("rate_budget", status: "pass")
    make_run("contract_drift", status: "fail")

    get "/incidents.json"
    json = board_json
    get "/"
    page = board_page

    %w[kit ours].each do |sign|
      node = page.at_css(%(section.sign[data-sign="#{sign}"]))
      expect(node.at_css(".sign-days").text.to_i).to eq(json.dig("signs", sign, "days"))
      expect(node.at_css(".sign-state").text.strip).to eq(json.dig("signs", sign, "state"))
    end
    expect(page.css("li.check").map { |li| li["data-check-id"] }).to eq(json["checks"].map { |c| c["id"] })
    expect(page.css("li.check .check-status").map { |s| s["data-status"] }).to eq(json["checks"].map { |c| c["status"] })
    expect(page.at_css(".month-incidents").text.to_i).to eq(json.dig("month", "incidents"))
    expect(page.at_css(".month-human").text.to_i).to eq(json.dig("month", "human_minutes"))
    expect(page.at_css(".month-label").text.strip).to eq(Date.strptime(json.dig("month", "label"), "%Y-%m").strftime("%B %Y"))
    expect(json.dig("month", "median_ttf_minutes")).to eq(60)
    expect(page.at_css(".month-median").text.strip).to eq("1 h")
    expect(page.css("li.incident .incident-title").map { |t| t.text.strip }).to eq(json["incidents"].map { |i| i["title"] })
  end
```

The page and the JSON agree at one frozen time: both signs, the six statuses in order, the month numbers and the incident titles in order. The month label on the page is compared with the label in the JSON (turned into a month name with `Date.strptime`), not with a literal, so the spec does not depend on the month it was written in. The JSON median is 60, and the page must say "1 h" for it. The page is parsed with Nokogiri and read by class names.

```ruby
  describe "when the manifest lists five checks (AC-040, the removal clause at the board)" do
    it "shows five rows on the page and five checks in the JSON, whatever CheckRun rows exist" do
      all_checks = Canary::Manifest.current.checks
      five = all_checks.reject { |check| check.id == "rate_budget" }
      allow(Canary::Manifest.current).to receive(:checks).and_return(five)
      all_checks.each { |check| make_run(check.id) }

      get "/incidents.json"
      expect(board_json.fetch("checks").map { |c| c["id"] }).to eq(five.map(&:id))
      get "/"
      expect(board_page.css("li.check").map { |li| li["data-check-id"] }).to eq(five.map(&:id))
    end
  end
```

The AC-040 removal clause at the board. The manifest is stubbed to five checks while the database holds runs of all six. The page shows five rows and the JSON five checks.

```ruby
  describe "scale" do
    it "makes a handful of queries however many incidents and runs there are (500 incidents, 100 runs per check)" do
      now = BoardRequests::NOW
      rows = Array.new(500) do |index|
        opened = now - (index + 2).hours
        { check_id: "contract_drift", title: "Row #{index}", note: "n", cause: %w[kit ours infra pending].fetch(index % 4),
          opened_at: opened, closed_at: opened + 10.minutes, last_failed_at: opened }
      end
      Incident.insert_all(rows)
      runs = Canary::Manifest.current.checks.flat_map do |check|
        Array.new(100) { |index| { check_id: check.id, status: "pass", ran_at: now - (index + 1).minutes, duration_ms: 10 } }
      end
      CheckRun.insert_all(runs)

      [ "/incidents.json", "/" ].each do |path|
        queries = []
        callback = ->(*, payload) { queries << payload[:sql] unless %w[SCHEMA TRANSACTION].include?(payload[:name]) }
        ActiveSupport::Notifications.subscribed(callback, "sql.active_record") { get path }

        expect(response).to have_http_status(:ok)
        expect(queries.size).to be <= 10, "#{path} made #{queries.size} queries:\n#{queries.join("\n")}"
        # Review 41: the board never loads every CheckRun. Each read of check_runs names one check and takes one row.
        run_reads = queries.select { |sql| sql.match?(/FROM "check_runs"/i) }
        expect(run_reads.size).to eq(Canary::Manifest.current.checks.size), "#{path} read check_runs #{run_reads.size} times"
        run_reads.each { |sql| expect(sql).to match(/"check_id" = .+LIMIT/im), "unbounded check_runs read: #{sql}" }
      end
    end
  end
end
```

Scale. 500 incidents and 100 runs of each check are inserted in bulk. The spec counts SQL queries with `ActiveSupport::Notifications` and asserts that each of `/` and `/incidents.json` makes at most 10, so the count does not grow with the data. It counts queries and never measures time. It also reads the SQL itself: the board makes exactly one read of `check_runs` per manifest check, and each read has `"check_id" = ... LIMIT`, so no read loads every run (review item 41).

### src/spec/config/active_record_encryption_spec.rb
<!-- sha: aee1cdcd44ad -->

Examples for the key rules in `ActiveRecordEncryptionKeys.resolve`: test, development and production, a blank production variable, the image-build case, and a scan that no key is written in a committed file.

```ruby
require "rails_helper"
```

Loads the Rails test setup.

```ruby
# SPEC section 5.3 and sprint CAP-002 resolution 11: where the Active Record encryption keys come from.
RSpec.describe ActiveRecordEncryptionKeys do
  let(:generator_a) { ActiveSupport::KeyGenerator.new("secret-key-base-a") }
  let(:generator_b) { ActiveSupport::KeyGenerator.new("secret-key-base-b") }
  let(:names) { described_class::VARIABLES.values }
  let(:full_env) { names.to_h { |name| [ name, "value-of-#{name}" ] } }
```

The group. The comment names the rule under test. `generator_a` and `generator_b` are two key generators built from different secrets, so a spec can show keys change with the secret. `names` is the three environment variable names. `full_env` is a hash that gives each name a value shaped `value-of-<name>`, so a spec can tell which variable a key came from.

```ruby
  def resolve(env: {}, rails_env: "production", generator: generator_a, **options)
    described_class.resolve(env: env, rails_env: rails_env, key_generator: generator, **options)
  end
```

A shortcut for the call every example makes. It passes the environment, the Rails environment name (production unless told), and the first generator, and forwards extra keywords such as `build:`.

```ruby
  it "stops a production boot with a blank variable, naming it and nothing else" do
    names.each do |name|
      env = full_env.merge(name => "  ")
      expect { resolve(env: env) }.to raise_error(RuntimeError) do |error|
        expect(error.message).to include(name)
        expect(error.message).not_to include("value-of")
      end
    end
    expect { resolve(env: {}) }.to raise_error(RuntimeError, /#{names.join('.*')}/)
  end
```

For each of the three names in turn, it takes the full environment and blanks that one variable to two spaces. `resolve` must raise a `RuntimeError`, and in the block the message must contain that variable's name and none of the `value-of` text, so a set variable's value never reaches the error. The last line gives an empty environment and expects the message to list all three names in order.

```ruby
  it "uses the three variables in production, and the build placeholder only while the image is built" do
    expect(resolve(env: full_env).values).to eq(names.map { |name| "value-of-#{name}" })
    expect(resolve(env: {}, build: true).values).to all(match(/\A\h{64}\z/))
  end
```

In production with the full environment the keys are exactly the three values, in order. With an empty environment and `build: true` (the Docker image build) it still answers, and each key is 64 hex characters, which are derived keys and not a real secret.

```ruby
  it "uses the variables in development when all three are set, else keys derived from the checkout's own secret" do
    expect(resolve(env: full_env, rails_env: "development").values).to eq(full_env.values)

    derived = resolve(env: full_env.except(names.first), rails_env: "development")
    expect(derived.values).to all(match(/\A\h{64}\z/))
    expect(derived.values.uniq.size).to eq(3)
    expect(derived).to eq(resolve(env: {}, rails_env: "development"))
    expect(derived).not_to eq(resolve(env: {}, rails_env: "development", generator: generator_b))
  end
```

In development with all three set, the keys are those values. Remove the first variable and it falls back to derived keys: all 64 hex characters, three different ones, equal to what an empty environment gives, and different when the generator (the checkout's secret) differs. So development never mixes a partial set with derived keys.

```ruby
  it "uses fixed throwaway keys in test, whatever the environment says" do
    expect(resolve(env: full_env, rails_env: "test")).to eq(described_class::TEST_KEYS)
  end
```

In test, even with a full environment, `resolve` returns exactly `TEST_KEYS`. The environment cannot change the test keys.

```ruby
  it "has no key written in development.rb or production.rb, and no other long literal in the initializer" do
    %w[development production].each do |name|
      text = File.read(Rails.root.join("config/environments/#{name}.rb"))
      expect(text).not_to match(/encryption/i)
      expect(text).not_to match(/\h{32,}/)
    end
    source = File.read(Rails.root.join("config/initializers/active_record_encryption.rb"))
    literals = source.scan(/"[^"\s]{24,}"/).reject { |literal| literal.include?("test-only") || literal.include?("ACTIVE_RECORD") || literal.include?("days-since/") }
    expect(literals).to eq([])
  end
```

Reads `development.rb` and `production.rb` as text. Neither may mention encryption nor hold a 32-or-more hex run, so no key is committed there. Then it reads the initializer and collects every quoted string of 24 or more non-space characters. Only the test-only keys, the variable names and the `days-since/` purpose strings are allowed, so the remaining list must be empty: no stray secret-looking literal.

```ruby
  it "has the test keys applied to Active Record, with unencrypted data refused" do
    expect(ActiveRecord::Encryption.config.primary_key).to eq(described_class::TEST_KEYS[:primary_key])
    expect(ActiveRecord::Encryption.config.support_unencrypted_data).to be(false)
  end
end
```

Looks at the live Active Record configuration. The primary key is the test key, and `support_unencrypted_data` is `false`, which proves the initializer ran and plain text in an encrypted column is refused.

### src/spec/lib/kit/oauth_spec.rb
<!-- sha: 41b8dd16050d -->

Examples for `Kit::OAuth` on its own: the exact request bodies for the code exchange and the refresh, the authorize URL, and `configured?`.

```ruby
require "rails_helper"
```

Loads the Rails test setup.

```ruby
# CON-001 section 1.2 and section 7 (rows kit.oauth.token, kit.oauth.refresh, kit.oauth.refresh_reuse): the shape of
# each request. The mapping of Kit's answers is in client_spec.rb (CON-001 I-04).
RSpec.describe Kit::OAuth do
  include_context "fake kit env"
```

The group, with the fake Kit environment shared context.

```ruby
  let(:oauth) { described_class.new(logger: Logger.new(nil)) }
```

An OAuth object that logs nowhere.

```ruby
  it "exchanges a code with exactly the keys of the captured request, JSON, and no Authorization header" do
    posts = stub_token_url(oauth_response(kit_oauth_body("oauth_token")))

    body = oauth.exchange_code(code: "abc-code-123")

    expect(a_request(:post, KitOauthHelpers::TOKEN_URL).with(headers: { "Content-Type" => "application/json" })).to have_been_made.once
    request_body = posts.last
    expect(request_body.keys).to match_array(kit_fixture("oauth_token").dig("_capture", "request_body").keys)
    expect(request_body).to include(
      "client_id" => "fake-client-id", "client_secret" => "fake-client-secret-ZZZ", "grant_type" => "authorization_code",
      "code" => "abc-code-123", "redirect_uri" => "https://rails.example.test/auth/kit/callback"
    )
    expect(a_request(:post, KitOauthHelpers::TOKEN_URL).with { |req| req.headers.key?("Authorization") }).not_to have_been_made
    expect(body).to include("access_token" => "access-new-1", "refresh_token" => "refresh-new-1")
  end
```

The first example. `stub_token_url` makes WebMock answer the token URL with the captured code-exchange body and gives back the array it records request bodies into. `oauth.exchange_code(code: "abc-code-123")` makes the call. The first `expect` checks exactly one POST went out with a JSON content type. `request_body` is the last body we sent; its keys must equal the keys of the request Kit's real capture recorded (so we send nothing extra and omit nothing). The `include` checks each value: the fake client id and secret from the environment, `authorization_code`, the code we passed and the redirect URI. The next `expect` proves no request carried an `Authorization` header, because the token URL takes the secret in the body. The last line checks the returned body holds the stubbed tokens.

```ruby
  it "refreshes with exactly the keys of the captured refresh request, and returns the validated body" do
    posts = stub_token_url(oauth_response)

    body = oauth.refresh(refresh_token: "refresh-old")
    request_body = posts.last

    expect(request_body.keys).to match_array(kit_fixture("oauth_token.refresh").dig("_capture", "request_body").keys)
    expect(request_body).to include("grant_type" => "refresh_token", "refresh_token" => "refresh-old", "client_id" => "fake-client-id")
    expect(body["expires_in"]).to eq(172_800)
  end
```

Stubs the token URL with the default refresh body and calls `refresh` with an old token. The keys of what we sent must match the captured refresh request. The `include` checks `grant_type` is `refresh_token`, the old token is sent, and the client id is the fake one. The last `expect` checks the returned body kept Kit's `expires_in` of 172800, the validated body being handed back unchanged.

```ruby
  it "sends the reuse probe as the same request as the refresh, and checks it against the code-exchange shape" do
    posts = stub_token_url(oauth_response(kit_oauth_body("oauth_token.refresh_reused")))

    body = oauth.refresh_again(refresh_token: "refresh-old")
    request_body = posts.last

    expect(request_body).to include("grant_type" => "refresh_token", "refresh_token" => "refresh-old")
    expect(body["expires_in"]).to eq(172_799)
  end
```

Stubs the token URL with the captured reuse answer and calls `refresh_again`, the probe. The request must have `grant_type` `refresh_token` and carry the token we pass, which is the same shape as a normal refresh. The answer is checked against the code-exchange schema, and `expires_in` 172799 shows the second captured body, not the first, came back.

```ruby
  it "names the missing setting, never a value, when the environment is incomplete" do
    with_env("KIT_CLIENT_SECRET" => "") do
      expect { oauth.refresh(refresh_token: "refresh-old") }.to raise_error(Kit::Error, "KIT_CLIENT_SECRET is not set")
    end
    expect(a_request(:any, /.*/)).not_to have_been_made
  end
```

`with_env` blanks `KIT_CLIENT_SECRET` for the block only. The call must raise `Kit::Error` whose message is exactly "KIT_CLIENT_SECRET is not set": it names the variable and holds no value. The last `expect` proves nothing was sent, so a half-configured app never posts a request.

```ruby
  describe ".authorize_url" do
    it "is the Kit consent URL with exactly four parameters, URL encoded" do
      url = URI.parse(described_class.authorize_url(state: "st ate+/="))
      query = URI.decode_www_form(url.query).to_h

      expect("#{url.scheme}://#{url.host}#{url.path}").to eq("https://app.kit.com/oauth/authorize")
      expect(query).to eq(
        "client_id" => "fake-client-id", "response_type" => "code",
        "redirect_uri" => "https://rails.example.test/auth/kit/callback", "state" => "st ate+/="
      )
      expect(a_request(:any, /.*/)).not_to have_been_made
    end
```

A group for the pure URL builder, with its one example. The example passes a state that needs URL encoding (`st ate+/=`) and parses the result. It checks the scheme, host and path are exactly `https://app.kit.com/oauth/authorize`, and that the query decodes to exactly four parameters: client id, `response_type=code`, the redirect URI and the state with its odd characters intact. The last line proves building the URL sends no request.

```ruby
    it "reports whether it is configured" do
      expect(described_class).to be_configured
      with_env("KIT_REDIRECT_URI" => " ") { expect(described_class).not_to be_configured }
      with_env("KIT_CLIENT_ID" => nil) { expect(described_class).not_to be_configured }
    end
  end
end
```

`configured?` is true with the fake environment. A blank redirect URI (`" "`) makes it false, and so does a missing client id (`nil` removes the variable for the block). Each `with_env` restores the variable afterwards.

### src/spec/models/kit_connection_spec.rb
<!-- sha: f2b45191e201 -->

Examples for `KitConnection`: encryption in the file, validations and `.current`.

```ruby
require "rails_helper"
```

Loads the Rails test setup.

```ruby
# CON-001 I-08: the tokens are never in the database as plain text. Plus the validations and the "current" rule.
RSpec.describe KitConnection do
  let(:access) { "ACCESS-PLAINTEXT-MARKER-1" }
  let(:refresh) { "REFRESH-PLAINTEXT-MARKER-2" }
  let(:markers) { [ access, refresh ] }
```

The group. The comment names the rule (I-08: tokens are never plain in the database) and the other two topics. `access` and `refresh` are two marker strings no real token could equal, and `markers` lists both, so a scan for them finds any plain copy.

```ruby
  def build(**attributes)
    described_class.new({ kit_account_id: 3_026_017, access_token: access, refresh_token: refresh, expires_at: 2.days.from_now, baseline_total: 2 }.merge(attributes))
  end
```

Builds, without saving, a connection for account 3026017 with the two marker tokens, an expiry two days away and a baseline of 2. Any keyword overrides a default, so each example changes only what it is about.

```ruby
  # Reads every row of a table straight from SQLite, so Active Record's decryption is out of the way, and names each
  # column that holds one of the markers as plain text. This is the detector for I-08.
  def plaintext_columns(table, connection: KitRecord.connection)
    connection.select_all("SELECT * FROM #{table}").flat_map do |row|
      row.select { |_column, value| markers.any? { |marker| value.to_s.include?(marker) } }.keys
    end.uniq
  end
```

Reads every row of the table straight from SQLite with `select_all`, which skips Active Record's decryption. For each row it keeps the columns whose value contains a marker and returns their names. An empty list means no token is stored in plain text. This is the detector for I-08.

```ruby
  describe "encryption at rest (I-08)" do
    it "stores both tokens as encrypted payloads, and reads the plain text back through the model" do
      row = build.tap(&:save!)

      %w[access_token refresh_token].each do |column|
        raw = KitRecord.connection.select_value("SELECT #{column} FROM kit_connections WHERE id = #{row.id}")
        expect(raw).not_to include(*markers)
        expect(JSON.parse(raw)).to include("p", "h") # an Active Record encrypted payload: p is the data, h the headers
      end
      expect(row.reload.access_token).to eq(access)
      expect(row.refresh_token).to eq(refresh)
      expect(plaintext_columns("kit_connections")).to eq([])
      expect(KitRecord.connection.select_all("SELECT * FROM kit_connections").to_a.to_json).not_to include(*markers)
    end
```

A group, and its first example. It saves a row, then for each token column reads the raw stored value. The raw value must not contain the markers and must parse as JSON with `p` and `h` keys, which is how an Active Record encrypted payload looks. Reading through the model gives both plain tokens back. `plaintext_columns` finds nothing, and the whole raw table converted to JSON holds no marker either.

```ruby
    it "uses a different ciphertext each time (not deterministic)" do
      first = build.tap(&:save!)
      second = build(kit_account_id: 1, access_token: access).tap(&:save!)

      raw = ->(id) { KitRecord.connection.select_value("SELECT access_token FROM kit_connections WHERE id = #{id}") }
      expect(raw.call(first.id)).not_to eq(raw.call(second.id))
    end
```

Saves two rows with the same access token (different accounts, as the account must be unique). The `raw` lambda reads one row's stored value by id. The two stored values must differ, proving the same token encrypts differently each time, so a stolen file shows no equal tokens.

```ruby
    it "notices plain text in a shadow table without encryption (the detector itself works)" do
      KitRecord.connection.create_table(:kit_shadow, temporary: true) { |t| t.text :access_token }
      KitRecord.connection.execute("INSERT INTO kit_shadow (access_token) VALUES ('#{access}')")

      expect(plaintext_columns("kit_shadow")).to eq([ "access_token" ])
    end
```

A check that the detector works, so an empty result above means something. It makes a temporary table with an `access_token` column, writes a plain marker into it, and `plaintext_columns` must report `access_token`. A detector that never fires would pass every earlier example for the wrong reason.

```ruby
    it "refuses to read a plain text value from the column: unencrypted data is not supported" do
      build.save!
      KitRecord.connection.execute("UPDATE kit_connections SET access_token = '#{access}'")

      expect { described_class.first.access_token }.to raise_error(ActiveRecord::Encryption::Errors::Decryption)
    end
```

Saves a row, then overwrites the raw column with a plain marker using SQL, bypassing the model. Reading `access_token` back must raise `ActiveRecord::Encryption::Errors::Decryption`. That is `support_unencrypted_data = false` at work: plain text is an error, not silently accepted.

```ruby
    it "hides both tokens from inspect, and the filter list names them" do
      row = build.tap(&:save!)

      expect(row.inspect).not_to include(*markers)
      expect(described_class.filter_attributes).to include(:access_token, :refresh_token)
    end
```

`inspect` of a saved row must contain neither marker, so a log line or console print cannot show a token. The class's `filter_attributes` list must name both columns.

```ruby
    # Transactional tests share one connection and never commit, so the raw file only holds the row when they are off.
    describe "in the SQLite file" do
      self.use_transactional_tests = false
      after { described_class.delete_all }

      it "has the plain token in neither the database file nor its write-ahead log, after a checkpoint" do
        build.save!
        KitRecord.connection.execute("PRAGMA wal_checkpoint(TRUNCATE)")
        base = KitRecord.connection_db_config.database

        files = [ base, "#{base}-wal" ].select { |path| File.exist?(path) }
        expect(files).to include(base)
        files.each { |path| expect(File.binread(path)).not_to include(*markers) }
        expect(File.binread(base)).to include("kit_connections") # the scan looked at the right file
      end
    end
  end
```

A nested group that switches transactional tests off (the comment says why: the row must really be written to see it in the file) and deletes rows afterwards. Its example saves a row, runs `wal_checkpoint(TRUNCATE)` so SQLite moves recent writes from the write-ahead log into the main file, and finds the database path from the config. Of the main file and its `-wal` file, the ones that exist must include the main file, and none may contain a marker. The last line checks the main file contains the text `kit_connections`, proving the scan read the right file.

```ruby
  describe "validations" do
    it "accepts active and lost, and nothing else" do
      expect(build(status: "active")).to be_valid
      expect(build(status: "lost")).to be_valid
      expect(build(status: "paused")).not_to be_valid
    end
```

A group on the validation rules, and its first example. A row with status `active` is valid, `lost` is valid, and `paused` is not.

```ruby
    it "needs kit_account_id (unique), expires_at and baseline_total" do
      build.save!

      expect(build).not_to be_valid # same account id
      expect(build(kit_account_id: 7, expires_at: nil)).not_to be_valid
      expect(build(kit_account_id: 7, baseline_total: nil)).not_to be_valid
      expect(build(kit_account_id: 7, baseline_total: -1)).not_to be_valid
      expect(build(kit_account_id: 7)).to be_valid
    end
```

Saves one row, then checks: building the same account again is invalid (uniqueness), a new account without `expires_at` is invalid, a new account with no baseline or a negative baseline is invalid, and a new account with the defaults is valid.

```ruby
    it "defaults to active, with refresh_reuse_accepted not yet observed" do
      row = build.tap(&:save!).reload

      expect([ row.status, row.refresh_reuse_accepted ]).to eq([ "active", nil ])
    end
  end
```

Saves and reloads a row that set neither field. The status must come back `active` and the reuse flag `nil`, the database defaults, meaning "not tested yet".

```ruby
  describe ".current" do
    it "is nil with no rows, the active row when there is one, else the row touched last" do
      expect(described_class.current).to be_nil

      older = build(kit_account_id: 1, status: "lost").tap(&:save!)
      newer = build(kit_account_id: 2, status: "lost").tap(&:save!)
      expect(described_class.current).to eq(newer)

      older.update!(status: "active")
      expect(described_class.current).to eq(older)
    end
  end
end
```

A group on the lookup rule, with one example that walks through three situations. With no rows `current` is `nil`. After saving two lost rows it answers the one touched last (`newer`). After the older one is set `active` it answers that one, because an active row always wins.

### src/spec/requests/admin_kit_connection_spec.rb
<!-- sha: 37a37ae68449 -->

Examples for what the owner and the board see: the `/admin` Kit panel in its three states, no token anywhere in the page, and `Canary::KitAccess` against real rows with no stubs.

```ruby
require "rails_helper"
```

Loads the Rails test setup.

```ruby
# Sprint CAP-002 amendments 13, 23 and 29: the Kit panel at the top of /admin and the board facts from a real row.
# The basic auth rules themselves are in admin_incidents_spec.rb and admin_rate_limit_spec.rb.
RSpec.describe "The Kit connection on /admin and on the board", type: :request do
  let(:auth) { { "Authorization" => ActionController::HttpAuthentication::Basic.encode_credentials("admin", "spec-admin-pw") } }
```

The group, a request spec. `auth` is the Basic Auth header for the admin password the `around` hook sets. `panel` requests `/admin` with it, expects 200, and returns the squished text of the `section.kit-connection` element, so an example can look at the panel alone.

```ruby
  around { |example| with_env("ADMIN_PASSWORD" => "spec-admin-pw") { example.run } }
```

Sets the admin password for each example.

```ruby
  def panel
    get "/admin", headers: auth
    expect(response).to have_http_status(:ok)
    Nokogiri::HTML(response.body).at_css("section.kit-connection").text.squish
  end
```

Opens `/admin` and returns the text of the Kit panel.

```ruby
  describe "the /admin panel" do
    it "says Not connected to Kit, with a link to /auth/kit, when there is no connection" do
      expect(panel).to include("Not connected to Kit")
      expect(response.body).to include(%(href="/auth/kit"))
    end
```

A group for the panel, and its first example. With no row stored, the panel text says "Not connected to Kit" and the page has a link to `/auth/kit` to start.

```ruby
    it "says Connected to Kit account 3026017 with the expiry time in UTC and the reuse flag as words" do
      row = make_connection(expires_at: Time.utc(2026, 11, 29, 14, 6, 59), refresh_reuse_accepted: true)

      expect(panel).to include("Connected to Kit account 3026017", "29 Nov 2026 14:06 UTC", "Refresh token reuse: accepted")
      row.update!(refresh_reuse_accepted: false)
      expect(panel).to include("Refresh token reuse: refused")
      row.update!(refresh_reuse_accepted: nil)
      expect(panel).to include("Refresh token reuse: not tested yet")
    end
```

Stores an active row that expires on 29 Nov 2026 at 14:06:59 UTC with reuse accepted. The panel must say "Connected to Kit account 3026017", the expiry as `29 Nov 2026 14:06 UTC` (the seconds are dropped) and `Refresh token reuse: accepted`. Updating the flag to `false` must show `refused`, and `nil` must show `not tested yet`, so all three flag states are words.

```ruby
    it "says Kit connection lost, with a link to reconnect, for a lost row" do
      make_connection(status: "lost")

      expect(panel).to include("Kit connection lost")
      expect(response.body).to include(%(href="/auth/kit"))
    end
```

A lost row gives the text "Kit connection lost" and still links to `/auth/kit`, so the owner can connect again.

```ruby
    it "never shows a token, a prefix of one, the encrypted column or the word access_token" do
      make_connection(access_token: "ACCESSTOKENSECRET1234", refresh_token: "REFRESHTOKENSECRET5678")
      encrypted = KitRecord.connection.select_value("SELECT access_token FROM kit_connections")

      panel

      expect(response.body).not_to include("ACCESSTOKEN", "REFRESHTOKEN", "ACCES", "REFRES", "access_token", "refresh_token", encrypted[0, 20])
    end
  end
```

Stores a row with recognisable fake tokens and reads the stored (encrypted) access token with SQL. After loading the panel, the page body must hold neither token, nor their first five letters, nor the words `access_token` or `refresh_token`, nor the first 20 characters of the encrypted value. So no form of a token reaches the page.

```ruby
  describe "Canary::KitAccess (sprint amendment 23)" do
    it "answers nil with no connection, and exactly five facts (the four of the board plus the connection id), no token, with one" do
      expect(Canary::KitAccess.connection_state).to be_nil

      make_connection(access_token: "ACCESSTOKENSECRET1234", refresh_reuse_accepted: false)

      state = Canary::KitAccess.connection_state
      expect(state.keys).to eq(%i[status expires_at refresh_reuse_accepted baseline_total id])
      expect(state.values.map(&:to_s).join).not_to include("ACCESSTOKEN")
      expect(state).to include(status: "active", refresh_reuse_accepted: false, baseline_total: 2)
    end
```

A group for the checks' door to the connection, with its first example. With no row `connection_state` is `nil`. After storing a row, it returns a hash whose keys are exactly status, expires_at, refresh_reuse_accepted, baseline_total and id, in that order (Part B added `id`, so a milestone row can be matched to its connection, and the example's name says five facts now). The text of its values holds no token, and the values are `active`, `false` and 2.

```ruby
    it "builds a client from the fresh token, and raises the typed errors with no Kit call" do
      expect { Canary::KitAccess.client }.to raise_error(Kit::NotConnected)
      make_connection(status: "lost")
      expect { Canary::KitAccess.client }.to raise_error(Kit::ConnectionLost)
      KitConnection.delete_all
      make_connection(access_token: "access-live", expires_at: 3.days.from_now)

      client = Canary::KitAccess.client

      expect(client).to be_a(Kit::Client)
      expect(client.connection.headers["Authorization"]).to eq("Bearer access-live")
      expect(a_request(:any, /.*/)).not_to have_been_made
    end
```

With no row `client` raises `Kit::NotConnected`; with a lost row it raises `Kit::ConnectionLost`. After the rows are deleted and a healthy row with 3 days left is stored, `client` returns a `Kit::Client` whose `Authorization` header is `Bearer access-live`, the stored token. The last line proves none of this called Kit.

```ruby
    it "shows the board's connected, lost and not connected phrases from a real row, without any stub" do
      get "/"
      expect(response.body).to include("Kit not connected")

      row = make_connection
      get "/"
      expect(response.body).not_to include("Kit not connected", "Kit connection lost")
      expect(Nokogiri::HTML(response.body).css("[data-connection]")).to be_empty # no connection banner at all
      expect(response).to have_http_status(:ok)

      row.update!(status: "lost")
      make_check_run_for_board
      get "/"
      expect(response.body).to include("Kit connection lost")
    end
```

Uses the real public board and real rows. With no row the board says "Kit not connected". With an active row neither phrase is present, there is no element with a `data-connection` attribute, and the page is 200. When the row becomes lost and one check run exists, the board says "Kit connection lost".

```ruby
    def make_check_run_for_board
      CheckRun.create!(check_id: "token_health", status: "pass", evidence: {}, ran_at: Time.current)
    end
  end
end
```

Creates a check run so the board has something to show.

### src/spec/requests/auth_kit_spec.rb
<!-- sha: f324974af760 -->

Request specs for the OAuth connect flow: the authorize redirect, the state check on the callback, the connect with real fixtures, the failure pages, the log, and the routes. Kit is stubbed with WebMock.

```ruby
require "rails_helper"
```

Loads the Rails test setup.

```ruby
# AC-011 and CON-001 I-11: the state check on the OAuth callback. Plus the happy path with the real fixtures (the local
# evidence for AC-010), the failure paths and the log. Kit is WebMock only; every token is a fake string.
RSpec.describe "Kit OAuth connect", type: :request do
  include_context "fake kit env"
```

The group, a request spec, with the fake Kit environment (fake client id and secret, the redirect URI `https://rails.example.test/auth/kit/callback`) applied by the shared context. The `around` hook below sets the admin password. `auth` is the Basic Auth header built from it. `start!` calls `/auth/kit` with the header and returns the `state` it finds in the redirect, so an example can then play the part of Kit's return trip. `stub_kit_connect` stubs the three Kit calls of a good connect.

```ruby
  let(:auth) { { "Authorization" => ActionController::HttpAuthentication::Basic.encode_credentials("admin", "spec-admin-pw") } }
  let(:expired_text) { "This sign-in link expired. Start again." }
```

The Basic Auth header for the admin password.

```ruby
  around { |example| with_env("ADMIN_PASSWORD" => "spec-admin-pw") { example.run } }
```

Sets the admin password for each example.

```ruby
  def start!
    get "/auth/kit", headers: auth
    Rack::Utils.parse_query(URI.parse(response.location).query)["state"]
  end
```

Calls `/auth/kit` and returns the state in the redirect.

```ruby
  # Stubs the three Kit calls of a connect; returns the array of token request bodies.
  def stub_kit_connect
    posts = stub_token_url(oauth_response(kit_oauth_body("oauth_token", access: "access-new-1", refresh: "refresh-new-1")))
    stub_request(:get, KitOauthHelpers::ACCOUNT_URL).to_return(status: 200, body: kit_body("account_get").to_json)
    stub_request(:get, KitOauthHelpers::TOTAL_URL).to_return(status: 200, body: kit_body("subscribers_list.total_count").to_json)
    posts
  end
```

Stubs the three Kit calls of a connect and returns the token-request array.

```ruby
  describe "GET /auth/kit" do
    it "redirects to Kit's consent screen with exactly client_id, response_type, redirect_uri and a fresh 32 byte state" do
      get "/auth/kit", headers: auth

      location = URI.parse(response.location)
      query = Rack::Utils.parse_query(location.query)
      expect(response).to have_http_status(:found)
      expect("#{location.scheme}://#{location.host}#{location.path}").to eq("https://app.kit.com/oauth/authorize")
      expect(query.except("state")).to eq(
        "client_id" => "fake-client-id", "response_type" => "code", "redirect_uri" => "https://rails.example.test/auth/kit/callback"
      )
      expect(query["state"]).to match(/\A[A-Za-z0-9_-]{43,}\z/)
      expect(start!).not_to eq(query["state"])
    end
```

A group for the start of the flow, and its first example. With the admin header, `/auth/kit` answers 302 to `https://app.kit.com/oauth/authorize`. Apart from `state`, the query is exactly the fake client id, `response_type=code` and the fake redirect URI. The state is 43 or more URL-safe characters (32 random bytes), and a second call to `start!` gives a different state, so each sign-in has its own.

```ruby
    it "ignores every request parameter: the Location is built from the environment and a code constant only" do
      get "/auth/kit?redirect_uri=https://evil.example&host=evil.example&client_id=evil", headers: auth

      expect(response.location).to start_with("https://app.kit.com/oauth/authorize?client_id=fake-client-id&response_type=code&redirect_uri=https%3A%2F%2Frails.example.test")
      expect(response.location).not_to include("evil")
    end
```

Sends `redirect_uri`, `host` and `client_id` parameters pointing at an evil host. The redirect must still begin with the exact Kit URL built from our own environment, and nowhere contain the word `evil`, so nothing in the request can steer the redirect.

```ruby
    it "answers 401 with no state in the session when the admin password is missing or wrong" do
      get "/auth/kit"
      expect(response).to have_http_status(:unauthorized)

      get "/auth/kit", headers: { "Authorization" => ActionController::HttpAuthentication::Basic.encode_credentials("admin", "nope") }
      expect(response).to have_http_status(:unauthorized)
      get "/auth/kit/callback", params: { state: "x", code: "abc-code-123" }
      expect(response).to have_http_status(:unprocessable_content) # no state was ever stored for this browser
    end
```

A request with no credentials is 401. A request with a wrong password is 401. Then the callback is called with a made-up state and a code, with no stored state: it answers 422, so nothing the two refused calls did left a state behind that could be matched.

```ruby
    it "answers a plain 503 page and no redirect when the client id or the redirect URI is blank" do
      %w[KIT_CLIENT_ID KIT_REDIRECT_URI].each do |name|
        with_env(name => "") do
          get "/auth/kit", headers: auth
          expect(response).to have_http_status(:service_unavailable)
          expect(response.location).to be_nil
          expect(response.body).to include("Kit sign-in is not configured here")
        end
      end
    end
```

For each of `KIT_CLIENT_ID` and `KIT_REDIRECT_URI`, `with_env` blanks it. `/auth/kit` then answers 503, has no `Location` header and shows "Kit sign-in is not configured here", instead of redirecting to a broken Kit URL.

```ruby
    it "sets a session cookie that is SameSite=Lax, so it comes back on the cross-site return from Kit" do
      get "/auth/kit", headers: auth

      expect(response.headers["Set-Cookie"].to_s.downcase).to include("samesite=lax")
    end
  end
```

After `/auth/kit` the `Set-Cookie` header (lowercased) must contain `samesite=lax`. Lax lets the browser send the session cookie on the top-level return from Kit, which is how the state is found again.

```ruby
  describe "the state check on the callback (AC-011)" do
```

A group for AC-011. A helper in this group, `expect_refused_without_side_effects`, asserts the callback answered 422 with the expired page, stored no row, made no Kit request and showed no secret.

```ruby
    # Every example below: 422, the expired page with a link back, no Kit request at all, no row, no state left.
    def expect_refused_without_side_effects
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include(expired_text)
      expect(response.body).to include(%(href="/auth/kit"))
      expect(a_request(:any, /.*/)).not_to have_been_made
      expect(KitConnection.count).to eq(0)
    end
```

Asserts 422, no row, no Kit call and no secret in the page.

```ruby
    it "refuses a wrong state" do
      start!
      get "/auth/kit/callback", params: { state: "wrong-state", code: "abc-code-123" }

      expect_refused_without_side_effects
    end
```

`start!` stores a real state. The callback is called with a different state and a code. The helper checks the refusal and the absence of side effects.

```ruby
    it "refuses a missing state parameter, and an empty state= " do
      start!
      get "/auth/kit/callback", params: { code: "abc-code-123" }
      expect_refused_without_side_effects

      start!
      get "/auth/kit/callback?state=&code=abc-code-123"
      expect_refused_without_side_effects
    end
```

Twice, after a fresh `start!`: once with no `state` parameter and once with `state=` empty. Both must be refused without side effects, because a blank value must never match.

```ruby
    it "refuses any state when the session holds no state at all" do
      get "/auth/kit/callback", params: { state: "anything", code: "abc-code-123" }

      expect_refused_without_side_effects
    end
```

No `start!` was called, so the session has no stored state. A callback with any state is refused: a stranger who never started a sign-in cannot finish one.

```ruby
    it "refuses a state that matches only a prefix of the stored one, or has extra characters" do
      state = start!
      get "/auth/kit/callback", params: { state: state[0, 20], code: "abc-code-123" }
      expect_refused_without_side_effects

      state = start!
      get "/auth/kit/callback", params: { state: "#{state}x", code: "abc-code-123" }
      expect_refused_without_side_effects
    end
```

First the callback gets the first 20 characters of the real state, then (after a new `start!`) the real state with an `x` added. Both are refused, because the comparison is of the whole value, not a start of it.

```ruby
    it "uses the state once: a replay of a valid state is refused, and the state is gone after any callback" do
      stub_kit_connect
      state = start!
      get "/auth/kit/callback", params: { state: state, code: "abc-code-123" }
      expect(response).to redirect_to("/admin")
      WebMock.reset_executed_requests!
      KitConnection.delete_all

      get "/auth/kit/callback", params: { state: state, code: "abc-code-123" }

      expect_refused_without_side_effects
    end
```

A full good connect runs and redirects to `/admin`. The recorded requests are cleared and the row deleted. Then the same state and code are sent again, and the helper must find a refusal with no side effects: the first use consumed the state.

```ruby
    it "forgets the old state after a wrong callback, so the right state is no longer accepted either" do
      state = start!
      get "/auth/kit/callback", params: { state: "wrong", code: "abc-code-123" }
      get "/auth/kit/callback", params: { state: state, code: "abc-code-123" }

      expect_refused_without_side_effects
    end
```

After `start!` a wrong state is sent, then the right state. The second call is refused, because the first (failed) callback already removed the stored state.

```ruby
    it "answers Kit said no, without a token request and without echoing the description, when the owner denies (valid state)" do
      state = start!
      get "/auth/kit/callback", params: { state: state, error: "access_denied", error_description: "<script>x</script>" }

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("Kit said no")
      expect(response.body).not_to include("<script>x</script>")
      expect(a_request(:any, /.*/)).not_to have_been_made
      expect(KitConnection.count).to eq(0)
    end
```

Kit sends the owner back with the valid state but `error=access_denied` and an error description containing a script tag. The page must be 422 and say "Kit said no", must not echo the script text, and nothing may be requested from Kit or stored.

```ruby
    it "answers the expired page for a valid state with no code" do
      state = start!
      get "/auth/kit/callback", params: { state: state }

      expect_refused_without_side_effects
    end
  end
```

The state is valid but there is no `code`. The callback shows the refusal page (expired) with no Kit call and no row.

```ruby
  describe "connecting with the real fixtures (the local evidence for AC-010)" do
    it "stores the connection, redirects to /admin and the page says Connected to Kit account 3026017 with the expiry time" do
      posts = stub_kit_connect
      state = start!

      get "/auth/kit/callback", params: { state: state, code: "abc-code-123" }

      expect(response).to redirect_to("/admin")
      connection = KitConnection.sole
      expect(connection).to have_attributes(kit_account_id: 3_026_017, status: "active", baseline_total: 2, access_token: "access-new-1", refresh_token: "refresh-new-1")
      expect(connection.expires_at).to be_within(2.seconds).of(Time.current + 172_799)
      expect(posts.last).to include(
        "client_id" => "fake-client-id", "client_secret" => "fake-client-secret-ZZZ", "grant_type" => "authorization_code",
        "code" => "abc-code-123", "redirect_uri" => "https://rails.example.test/auth/kit/callback"
      )
      expect(a_request(:get, KitOauthHelpers::ACCOUNT_URL).with(headers: { "Authorization" => "Bearer access-new-1" })).to have_been_made.once

      get "/admin", headers: auth
      expect(response.body).to include("Connected to Kit account 3026017")
      expect(response.body).to include(connection.expires_at.utc.strftime("%-d %b %Y %H:%M"))
      expect(response.body).not_to include("access-new-1", "refresh-new-1")
    end
```

A group for the good path, with its first example. The helper `stub_kit_connect` returns the array of token request bodies. After `start!`, the callback with the state and a code must redirect to `/admin`. Exactly one `KitConnection` exists with account 3026017, active, baseline 2 and the two new tokens, and an expiry of about now plus 172799 seconds. The token request had the fake client id and secret, `authorization_code`, the code and the redirect URI. The account call carried the new access token as Bearer. Then `/admin` says "Connected to Kit account 3026017", shows the expiry time, and contains neither token.

```ruby
    it "heals a lost connection of the same account, with one row left and the old baseline" do
      row = make_connection(status: "lost", baseline_total: 150)
      stub_kit_connect
      state = start!

      get "/auth/kit/callback", params: { state: state, code: "abc-code-123" }

      expect(KitConnection.count).to eq(1)
      expect(row.reload).to have_attributes(status: "active", baseline_total: 150)
    end
  end
```

A lost row for the same account with baseline 150 exists. A good connect runs. Only one row remains, now `active`, and its baseline is still 150: reconnecting keeps the original baseline.

```ruby
  describe "when Kit or the connect calls fail, nothing is stored and nothing secret is shown" do
    def callback!
      get "/auth/kit/callback", params: { state: start!, code: "abc-code-123" }
    end
```

A group for failure paths. Its helper `callback!` runs `start!` and the callback with a code, and `expect_clean(status)` checks the HTTP status, no stored row, and that no fake secret or client id is in the page. The first example stubs `invalid_grant`: the status is 422, the page says "Kit said no", and it does not repeat Kit's description text.

```ruby
    def expect_clean(status)
      expect(response).to have_http_status(status)
      expect(KitConnection.count).to eq(0)
      expect(response.body).not_to include(*KitOauthHelpers::FAKE_VALUES, "fake-client-id")
    end
```

Asserts the given status, no row stored and no secret in the page.

```ruby
    it "answers 422 Kit said no for invalid_grant on the code" do
      stub_token_url(invalid_grant_response)
      callback!

      expect_clean(422)
      expect(response.body).to include("Kit said no")
      expect(response.body).not_to include(kit_body("oauth_token.invalid_grant").fetch("error_description"))
    end
```

`stub_token_url` makes the token URL answer the real `invalid_grant` capture, and `callback!` runs the callback. `expect_clean(422)` checks status 422, no stored row and no secret in the page. The page must say "Kit said no" and must not repeat Kit's own error description.

```ruby
    it "answers 503 with a retry page for a 5xx or a timeout on the token URL, and 502 for a refused client" do
      stub_request(:post, KitOauthHelpers::TOKEN_URL).to_return(status: 503, body: "")
      callback!
      expect_clean(503)
      expect(response.body).to include("Kit is not answering")

      stub_request(:post, KitOauthHelpers::TOKEN_URL).to_timeout
      callback!
      expect_clean(503)

      stub_request(:post, KitOauthHelpers::TOKEN_URL).to_return(status: 401, body: "")
      callback!
      expect_clean(502)
    end
```

Three runs. A 503 from the token URL gives 503 and a page saying "Kit is not answering". A timeout gives 503. A 401 (the client was refused) gives 502. Each time no row was stored and no secret appeared.

```ruby
    it "answers an error page and stores no row when the token call worked but the account call answers 401 (no half connection)" do
      stub_kit_connect
      stub_request(:get, KitOauthHelpers::ACCOUNT_URL).to_return(status: 401, body: kit_body("account_get.401").to_json)
      callback!

      expect_clean(502)
    end
```

The token call succeeds, but the account call answers 401. The callback answers 502 and stores nothing, so there is never a connection without an account id.

```ruby
    it "stores no row when the token and account calls worked but the total call fails" do
      stub_kit_connect
      stub_request(:get, KitOauthHelpers::TOTAL_URL).to_return(status: 503, body: "")
      callback!

      expect_clean(503)
    end
  end
```

The token and account calls succeed but the subscriber total answers 503. The callback answers 503 and stores nothing, so there is never a connection without a baseline.

```ruby
  describe "the whole log (I-11)" do
    it "holds no token, client secret, code or state value for the authorize redirect, a good callback and a bad one" do
      stub_kit_connect
      states = []

      log = captured_log do
        states << start!
        get "/auth/kit/callback", params: { state: states.last, code: "abc-code-123" }
        states << start!
        get "/auth/kit/callback", params: { state: "wrong-state-value", code: "abc-code-456" }
        get "/admin", headers: auth
      end

      expect(log).to include("Started GET").and include("/auth/kit/callback").and include("Redirected to")
      expect(log).not_to include(*KitOauthHelpers::FAKE_VALUES, "abc-code-456", "wrong-state-value", *states, "fake-client-id")
      expect(log).to include("[FILTERED]")
      expect(log).not_to include("spec-admin-pw")
    end
```

A group about what is logged, with its first example. Inside `captured_log` it runs a good sign-in, a second sign-in with a wrong state and a different code, and an `/admin` request, collecting both states. The log must contain `Started GET`, the callback path and `Redirected to`, so the scan really covered the requests. It must contain none of the fake secrets, the second code, the wrong state, either real state or the client id. It must contain `[FILTERED]` and not the admin password.

```ruby
    it "shows [FILTERED] for code and state on the Started, Parameters and Redirected lines" do
      stub_kit_connect
      log = captured_log do
        state = start!
        get "/auth/kit/callback", params: { state: state, code: "abc-code-123" }
      end

      expect(log).to match(%r{Started GET "/auth/kit/callback\?(state=\[FILTERED\]&code=\[FILTERED\]|code=\[FILTERED\]&state=\[FILTERED\])"})
      expect(log).to match(/Parameters: \{.*"code" => "\[FILTERED\]"/)
      expect(log).to match(/Parameters: \{.*"state" => "\[FILTERED\]"/)
      expect(log).to include("Redirected to [FILTERED]")
    end
  end
```

Runs one good callback inside `captured_log`. The `Started GET` line must show the query with `state=[FILTERED]` and `code=[FILTERED]` in either order. The `Parameters:` line must show both as `[FILTERED]`. The redirect line must be `Redirected to [FILTERED]`, which comes from the `filter_redirect` rule for the authorize URL.

```ruby
  describe "routes" do
    it "has GET routes for the two OAuth paths and nothing that changes anything on a POST" do
      expect { post "/auth/kit/callback" }.not_to raise_error
      expect(response).to have_http_status(:not_found)
      post "/admin", headers: auth
      expect(response).to have_http_status(:not_found)
      expect(Rails.application.routes.routes.select { |r| r.path.spec.to_s.start_with?("/auth/kit") }.map { |r| r.verb }).to all(eq("GET"))
    end
  end
end
```

A group with one example about methods. POST to the callback and POST to `/admin` must each answer 404, so nothing changes on a POST. Every route whose path starts with `/auth/kit` must have the verb GET.

### src/spec/services/kit/token_manager_spec.rb
<!-- sha: 5f670f822fda -->

The specs for `Kit::TokenManager`, the heart of Slice 2: the refresh rule at its edges (QA-05, AC-013), the reuse probe, `invalid_grant`, other Kit failures, `connect!`, `connect_from_env!`, log hygiene, timeout safety and single flight with real threads. Kit is stubbed with WebMock; no real token or network is used.

```ruby
require "rails_helper"
```

Loads the Rails test setup.

```ruby
# CON-001 section 1.2 and invariants I-05 to I-07, QA-05 (refresh before expiry), AC-012 (the invalid_grant half) and
# AC-013 (the property). Kit is WebMock only. Every token is a short fake string; the real fixtures only give the shape,
# because every token in them is the same redacted placeholder (kit_oauth_body sets distinct values).
RSpec.describe Kit::TokenManager do
  include_context "fake kit env"
```

The group, with the fake Kit environment and the shared helpers.

```ruby
  let(:now) { Time.utc(2026, 12, 1, 9, 0, 0) }
```

A fixed clock, so "hours left" is exact.

```ruby
  before { travel_to(now) }
```

Freezes time at it for every example.

```ruby
  def refresh_response(expires_in: nil, access: "access-new-1", refresh: "refresh-new-1")
    oauth_response(kit_oauth_body("oauth_token.refresh", access: access, refresh: refresh, **{ expires_in: expires_in }.compact))
  end
```

A refresh answer built from the real fixture, with fake tokens and an optional expiry.

```ruby
  def probe_response(access: "access-new-2", refresh: "refresh-new-2")
    oauth_response(kit_oauth_body("oauth_token.refresh_reused", access: access, refresh: refresh))
  end
```

The answer a probe gets when Kit still accepts the spent token.

```ruby
  def kit_calls = a_request(:any, /.*/)
```

A matcher for "any request was made", used to prove no Kit call happened.

```ruby
  describe "QA-05: refresh before expiry" do
    it "refreshes with the stored refresh token when 23 hours are left, and stores both new tokens" do
      row = make_connection(expires_at: now + 23.hours)
      posts = stub_token_url(refresh_response, invalid_grant_response)

      token = described_class.fresh_token

      expect(token).to eq("access-new-1")
      expect(posts.first).to include("grant_type" => "refresh_token", "refresh_token" => "refresh-old")
      row.reload
      expect([ row.access_token, row.refresh_token ]).to eq([ "access-new-1", "refresh-new-1" ])
      expect(row.expires_at).to be_within(1.second).of(now + 172_800)
    end
```

A group for the 24-hour rule, and its first example. A connection with 23 hours left is stored, and the token URL answers a refresh and then (for the probe) `invalid_grant`. `fresh_token` must return the new access token. The first token request must be a `refresh_token` grant carrying the old refresh token. After a reload the row holds both new tokens, and its expiry is now plus 172800 seconds, that is, Kit's own `expires_in` and not a constant.

```ruby
    it "makes no Kit request and returns the stored token with 24 hours and 1 second left" do
      make_connection(expires_at: now + 24.hours + 1.second)

      expect(described_class.fresh_token).to eq("access-old")
      expect(kit_calls).not_to have_been_made
    end
```

A connection with 24 hours and one second left. `fresh_token` returns the stored token and WebMock saw no request.

```ruby
    it "does not refresh with exactly 24 hours left, and does refresh with 1 second less" do
      make_connection(expires_at: now + 24.hours)
      expect(described_class.fresh_token).to eq("access-old")
      expect(kit_calls).not_to have_been_made

      KitConnection.update_all(expires_at: now + 24.hours - 1.second)
      stub_token_url(refresh_response, invalid_grant_response)
      expect(described_class.fresh_token).to eq("access-new-1")
    end
```

The edge of the rule. With exactly 24 hours left the stored token comes back with no request. The expiry is then moved one second closer with `update_all`, the token URL is stubbed, and now the call refreshes and returns the new token. So the test is strictly less than 24 hours.

```ruby
    it "refreshes a token that has already expired" do
      make_connection(expires_at: now - 5.hours)
      stub_token_url(refresh_response, invalid_grant_response)

      expect(described_class.fresh_token).to eq("access-new-1")
    end
```

A connection that expired 5 hours ago. `fresh_token` still refreshes and returns the new token: a past expiry is just "less than 24 hours left".

```ruby
    it "raises Kit::NotConnected with no connection, without a Kit call, for fresh_token and refresh!" do
      expect { described_class.fresh_token }.to raise_error(Kit::NotConnected)
      expect { described_class.refresh! }.to raise_error(Kit::NotConnected)
      expect(kit_calls).not_to have_been_made
    end
```

With no row, both `fresh_token` and `refresh!` raise `Kit::NotConnected`, and WebMock saw no request.

```ruby
    it "refreshes with refresh! even when the token is fresh, and returns the connection" do
      make_connection(expires_at: now + 40.hours)
      stub_token_url(refresh_response, invalid_grant_response)

      expect(described_class.refresh!).to have_attributes(access_token: "access-new-1", status: "active")
    end
  end
```

A connection with 40 hours left. `refresh!` ignores the 24-hour test, so it spends the token anyway and returns a connection with the new access token that is still active.

```ruby
  describe "AC-013: the refresh rule holds for every expiry (property)", :property do
    it "calls Kit if and only if fewer than 24 hours are left, and stores now plus the expires_in Kit sent" do
      rng = Random.new(1)
      expires_ins = [ 172_799, 172_800, 7_200, 86_400 ]
      fixed = [ 0, 1, 86_399, 86_400, 86_401, 72 * 3600 ]
      offsets = fixed + Array.new(200) { rng.rand(0..(72 * 3600)) }

      offsets.each do |offset|
        KitConnection.delete_all
        WebMock.reset!
        WebMock.disable_net_connect!
        expires_in = expires_ins.sample(random: rng)
        row = make_connection(expires_at: now + offset)
        before_update = row.reload.updated_at
        posts = stub_token_url(refresh_response(expires_in: expires_in), invalid_grant_response)

        token = described_class.fresh_token
        row.reload

        if offset < 86_400
          expect(posts.size).to eq(2), "offset #{offset}: one refresh and one probe"
          expect([ token, row.access_token, row.refresh_token ]).to eq([ "access-new-1", "access-new-1", "refresh-new-1" ]), "offset #{offset}"
          expect(row.expires_at).to be_within(1.second).of(now + expires_in), "offset #{offset} expires_in #{expires_in}"
        else
          expect(posts).to be_empty, "offset #{offset}: no Kit call"
          expect([ token, row.access_token, row.refresh_token, row.updated_at ]).to eq([ "access-old", "access-old", "refresh-old", before_update ]), "offset #{offset}"
        end
      end
    end
  end
```

A property test with a seeded random generator (`Random.new(1)`) that tries many expiry times and checks the one rule: refresh when strictly less than 24 hours are left, otherwise not.

```ruby
  describe "the refresh reuse probe (CON-001 section 1.2, DIS-001)" do
    let!(:row) { make_connection(expires_at: now + 2.hours) }
```

A group about the probe (DIS-001). `let!(:row)` stores a connection with 2 hours left before each example.

```ruby
    it "sends the refresh token just spent a second time after the first call finished, and stores the probe's pair (refresh reuse accepted)" do
      posts = stub_token_url(refresh_response, probe_response)

      described_class.fresh_token

      expect(posts.size).to eq(2)
      expect(posts.map { |post| post["refresh_token"] }).to eq([ "refresh-old", "refresh-old" ])
      row.reload
      expect([ row.access_token, row.refresh_token, row.refresh_reuse_accepted ]).to eq([ "access-new-2", "refresh-new-2", true ])
      expect(row.expires_at).to be_within(1.second).of(now + 172_799)
    end
```

The first example stubs a refresh and then an accepted probe. After `fresh_token`, two token posts were made, both carrying the old refresh token (the second is the spent token being sent again). The reloaded row holds the probe's pair (`access-new-2`, `refresh-new-2`) with `refresh_reuse_accepted` true, and an expiry of now plus 172799.

```ruby
    it "keeps the first pair and records refresh reuse refused when the probe answers invalid_grant, without marking the connection lost" do
      stub_token_url(refresh_response, invalid_grant_response)

      described_class.fresh_token

      row.reload
      expect([ row.access_token, row.refresh_token, row.refresh_reuse_accepted, row.status ]).to eq([ "access-new-1", "refresh-new-1", false, "active" ])
    end
```

The probe answers `invalid_grant`. After `fresh_token` the row keeps the first refreshed pair, the reuse flag is false (refused), and the status is still `active`: a refused probe never marks the connection lost.

```ruby
    it "keeps the first pair and the old flag, raises nothing and logs no secret when the probe fails (refresh reuse not observed)" do
      row.update!(refresh_reuse_accepted: true)
      failures = {
        "503" => -> { stub_request(:post, KitOauthHelpers::TOKEN_URL).to_return(refresh_response).then.to_return(status: 503, body: "") },
        "429" => -> { stub_request(:post, KitOauthHelpers::TOKEN_URL).to_return(refresh_response).then.to_return(status: 429, body: "") },
        "timeout" => -> { stub_request(:post, KitOauthHelpers::TOKEN_URL).to_return(refresh_response).then.to_timeout },
        "drift" => -> { stub_request(:post, KitOauthHelpers::TOKEN_URL).to_return(refresh_response).then.to_return(oauth_response(kit_oauth_body.merge("expires_in" => "x"))) }
      }
      failures.each do |label, arrange|
        row.update!(access_token: "access-old", refresh_token: "refresh-old", expires_at: now + 2.hours)
        WebMock.reset!
        arrange.call

        log = captured_log { expect(described_class.fresh_token).to eq("access-new-1") }

        row.reload
        expect([ row.refresh_token, row.refresh_reuse_accepted ]).to eq([ "refresh-new-1", true ]), label
        expect(log).to include("kit refresh reuse probe not observed"), label
        expect(log).not_to include(*KitOauthHelpers::FAKE_VALUES), label
      end
    end
```

The row starts with the flag true. A table of four ways the probe can fail (503, 429, a timeout and a body with the wrong shape) gives a stub arranger for each. For each case the row is reset, the stubs are cleared and rearranged, and `fresh_token` runs inside `captured_log`. It must still return the new access token without raising. After a reload the refresh token is the first new one and the flag is still true, so "not observed" changes nothing. The log must say the probe was not observed and hold no fake secret. The label after each `expect` names the failing case.

```ruby
    it "never probes when no refresh happened, and never when the first refresh failed" do
      row.update!(expires_at: now + 30.hours)
      expect(described_class.fresh_token).to eq("access-old")
      expect(kit_calls).not_to have_been_made

      row.update!(expires_at: now + 2.hours)
      posts = stub_token_url({ status: 503, body: "" })
      expect { described_class.fresh_token }.to raise_error(Kit::Unavailable)
      expect(posts.size).to eq(1)
    end
  end
```

First, a token with 30 hours left: `fresh_token` returns it and no request is made. Then a token with 2 hours left and a token URL that answers 503: `fresh_token` raises `Kit::Unavailable` and exactly one post was made, the refresh, with no probe after the failure.

```ruby
  describe "invalid_grant on the real refresh (I-07, AC-012)" do
    let!(:row) { make_connection(expires_at: now + 2.hours) }
```

A group for a refused refresh token, with `let!(:row)` as before.

```ruby
    it "invalid_grant raises Kit::InvalidGrant, leaves the connection lost after the call returns, keeps both tokens, and sends exactly one request" do
      posts = stub_token_url(invalid_grant_response)

      expect { described_class.fresh_token }.to raise_error(Kit::InvalidGrant, kit_body("oauth_token.invalid_grant").fetch("error_description"))

      row.reload
      expect([ row.status, row.access_token, row.refresh_token ]).to eq([ "lost", "access-old", "refresh-old" ])
      expect(posts.size).to eq(1)
    end
```

The first example makes the token URL answer `invalid_grant`. `fresh_token` must raise `Kit::InvalidGrant` with Kit's description as the message. After a reload the row is `lost`, both tokens are unchanged and only one request was sent. The row being lost is committed before the error reaches the caller.

```ruby
    it "invalid_grant makes fresh_token and refresh! raise Kit::ConnectionLost with no Kit call until the owner connects again" do
      stub_token_url(invalid_grant_response)
      expect { described_class.refresh! }.to raise_error(Kit::InvalidGrant)
      WebMock.reset_executed_requests!

      expect { described_class.fresh_token }.to raise_error(Kit::ConnectionLost)
      expect { described_class.refresh! }.to raise_error(Kit::ConnectionLost)
      expect(kit_calls).not_to have_been_made
      expect(row.reload.status).to eq("lost")
    end
```

After one refused refresh (`refresh!` raises `InvalidGrant`), recorded requests are cleared. Now `fresh_token` and `refresh!` both raise `Kit::ConnectionLost`, no request is made, and the row is still `lost`. The owner must connect again.

```ruby
    it "invalid_grant on a token that is not due yet is not seen: nothing is sent, so nothing is lost" do
      row.update!(expires_at: now + 40.hours)

      expect(described_class.fresh_token).to eq("access-old")
      expect(row.reload.status).to eq("active")
    end
  end
```

A token with 40 hours left: `fresh_token` returns it and the status stays `active`. Nothing was sent, so Kit could not have said anything.

```ruby
  describe "other refresh failures leave the stored pair and the status alone" do
    let!(:row) { make_connection(expires_at: now + 2.hours) }
```

A group about every other failure.

```ruby
    def untouched!
      row.reload
      expect([ row.access_token, row.refresh_token, row.status, row.refresh_reuse_accepted ]).to eq([ "access-old", "refresh-old", "active", nil ])
      expect(row.expires_at).to be_within(1.second).of(now + 2.hours)
    end
```

Asserts the row and the Kit calls are exactly as before.

```ruby
    it "raises the typed error for 401 (the real 401 body, built for this URL), 429, 5xx, a timeout and a shape drift, with no probe" do
      cases = {
        Kit::Unauthorized => { status: 401, body: kit_body("account_get.401").to_json },
        Kit::RateLimited => { status: 429, body: "", headers: { "Retry-After" => "42" } },
        Kit::Unavailable => { status: 502, body: "" },
        Kit::ShapeDrift => oauth_response(kit_oauth_body.merge("expires_in" => "172800"))
      }
      cases.each do |error_class, response|
        WebMock.reset!
        posts = stub_token_url(response)

        expect { described_class.fresh_token }.to raise_error(error_class) { |e| expect(e.retry_after).to eq(42) if e.respond_to?(:retry_after) }
        expect(posts.size).to eq(1)
        untouched!
      end

      stub_request(:post, KitOauthHelpers::TOKEN_URL).to_timeout
      expect { described_class.fresh_token }.to raise_error(Kit::Unavailable)
      untouched!
    end
  end
```

The example loops over four response kinds, and a timeout comes after. For a 401 (Kit's real 401 body), a 429 with `Retry-After: 42`, a 502 and a 200 with a wrong-typed `expires_in`, it clears WebMock, stubs that one response and requires `fresh_token` to raise the matching class. If the error carries `retry_after` it must be 42. Exactly one post was made (no probe), and `untouched!` checks the row's tokens, expiry and status are as before. Finally a timeout must raise `Kit::Unavailable` and leave the row untouched.

```ruby
  describe "connect!(code:)" do
    let(:account_url) { KitOauthHelpers::ACCOUNT_URL }
    let(:total_url) { KitOauthHelpers::TOTAL_URL }
```

A group for the callback's work. `account_url` and `total_url` name the two reads.

```ruby
    def stub_connect(account_id: nil, total_status: 200)
      stub_token_url(oauth_response(kit_oauth_body("oauth_token", access: "access-new-1", refresh: "refresh-new-1")))
      account = kit_body("account_get").deep_dup
      account["account"]["id"] = account_id if account_id
      stub_request(:get, account_url).with(headers: { "Authorization" => "Bearer access-new-1" }).to_return(status: 200, body: account.to_json)
      stub_request(:get, total_url).to_return(status: total_status, body: kit_body("subscribers_list.total_count").to_json)
    end
```

Stubs the account and total calls of a connect.

```ruby
    it "stores the account id (account.id, not user.id), the baseline total 2, the new tokens and now plus expires_in" do
      stub_connect

      connection = described_class.connect!(code: "abc-code-123")

      expect(connection.reload).to have_attributes(
        kit_account_id: 3_026_017, baseline_total: 2, status: "active", access_token: "access-new-1", refresh_token: "refresh-new-1"
      )
      expect(connection.expires_at).to be_within(1.second).of(now + 172_799)
      expect(KitConnection.count).to eq(1)
    end
```

The first example stubs all three Kit calls and calls `connect!`. The reloaded row has account 3026017 (from `account.id`, not a user id), baseline 2, status active and the two new tokens. Its expiry is now plus 172799, and there is exactly one row.

```ruby
    it "stores nothing when the account call fails, and nothing when the total call fails" do
      stub_connect
      stub_request(:get, account_url).to_return(status: 401, body: kit_body("account_get.401").to_json)
      expect { described_class.connect!(code: "abc-code-123") }.to raise_error(Kit::Unauthorized)

      stub_request(:get, account_url).to_return(status: 200, body: kit_body("account_get").to_json)
      stub_request(:get, total_url).to_return(status: 503, body: "")
      expect { described_class.connect!(code: "abc-code-123") }.to raise_error(Kit::Unavailable)

      expect(KitConnection.count).to eq(0)
    end
```

First the account call is stubbed with a 401: `connect!` raises `Unauthorized`. Then the account call works but the total call answers 503: `connect!` raises `Unavailable`. In both cases no row exists, so a failed connect never leaves a half connection.

```ruby
    it "heals a lost connection of the same account and keeps its baseline total" do
      row = make_connection(status: "lost", baseline_total: 150)
      stub_connect

      described_class.connect!(code: "abc-code-123")

      expect(KitConnection.count).to eq(1)
      expect(row.reload).to have_attributes(status: "active", baseline_total: 150, access_token: "access-new-1")
    end
```

A lost row for the same account with baseline 150 is stored, then a connect runs. There is still one row, now `active`, with the new access token and the old baseline of 150.

```ruby
    it "adds a row for a different account, marks the other rows lost, and makes the new one current" do
      old = make_connection(baseline_total: 150)
      stub_connect(account_id: 42)

      fresh = described_class.connect!(code: "abc-code-123")

      expect(KitConnection.count).to eq(2)
      expect([ old.reload.status, fresh.status, fresh.baseline_total ]).to eq([ "lost", "active", 2 ])
      expect(KitConnection.current).to eq(fresh)
    end
  end
```

An active row with baseline 150 exists, and the connect finds account 42. Two rows then exist. The old one is `lost`, the new one is `active` with baseline 2, and `KitConnection.current` is the new one.

```ruby
  describe "connect_from_env!(refresh_token:)" do
    def stub_connect_calls
      stub_request(:get, KitOauthHelpers::ACCOUNT_URL).to_return(status: 200, body: kit_body("account_get").to_json)
      stub_request(:get, KitOauthHelpers::TOTAL_URL).to_return(status: 200, body: kit_body("subscribers_list.total_count").to_json)
    end
```

A group for the development-only path. `stub_connect_calls` stubs the account and total reads with the real fixtures.

```ruby
    def connect_env
      described_class.connect_from_env!(refresh_token: "refresh-env", access_token: "access-env")
    end
```

Calls `connect_from_env!` with the fake `.env` refresh and access tokens, so each example reads shorter.

```ruby
    it "reads the account and the total with the .env access token first, then refreshes once, probes, and stores the probe's pair" do
      posts = stub_token_url(refresh_response, probe_response)
      stub_connect_calls

      connection, created = connect_env

      expect(created).to be(true)
      expect(a_request(:get, KitOauthHelpers::ACCOUNT_URL).with(headers: { "Authorization" => "Bearer access-env" })).to have_been_made.once
      expect(posts.map { |post| post["refresh_token"] }).to eq([ "refresh-env", "refresh-env" ])
      expect(connection.reload).to have_attributes(kit_account_id: 3_026_017, access_token: "access-new-2", refresh_reuse_accepted: true, baseline_total: 2)
      expect(connection.expires_at).to be_within(1.second).of(now + 172_799)
    end
```

Stubs a refresh and an accepted probe, and the two reads. After `connect_env` the row was created. The account call was made once with `Bearer access-env`, the `.env` access token (read before the refresh token is spent). Both token posts carried the `.env` refresh token. The row has the account, the probe's token, reuse accepted, baseline 2 and an expiry of now plus 172799.

```ruby
    it "spends nothing when the account call fails (a stale access token, a 5xx): no token post, no row" do
      posts = stub_token_url(refresh_response, probe_response)
      stub_request(:get, KitOauthHelpers::ACCOUNT_URL).to_return(status: 401, body: kit_body("account_get.401").to_json)

      expect { connect_env }.to raise_error(Kit::Unauthorized)
      stub_request(:get, KitOauthHelpers::ACCOUNT_URL).to_return(status: 503, body: "")
      expect { connect_env }.to raise_error(Kit::Unavailable)

      expect(posts).to be_empty
      expect(KitConnection.count).to eq(0)
    end
```

The token URL is stubbed but should never be called. The account read answers 401 and `connect_env` raises `Unauthorized`. Then it answers 503 and `connect_env` raises `Unavailable`. In both cases the list of token posts is empty and no row exists, so the refresh token is not spent when the reads cannot be done.

```ruby
    it "spends nothing when the total call fails" do
      posts = stub_token_url(refresh_response, probe_response)
      stub_request(:get, KitOauthHelpers::ACCOUNT_URL).to_return(status: 200, body: kit_body("account_get").to_json)
      stub_request(:get, KitOauthHelpers::TOTAL_URL).to_return(status: 429, headers: { "Retry-After" => "5" }, body: "")

      expect { connect_env }.to raise_error(Kit::RateLimited)

      expect(posts).to be_empty
      expect(KitConnection.count).to eq(0)
    end
```

The account read works but the total answers 429 with a `Retry-After`. `connect_env` raises `RateLimited`, no token post was made and no row exists.

```ruby
    it "still stores the new pair when the probe fails after the refresh was spent" do
      stub_token_url(refresh_response)
      stub_request(:post, KitOauthHelpers::TOKEN_URL).to_return(oauth_response(kit_oauth_body("oauth_token.refresh")), { status: 503, body: "" })
      stub_connect_calls

      connection, = connect_env

      expect(connection.reload).to have_attributes(access_token: "access-new-1", refresh_reuse_accepted: nil)
    end
```

The token URL answers the refresh and then a 503 for the probe. `connect_env` must still create the row with the first new access token and the reuse flag still `nil`: after the refresh token is spent, nothing the probe does can lose the new pair.

```ruby
    it "changes nothing and sends nothing when a connection already exists" do
      row = make_connection

      connection, created = connect_env

      expect([ created, connection ]).to eq([ false, row ])
      expect(kit_calls).not_to have_been_made
    end
```

A row already exists. `connect_env` returns `[false, row]` (not created, the same row) and WebMock saw no request.

```ruby
    it "creates no row when the refresh token is dead (invalid_grant)" do
      stub_token_url(invalid_grant_response)
      stub_connect_calls

      expect { connect_env }.to raise_error(Kit::InvalidGrant)
      expect(KitConnection.count).to eq(0)
    end
  end
```

The reads work but the token URL answers `invalid_grant`. `connect_env` raises `Kit::InvalidGrant` and no row exists.

```ruby
  describe "no secret in the log (new 24)" do
    it "writes no token, client secret or code to the log during a refresh, a lost connection and a connect" do
      make_connection(expires_at: now + 2.hours)
      stub_token_url(refresh_response, probe_response)

      log = captured_log do
        described_class.fresh_token
        KitConnection.update_all(expires_at: now + 1.hour)
        stub_token_url(invalid_grant_response)
        expect { described_class.fresh_token }.to raise_error(Kit::InvalidGrant)
        KitConnection.delete_all
        stub_token_url(oauth_response(kit_oauth_body("oauth_token")))
        stub_request(:get, KitOauthHelpers::ACCOUNT_URL).to_return(status: 200, body: kit_body("account_get").to_json)
        stub_request(:get, KitOauthHelpers::TOTAL_URL).to_return(status: 200, body: kit_body("subscribers_list.total_count").to_json)
        described_class.connect!(code: "abc-code-123")
      end

      expect(log).to include("POST /v4/oauth/token")
      expect(log).not_to include(*KitOauthHelpers::FAKE_VALUES, "abc-code-123", "fake-client-id")
    end
  end
```

A group about the log, with one example that runs a refresh with an accepted probe, a refused refresh (which marks the row lost), and a connect, all inside `captured_log`. Between steps it changes the expiry, deletes the row and restubs. The log must contain the line `POST /v4/oauth/token`, proving the calls were logged, and none of the fake tokens, the client secret, the code or the client id.

```ruby
  describe "timeout safety (new 32)" do
    it "stores Kit's new pair even when a Timeout::Error arrives right after Kit's answer" do
      row = make_connection(expires_at: now + 2.hours)
      stub_token_url(refresh_response, invalid_grant_response)
      worker = Thread.current
      allow_any_instance_of(KitConnection).to receive(:update!).and_wrap_original do |original, *args, **options|
        Thread.new { worker.raise(Timeout::Error, "late timeout") }.join # lands while the answer is being stored
        original.call(*args, **options)
      end

      expect { described_class.fresh_token }.to raise_error(Timeout::Error, "late timeout")

      # The detached thread finishes the commit on its own; give it a moment instead of racing it.
      50.times { break if row.reload.refresh_token == "refresh-new-1"; sleep 0.02 }
      expect(row.reload.refresh_token).to eq("refresh-new-1")
    end
```

A group about a `Timeout::Error` raised into the caller while a refresh is running. The first example stubs a refresh and a refused probe. It wraps `update!` on any `KitConnection` so that, just before it runs, another thread raises `Timeout::Error` into the test thread (the one calling `fresh_token`), which is a timeout landing while the answer is being stored. `fresh_token` must raise that error. The refresh thread is not affected, so after waiting up to a second for it (polling every 20 ms) the row holds the new refresh token.

```ruby
    it "lets the detached probe finish and record its answer when a Timeout interrupts the caller during the probe call" do
      row = make_connection(expires_at: now + 2.hours)
      calls = 0
      stub_request(:post, KitOauthHelpers::TOKEN_URL).to_return do
        calls += 1
        sleep 2 if calls == 2
        refresh_response
      end

      expect { Timeout.timeout(0.6) { described_class.fresh_token } }.to raise_error(Timeout::Error)

      200.times { break if row.reload.refresh_reuse_accepted; sleep 0.02 } # the thread ends on its own after Kit's 200
      expect(row.reload).to have_attributes(refresh_token: "refresh-new-1", refresh_reuse_accepted: true, status: "active")
    end
  end
```

The token URL answers the refresh at once and sleeps 2 seconds on the second call, the probe. `Timeout.timeout(0.6)` around `fresh_token` fires during the probe and raises `Timeout::Error` in the caller. The probe thread keeps going, and after Kit's answer comes the test polls until the reuse flag is true and then checks the row holds the first new refresh token, the flag true and status active.

```ruby
  describe "timeout safety of the probe (amendment 22, step B)" do
    it "stores the probe's pair even when a Timeout::Error arrives right after the probe's 200" do
      row = make_connection(expires_at: now + 2.hours)
      stub_token_url(refresh_response, probe_response)
      worker = Thread.current
      allow_any_instance_of(KitConnection).to receive(:update!).and_wrap_original do |original, *args, **options|
        # the first update! is step A's store; the second is the probe's store, where the Timeout lands
        Thread.new { worker.raise(Timeout::Error, "late timeout") }.join if options[:refresh_reuse_accepted] == true
        original.call(*args, **options)
      end

      expect { described_class.fresh_token }.to raise_error(Timeout::Error, "late timeout")

      50.times { break if row.reload.refresh_token == "refresh-new-2"; sleep 0.02 }
      expect(row.reload).to have_attributes(refresh_token: "refresh-new-2", refresh_reuse_accepted: true)
    end
  end
```

A group for amendment 22 on the probe. The example stubs a refresh and an accepted probe. It wraps `update!` so that when the call that stores the probe's result runs (the one passing `refresh_reuse_accepted: true`) another thread raises a `Timeout::Error` into the caller first. `fresh_token` raises it, but the probe runs detached, so after polling the row holds the probe's pair `refresh-new-2` with the flag true.

```ruby
  # Transactional tests share one connection and never commit, so threads need them off. Cleanup is by hand.
  describe "single flight (I-05, CON-001 section 1.2)" do
    self.use_transactional_tests = false
```

A group about two callers at once. Transactional tests are switched off so each thread sees real committed rows, and the `after` hook deletes everything by hand.

```ruby
    after do
      KitConnection.delete_all
      WebhookEvent.delete_all
    end
```

Cleans up the rows the threaded examples left, because they turn off transactional tests.

```ruby
    def in_thread(&block)
      Thread.new do
        block.call
      ensure
        ActiveRecord::Base.connection_handler.clear_active_connections!(:all)
      end
    end
```

Runs a block in a new thread inside the Rails executor, so each thread has its own database connection.

```ruby
    def double_refresh?(posts) = posts.size > 2 # one cycle is one refresh and one probe
```

One cycle posts twice (the refresh and the probe), so more than two posts means the token was spent twice.

```ruby
    it "makes one refresh cycle for two callers at the same time, 10 times in a row, and both get the new token" do
      10.times do
        KitConnection.delete_all
        WebMock.reset!
        make_connection(expires_at: now + 2.hours)
        posts = stub_token_url(refresh_response, invalid_grant_response, delay: 0.05)

        tokens = Array.new(2) { in_thread { described_class.fresh_token } }.map(&:value)

        expect(posts.size).to eq(2)
        expect(posts.map { |post| post["refresh_token"] }).to eq([ "refresh-old", "refresh-old" ])
        expect(tokens).to eq([ "access-new-1", "access-new-1" ])
        expect(KitConnection.first.refresh_token).to eq("refresh-new-1")
      end
    end
```

Its first example repeats ten times: clear rows and stubs, store a due connection, stub a slow refresh, and start two threads that both call `fresh_token`. Only two token posts must have been made (one refresh and one probe), both with the old refresh token. Both callers get `access-new-1`, and the stored refresh token is `refresh-new-1`.

```ruby
    it "sends no request for a caller that waited for the lock and then found the row fresh" do
      make_connection(expires_at: now + 2.hours)
      entered = Queue.new
      posts = []
      stub_request(:post, KitOauthHelpers::TOKEN_URL).to_return do |request|
        posts << JSON.parse(request.body)
        entered << true
        sleep 0.3
        posts.size == 1 ? refresh_response : invalid_grant_response
      end

      first = in_thread { described_class.fresh_token }
      entered.pop
      second = in_thread { described_class.fresh_token } # the row is still due: it waits for the write lock

      expect([ first.value, second.value ]).to eq([ "access-new-1", "access-new-1" ])
      expect(posts.size).to eq(2)
    end
```

Forces the overlap. The token stub records each post, signals a queue, and sleeps 0.3 s so the first caller holds the lock. The test waits on the queue, then starts the second caller while the row is still due. Both callers return `access-new-1`, and only two posts were made in total, so the second caller waited, saw a fresh row and sent nothing.

```ruby
    it "would double-spend without the lock: a naive variant that reads first, outside a transaction, is caught by double_refresh?" do
      make_connection(expires_at: now + 2.hours)
      posts = stub_token_url(refresh_response, invalid_grant_response, delay: 0.05)
      naive = lambda do
        current = KitConnection.current
        sleep 0.03 # both threads have read the old pair before either one writes
        begin
          body = Kit::OAuth.new.refresh(refresh_token: current.refresh_token)
          current.update!(access_token: body["access_token"], refresh_token: body["refresh_token"])
          Kit::OAuth.new.refresh_again(refresh_token: current.refresh_token)
        rescue Kit::InvalidGrant
          nil # Kit already burned this token
        end
      end

      Array.new(2) { in_thread(&naive) }.each(&:value)

      expect(double_refresh?(posts)).to be(true)
    end
```

Proves the other tests could fail. A `naive` lambda reads the row outside a transaction, sleeps so both threads have read the old pair, then refreshes, stores and probes, ignoring `invalid_grant`. Two threads run it against a stub whose second answer is `invalid_grant`. `double_refresh?` must be true, since more than two posts were made, which is the double spend the real code prevents.

```ruby
    it "keeps the write lock off the main database: a webhook insert during a 0.5 s refresh takes under 200 ms, with no open transaction there" do
      make_connection(expires_at: now + 2.hours)
      entered = Queue.new
      open_transactions = []
      stub_request(:post, KitOauthHelpers::TOKEN_URL).to_return do
        open_transactions << ActiveRecord::Base.connection.open_transactions
        entered << true
        sleep 0.5 if open_transactions.size == 1
        refresh_response
      end

      refresher = in_thread { described_class.fresh_token }
      entered.pop
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      inserted = in_thread { WebhookEvent.create!(kit_event_id: "ev-single-flight", event_type: "subscriber.created") }.value
      elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
      refresher.value

      expect(inserted).to be_persisted
      expect(elapsed).to be < 0.2
      expect(open_transactions.first).to eq(0)
    end
  end
end
```

Stubs a refresh that records the open transaction count on the main database connection and sleeps 0.5 s. The refresher thread starts, and when the stub is entered a second thread inserts a `WebhookEvent`, timed with the monotonic clock. The insert must exist, take under 200 ms, and the main connection had zero open transactions during the refresh. So the refresh's write lock is on the kit file only.

**Part B additions.** Two groups were added in the middle of the file, before "other refresh failures leave the stored pair and the status alone". They belong to the new `token_health` check.

```ruby
  # AC-012, the incident half (T6): once the connection is lost, token_health fails every hour and opens ONE incident.
  # The description says invalid_grant on purpose, because the acceptance step selects examples with -e invalid_grant.
  describe "invalid_grant seen by token_health (AC-012, T6)" do
    it "invalid_grant makes two token_health runs fail with one open incident, status lost in the evidence, and no token stored anywhere" do
      make_connection(expires_at: now + 2.hours)
      stub_token_url(invalid_grant_response)

      2.times { RunCheckJob.perform_now("token_health") }

      expect(CheckRun.where(check_id: "token_health").pluck(:status)).to eq(%w[fail fail])
      incident = Incident.open_now.sole
      expect(incident.check_id).to eq("token_health")
      expect(CheckRun.first.evidence).to include("status" => "lost")
      stored = [ CheckRun.pluck(:evidence), Incident.pluck(:title, :note, :evidence) ].to_json
      expect(stored).not_to include(*KitOauthHelpers::FAKE_VALUES, "provided authorization grant")
    end
  end
```

The first half of AC-012 (the token manager marks the connection lost on `invalid_grant`) was already tested above. This is the second half: what the owner sees. The token is due in 2 hours and Kit answers `invalid_grant` to the refresh. `token_health` runs twice. The first run marks the row lost and fails. The second run finds the row already lost and fails again with no Kit call. Both runs are fails, and there is exactly one open incident, not two, because the incident recorder reuses an open incident for the same check. The evidence says `status` is `lost`. All stored text must contain none of the fake secrets (`FAKE_VALUES` is a list in the support file) nor Kit's description. The example's name contains the word `invalid_grant` on purpose: the acceptance suite picks examples with `rspec -e invalid_grant`, so renaming it would silently drop it from AC-012. The `*` in `include(*list)` spreads a list into separate arguments.

```ruby
  # AC-013 (CAP-002 review resolution 19): the check may cause a refresh only through fresh_token, which refreshes when
  # fewer than 24 hours are left. It must never call refresh!, which spends the token whether or not it is due.
  describe "who may refresh (AC-013)" do
    it "token_health calls fresh_token and never refresh!" do
      make_connection(expires_at: now + 30.hours)
      stub_request(:get, KitOauthHelpers::ACCOUNT_URL).to_return(status: 200, body: kit_body("account_get").to_json)
      allow(described_class).to receive(:fresh_token).and_call_original
      allow(described_class).to receive(:refresh!).and_call_original

      RunCheckJob.perform_now("token_health")

      expect(described_class).to have_received(:fresh_token).once
      expect(described_class).not_to have_received(:refresh!)
    end
  end
```

A spy example. `allow(described_class).to receive(:fresh_token).and_call_original` wraps the real method so it still works but every call is recorded. The same is done for `refresh!`. After `token_health` runs once against a healthy token (30 hours left, so no refresh is due), `fresh_token` must have been called exactly once and `refresh!` never. `refresh!` spends the refresh token whether or not it is due, so the hourly check must never use it. `described_class` here is `Kit::TokenManager`.

### src/spec/support/kit_oauth.rb
<!-- sha: ab4aa6be4624 -->

Helpers shared by the Slice 2 specs: the Kit URLs, the fake environment, builders for token bodies built from the real fixtures, a stub for the token URL that records what was posted, a row maker and a log capture. Nothing here touches the network.

```ruby
# Helpers for the Kit OAuth specs (Slice 2). Nothing here reads .env: the client id, secret and redirect URI are fake
# values set around each example, and every token is a short fake string. Every token value in the real fixtures is
# the same redacted placeholder, so a spec that must tell two pairs apart builds its response with kit_oauth_body.
module KitOauthHelpers
  TOKEN_URL = "https://api.kit.com/v4/oauth/token".freeze
  ACCOUNT_URL = "https://api.kit.com/v4/account".freeze
  TOTAL_URL = "https://api.kit.com/v4/subscribers?include_total_count=true&per_page=1".freeze
  FAKE_ENV = {
    "KIT_CLIENT_ID" => "fake-client-id",
    "KIT_CLIENT_SECRET" => "fake-client-secret-ZZZ",
    "KIT_REDIRECT_URI" => "https://rails.example.test/auth/kit/callback"
  }.freeze
```

The module holds the URLs, the fake environment and `FAKE_VALUES`, the secret-looking strings a spec searches for in output. A `shared_context "fake kit env"` at the end turns on WebMock and sets the fake variables for each example.

```ruby
  # The fixture body with distinct fake tokens (expires_in keeps the captured value unless one is given).
  def kit_oauth_body(fixture = "oauth_token.refresh", access: "access-new-1", refresh: "refresh-new-1", **overrides)
    kit_body(fixture).merge("access_token" => access, "refresh_token" => refresh).merge(overrides.stringify_keys)
  end
```

Reads a captured fixture and swaps in fake tokens, so the shape is real and the values are not.

```ruby
  def oauth_response(body = kit_oauth_body, status: 200)
    { status: status, body: body.to_json, headers: { "Content-Type" => "application/json" } }
  end
```

A WebMock response hash with a JSON body.

```ruby
  def invalid_grant_response
    oauth_response(kit_body("oauth_token.invalid_grant"), status: 400)
  end
```

The captured `invalid_grant` answer as a response hash.

```ruby
  # Stubs POST /v4/oauth/token. The responses are given in order and the last one repeats. Returns the array that
  # collects the parsed JSON body of every request (thread safe). delay is how long Kit "thinks" before it answers.
  def stub_token_url(*responses, delay: 0)
    posts = []
    queue = responses.dup
    lock = Mutex.new
    stub_request(:post, TOKEN_URL).to_return do |request|
      sleep delay if delay.positive?
      lock.synchronize do
        posts << JSON.parse(request.body)
        queue.length > 1 ? queue.shift : queue.first
      end
    end
    posts
  end
```

Stubs `POST /v4/oauth/token` to answer the given responses in order, optionally after a delay, and returns the array of request bodies it sees.

```ruby
  def make_connection(**attributes)
    KitConnection.create!({
      kit_account_id: 3_026_017, access_token: "access-old", refresh_token: "refresh-old",
      expires_at: 2.hours.from_now, status: "active", baseline_total: 2
    }.merge(attributes))
  end
```

Creates a `KitConnection` row with fake tokens and 3026017 as the account, with any attribute overridden.

```ruby
  # Runs the block with a second logger on Rails.logger and returns everything it wrote.
  def captured_log
    io = StringIO.new
    logger = Logger.new(io)
    Rails.logger.broadcast_to(logger)
    yield
    io.string
  ensure
    Rails.logger.stop_broadcasting_to(logger)
  end

  FAKE_VALUES = %w[access-old refresh-old access-new-1 refresh-new-1 access-new-2 refresh-new-2 fake-client-secret-ZZZ abc-code-123].freeze
end

RSpec.shared_context "fake kit env" do
  around { |example| with_env(KitOauthHelpers::FAKE_ENV) { example.run } }
  before { WebMock.disable_net_connect! }
end

RSpec.configure { |config| config.include KitOauthHelpers }
```

Swaps the Rails logger for a string buffer, runs the block, and returns everything logged.

### src/spec/tasks/kit_refresh_spec.rb
<!-- sha: 51127294eab8 -->

Examples for the two rake tasks `kit:refresh_now` and `kit:connect_from_env`, with Kit stubbed. The output is fixed `key=value` lines that `script/live_checks.sh refresh` reads, and never holds a token.

```ruby
require "rake"
require "rails_helper"
```

Loads Rake.

```ruby
# Sprint CAP-002 scope 10 and amendments 28 and 29: kit:refresh_now and kit:connect_from_env, with Kit stubbed by
# WebMock. The output is fixed key=value lines that script/live_checks.sh refresh reads, and never holds a token.
RSpec.describe "kit:refresh_now and kit:connect_from_env" do
  include_context "fake kit env"
```

The group, with the fake Kit environment.

```ruby
  before(:all) { Rails.application.load_tasks unless Rake::Task.task_defined?("kit:refresh_now") }
```

Loads the tasks once.

```ruby
  let(:now) { Time.utc(2026, 12, 1, 9, 0, 0) }
```

A fixed clock.

```ruby
  before { travel_to(now) }
```

Freezes time at it.

```ruby
  def run_task(name)
    task = Rake::Task[name]
    task.reenable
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
```

Runs a task, captures what it prints and any `exit` code, and returns both.

```ruby
  def stub_account_and_total(access: "access-new-1")
    stub_request(:get, KitOauthHelpers::ACCOUNT_URL).with(headers: { "Authorization" => "Bearer #{access}" })
      .to_return(status: 200, body: kit_body("account_get").to_json)
    stub_request(:get, KitOauthHelpers::TOTAL_URL).to_return(status: 200, body: kit_body("subscribers_list.total_count").to_json)
  end
```

Stubs the account and total calls.

```ruby
  describe "kit:refresh_now" do
    it "refreshes, probes, calls /v4/account with the stored token, and prints the five lines and no token" do
      make_connection(expires_at: now + 2.hours)
      stub_token_url(oauth_response(kit_oauth_body("oauth_token.refresh")), invalid_grant_response)
      stub_account_and_total

      out, status = run_task("kit:refresh_now")

      expect(status).to be_nil
      expect(out.lines.map(&:chomp)).to eq(
        [ "account_id=3026017", "expires_at=#{(now + 172_800).iso8601}", "hours_left=48.0", "refresh_reuse_accepted=false", "account_status=200" ]
      )
      expect(out).not_to include(*KitOauthHelpers::FAKE_VALUES)
    end
```

The group for the refresh task, with its first example. It stores a connection that expires in 2 hours (so a refresh is due) and stubs the token URL to answer the refresh and then the probe with `invalid_grant`. `stub_account_and_total` answers the two reads. `run_task` runs the task and gives back what it printed and its exit status. The status is `nil` (no `exit`). The output must be exactly five lines: the account id, the new expiry (now plus 172800 seconds in ISO time), 48.0 hours left, `refresh_reuse_accepted=false` (the probe was refused) and `account_status=200`. The last line proves none of the fake token values were printed.

```ruby
    it "exits 1 with not connected, and makes no Kit call, when there is no connection" do
      out, status = run_task("kit:refresh_now")

      expect(out).to include("not connected")
      expect(status).to eq(1)
      expect(a_request(:any, /.*/)).not_to have_been_made
    end
```

With no row stored the task prints "not connected", exits with status 1, and the last `expect` proves WebMock saw no request at all.

```ruby
    it "exits 1 with the typed error on invalid_grant, leaves the row lost and prints no token" do
      row = make_connection(expires_at: now + 2.hours)
      stub_token_url(invalid_grant_response)

      out, status = run_task("kit:refresh_now")

      expect(out).to include("Kit::InvalidGrant (HTTP 400):")
      expect(out).not_to include(*KitOauthHelpers::FAKE_VALUES)
      expect(status).to eq(1)
      expect(row.reload.status).to eq("lost")
    end
```

Stores a due connection and makes the token URL answer `invalid_grant`. The output must show the typed error `Kit::InvalidGrant (HTTP 400):` and no token value, the exit status is 1, and the reloaded row is `lost`, so the failure is recorded as well as printed.

```ruby
    it "exits 1 with a lost connection without calling Kit" do
      make_connection(status: "lost")

      out, status = run_task("kit:refresh_now")

      expect(out).to include("Kit::ConnectionLost")
      expect(status).to eq(1)
      expect(a_request(:any, /.*/)).not_to have_been_made
    end
  end
```

Stores a row already marked lost. The task must print `Kit::ConnectionLost`, exit 1 and send no request: a lost connection is never retried by this task.

```ruby
  describe "kit:connect_from_env" do
    let(:env) { { "KIT_TEST_ACCESS_TOKEN" => "access-env", "KIT_TEST_REFRESH_TOKEN" => "refresh-env" } }
```

The group for the development task. `env` holds the two fake `.env` tokens, which the `around` and `before` hooks below apply together with a development environment.

```ruby
    around { |example| with_env(env) { example.run } }
```

Sets the two development token variables.

```ruby
    before { allow(Rails).to receive(:env).and_return(ActiveSupport::StringInquirer.new("development")) }
```

Pretends to be development.

```ruby
    it "refreshes once, reads the account and the total, creates one row, and a second run changes nothing" do
      posts = stub_token_url(oauth_response(kit_oauth_body("oauth_token.refresh")), oauth_response(kit_oauth_body("oauth_token.refresh_reused", access: "access-new-2", refresh: "refresh-new-2")))
      stub_account_and_total(access: "access-env")

      out, status = run_task("kit:connect_from_env")

      expect(status).to be_nil
      expect(out).to include("connected account 3026017")
      expect(out).not_to include(*KitOauthHelpers::FAKE_VALUES, "access-env", "refresh-env")
      expect(posts.size).to eq(2)
      expect(KitConnection.sole).to have_attributes(kit_account_id: 3_026_017, baseline_total: 2, access_token: "access-new-2")
      expect(KitRecord.connection.select_value("SELECT access_token FROM kit_connections")).not_to include("access-new-2")

      WebMock.reset_executed_requests!
      out, status = run_task("kit:connect_from_env")

      expect(out).to include("already connected")
      expect([ status, posts.size, KitConnection.count ]).to eq([ nil, 2, 1 ])
      expect(a_request(:any, /.*/)).not_to have_been_made
    end
```

Stubs a refresh and a probe that is accepted (it returns a second pair), and the account and total with the `.env` access token. The task runs: no `exit`, output says `connected account 3026017`, and neither the fake values nor the `.env` tokens are printed. Exactly two token posts were made (refresh and probe). One row exists with the account, baseline 2 and the probe's access token, and the raw column does not hold that token as text, so it is stored encrypted. Then recorded requests are cleared and the task runs again: it says `already connected`, makes no new post, adds no row and sends no request.

```ruby
    it "refuses outside development, with no Kit request and no row" do
      %w[test production].each do |name|
        allow(Rails).to receive(:env).and_return(ActiveSupport::StringInquirer.new(name))

        out, status = run_task("kit:connect_from_env")

        expect(out).to include("only runs in development")
        expect(status).to eq(1)
      end
      expect(a_request(:any, /.*/)).not_to have_been_made
      expect(KitConnection.count).to eq(0)
    end
```

Loops over `test` and `production`, making `Rails.env` answer each in turn. Each time the output says it only runs in development and the status is 1. After the loop no request was made and no row was created.

```ruby
    it "names the variable that is blank, and exits 1" do
      %w[KIT_TEST_ACCESS_TOKEN KIT_TEST_REFRESH_TOKEN].each do |name|
        with_env(name => " ") do
          out, status = run_task("kit:connect_from_env")

          expect(out).to include(name)
          expect(status).to eq(1)
        end
      end
      expect(a_request(:any, /.*/)).not_to have_been_made
    end
```

Loops over the two variable names, blanking one at a time to a space with `with_env`. Each run prints a message that contains the blank variable's name and exits 1. At the end no request was made.

```ruby
    it "creates no row and prints the reconnect hint when the .env refresh token is dead" do
      stub_account_and_total(access: "access-env")
      stub_token_url(invalid_grant_response)

      out, status = run_task("kit:connect_from_env")

      expect(out).to include("connect through /auth/kit")
      expect(out).not_to include("refresh-env")
      expect(status).to eq(1)
      expect(KitConnection.count).to eq(0)
    end
  end
end
```

The account and total reads work, but the token URL answers `invalid_grant`. The task prints the hint to connect through `/auth/kit`, does not print the `.env` refresh token, exits 1, and leaves no row.

