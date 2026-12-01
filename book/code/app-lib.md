# app/lib: the Kit client

Everything that talks to Kit lives here, and only here. The rule is checked by `spec/architecture/boundaries_spec.rb`.

### src/app/lib/kit.rb
<!-- sha: 89cb45a56e19 -->

The `Kit` module and the error classes. Rails loads `app/lib` automatically (autoloading), and it expects the file `kit.rb` to define a constant called `Kit`. This file holds the errors. `kit/client.rb`, `kit/timing.rb`, `kit/rate_counter.rb` and `kit/response_shapes.rb` hold the rest. See [autoloading](../02-rails.md).

```ruby
# Everything that talks to Kit lives in this module (app/lib/kit/). Nothing else in app/ may name
# api.kit.com or Faraday: spec/architecture/boundaries_spec.rb enforces it (CON-001 I-09).
module Kit
```

`module Kit` groups the code under one name, called a namespace.

```ruby
  # Base class, so a caller can rescue "anything Kit did" in one line.
  class Error < StandardError
    attr_reader :status
```

`Kit::Error` is the parent of every error we raise for Kit. It inherits from `StandardError`, Ruby's normal base for errors.

```ruby
    def initialize(message = nil, status: nil)
      super(message)
      @status = status
    end
  end
```

`initialize` is the constructor. The message is optional, and `status:` is an optional keyword argument.

```ruby
  # 401: the token is wrong, revoked or expired.
  class Unauthorized < Error; end
```

`Unauthorized` is an empty subclass. The class itself is the information.

```ruby
  # 422: Kit rejected what we sent. The message is Kit's own, joined with "; ".
  class Unprocessable < Error; end
```

`Unprocessable`, also empty.

```ruby
  # 429: slow down. retry_after is in seconds.
  class RateLimited < Error
    attr_reader :retry_after
```

`RateLimited` adds one more value.

```ruby
    def initialize(message = nil, status: 429, retry_after: Client::DEFAULT_RETRY_AFTER)
      super(message, status: status)
      @retry_after = retry_after
    end
  end
```

Its constructor has defaults: status 429 and `Client::DEFAULT_RETRY_AFTER` (60). The default is evaluated when the error is made, so `Client` is looked up then, and Rails autoloads it if needed.

```ruby
  # No Kit connection exists yet, so there is no token to call Kit with. Kit::TokenManager raises it until the owner
  # has connected through /auth/kit.
  class NotConnected < Error; end
```

`NotConnected`: no connection has been stored yet, so there is no token. `Kit::TokenManager` raises it until the owner has connected.

```ruby
  # The stored connection is marked lost (Kit refused the refresh token with invalid_grant). Nothing is sent to Kit
  # until the owner connects again through /auth/kit (CON-001 I-07).
  class ConnectionLost < Error; end
```

`ConnectionLost`: the stored connection is marked lost. Nothing is sent to Kit until the owner connects again through `/auth/kit`.

```ruby
  # 400 with error "invalid_grant" on the token URL: the code or the refresh token is no longer valid. The message
  # is Kit's own error_description and nothing else.
  class InvalidGrant < Error; end
```

`InvalidGrant`: a 400 with `invalid_grant` on the token URL. The message is Kit's own `error_description` and nothing else.

```ruby
  # 5xx, timeouts, connection failures: Kit (or the network) is not answering properly. kind says which, when no
  # HTTP status came back: :timeout (a connect or read timeout) or :no_answer (refused, reset, unknown host). It is
  # decided from the exception class, never from message text.
  class Unavailable < Error
    attr_reader :kind
```

`Unavailable` is now a class with a body.

```ruby
    def initialize(message = nil, status: nil, kind: nil)
      super(message, status: status)
      @kind = kind
    end
  end
```

The constructor takes the message, the optional status and the optional `kind`.

```ruby
  # A 2xx answer whose body does not match the schema we recorded. paths lists the failing JSON pointers.
  class ShapeDrift < Error
    attr_reader :shape, :paths
```

`ShapeDrift` is the error the canary exists to catch.

```ruby
    def initialize(shape:, paths:, detail: nil, status: nil)
      @shape = shape
      @paths = paths
      super([ "response does not match #{shape} at #{paths.join(', ')}", detail ].compact.join(": "), status: status)
    end
  end
end
```

The constructor takes the schema name and the paths as required keywords, and an optional detail and status.

### src/app/lib/kit/client.rb
<!-- sha: 84fb6eed394d -->

The only place the app talks to Kit (CON-001). It returns a Hash that has passed the runtime schema, or raises one typed `Kit::Error`. It does not retry: jobs own retries. Slice 0 built `account`. Slice 4 added the five calls the canary checks need, and the review fixes added the timeout kind. See [Faraday](../02-rails.md).

```ruby
require "faraday"
```

Loads Faraday, the HTTP library. Only files in this folder may name it.

```ruby
module Kit
```

`module Kit` is the namespace.

```ruby
  # The only place the app talks to Kit (CON-001). Slice 0 built #account; Slice 4 adds the five the canary checks need.
  # It returns a Hash that has passed the runtime schema, or raises one typed Kit::Error. No retries here: jobs own them.
  class Client
    include ErrorMapping

    BASE_URL = "https://api.kit.com".freeze
    OPEN_TIMEOUT = 5 # seconds to connect
    READ_TIMEOUT = 10 # seconds to wait for the answer
    # Kept here because other code names them as Kit::Client constants; the mapping itself is in ErrorMapping.
    DEFAULT_RETRY_AFTER = ErrorMapping::DEFAULT_RETRY_AFTER
    RETRY_AFTER_RANGE = ErrorMapping::RETRY_AFTER_RANGE
```

