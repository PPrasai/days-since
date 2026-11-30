# app/lib: the Kit client

Everything that talks to Kit lives here, and only here. The rule is checked by `spec/architecture/boundaries_spec.rb`.

### src/app/lib/kit.rb
<!-- sha: cce71fe3fd21 -->

The `Kit` module and the error classes. Rails loads `app/lib` automatically (autoloading), and it expects the file `kit.rb` to define a constant called `Kit`. This file holds the errors. `kit/client.rb`, `kit/timing.rb`, `kit/rate_counter.rb` and `kit/response_shapes.rb` hold the rest. See [autoloading](../02-rails.md).

```ruby
# Everything that talks to Kit lives in this module (app/lib/kit/). Nothing else in app/ may name
# api.kit.com or Faraday: spec/architecture/boundaries_spec.rb enforces it (CON-001 I-09).
```

The top comment states the rule: only this folder names `api.kit.com` or Faraday. A spec (`boundaries_spec`) enforces it.

```ruby
module Kit
```

`module Kit` groups the code under one name, called a namespace.

```ruby
  # Base class, so a caller can rescue "anything Kit did" in one line.
```

A comment: the base class lets a caller rescue "anything Kit did" in one line.

```ruby
  class Error < StandardError
```

`Kit::Error` is the parent of every error we raise for Kit. It inherits from `StandardError`, Ruby's normal base for errors.

```ruby
    attr_reader :status
```

`attr_reader :status` makes a getter method for `@status`: the HTTP status, when there was one.

```ruby
    def initialize(message = nil, status: nil)
```

`initialize` is the constructor. The message is optional, and `status:` is an optional keyword argument.

```ruby
      super(message)
```

`super(message)` passes the message to Ruby's own error class.

```ruby
      @status = status
```

It remembers the status.

```ruby
    end
  end
```

`end` closes `Error`.

```ruby
  # 401: the token is wrong, revoked or expired.
```

A comment: 401 means the token is wrong, revoked or expired.

```ruby
  class Unauthorized < Error; end
```

`Unauthorized` is an empty subclass. The class itself is the information.

```ruby
  # 422: Kit rejected what we sent. The message is Kit's own, joined with "; ".
```

A comment: 422 means Kit rejected what we sent. The message is Kit's own, joined with `; `.

```ruby
  class Unprocessable < Error; end
```

`Unprocessable`, also empty.

```ruby
  # 429: slow down. retry_after is in seconds.
```

A comment: 429 means slow down. `retry_after` is in seconds.

```ruby
  class RateLimited < Error
```

`RateLimited` adds one more value.

```ruby
    attr_reader :retry_after
```

A getter for `retry_after`.

```ruby
    def initialize(message = nil, status: 429, retry_after: Client::DEFAULT_RETRY_AFTER)
```

Its constructor has defaults: status 429 and `Client::DEFAULT_RETRY_AFTER` (60). The default is evaluated when the error is made, so `Client` is looked up then, and Rails autoloads it if needed.

```ruby
      super(message, status: status)
```

It passes the message and status up to `Error`.

```ruby
      @retry_after = retry_after
```

It remembers the seconds to wait.

```ruby
    end
  end
```

`end` closes `RateLimited`.

```ruby
  # No Kit connection exists yet, so there is no token to call Kit with. Part A of Slice 4 raises it from
  # Canary::KitAccess.client; Slice 2 stops raising it once a connection is stored.
  class NotConnected < Error; end
```

Slice 4. A comment, then `NotConnected`: no Kit connection exists yet, so there is no token to call Kit with. `Canary::KitAccess.client` raises it. Slice 2 stops raising it once a connection is stored.

```ruby
  # 5xx, timeouts, connection failures: Kit (or the network) is not answering properly. kind says which, when no
  # HTTP status came back: :timeout (a connect or read timeout) or :no_answer (refused, reset, unknown host). It is
  # decided from the exception class, never from message text.
```

