# app/lib: the Kit client

Everything that talks to Kit lives here, and only here. The rule is checked by `spec/architecture/boundaries_spec.rb`.

### src/app/lib/kit.rb
<!-- sha: ba2378be0886 -->

The `Kit` module and the error classes. Rails loads `app/lib` automatically (a feature called autoloading), and it expects the file `kit.rb` to define a constant called `Kit`. This file holds the errors, and `kit/client.rb`, `kit/timing.rb` and `kit/response_shapes.rb` add to the same module. See [errors and exceptions](../01-ruby.md#errors-and-exceptions) and [the Kit contract](../03-kit.md).

```ruby
# Everything that talks to Kit lives in this module (app/lib/kit/). Nothing else in app/ may name
# api.kit.com or Faraday: spec/architecture/boundaries_spec.rb enforces it (CON-001 I-09).
module Kit
```

The top comment states the rule: only this folder names `api.kit.com` or Faraday. A spec enforces it. `module Kit` groups the code under one name, which is called a namespace.

```ruby
  # Base class, so a caller can rescue "anything Kit did" in one line.
  class Error < StandardError
    attr_reader :status

    def initialize(message = nil, status: nil)
      super(message)
      @status = status
    end
  end
```

`Kit::Error` is the parent of every error we raise for Kit. A caller can write `rescue Kit::Error` to catch them all. It inherits from `StandardError`, Ruby's normal base for errors. `attr_reader :status` makes a getter method for `@status`. `initialize` is the constructor: it takes an optional message and a keyword argument `status:`, passes the message to `super` (the parent class), and keeps the status. The HTTP status is there so the `kit:ping` task can print it.

```ruby
  # 401: the token is wrong, revoked or expired.
  class Unauthorized < Error; end
```

`Unauthorized` is a subclass with no new code. The empty body `; end` on one line is fine in Ruby. Its only job is to have its own name, so callers can handle a bad token differently from a Kit outage.

```ruby
  # 422: Kit rejected what we sent. The message is Kit's own, joined with "; ".
  class Unprocessable < Error; end
```

`Unprocessable`: Kit refused what we sent. The message will be Kit's own words.

```ruby
  # 429: slow down. retry_after is in seconds.
  class RateLimited < Error
    attr_reader :retry_after

    def initialize(message = nil, status: 429, retry_after: Client::DEFAULT_RETRY_AFTER)
      super(message, status: status)
      @retry_after = retry_after
    end
  end
```

`RateLimited` adds `retry_after`, the seconds to wait. Its constructor has defaults: status 429 and `Client::DEFAULT_RETRY_AFTER` (60). The default is evaluated when the error is made, so `Client` is looked up then, and Rails autoloads it if needed.

```ruby
  # 5xx, timeouts, connection failures: Kit (or the network) is not answering properly.
  class Unavailable < Error; end
```

`Unavailable`: the answer was a 5xx, or Kit did not answer in time, or the connection failed. Jobs will retry these.

```ruby
  # A 2xx answer whose body does not match the schema we recorded. paths lists the failing JSON pointers.
  class ShapeDrift < Error
    attr_reader :shape, :paths

    def initialize(shape:, paths:, detail: nil, status: nil)
      @shape = shape
      @paths = paths
      super([ "response does not match #{shape} at #{paths.join(', ')}", detail ].compact.join(": "), status: status)
    end
  end
end
```

`ShapeDrift`: Kit answered with success, but the body does not match the schema we recorded. This is the error the canary exists to catch. It keeps the schema name and the list of JSON pointers that failed (`paths`) as evidence. `super([...].compact.join(": "), ...)` builds one message from the first part and the optional `detail`; `compact` drops a `nil` detail.

### src/app/lib/kit/client.rb
<!-- sha: feda5e7cfe8b -->

`Kit::Client`, the one place the app calls Kit. In Slice 0 it can do one thing, `account`, but the shape is ready for the other methods in CON-001. It returns a `Hash` that passed its schema, or it raises one typed error. It never retries: background jobs own retries. See [Faraday](../03-kit.md#how-we-call-kit).

```ruby
require "faraday"
```

Loads the Faraday gem. Bundler already did that through the Gemfile, but being explicit makes it clear this file depends on it.

```ruby
module Kit
  # The only place the app talks to Kit (CON-001). Slice 0 has one method: #account.
  # It returns a Hash that has passed the runtime schema, or raises one typed Kit::Error. No retries here: jobs own them.
  class Client
```

Reopens the `Kit` module (the same one as in `kit.rb`). The comment says what the class is for.

```ruby
    BASE_URL = "https://api.kit.com".freeze
    OPEN_TIMEOUT = 5 # seconds to connect
    READ_TIMEOUT = 10 # seconds to wait for the answer
    DEFAULT_RETRY_AFTER = 60 # seconds, when a 429 has no Retry-After header
    RETRY_AFTER_RANGE = (1..3600) # a Retry-After outside this is clamped
```

Constants (names in capitals). `.freeze` makes the string unchangeable. The timeouts are the numbers from CON-001 section 2.1: wait 5 seconds to connect and 10 seconds for an answer. `DEFAULT_RETRY_AFTER` is the 60 seconds to wait when Kit sends a 429 without a `Retry-After` header.

```ruby
    attr_reader :connection, :last_status
```

Two getters. `connection` is public so a spec can check the timeouts on the real Faraday object. `last_status` holds the HTTP status of the latest call, so `kit:ping` can print it.

```ruby
    def initialize(access_token:, logger: Rails.logger)
      @connection = Faraday.new(
        url: BASE_URL,
        headers: { "Authorization" => "Bearer #{access_token}", "Accept" => "application/json" },
        request: { open_timeout: OPEN_TIMEOUT, read_timeout: READ_TIMEOUT }
      ) do |f|
        f.use Kit::Timing, logger: logger
        f.adapter Faraday.default_adapter
      end
    end
```

The constructor. `access_token:` is a required keyword argument. `logger: Rails.logger` is optional and defaults to the Rails logger. `Faraday.new(...)` builds the connection: the base URL, two headers (the Bearer token and `Accept: application/json`) and the timeouts. The block `do |f| ... end` configures the middleware chain: `f.use Kit::Timing` adds our timing logger, and `f.adapter` picks the default HTTP library. The token lives only in the header and never appears in a log line, because `Kit::Timing` does not print headers. See [blocks](../01-ruby.md#blocks).

```ruby
    # GET /v4/account (endpoint id kit.account.get)
    def account
      get("/v4/account", ResponseShapes::ACCOUNT_GET)
    end
```

The public method. It calls the private `get` with the path and the schema it must pass. `ResponseShapes::ACCOUNT_GET` is looked up inside the `Kit` module.

```ruby
    private
```

Everything below `private` can only be called from inside the class.

```ruby
    def get(path, shape)
      response = connection.get(path)
      @last_status = response.status
      raise_for_status!(response)
      ResponseShapes.check!(shape, parse(response, shape), status: response.status)
    rescue Faraday::TimeoutError, Faraday::ConnectionFailed => e
      @last_status = nil
      raise Unavailable, "Kit did not answer: #{e.class.name.demodulize}"
    rescue Faraday::Error => e
      @last_status = nil
      raise Unavailable, "Kit call failed: #{e.class.name.demodulize}"
    end
```

Makes the call and checks the answer in four steps: send the request, remember the status, raise a typed error for a bad status, then parse the body and check it against the schema. The `rescue` at the end of a method catches timeouts and connection failures from Faraday, forgets the status (there was none), and raises `Unavailable` with a message that never includes the token. `e.class.name.demodulize` turns `Faraday::TimeoutError` into `TimeoutError`. The second `rescue`, for the parent `Faraday::Error`, catches everything else Faraday can raise, such as `Faraday::SSLError` for a bad certificate, and also raises `Unavailable`. It comes after the first, so the specific case wins.

```ruby
    # CON-001 section 2.1. A 2xx falls through to the schema check. Any other status is a plain Kit::Error.
    def raise_for_status!(response)
      case response.status
      when 401 then raise Unauthorized.new(error_message(response), status: 401)
      when 422 then raise Unprocessable.new(error_message(response), status: 422)
      when 429 then raise RateLimited.new("Kit rate limit", retry_after: retry_after(response))
      when 500..599 then raise Unavailable.new("Kit answered #{response.status}", status: response.status)
      when 200..299 then nil
      else raise Error.new("Kit answered #{response.status}, which the contract does not list", status: response.status)
      end
    end
```

The error table from CON-001 section 2.1 as a `case` statement. 401 and 422 read Kit's own error message. 429 reads the wait time from the header. Anything from 500 to 599 means Kit is down. A 2xx does nothing and falls through to the schema check. Any other status (a 403, say) raises a plain `Kit::Error`, because the contract does not list it and we must not treat it as drift.

```ruby
    def retry_after(response)
      seconds = Integer(response.headers["Retry-After"], exception: false) || DEFAULT_RETRY_AFTER
      seconds.clamp(RETRY_AFTER_RANGE.min, RETRY_AFTER_RANGE.max)
    end
```

Reads the `Retry-After` header as a whole number. `Integer(..., exception: false)` returns `nil` instead of raising when the text is not a number, and `||` then uses the 60 second default. A 429 body is never read, because we have not captured a real one yet (assumption A-AS-02).

```ruby
    def error_message(response)
      body = ResponseShapes.check!(ResponseShapes::KIT_ERRORS, JSON.parse(response.body))
      body["errors"].join("; ")
    rescue JSON::ParserError, ShapeDrift
      "Kit answered #{response.status} with an unexpected body"
    end
```

Pulls the message out of an error body. The body must itself match the `KIT_ERRORS` schema; if it is not JSON or has the wrong shape, we fall back to a plain message with the status. The `rescue` here keeps a broken error body from hiding the real problem. `join("; ")` puts several messages on one line.

```ruby
    def parse(response, shape)
      JSON.parse(response.body)
    rescue JSON::ParserError
      raise ShapeDrift.new(shape: ResponseShapes::NAMES.fetch(shape), paths: [ "" ], detail: "body is not JSON", status: response.status)
    end
  end
end
```

Turns the response text into Ruby data. If the text is not JSON at all (for example an HTML maintenance page), it raises `ShapeDrift` with an empty path list and the detail "body is not JSON".

### src/app/lib/kit/response_shapes.rb
<!-- sha: 36d63134782f -->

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