The client for the Kit API v4. It includes `ErrorMapping`, so its status rules are shared with `Kit::OAuth`; the old private mapping methods moved there. The constants alias the module's retry values so existing callers keep working.

```ruby
    attr_reader :connection
```

The Faraday connection, readable for specs.

```ruby
    def initialize(access_token:, logger: Rails.logger)
      @connection = Faraday.new(
        url: BASE_URL,
        headers: { "Authorization" => "Bearer #{access_token}", "Accept" => "application/json" },
        request: { open_timeout: OPEN_TIMEOUT, read_timeout: READ_TIMEOUT }
      ) do |f|
        f.use Kit::RateCounter
        f.use Kit::Timing, logger: logger
        f.request :json
        f.adapter Faraday.default_adapter
      end
    end
```

The constructor. `access_token:` is a required keyword argument. `logger: Rails.logger` is optional and defaults to the Rails logger.

```ruby
    # GET /v4/account (endpoint id kit.account.get)
    def account
      get("/v4/account", ResponseShapes::ACCOUNT_GET)
    end
```

`end` closes `account`.

```ruby
    # GET /v4/subscribers?include_total_count=true&per_page=1 (endpoint id kit.subscribers.list_total). Returns the count.
    def subscriber_total
      body = get("/v4/subscribers?include_total_count=true&per_page=1", ResponseShapes::SUBSCRIBERS_LIST_TOTAL)
      body.dig("pagination", "total_count")
    end
```

It reads the number out of the checked body with `dig`, which returns `nil` instead of raising if a key is missing.

```ruby
    # GET /v4/subscribers (endpoint id kit.subscribers.list). after is the cursor from a previous page.
    def subscribers(after: nil)
      get("/v4/subscribers", ResponseShapes::SUBSCRIBERS_LIST, params: { after: after }.compact)
    end
```

`{ after: after }.compact` drops the cursor when it is `nil`, so no empty parameter is sent.

```ruby
    # GET /v4/tags (endpoint id kit.tags.list)
    def tags
      get("/v4/tags", ResponseShapes::TAGS_LIST)
    end
```

`end` closes `tags`.

```ruby
    # GET /v4/webhook_endpoints (endpoint id kit.webhook_endpoints.list)
    def webhook_endpoints
      get("/v4/webhook_endpoints", ResponseShapes::WEBHOOK_ENDPOINTS_LIST)
    end
```

`end` closes `webhook_endpoints`.

```ruby
    # POST /v4/subscribers (endpoint id kit.subscribers.create). Kit answers 201 with the new subscriber.
    def create_subscriber(email:, first_name:)
      post("/v4/subscribers", { email_address: email, first_name: first_name }, ResponseShapes::SUBSCRIBERS_CREATE)
    end
```

It sends the email and first name and checks the answer against its own schema.

```ruby
    # POST /v4/tags (endpoint id kit.tags.create). Kit answers 201 with the new tag. Whether it answers 200 or 422 for a
    # name that already exists is not captured, so callers accept any 2xx and handle 422 (Milestones::Tagger).
    def create_tag(name:)
      post("/v4/tags", { name: name }, ResponseShapes::TAGS_CREATE)
    end
```

`create_tag` is new in Slice 3. It posts `{ name: name }` to `/v4/tags` and checks the answer against the `TAGS_CREATE` shape. `name:` is a required keyword argument. The comment records what we do not know: the capture does not show what Kit answers for a name that already exists, so the caller takes any 2xx as success and treats a 422 as "maybe a parallel job made it".

```ruby
    # POST /v4/tags/{tag_id}/subscribers/{subscriber_id} (endpoint id kit.tags.tag_subscriber), empty JSON body. Both ids
    # become integers before they enter the path, so a value like "1/../x" is refused here and nothing is sent.
    def tag_subscriber(tag_id:, subscriber_id:)
      post("/v4/tags/#{path_id(tag_id)}/subscribers/#{path_id(subscriber_id)}", {}, ResponseShapes::TAGS_TAG_SUBSCRIBER)
    end
```

`tag_subscriber` puts one subscriber in one tag. The two ids go into the URL path, so each one passes through `path_id` first (below), which makes it a whole number. `"/v4/tags/#{...}"` is string interpolation: Ruby puts the value of the expression where `#{}` is. The body is an empty hash `{}`, because Kit takes everything from the path.

```ruby
    # POST /v4/webhook_endpoints (endpoint id kit.webhook_endpoints.create). Kit answers 201 with the new endpoint and its
    # signing secret, shown only now. The wire body is the captured one: url and a one-item events list. The answer
    # holds the secret, so a shape drift here names paths only (secret: true) and the secret never reaches an error.
    def create_webhook_endpoint(target_url:, event_name:)
      post("/v4/webhook_endpoints", { url: target_url, events: [ event_name ] }, ResponseShapes::WEBHOOK_ENDPOINTS_CREATE, secret: true)
    end
```

`create_webhook_endpoint` is new for decision D-19. It makes Kit create a webhook endpoint through the OAuth connection, because the endpoint the API key made (6030) is invisible to the OAuth token. The two keyword arguments are our names. On the wire Kit wants `url` and an `events` list, the shape captured in `webhook_endpoints_create.json`, so `{ url: target_url, events: [ event_name ] }` wraps the one event in a one-item array. The answer holds the signing secret, which is why the call passes `secret: true`: if the answer ever drifts from the schema, the `ShapeDrift` error then names JSON paths only and never repeats a value, so the secret cannot reach a log through an error message. The 201 status is inferred in the fixture and a create by OAuth token is unverified; `DIS-days-since-005` records both.