A comment (review fix 11): `Unavailable` covers 5xx, timeouts and connection failures, that is, Kit or the network is not answering properly. `kind` says which when no HTTP status came back: `:timeout` or `:no_answer`. It is decided from the exception class and never from message text.

```ruby
  class Unavailable < Error
```

`Unavailable` is now a class with a body.

```ruby
    attr_reader :kind
```

A getter for `kind`.

```ruby
    def initialize(message = nil, status: nil, kind: nil)
```

The constructor takes the message, the optional status and the optional `kind`.

```ruby
      super(message, status: status)
```

It passes the message and status up.

```ruby
      @kind = kind
```

It remembers the kind. A 5xx has a status and no kind.

```ruby
    end
  end
```

`end` closes `Unavailable`.

```ruby
  # A 2xx answer whose body does not match the schema we recorded. paths lists the failing JSON pointers.
```

A comment: a 2xx answer whose body does not match the schema we recorded. `paths` lists the failing JSON pointers.

```ruby
  class ShapeDrift < Error
```

`ShapeDrift` is the error the canary exists to catch.

```ruby
    attr_reader :shape, :paths
```

Getters for the schema name and the list of failing paths.

```ruby
    def initialize(shape:, paths:, detail: nil, status: nil)
```

The constructor takes the schema name and the paths as required keywords, and an optional detail and status.

```ruby
      @shape = shape
```

It remembers the schema name.

```ruby
      @paths = paths
```

It remembers the paths.

```ruby
      super([ "response does not match #{shape} at #{paths.join(', ')}", detail ].compact.join(": "), status: status)
```

`super([...].compact.join(": "), ...)` builds one message from the first part and the optional detail. `compact` drops the detail if it is `nil`.

```ruby
    end
  end
```

`end` closes `ShapeDrift`.

```ruby
end
```

`end` closes `module Kit`.

### src/app/lib/kit/client.rb
<!-- sha: 1e0b11a6400b -->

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
```

A comment: the client is the only place the app talks to Kit, and it never retries.

```ruby
  class Client
```

`class Client` starts the class.

```ruby
    BASE_URL = "https://api.kit.com".freeze
    OPEN_TIMEOUT = 5 # seconds to connect
    READ_TIMEOUT = 10 # seconds to wait for the answer
    DEFAULT_RETRY_AFTER = 60 # seconds, when a 429 has no Retry-After header
    RETRY_AFTER_RANGE = (1..3600) # a Retry-After outside this is clamped
```

Constants (names in capitals). `.freeze` makes the string unchangeable. The timeouts are the numbers from CON-001 section 2.1: wait 5 seconds to connect and 10 seconds for an answer. `DEFAULT_RETRY_AFTER` is used when a 429 has no header, and a `Retry-After` outside `1..3600` is clamped.

```ruby
    attr_reader :connection, :last_status
```

Two getters. `connection` is public so a spec can check the timeouts on the real Faraday object. `last_status` holds the HTTP status of the latest call, so `kit:ping` can print it.

```ruby
    def initialize(access_token:, logger: Rails.logger)
```

The constructor. `access_token:` is a required keyword argument. `logger: Rails.logger` is optional and defaults to the Rails logger.

```ruby
      @connection = Faraday.new(
```

`Faraday.new(...)` builds the connection.

```ruby
        url: BASE_URL,
```

The base URL.

```ruby
        headers: { "Authorization" => "Bearer #{access_token}", "Accept" => "application/json" },
```

Two headers: the bearer token and `Accept: application/json`.

```ruby
        request: { open_timeout: OPEN_TIMEOUT, read_timeout: READ_TIMEOUT }
```

The two timeouts.

```ruby
      ) do |f|
```

The block lists the middleware, the layers every request passes through.

```ruby
        f.use Kit::RateCounter
```

`Kit::RateCounter` counts each call per minute (Slice 4). It is first, so failed calls and timeouts count too.

```ruby
        f.use Kit::Timing, logger: logger
```

`Kit::Timing` logs the status and the time of each call, without the URL query, headers or body.

```ruby
        f.request :json
```

`f.request :json` turns a hash body into JSON for the POST.

```ruby
        f.adapter Faraday.default_adapter
```

The adapter, the part that really sends the request. WebMock replaces it in specs.

```ruby
      end
```

`end` closes the block.

```ruby
    end
```

`end` closes the constructor.

```ruby
    # GET /v4/account (endpoint id kit.account.get)
```

A comment, then the public method `account`: `GET /v4/account`. It calls the private `get` with the path and the schema it must pass.

```ruby
    def account
      get("/v4/account", ResponseShapes::ACCOUNT_GET)
    end
```

`end` closes `account`.

```ruby
    # GET /v4/subscribers?include_total_count=true&per_page=1 (endpoint id kit.subscribers.list_total). Returns the count.
```

A comment, then `subscriber_total`: `GET /v4/subscribers?include_total_count=true&per_page=1`. It returns the count only.

```ruby
    def subscriber_total
      body = get("/v4/subscribers?include_total_count=true&per_page=1", ResponseShapes::SUBSCRIBERS_LIST_TOTAL)
      body.dig("pagination", "total_count")
    end
```

It reads the number out of the checked body with `dig`, which returns `nil` instead of raising if a key is missing.

```ruby
    # GET /v4/subscribers (endpoint id kit.subscribers.list). after is the cursor from a previous page.
```

A comment, then `subscribers`: the subscriber list. `after` is the cursor from a previous page.

```ruby
    def subscribers(after: nil)
      get("/v4/subscribers", ResponseShapes::SUBSCRIBERS_LIST, params: { after: after }.compact)
    end
```

`{ after: after }.compact` drops the cursor when it is `nil`, so no empty parameter is sent.

```ruby
    # GET /v4/tags (endpoint id kit.tags.list)
```

A comment, then `tags`: `GET /v4/tags`.

```ruby
    def tags
      get("/v4/tags", ResponseShapes::TAGS_LIST)
    end
```

`end` closes `tags`.

```ruby
    # GET /v4/webhook_endpoints (endpoint id kit.webhook_endpoints.list)
```

A comment, then `webhook_endpoints`: `GET /v4/webhook_endpoints`.

```ruby
    def webhook_endpoints
      get("/v4/webhook_endpoints", ResponseShapes::WEBHOOK_ENDPOINTS_LIST)
    end
```

`end` closes `webhook_endpoints`.

```ruby
    # POST /v4/subscribers (endpoint id kit.subscribers.create). Kit answers 201 with the new subscriber.
```

A comment, then `create_subscriber`: `POST /v4/subscribers`. Kit answers 201 with the new subscriber.

```ruby
    def create_subscriber(email:, first_name:)
      post("/v4/subscribers", { email_address: email, first_name: first_name }, ResponseShapes::SUBSCRIBERS_CREATE)
    end
```

It sends the email and first name and checks the answer against its own schema.

```ruby
    private
```

`private` hides everything below from other classes.

```ruby
    def get(path, shape, params: {})
      call(shape) { connection.get(path, params) }
    end
```

`get` sends a GET inside `call`, with the shape the answer must have.

```ruby
    def post(path, body, shape)
      call(shape) { connection.post(path, body) }
    end
```

`post` does the same for a POST with a body.

```ruby
    # One request, parsed through its schema, with Faraday failures turned into Kit::Unavailable.
```

A comment: one request, parsed through its schema, with Faraday failures turned into `Kit::Unavailable`.

```ruby
    def call(shape)
```

`call` takes the shape and a block that makes the request.

```ruby
      response = yield
```

`yield` runs the block and gets the response.

```ruby
      @last_status = response.status
```

It remembers the status.

```ruby
      raise_for_status!(response)
```

`raise_for_status!` raises a typed error for any bad status.

```ruby
      ResponseShapes.check!(shape, parse(response, shape), status: response.status)
```

It parses the body and checks it against the schema. A body that is wrong raises `ShapeDrift`.

```ruby
    rescue Faraday::TimeoutError, Faraday::ConnectionFailed => e