```ruby
    private
```

`private` hides everything below from other classes.

```ruby
    # Integer(text, 10) accepts digits only (no 0x, no spaces inside). It raises ArgumentError for anything else, and
    # to_s turns nil and floats into text that fails the same way. The result is an Integer, so it cannot carry a slash.
    def path_id(value)
      Integer(value.to_s, 10)
    end
```

`path_id` guards the URL. `Integer(text, 10)` is Ruby's strict converter: it takes digits in base 10 and raises `ArgumentError` for anything else, such as `"1/../x"`, `"0x1f"` or `"1 2"`. `value.to_s` first turns any value into text, so `nil` becomes `""` and a float becomes `"1.5"`, and both fail the same strict way. Because the result is an `Integer`, it cannot hold a slash, so a bad id can never change which URL is called. It sits under `private`, so only this class uses it.

```ruby
    def get(path, shape, params: {})
      call(shape) { connection.get(path, params) }
    end
```

`get` sends a GET inside `call`, with the shape the answer must have.

```ruby
    def post(path, body, shape, secret: false)
      call(shape, secret: secret) { connection.post(path, body) }
    end
  end
end
```

`post` does the same for a POST with a body. The optional keyword `secret: false` is passed on to `call`; only `create_webhook_endpoint` sets it to true. A keyword with a default is optional, so every older caller is unchanged.

### src/app/lib/kit/response_shapes.rb
<!-- sha: 4a8a88813fb3 -->