```

A `rescue` at the end of a method catches errors from the whole method. This one takes the two failures where Kit did not answer: a timeout, or a failed connection.

```ruby
      @last_status = nil
```

It forgets the status, because there was none.

```ruby
      raise Unavailable.new("Kit did not answer: #{e.class.name.demodulize}", kind: timeout?(e) ? :timeout : :no_answer)
```

It raises `Unavailable` with the error class name only, and the `kind`: `:timeout` when `timeout?` says so, else `:no_answer`. No message text and no URL are kept.

```ruby
    rescue Faraday::Error => e
```

Any other Faraday error is caught here.

```ruby
      @last_status = nil
```

It also forgets the status.

```ruby
      raise Unavailable, "Kit call failed: #{e.class.name.demodulize}"
```

It raises a plain `Unavailable` with the class name and no kind.

```ruby
    end
```

`end` closes `call`.

```ruby
    # A read timeout is Faraday::TimeoutError. A connect timeout arrives as Faraday::ConnectionFailed whose cause is a
    # timeout class (Net::OpenTimeout). The class decides, the message text never does.
```

A comment (review fix 11): a read timeout is `Faraday::TimeoutError`. A connect timeout arrives as `Faraday::ConnectionFailed` whose cause is a timeout class (`Net::OpenTimeout`). The class decides, the message text never does.

```ruby
    def timeout?(error)
```

`timeout?` takes the error.

```ruby
      error.is_a?(Faraday::TimeoutError) || error.cause.is_a?(Timeout::Error)
```

It is true for a Faraday timeout, or when the error's `cause` is a `Timeout::Error`.

```ruby
    end
```

`end` closes `timeout?`.

```ruby
    # CON-001 section 2.1. A 2xx falls through to the schema check. Any other status is a plain Kit::Error.
```

A comment: the error table from CON-001 section 2.1.

```ruby
    def raise_for_status!(response)
```

`raise_for_status!` takes the response.

```ruby
      case response.status
```

A `case` on the status.

```ruby
      when 401 then raise Unauthorized.new(error_message(response), status: 401)
```

401 raises `Unauthorized` with Kit's message.

```ruby
      when 422 then raise Unprocessable.new(error_message(response), status: 422)
```

422 raises `Unprocessable` with Kit's message.

```ruby
      when 429 then raise RateLimited.new("Kit rate limit", retry_after: retry_after(response))
```

429 raises `RateLimited` with the wait time from the header.

```ruby
      when 500..599 then raise Unavailable.new("Kit answered #{response.status}", status: response.status)
```

Any status from 500 to 599 raises `Unavailable`: Kit is down. It keeps the status.

```ruby
      when 200..299 then nil
```

A 2xx does nothing (`nil`) and falls through to the schema check.

```ruby
      else raise Error.new("Kit answered #{response.status}, which the contract does not list", status: response.status)
```

Any other status (a 403, say) raises a plain `Kit::Error`.

```ruby
      end
```

`end` closes the `case`.

```ruby
    end
```

`end` closes the method.

```ruby
    def retry_after(response)
```

`retry_after` reads the header.

```ruby
      seconds = Integer(response.headers["Retry-After"], exception: false) || DEFAULT_RETRY_AFTER
```

`Integer(..., exception: false)` returns `nil` instead of raising when the text is not a number, and `||` then uses the 60 second default.

```ruby
      seconds.clamp(RETRY_AFTER_RANGE.min, RETRY_AFTER_RANGE.max)
```

`clamp` keeps the number inside `1..3600`.

```ruby
    end
```

`end` closes the method.

```ruby
    def error_message(response)
```

`error_message` pulls the message out of an error body.

```ruby
      body = ResponseShapes.check!(ResponseShapes::KIT_ERRORS, JSON.parse(response.body))
```

The body must itself match the `KIT_ERRORS` schema.

```ruby
      body["errors"].join("; ")