The runtime schema check. The JSON Schemas are the files in `config/contracts/`, which are byte copies of the contracts and are guarded by `script/contracts.py check`. This file loads them and gives one method, `check!`, that either returns the body or raises `ShapeDrift`. The rule is "parse, never cast". See [the contracts](../04-our-app.md#the-contracts-and-their-schemas).

```ruby
require "json_schemer"
```

Loads the `json_schemer` gem.

```ruby
module Kit
```

Opens `Kit` and then a nested module, `ResponseShapes`. A module with `def self.something` methods is Ruby's way of grouping plain functions. `DIR` is the schema folder, built from `Rails.root`. `schema_from` reads one schema file and gives back a schema object that can validate data. It is defined before the constants because the constants use it as soon as the file loads.

```ruby
  # The runtime check for every Kit response. The schemas are the files in config/contracts/, which
  # script/contracts.py copies byte for byte from the frozen contracts. We never cast a body.
  module ResponseShapes
    DIR = Rails.root.join("config/contracts")
```

The runtime check for every Kit body. One constant per schema in `config/contracts/`; this slice adds `OAUTH_TOKEN`, `OAUTH_REFRESH` and `OAUTH_ERROR` and their names.

```ruby
    def self.schema_from(file)
      JSONSchemer.schema(DIR.join("#{file}.schema.json"))
    end

    # Each constant is named like the schema in CON-days-since-001 section 2. We load only the ones in use.
    ACCOUNT_GET = schema_from("account_get")
    KIT_ERRORS = schema_from("kit_errors")
    SUBSCRIBERS_LIST = schema_from("subscribers_list")
    SUBSCRIBERS_LIST_TOTAL = schema_from("subscribers_list_total")
    SUBSCRIBERS_CREATE = schema_from("subscribers_create")
    OAUTH_TOKEN = schema_from("oauth_token")
    OAUTH_REFRESH = schema_from("oauth_refresh")
    OAUTH_ERROR = schema_from("oauth_error")
    TAGS_LIST = schema_from("tags_list")
    TAGS_CREATE = schema_from("tags_create")
    TAGS_TAG_SUBSCRIBER = schema_from("tags_tag_subscriber")
    WEBHOOK_ENDPOINTS_LIST = schema_from("webhook_endpoints_list")
    WEBHOOK_ENDPOINTS_CREATE = schema_from("webhook_endpoints_create")

    NAMES = {
      ACCOUNT_GET => "ACCOUNT_GET", KIT_ERRORS => "KIT_ERRORS", SUBSCRIBERS_LIST => "SUBSCRIBERS_LIST",
      SUBSCRIBERS_LIST_TOTAL => "SUBSCRIBERS_LIST_TOTAL", SUBSCRIBERS_CREATE => "SUBSCRIBERS_CREATE",
      TAGS_LIST => "TAGS_LIST", TAGS_CREATE => "TAGS_CREATE", TAGS_TAG_SUBSCRIBER => "TAGS_TAG_SUBSCRIBER", WEBHOOK_ENDPOINTS_LIST => "WEBHOOK_ENDPOINTS_LIST",
      WEBHOOK_ENDPOINTS_CREATE => "WEBHOOK_ENDPOINTS_CREATE",
      OAUTH_TOKEN => "OAUTH_TOKEN", OAUTH_REFRESH => "OAUTH_REFRESH", OAUTH_ERROR => "OAUTH_ERROR"
    }.freeze
```

Loads one schema file by name. Slice 3 adds two lines to the list: `TAGS_CREATE` (the answer to creating a tag) and `TAGS_TAG_SUBSCRIBER` (the answer to tagging a subscriber), each read from the file of the same name in `config/contracts/`, and two matching entries in `NAMES`. `NAMES` maps a schema object back to its label, which is how a `ShapeDrift` error says which shape drifted without printing any body. D-19 adds `WEBHOOK_ENDPOINTS_CREATE`, loaded from `webhook_endpoints_create.schema.json`. That file already existed in `config/contracts/` (copied from CON-001 section 2) and requires `id`, `url`, `events`, `status` and `secret`. The locked file was not touched; only the constant and its `NAMES` entry are new.

```ruby
    # Returns the body when it matches; raises Kit::ShapeDrift (with the JSON paths that failed) when not.
    # secret: true is for bodies that carry tokens (the OAuth ones). json_schemer's messages can repeat the value
    # that failed, so for those the error keeps the JSON pointers only.
    def self.check!(shape, body, status: nil, secret: false)
      errors = shape.validate(body).to_a
      return body if errors.empty?

      raise ShapeDrift.new(
        shape: NAMES.fetch(shape),
        paths: errors.flat_map { |e| failing_paths(e) }.uniq,
        detail: secret ? nil : errors.map { |e| e["error"] }.first(3).join("; "),
        status: status
      )
    end
```

Returns the body when it matches the schema, else raises `ShapeDrift` with the failing JSON pointers. With `secret: true` (the OAuth bodies, which hold tokens) the error keeps the pointers only, because the validator's own message could repeat a value.

```ruby
    # The pointer of the object that failed, plus, for a missing required key, the pointer of the key itself
    # ("/account/plan/on_trial"), so the evidence names the field and not only its parent. Values are never read.
    def self.failing_paths(error)
      pointer = error["data_pointer"]
      missing = Array(error.dig("details", "missing_keys")).map { |key| "#{pointer}/#{key}" }
      [ pointer, *missing ]
    end
  end
end
```

The pointer of the object that failed, plus the pointer of each missing key. Values are never read.

### src/app/lib/kit/timing.rb
<!-- sha: 46e4886081a7 -->

A Faraday *middleware*: a small piece that sits between our code and the network and sees every request and response. This one writes one log line per call. See [Faraday](../03-kit.md#how-we-call-kit).

```ruby
module Kit
  # Faraday middleware: one log line per call with the method, the path, the status and how long it took.
  # It never logs headers, the query string or the body, so a token cannot end up in the log (CON-001 I-10).
  class Timing < Faraday::Middleware
```

The comment states the privacy rule (CON-001 I-10): the line has the method, path, status and time, and nothing else. No headers, no query string, no body. That is how a token is kept out of the logs. The class inherits from `Faraday::Middleware`.

```ruby
    def initialize(app, logger: Rails.logger)
      super(app)
      @logger = logger
    end
```

The constructor takes the next middleware in the chain (`app`) and an optional logger. `super(app)` hands `app` to the parent class.

```ruby
    def call(env)
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      @app.call(env).on_complete { |done| log(done, done.status, started) }
    rescue Faraday::Error => e
      log(env, "error(#{e.class.name.demodulize})", started)
      raise
    end
```

`call` runs for each request. It notes the start time with a monotonic clock (one that cannot jump backwards, unlike the wall clock). `@app.call(env)` sends the request on. `.on_complete { ... }` runs our block when the response is in and logs the status. If Faraday raises (a timeout, say), `rescue Faraday::Error` logs `error(TimeoutError)` as the status, then `raise` sends the same error on. See [blocks](../01-ruby.md#blocks).

```ruby
    private

    def log(env, status, started)
      ms = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round(1)
      @logger.info("kit #{env.method.to_s.upcase} #{env.url.path} status=#{status} duration_ms=#{ms}")
    end
  end
end
```

`log` works out the elapsed milliseconds and writes one line such as `kit GET /v4/account status=200 duration_ms=1429.3`. `env.url.path` is only the path, so the query string never appears.

### src/app/lib/evidence.rb
<!-- sha: af200660a4c1 -->

`Evidence.mask` cleans text before it is stored or shown. It hides every email and every secret value, keeps the label, and gives the same answer when run twice. It has no dependency on the rest of the app. Background: [regular expressions in Ruby](../01-ruby.md).

```ruby
# Evidence.mask: the one place that hides emails and secrets before anything is stored or shown (AS section 4,
# SPEC section 5.4, CON-003 section 2.2). It has no dependencies on the rest of the app, so models and services
# can both call it. It never changes its input and is idempotent: masking twice gives the same result.
```

A comment block. It is the one place that hides emails and secrets (AS section 4, SPEC section 5.4). It never changes its input and is idempotent: masking twice gives the same result.

```ruby
module Evidence
```

`module Evidence` is a module used as a bag of functions.

```ruby
  # Letters and digits in any script, so "jöhn@exämple.com" counts. "%40" is an email "@" written for a URL.
  EMAIL = /[\p{L}\p{N}._+\-]+(?:@|%40)[\p{L}\p{N}\-]+(?:\.[\p{L}\p{N}\-]+)+/
  REDACTED = "<redacted>".freeze
  MASKED_EMAIL = "x@example.com".freeze
```

`EMAIL` is a regular expression. `\p{L}` and `\p{N}` mean "a letter or digit in any language", so `jöhn@exämple.com` is found. The `@` may also be written `%40`, as it is inside a URL. Then a domain with at least one dot. `REDACTED` and `MASKED_EMAIL` are the replacement texts.

```ruby
  # The words that make a name secret-like: "access_token", "clientSecret", "X-Some-Api-Key".
  WORD = "(?:secret|token|password|authorization|api[_-]?key)".freeze
```

`WORD` is the list of words that make a name secret-like, as a string so other patterns can reuse it. `api[_-]?key` accepts `api_key`, `api-key` and `apikey`.

```ruby
  # A hash key counts as secret-like once normalised (camelCase and dashes become snake_case) when it is, or ends
  # in, one of the words, with an optional "_value". "access_token" matches; "token_health" does not.
  SECRET_KEY = /\A(?:.*_)?(?:secret|token|password|authorization|api_key)(?:_value)?\z/
```

`SECRET_KEY` decides if a hash key is secret-like. The key is first made snake_case (see `secret_key?` below), then it must be one of the words, or end with `_` plus one of them, with an optional `_value`. `access_token` and `client_secret` match. `token_health` does not, because it only starts with the word.

```ruby
  # Text forms. Each keeps the label and replaces only the value.
  TEXT_RULES = [
```

`TEXT_RULES` is a list of pairs: a pattern and its replacement. Each keeps the label and replaces only the value. `\1` in the replacement means "whatever group 1 matched".

```ruby
    [ /(\b(?:Bearer|Basic)\s+)[^\s"',;]+/i, '\1<redacted>' ],
```

`Bearer abc` and `Basic abc` in any letter case: the word stays, the value goes.

```ruby
    [ /(\bauthorization\s*:\s*(?:(?:Bearer|Basic|Token|Digest)\s+)?)[^\s"',;]+/i, '\1<redacted>' ],
```

An `Authorization:` header with an optional scheme word, so `Authorization: abc123 more` is hidden too.

```ruby
    # name=value in a query string or form body: access_token=..., client_secret=..., password=..., api_key=...
    [ /(\b[\w-]*#{WORD}\s*=\s*)[^\s&"',;]+/i, '\1<redacted>' ],
```

`name=value` in a query string or a form body, for any name that ends in one of the words: `access_token=`, `client_secret=`, `password=`, `api_key=`. The value stops at `&`, a space or a quote.

```ruby
    # Any "X-<vendor>-Api-Key: value" header, which includes Kit's. Written without the vendor name on purpose:
    # boundaries_spec allows that name only inside app/lib/kit/.
    [ /(\bX-[\w-]*Api-Key\s*:\s*)[^\s"',;]+/i, '\1<redacted>' ],
```

Any `X-<something>-Api-Key:` header. It is written without the vendor name on purpose, because `boundaries_spec` allows that name only inside `app/lib/kit/`.

```ruby
    [ /(\bX-[\w-]*Signature\s*:\s*)[^\s"']+/i, '\1<redacted>' ],
```

Any `X-<something>-Signature:` header. Kit's webhook signature is hidden as well.

```ruby
    # JSON text, also JSON inside a JSON string, where the quotes arrive as \" . A string value, then a bare one.
    [ /(\\?"[\w-]*#{WORD}\\?"\s*:\s*)(\\?")(?:[^"\\]|\\(?!"))*(\\?")/i, '\1\2<redacted>\3' ],
    [ /(\\?"[\w-]*#{WORD}\\?"\s*:\s*)(?!\\?")[^\s,}\]]+/i, '\1"<redacted>"' ],
```

Two rules for JSON text. `\\?"` means "a quote, maybe with a backslash before it", so they also catch JSON that sits inside a JSON string, where quotes arrive as `\"`. The first one hides a quoted value, the second a bare one such as a number.

```ruby
    # Plain words: "the token tok_abc123 was rejected". The value must contain a digit, so "token health" stays.
    [ /(\b(?:token|secret|password)\s+)(?=[\w.\-]*\d)[\w.\-]+/i, '\1<redacted>' ]
```

Plain words: `token tok_abc123 was rejected`. The value must contain a digit (the look-ahead `(?=...\d)`), so the sentence `token health is ok` stays untouched.

```ruby
  ].freeze
```

`.freeze` on the whole list makes it unchangeable, so no code can add or remove a rule at run time.

```ruby
  def self.mask(value)
    case value
    when Hash then mask_hash(value)
    when Array then value.map { |item| mask(item) }
    when String then mask_string(value)
    when Symbol then mask_string(value.to_s).to_sym
    else value
    end
  end
```

`mask` is the public entry. `case value when Hash ...` picks by class. A Hash is masked by `mask_hash`, an Array by masking each item, a String by `mask_string`, a Symbol by masking its text and turning it back into a Symbol. Anything else (numbers, `nil`, booleans) is returned as it is.

```ruby
  def self.mask_hash(hash)
    hash.each_with_object({}) do |(key, item), masked|
      safe_key = (key.is_a?(String) || key.is_a?(Symbol)) ? mask(key) : key
      masked[safe_key] = secret_key?(key) ? REDACTED : mask(item)
    end
  end
  private_class_method :mask_hash
```

`mask_hash` builds a new hash (the input is never changed). The key is masked too, because a key can be an email. If the key itself is secret-like, the whole value is replaced by `<redacted>` whatever its type. Otherwise the value is masked in turn. `each_with_object({})` walks the pairs and fills a fresh hash. `private_class_method` hides the helper from outside the module.

```ruby
  def self.secret_key?(key)
    return false unless key.is_a?(String) || key.is_a?(Symbol)

    key.to_s.gsub(/([a-z\d])([A-Z])/, '\1_\2').tr("-", "_").downcase.match?(SECRET_KEY)
  end
  private_class_method :secret_key?
```

`secret_key?` ignores keys that are not Strings or Symbols. Then `gsub(/([a-z\d])([A-Z])/, '\1_\2')` puts an underscore between a lower-case letter and a capital (`accessToken` becomes `access_token`), `tr("-", "_")` turns dashes into underscores (`X-Kit-Api-Key` becomes `x_kit_api_key`) and `downcase` finishes it. It uses no Rails method, so this file still works on its own.

```ruby
  def self.mask_string(text)
    TEXT_RULES.reduce(text) { |current, (pattern, replacement)| current.gsub(pattern, replacement) }.gsub(EMAIL, MASKED_EMAIL)
  end
  private_class_method :mask_string
```

`mask_string` runs every text rule in order (`reduce` passes the result of one rule to the next), then replaces any email left with `x@example.com`.

```ruby
end
```

`end` closes the module.

### src/app/lib/kit/rate_counter.rb
<!-- sha: 82460b7a6f2e -->

A piece of Faraday middleware that counts every call to Kit, one counter per UTC minute, kept in `Rails.cache` for two hours. The `rate_budget` check reads it. Middleware wraps each request: our code runs before the request goes out. See the [Kit chapter](../03-kit.md).

```ruby
module Kit
```

`module Kit` is the namespace for everything that talks to Kit.

```ruby
  # Faraday middleware: counts every call to Kit per UTC minute, so the rate_budget check can find the busiest
  # minute of the last hour (AS section 3, CON-001 section 7). Counts live in Rails.cache, one key per minute,
  # kept for two hours. Production's Solid Cache is one file shared by every process; the test store is swapped
  # for a memory store in the specs. It counts a call before it is sent, so failed calls and timeouts count too.
  # It logs nothing and keeps no URL, header or body. Counts can be a little low under heavy concurrency (read then
  # increment is not atomic on every store); that is fine for a budget check at under 100 calls a day.
```

A comment block. It counts a call before it is sent, so failed calls and timeouts count too. It logs nothing and keeps no URL, header or body. Counts may be a little low under heavy concurrency, which is fine at under 100 calls a day.

```ruby
  class RateCounter < Faraday::Middleware
```

`class RateCounter < Faraday::Middleware` makes this a Faraday middleware. Faraday calls its `call` method for each request.

```ruby
    KEY_PREFIX = "kit/calls/".freeze
    KEEP_FOR = 2.hours
    WINDOW_MINUTES = 60
```

Three constants: the key prefix, how long a counter lives, and the size of the window in minutes.

```ruby
    # { minute_epoch => calls } for the last hour, now included. Minutes with no calls are left out.
    def self.counts_for_last_hour(now: Time.now)
      current = minute_of(now)
      ((current - WINDOW_MINUTES + 1)..current).each_with_object({}) do |minute, counts|
        calls = Rails.cache.read(key_for(minute)).to_i
        counts[minute] = calls if calls.positive?
      end
    end
```

`counts_for_last_hour` goes through the last 60 minutes, reads each minute's counter and keeps only the ones above zero. `(a..b)` is a range, `each_with_object({})` fills a hash. `Rails.cache.read(...)` is `nil` when nothing was written, and `nil.to_i` is 0.

```ruby
    # False when Rails.cache is a NullStore (the test default): a count of 0 there would be a vacuous pass.
    def self.available?
      !Rails.cache.is_a?(ActiveSupport::Cache::NullStore)
    end
```

`available?` is false when `Rails.cache` is a `NullStore` (the test default). A count of zero there would be a pass that proves nothing, so `rate_budget` treats it as an error.

```ruby
    def self.record(now: Time.now)
      key = key_for(minute_of(now))
      Rails.cache.write(key, 0, expires_in: KEEP_FOR, unless_exist: true)
      Rails.cache.increment(key, 1, expires_in: KEEP_FOR)
    rescue StandardError
      nil # a broken cache must never break the Kit call being counted; the count is only a budget hint
    end
```

`record` writes a zero if the key does not exist yet (`unless_exist: true`), then adds one. The `rescue StandardError` at the end of the method means a broken cache can never break the Kit call being counted: the count is only a hint. It returns `nil` in that case.

```ruby
    def self.minute_of(time) = time.to_i / 60
    def self.key_for(minute) = "#{KEY_PREFIX}#{minute}"
```

`minute_of` turns a time into whole minutes since 1970. `key_for` builds the cache key. `def x = ...` is the one-line method form.

```ruby
    def call(env)
      self.class.record
      @app.call(env)
    end
```

`call(env)` is what Faraday runs. It records the call, then passes the request on with `@app.call(env)`.

```ruby
  end
end
```

The `end`s close the class and the module.

### src/app/lib/kit/error_mapping.rb
<!-- sha: 1bbfa7d883da -->

The rules for turning one Kit answer into a result or a typed error (CON-001 section 2.1). `Kit::Client` and `Kit::OAuth` both include it, so the two can never read the same status differently. The including class says whether it talks to the token URL by overriding `token_endpoint?`. See [errors](../03-kit.md).

```ruby
require "faraday"
```

Loads Faraday, because the rescue clauses name its error classes.

```ruby
module Kit
```

Opens the `Kit` namespace.

```ruby
  # CON-001 section 2.1, shared by Kit::Client and Kit::OAuth so the two can never map an answer differently.
  # The including class provides #connection, uses #call for each request and says in #token_endpoint? whether the
  # call goes to the OAuth token URL, where a 400 can mean invalid_grant. No retries here: jobs own them.
  module ErrorMapping
    DEFAULT_RETRY_AFTER = 60 # seconds, when a 429 has no Retry-After header
    RETRY_AFTER_RANGE = (1..3600) # a Retry-After outside this is clamped
```

A module of shared methods. The two constants are the default wait when a 429 has no `Retry-After` and the range the wait is clamped to.

```ruby
    attr_reader :last_status
```

`last_status` is the HTTP status of the last answer, or `nil` after a timeout.

```ruby
    private
```

Everything below is private to the including class.

```ruby
    # One request, parsed through its schema, with Faraday failures turned into Kit::Unavailable.
    # secret: true is for an answer that carries a secret even off the token URL (a new webhook endpoint).
    def call(shape, secret: false)
      response = yield
      @last_status = response.status
      raise_for_status!(response)
      ResponseShapes.check!(shape, parse(response, shape), status: response.status, secret: secret || token_endpoint?)
    rescue Faraday::TimeoutError, Faraday::ConnectionFailed => e
      @last_status = nil
      raise Unavailable.new("Kit did not answer: #{e.class.name.demodulize}", kind: timeout?(e) ? :timeout : :no_answer)
    rescue Faraday::Error => e
      @last_status = nil
      raise Unavailable, "Kit call failed: #{e.class.name.demodulize}"
    end
```

`call` runs the block (one request), records the status, raises for a bad status, parses the body and checks it against the schema. D-19 gave it an optional `secret:` keyword. The schema check hides values when the caller says the answer holds a secret or when this is the token URL; `secret || token_endpoint?` uses Ruby's `||`, which gives the left side when it is truthy and the right side otherwise. Faraday timeouts and connection failures become `Kit::Unavailable` with `kind` `:timeout` or `:no_answer`; any other Faraday error becomes a plain `Unavailable`.

```ruby
    def token_endpoint? = false
```

The default: this is not the token URL. `Kit::OAuth` overrides it with `true`.

```ruby
    # A read timeout is Faraday::TimeoutError. A connect timeout arrives as Faraday::ConnectionFailed whose cause is a
    # timeout class (Net::OpenTimeout). The class decides, the message text never does.
    def timeout?(error)
      error.is_a?(Faraday::TimeoutError) || error.cause.is_a?(Timeout::Error)
    end
```

Decides timeout versus no answer from the exception class and its cause, never from message text.

```ruby
    # A 2xx falls through to the schema check. Any other status is a plain Kit::Error.
    def raise_for_status!(response)
      case response.status
      when 400 then raise_bad_request!(response)
      when 401 then raise Unauthorized.new(unauthorized_message(response), status: 401)
      when 422 then raise Unprocessable.new(error_message(response), status: 422)
      when 429 then raise RateLimited.new("Kit rate limit", retry_after: retry_after(response))
      when 500..599 then raise Unavailable.new("Kit answered #{response.status}", status: response.status)
      when 200..299 then nil
      else raise unlisted(response)
      end
    end
```

One `case` over the status: 400 goes to `raise_bad_request!`, 401 is `Unauthorized`, 422 is `Unprocessable`, 429 is `RateLimited`, 5xx is `Unavailable`, 2xx falls through, and anything else is a plain `Kit::Error`.

```ruby
    # On the token URL a 400 with error "invalid_grant" is InvalidGrant (message: Kit's error_description only).
    # Any other 400, or one whose body does not match OAUTH_ERROR, is the plain unlisted-status error: no body text.
    def raise_bad_request!(response)
      grant = token_endpoint? && invalid_grant_body(response)
      raise unlisted(response) unless grant

      raise InvalidGrant.new(grant["error_description"].presence || "Kit refused the grant", status: 400)
    end
```

On the token URL only, a 400 whose body says `invalid_grant` becomes `Kit::InvalidGrant`, carrying Kit's own `error_description`. Any other 400 is the plain unlisted-status error, with no body text in it.

```ruby
    def invalid_grant_body(response)
      body = ResponseShapes.check!(ResponseShapes::OAUTH_ERROR, JSON.parse(response.body), secret: true)
      body if body["error"] == "invalid_grant"
    rescue JSON::ParserError, ShapeDrift
      nil
    end
```

Parses the 400 body and checks it against `OAUTH_ERROR` with `secret: true` (so a drift error holds no values). It answers the body only for `invalid_grant`, and `nil` for anything unreadable.

```ruby
    def unlisted(response)
      Error.new("Kit answered #{response.status}, which the contract does not list", status: response.status)
    end
```

Builds the error for a status the contract does not list. The message holds the number only.

```ruby
    # The token URL can answer 401 with an OAuth-shaped body (RFC 6749), so the message is fixed and the body is
    # never read there.
    def unauthorized_message(response)
      token_endpoint? ? "Kit refused the client credentials" : error_message(response)
    end
```

On the token URL a 401 means the client id or secret is wrong, so the message is fixed and the body is never read. Elsewhere it is Kit's own error text.

```ruby
    def retry_after(response)
      seconds = Integer(response.headers["Retry-After"], exception: false) || DEFAULT_RETRY_AFTER
      seconds.clamp(RETRY_AFTER_RANGE.min, RETRY_AFTER_RANGE.max)
    end
```

Reads `Retry-After` as a whole number of seconds, falls back to 60, and clamps to 1 to 3600.

```ruby
    def error_message(response)
      body = ResponseShapes.check!(ResponseShapes::KIT_ERRORS, JSON.parse(response.body))
      body["errors"].join("; ")
    rescue JSON::ParserError, ShapeDrift
      "Kit answered #{response.status} with an unexpected body"
    end
```

Joins Kit's `errors` array with `; `, or says the body was unexpected when it does not match `KIT_ERRORS`.

```ruby
    def parse(response, shape)
      JSON.parse(response.body)
    rescue JSON::ParserError
      raise ShapeDrift.new(shape: ResponseShapes::NAMES.fetch(shape), paths: [ "" ], detail: "body is not JSON", status: response.status)
    end
  end
end
```

`JSON.parse`, with a body that is not JSON turned into a `ShapeDrift` at path `""`.

### src/app/lib/kit/oauth.rb
<!-- sha: b4089ce1e20f -->

The OAuth calls (CON-001 sections 1 and 1.2): the browser redirect URL, the code exchange and the token refresh. It lives next to `Kit::Client` because only `app/lib/kit/` may name Kit's hosts. Every call is `POST /v4/oauth/token` with a JSON body and no Bearer header. The client id, secret and redirect URI are read from the environment when a call is made, and never logged or put in an error. See [OAuth](../03-kit.md).

```ruby
require "faraday"
```

Loads Faraday.

```ruby
module Kit
```

The `Kit` namespace.

```ruby
  # The OAuth calls (CON-001 sections 1 and 1.2): the browser redirect URL, the code exchange and the refresh. They
  # live here, next to Kit::Client, because only app/lib/kit/ may name Kit's hosts (I-09). Every call goes to
  # POST /v4/oauth/token with a JSON body and no Bearer header. The client id, the client secret and the redirect URI
  # are read from the environment at call time, and never logged or put in an error message.
  class OAuth
    include ErrorMapping

    BASE_URL = "https://api.kit.com".freeze
    TOKEN_PATH = "/v4/oauth/token".freeze
    AUTHORIZE_URL = "https://app.kit.com/oauth/authorize".freeze # a browser redirect, never a request we send
    OPEN_TIMEOUT = Client::OPEN_TIMEOUT
    READ_TIMEOUT = Client::READ_TIMEOUT
```

`include ErrorMapping` shares the status rules with `Client`. `BASE_URL` and `TOKEN_PATH` are where requests go. `AUTHORIZE_URL` on `app.kit.com` is never requested by us: it is only the address the owner's browser is sent to. The two timeouts are the same as `Client`'s. `Kit::OAuth` needs an inflection in `config/initializers/inflections.rb` because Zeitwerk would otherwise expect `Kit::Oauth`.

```ruby
    attr_reader :connection
```

The Faraday connection, readable so a spec can look at its middleware.

```ruby
    # True when the two settings the authorize redirect needs are present.
    def self.configured?
      ENV["KIT_CLIENT_ID"].to_s.strip.present? && ENV["KIT_REDIRECT_URI"].to_s.strip.present?
    end
```

True when the client id and the redirect URI are both set and not blank. `/auth/kit` checks it before redirecting.

```ruby
    # The URL the owner is sent to for Kit's consent screen. Pure: it sends nothing. The host is a constant, and
    # nothing from a request can change the query except the state we made.
    def self.authorize_url(state:)
      query = { client_id: ENV.fetch("KIT_CLIENT_ID"), response_type: "code", redirect_uri: ENV.fetch("KIT_REDIRECT_URI"), state: state }
      "#{AUTHORIZE_URL}?#{URI.encode_www_form(query)}"
    end
```

Builds the consent URL: client id, `response_type=code`, redirect URI and the state, URL-encoded. It sends nothing.

```ruby
    def initialize(logger: Rails.logger)
      @connection = Faraday.new(
        url: BASE_URL,
        headers: { "Accept" => "application/json" },
        request: { open_timeout: OPEN_TIMEOUT, read_timeout: READ_TIMEOUT }
      ) do |f|
        f.use Kit::RateCounter
        f.use Kit::Timing, logger: logger
        f.request :json
        f.adapter Faraday.default_adapter
      end
    end
```

Builds the Faraday connection: the rate counter and timing middleware, a JSON request body, the default adapter, and the two timeouts. There is no Authorization header, because the token URL takes the client secret in the body.

```ruby
    # grant_type authorization_code: swap the one-time code from the callback for a token pair (kit.oauth.token).
    def exchange_code(code:)
      post({ grant_type: "authorization_code", code: code, redirect_uri: setting("KIT_REDIRECT_URI") }, ResponseShapes::OAUTH_TOKEN)
    end
```

`grant_type authorization_code`: swaps the one-time code for a token pair. The answer is checked against `OAUTH_TOKEN`.

```ruby
    # grant_type refresh_token: swap the refresh token for a new pair (kit.oauth.refresh).
    def refresh(refresh_token:)
      post({ grant_type: "refresh_token", refresh_token: refresh_token }, ResponseShapes::OAUTH_REFRESH)
    end
```

`grant_type refresh_token`: swaps the refresh token for a new pair. Kit rotates the refresh token, so the old one is spent when this returns.

```ruby
    # The reuse probe (CON-001 section 1.2): the same request as refresh, sent a second time with the token that was
    # just spent. Its 200 is checked against OAUTH_TOKEN (endpoint id kit.oauth.refresh_reuse).
    def refresh_again(refresh_token:)
      post({ grant_type: "refresh_token", refresh_token: refresh_token }, ResponseShapes::OAUTH_TOKEN)
    end
```

The reuse probe: the same request, sent a second time with the token that was just spent, to learn whether Kit still accepts it (DIS-001). A 200 here is checked against `OAUTH_TOKEN`.

```ruby
    private
```

Private helpers.

```ruby
    def token_endpoint? = true
```

Tells `ErrorMapping` this is the token URL, so a 400 can mean `invalid_grant` and no body is echoed.

```ruby
    def post(fields, shape)
      body = { client_id: setting("KIT_CLIENT_ID"), client_secret: setting("KIT_CLIENT_SECRET") }.merge(fields)
      call(shape) { connection.post(TOKEN_PATH, body) }
    end
```

Adds the client id and secret to the fields, posts them as JSON and runs the answer through `call` with the schema for this call.

```ruby
    # A missing setting names the variable, never a value.
    def setting(name)
      ENV[name].to_s.strip.presence || raise(Error, "#{name} is not set")
    end
  end
end
```

Reads one environment variable, or raises `Kit::Error` naming the variable (never its value).