```

It joins several messages with `; `.

```ruby
    rescue JSON::ParserError, ShapeDrift
```

The `rescue` keeps a broken error body from hiding the real problem.

```ruby
      "Kit answered #{response.status} with an unexpected body"
```

In that case it uses a plain message with the status.

```ruby
    end
```

`end` closes the method.

```ruby
    def parse(response, shape)
```

`parse` turns the response text into Ruby data.

```ruby
      JSON.parse(response.body)
```

`JSON.parse` does it.

```ruby
    rescue JSON::ParserError
```

If the text is not JSON at all (an HTML maintenance page), it rescues the parse error.

```ruby
      raise ShapeDrift.new(shape: ResponseShapes::NAMES.fetch(shape), paths: [ "" ], detail: "body is not JSON", status: response.status)
```

It raises `ShapeDrift` with an empty path list and the detail "body is not JSON".

```ruby
    end
```

`end` closes `parse`.

```ruby
  end
```

`end` closes the class.

```ruby
end
```

`end` closes the module.

### src/app/lib/kit/response_shapes.rb
<!-- sha: 8f4f4624356f -->

The runtime schema check. The JSON Schemas are the files in `config/contracts/`, which are byte copies of the contracts and are guarded by `script/contracts.py check`. This file loads them and gives one method, `check!`, that either returns the body or raises `ShapeDrift`. The rule is "parse, never cast". See [the contracts](../04-our-app.md#the-contracts-and-their-schemas).

```ruby
require "json_schemer"
```

Loads the `json_schemer` gem.

```ruby
module Kit
  # The runtime check for every Kit response. The schemas are the files in config/contracts/, which
  # script/contracts.py copies byte for byte from the frozen contracts. We never cast a body.
  module ResponseShapes
    DIR = Rails.root.join("config/contracts")

    def self.schema_from(file)
      JSONSchemer.schema(DIR.join("#{file}.schema.json"))
    end
```

Opens `Kit` and then a nested module, `ResponseShapes`. A module with `def self.something` methods is Ruby's way of grouping plain functions. `DIR` is the schema folder, built from `Rails.root`. `schema_from` reads one schema file and gives back a schema object that can validate data. It is defined before the constants because the constants use it as soon as the file loads.

```ruby
    # Each constant is named like the schema in CON-days-since-001 section 2. We load only the ones in use.
    ACCOUNT_GET = schema_from("account_get")
    KIT_ERRORS = schema_from("kit_errors")

    NAMES = { ACCOUNT_GET => "ACCOUNT_GET", KIT_ERRORS => "KIT_ERRORS" }.freeze
```

`ACCOUNT_GET` and `KIT_ERRORS` are the two schemas Slice 0 needs, named like the schemas in CON-days-since-001 section 2. More arrive with their slices. `NAMES` is a hash from each schema object back to its name, used in error messages. Using the objects as hash keys works because each is one object created once.

```ruby
    # Returns the body when it matches; raises Kit::ShapeDrift (with the JSON paths that failed) when not.
    def self.check!(shape, body, status: nil)
      errors = shape.validate(body).to_a
      return body if errors.empty?

      raise ShapeDrift.new(
        shape: NAMES.fetch(shape),
        paths: errors.map { |e| e["data_pointer"] }.uniq,
        detail: errors.map { |e| e["error"] }.first(3).join("; "),
        status: status
      )
    end
  end
end
```

`check!` runs the schema over the body. `validate(body)` returns a lazy list of errors; `.to_a` forces it. No errors: return the body unchanged. Otherwise it raises `ShapeDrift` with the schema name, the JSON pointers where the data failed (`data_pointer`, such as `/account`), and the first three error texts as detail. The `!` in the name is a Ruby habit for "this raises on failure". The schemas allow extra fields, so a new field from Kit is not drift, but a missing or retyped one is.

Slice 4 change: Slice 4 adds the schemas for the new endpoints. A missing required key is now reported with its own path (for example `/account/plan/on_trial`), not only its parent, so drift evidence names the field. Values are never read.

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

