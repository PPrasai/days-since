# 01. Ruby for a TypeScript, Python and Java developer

This chapter teaches the Ruby you need to read every file in this repo. Each idea has three parts: a short example, a comparison with a language you know, and a pointer to the place where this app uses it.

How to use it: read it once, top to bottom. Later, when a file in `book/code/` mentions a word you have forgotten (block, mixin, `Data.define`), come back to the section with that name.

## Try every example yourself

Every example marked `# try it` runs as it is. There is no Ruby on the Windows PC, so run it inside Docker with the project's `rd` script, from the project root:

```bash
bash rd ruby -e 'puts "hello".upcase'
```

For a longer snippet, put it in a file under `src/` (say `src/try.rb`), run `bash rd ruby try.rb`, and delete the file after. For a Rails console with the whole app loaded, use `bash rd bin/rails runner 'puts Incident.count'`.

## Everything is an object

Numbers, strings, `nil` and classes are all objects. You call methods on them with a dot: `"abc".upcase`, `5.times { ... }`, `nil.to_a`. There are no bare functions. Even `puts` is a method that every object has.

You may leave the brackets off a call. `puts "hi"` is the same as `puts("hi")`. Rails code does this a lot. This repo keeps the brackets when it makes the code clearer.

The last expression in a method is its return value. There is usually no `return`. Almost everything is an expression, including `if` and `case`:

```ruby
# try it
def label(n)
  if n.zero? then "none" else "some" end
end
puts label(0)  # none
puts label(3)  # some
```

TypeScript and Java need `return` (or an arrow function with no braces). Python needs it too. In Ruby you use `return` only to leave early. See `Kit::Client#retry_after`, now in `Kit::ErrorMapping` ([app/lib/kit/error_mapping.rb](code/app-lib.md)).

A method can be written on one line with `=`:

```ruby
# try it
def double(n) = n * 2
puts double(21)  # 42
```

We call this the "endless method". It is used for tiny methods such as `def lost? = status == "lost"` in [app/models/kit_connection.rb](code/app-other.md).

## Classes, constants and namespaces

A `class` makes objects. `class Unauthorized < Error; end` makes a class that inherits from `Error`. The `;` lets us write the empty body on one line.

```ruby
# try it
class Animal
  LEGS = 4          # a constant: its name starts with a capital letter

  attr_reader :name # writes the getter method `name` for us

  def initialize(name) # the constructor
    @name = name       # @ marks an instance variable, private to the object
  end

  def to_s = "#{name} has #{LEGS} legs"
end

puts Animal.new("Rex")   # Rex has 4 legs
puts Animal::LEGS        # 4   (:: reaches inside a class or module)
```

| Ruby | TypeScript | Python | Java |
|---|---|---|---|
| `initialize` | `constructor` | `__init__` | constructor |
| `@name` | `this.name` | `self.name` | `this.name` |
| `attr_reader :name` | a `get name()` | a `@property` | a getter |
| `Animal::LEGS` | `Animal.LEGS` | `Animal.LEGS` | `Animal.LEGS` |

There is no public field. Outside code can only call methods. That is why `attr_reader` exists. `attr_accessor` adds a setter too, and `attr_writer` only the setter.

Where we use it: the error classes in [app/lib/kit.rb](code/app-lib.md). `Kit::Error` takes `status:` and keeps it in `@status`. `Kit::RateLimited` adds `retry_after` and calls `super` to let the parent run its part of the constructor.

### private, public and class methods

`private` on a line of its own makes every method after it private. Calling one from outside raises `NoMethodError`. Ruby has no `protected` use in this repo.

A class method is a method on the class itself. There are two ways to write one, and this repo uses both:

```ruby
# try it
class Counter
  def self.zero = new(0)        # style 1: def self.name

  class << self                 # style 2: open "the class's own methods"
    def of(n) = new(n)
    private                     # private inside the block makes these private class methods
    def secret = 42
  end

  def initialize(n) = @n = n
  attr_reader :n
end

puts Counter.zero.n   # 0
puts Counter.of(5).n  # 5
begin
  Counter.secret
rescue NoMethodError => e
  puts "private: #{e.message[0, 40]}"
end
```

`class << self` is used in `Kit::TokenManager` and `Canary::Manifest`. `def self.name` is used in `Evidence`, `Webhooks::Signature` and many more. To make one `def self.x` private, you cannot just write `private` above it. You must write `private_class_method :x` after it, as in [app/lib/evidence.rb](code/app-lib.md) and [app/services/webhooks/signature.rb](code/app-other.md).

TypeScript says `static`, Python says `@classmethod` or `@staticmethod`, Java says `static`.

### Modules: namespaces and mixins

A `module` is a named bag of methods and constants. It has two uses.

**As a namespace.** `module Kit` holds `Kit::Client`, `Kit::Timing` and `Kit::Error`. Nothing else. It is like a TypeScript namespace, a Python package or a Java package.

**As a mixin.** A module's methods can be added to a class with `include`. The class then has those methods:

```ruby
# try it
module Shouting
  def shout = name.upcase + "!"   # the module calls `name`, which the including class must provide
end

class Dog
  include Shouting
  def name = "rex"
end

puts Dog.new.shout   # REX!
```

Python calls this a mixin class (multiple inheritance). Java would use an interface with default methods. TypeScript would use a class mixin function, which is rare.

Where we use it:

- `Kit::Client` and `Kit::OAuth` both `include ErrorMapping` ([app/lib/kit/error_mapping.rb](code/app-lib.md)). The module holds the one table that turns an HTTP status into an error class, so the two clients cannot map an answer differently. The module expects the including class to provide `connection` and, optionally, `token_endpoint?`. The module's `call` method waits for a block (see the next section).
- `FixtureHelpers`, `KitOauthHelpers` and `TimeHelpers` in `spec/support/` are added to every spec with `RSpec.configure { |config| config.include ... }`.

A module whose methods are all `def self.x` is used as a bag of functions, not as a mixin. `Evidence`, `Webhooks::Signature`, `Webhooks::Ingest` and `Canary::IncidentRecorder` are like that. You never create an instance. They are the closest thing Ruby has to a static utility class.

### Class bodies are code

The body of a `class` or `module` runs when the file loads. That is why this works:

```ruby
# from src/app/lib/kit/response_shapes.rb
ACCOUNT_GET = schema_from("account_get")
```

It calls a method once, at load time, and stores the result in a constant. A constant is an ordinary name that starts with a capital letter. Ruby lets you reassign it with a warning, so we `freeze` things we mean to keep fixed.

### Constants, freeze and equality

`freeze` makes an object unchangeable. `"abc".freeze << "d"` raises `FrozenError`. We freeze constants such as `BASE_URL = "https://api.kit.com".freeze` and the arrays and hashes in `Evidence`, `Kit::ResponseShapes::NAMES` and `Canary::Checks::ContractDrift::CALLS`. TypeScript's `as const` and `Object.freeze`, Java's `final` and `List.of`, and Python's `tuple` are the nearest ideas. A frozen array can still hold a mutable string, so freezing is shallow.

`Kit::ResponseShapes::NAMES` is a hash whose keys are not strings. They are the schema objects. Ruby hashes accept any object as a key and look it up by the object's identity unless the class says otherwise. This is how `NAMES.fetch(shape)` finds "ACCOUNT_GET" for the schema object `shape`.

## Methods and arguments

Ruby methods accept three kinds of arguments:

```ruby
# try it
def greet(name, greeting = "Hello", punctuation: "!", **extra)
  "#{greeting}, #{name}#{punctuation} #{extra}"
end

puts greet("Ana")                       # Hello, Ana! {}
puts greet("Ana", "Hi", punctuation: "?", mood: "good")
```

- `name` is a required positional argument.
- `greeting = "Hello"` is a positional argument with a default.
- `punctuation: "!"` is a **keyword argument** with a default. `name:` with no default is required.
- `**extra` collects any other keywords into a hash. `*args` collects extra positional ones.

Keyword arguments are checked. A missing required one, or an unknown one, raises `ArgumentError`. It is like passing an options object in TypeScript, but the language checks the names. Python has the same idea with `*` and `**kwargs`.

In this app: `def initialize(access_token:, logger: Rails.logger)` in `Kit::Client` takes one required and one defaulted keyword. A default can be any expression, here `Rails.logger`, and it runs when the method is called. `Kit::TokenManager.connect!(code:)` is called with `connect!(code: params[:code].to_s)`.

`def store(connection, body, **extra)` in `Kit::TokenManager` collects extra keywords and passes them on with `**extra`. See `store(connection, body, refresh_reuse_accepted: true)`.

### The ? and ! in names

A method that ends in `?` answers true or false (`lost?`, `blank?`). A method that ends in `!` is the "loud" version of another method: it raises on failure or changes the object itself (`update!`, `create!`, `refresh!`, `connect!`). These are conventions, not rules of the language. The `!` in `update!` means "raise `ActiveRecord::RecordInvalid` if it cannot save". `update` returns `false` instead.

## Symbols and hashes

A symbol is a name that is its own value: `:status`, `:solid_queue`. It is cheap to compare and never changes. Think of an interned string constant, like a TypeScript string literal type or a Java enum value.

A hash is a dictionary. It has two styles of key:

```ruby
# try it
a = { "Authorization" => "Bearer abc" }   # string key, with the => arrow
b = { status: 429 }                       # symbol key, short form
puts a["Authorization"]
puts b[:status]
puts({ status: 429 } == { :status => 429 })  # true, same thing
```

JSON parsed with `JSON.parse` gives **string** keys, so we write `body["errors"]`, not `body[:errors]`. A very common mistake for newcomers. Rails' `params` is a special hash that accepts both.

Useful hash methods that appear in the code:

```ruby
# try it
h = { "id" => 7, "name" => "x", "extra" => nil }
puts h.dig("id")                       # 7. dig walks several levels and gives nil, not a crash
puts({ "a" => { "b" => 1 } }.dig("a", "b"))  # 1
puts h.fetch("id")                     # 7. fetch raises KeyError if the key is missing
puts h.fetch("zzz", "default")         # default
p h.slice("id", "name")                # {"id" => 7, "name" => "x"}
p h.except("extra")                    # {"id" => 7, "name" => "x"}
p h.compact                            # drops nil values: {"id" => 7, "name" => "x"}
p h.merge("id" => 8)                   # a new hash, the old one is unchanged
p h.transform_values(&:to_s)           # {"id" => "7", "name" => "x", "extra" => ""}
p h.to_h { |k, v| [k.to_sym, v] }      # {id: 7, name: "x", extra: nil}
```

Where: `body.dig("pagination", "total_count")` in `Kit::Client#subscriber_total`. `.merge(fields)` in `Kit::OAuth#post`. `{ after: after }.compact` in `Kit::Client#subscribers` builds `{}` when there is no cursor and `{ after: "abc" }` when there is. `body.slice("human_minutes")` in `Admin::IncidentsController#update`. `from_env.values.all?(&:present?)` in the encryption initializer.

Ruby 3.4 prints a hash as `{"id" => 7}` and `{status: 429}`. Older text on the web shows `{"id"=>7}`.

## Blocks, procs and lambdas

A **block** is a chunk of code you hand to a method. It is written with `do ... end` or `{ ... }`, and its parameters sit between bars. The method decides when, and how often, to run it.

```ruby
# try it
puts [1, 2, 3].map { |n| n * 2 }.inspect       # [2, 4, 6], like arr.map(n => n * 2)

def twice
  yield   # run the block the caller gave us
  yield
end
twice { puts "hi" }                             # hi, hi
```

`yield` runs the block. A method can also name the block as an argument with `&block` and call `block.call`. A block can end a method early or return a value to the method that yielded.

In this app:

- `Faraday.new(...) do |f| ... end` runs the block once to let us set up the middleware.
- `response.on_complete { |done| ... }` in `Kit::Timing` runs the block when the answer arrives.
- `before do ... end`, `around do |example| ... end` and `it "..." do ... end` in specs take blocks.
- `Rails.application.configure do ... end` and the `content_security_policy do |policy| ... end` in `BoardController`.
- `call(shape) { connection.get(path, params) }` in `Kit::Client`. The `call` method in `ErrorMapping` does `response = yield`, so the block is the request, and the method wraps it with the error mapping. This is the Ruby way to write "run this, and handle failures the same way every time". In TypeScript you would pass a callback or an async function. In Python you might write a decorator or a context manager.
- `detached { refresh_step(force: force) }` in `Kit::TokenManager` runs the block in a new thread.

### &:name

`&:to_s` is a shortcut. `list.map(&:to_s)` means `list.map { |x| x.to_s }`. We write `index_by(&:kit_event_id)`, `checks.select(&:scheduled?)` and `all?(&:present?)`.

### Lambdas and procs

A **lambda** is a block saved in a variable. You make one with `->`, and call it with `.call` or `.()`.

```ruby
# try it
add = ->(a, b) { a + b }
puts add.call(1, 2)    # 3
puts add.(1, 2)        # 3
clock = -> { Time.now.year > 2000 }
puts clock.call        # true
```

It is a function value, like a TypeScript arrow function. A lambda checks its argument count, like a method does.

Where: `Canary::Checks::ContractDrift::CALLS` is a hash from endpoint id to a lambda, `"kit.account.get" => ->(client) { client.account }`. `Canary::Checks::Base#initialize` takes `clock:` and `sleeper:` as lambdas with defaults, so a spec can hand in a fake clock and never wait for real. `scope :open_now, -> { where(closed_at: nil) }` in `Incident` gives Active Record a lambda to run later.

`proc` and `Proc.new` are looser cousins of lambda. This repo does not use them by name.

## Collections (Enumerable)

Arrays, hashes and ranges share a large toolbox. These all appear in the code:

```ruby
# try it
nums = [3, 1, 2, 2]
p nums.map { |n| n * 2 }                     # [6, 2, 4, 4]
p nums.select(&:even?)                       # [2, 2]
p nums.filter_map { |n| n * 10 if n > 1 }    # [30, 20, 20]  map and drop nil in one step
p nums.uniq                                  # [3, 1, 2]
p nums.tally                                 # {3 => 1, 1 => 1, 2 => 2}  count each
p nums.max                                   # 3
p nums.sum                                   # 8
p nums.each_with_object({}) { |n, acc| acc[n] = true }   # builds a hash
p nums.reduce(0) { |sum, n| sum + n }        # 8
p nums.flat_map { |n| [n, n] }               # each item can give many
p (1..3).to_a                                # [1, 2, 3], a range
p (1...3).to_a                               # [1, 2], three dots exclude the end
p nums.sort.first(2)                         # [1, 2]
p %w[a b c]                                  # ["a", "b", "c"], %w makes a list of strings
p %i[a b c]                                  # [:a, :b, :c]
p nums.to_h { |n| [n, n * n] }               # {3 => 9, 1 => 1, 2 => 4}
p Array.new(3) { |i| i * i }                 # [0, 1, 4]
```

Where: `tally` in `Canary::Manifest::Validation#check_rules` finds a check listed twice. `filter_map` in `ProcessDeliveryJob#perform` and `Board::Summary`. `each_with_object` in `Evidence.mask_hash` and `Kit::RateCounter.counts_for_last_hour`. `reduce` in `Evidence.mask_string` (it runs each masking rule over the text in turn). `to_h { ... }` in `Canary::Manifest#recurring_tasks`. `Array.new(200) { rng.rand(...) }` in the property specs.

`index_by` is not plain Ruby. Rails adds it. See [02-rails](02-rails.md#what-active-support-adds).

Hash and array literals in this repo have spaces inside the brackets: `[ :id ]`, `[ pointer, *missing ]`. That is the style the `rubocop-rails-omakase` gem enforces. `*missing` "splats" an array into the new one: `[1, *[2, 3]]` is `[1, 2, 3]`.

## nil and truthiness

Only `nil` and `false` are false. `0`, `""` and `[]` are true. This is different from JavaScript and Python.

```ruby
# try it
puts "zero is truthy" if 0
puts nil.to_a.inspect          # []
x = nil
puts (x || "default")          # default: use the right side when the left is nil or false
x ||= "set"                    # assign only if x is nil or false
puts x                         # set
puts x&.upcase                 # SET   &. is the safe call, like ?. in TypeScript
y = nil
p y&.upcase                    # nil, no crash
puts "ok" unless y             # unless is "if not"
```

Where: `Integer(header, exception: false) || DEFAULT_RETRY_AFTER` in `ErrorMapping#retry_after` means "the number, or 60". `run&.ran_at` and `time&.getutc&.iso8601` in `Board::Summary` use the safe call. `ENV["X"].to_s.strip.presence || raise(...)` in `Kit::OAuth#setting` means "the cleaned value, or fail".

Rails adds `blank?`, `present?` and `presence`: `"  ".blank?` is true, `nil.blank?` is true, `"x".present?` is true, and `"x".presence` is `"x"` while `"".presence` is `nil`. See [02-rails](02-rails.md#what-active-support-adds).

A modifier `x if condition` runs `x` only when the condition holds. `plugin :solid_queue if ENV["SOLID_QUEUE_IN_PUMA"] == "1" || ...` in `config/puma.rb` is an example.

### & and && are different

`&&` stops when the left side is false (it "short-circuits"). `&` on booleans does not stop: both sides always run. `Admin::BaseController#authenticate` uses `&` on purpose, so that the user name compare and the password compare both always run, and the answer time does not tell an attacker which one was wrong. It is a constant-time habit. Normal code should use `&&`.

## case, when and ranges

`case` compares with `===`, which for a range means "is inside", and for a class means "is an instance of", and for a regex means "matches".

```ruby
# try it
def kind(status)
  case status
  when 200..299 then "ok"
  when 429 then "slow down"
  when 500..599 then "kit is down"
  else "other"
  end
end
puts kind(204), kind(429), kind(503), kind(404)
```

That is the shape of `ErrorMapping#raise_for_status!`. Ruby has no `switch` fall-through, so no `break`. Ruby 3 also has pattern matching (`case x in {name:}`), which this repo does not use.

## Strings, regular expressions and heredocs

`"Bearer #{token}"` puts a value into a double-quoted string. Single-quoted strings do not interpolate: `'#{x}'` is those literal characters. `.freeze` makes a string unchangeable.

A **heredoc** is a multi-line string. `<<~TEXT ... TEXT` strips the shared left indent:

```ruby
# try it
text = <<~TEXT
  line one
    indented
TEXT
puts text
```

See `RECURRING_HEADER` in `Canary::Manifest`.

A regular expression sits between slashes. `string.match?(re)` answers true or false. `string =~ re` gives the position or `nil`. `gsub(re, replacement)` replaces all matches, and `\1` in a single-quoted replacement means "what the first group matched". Named and numbered groups are also in `Regexp.last_match` after a match.

```ruby
# try it
puts "token tok_abc123".gsub(/(token\s+)\S+/, '\1<redacted>')  # token <redacted>
puts "a\nb".match?(/^b$/)     # true: ^ and $ match at every line
puts "a\nb".match?(/\Ab\z/)   # false: \A and \z mean the whole string
```

This last pair is a real gotcha, and the code relies on it: in Ruby `^` and `$` match at **every line break**, so a header with a newline in it can pass a pattern that looks anchored. `Webhooks::Signature::HEADER` uses `\A` and `\z`. JavaScript's `^` and `$` mean the whole string without the `m` flag, so this is easy to forget when coming from TypeScript.

`format("%.1f s", 2.34)` is Ruby's `sprintf`. `"%s" % x` is the same idea. See `BoardHelper#check_duration` and `Canary::NoteTemplates`.

`Evidence` (in `app/lib/evidence.rb`) is the biggest regex file. Read it slowly: `\p{L}` means any letter in any script, `(?:...)` is a group that does not capture, and `(?=...)` is "look ahead without consuming".

## Errors and exceptions

`raise Unavailable, "message"` stops the method and throws an error. `rescue` catches it. A method body can have its own `rescue` at the end, without a `begin`, as in `ErrorMapping#call`. A bare `raise` inside a `rescue` throws the same error again, as `Kit::Timing` does after it has logged.

```ruby
# try it
class AppError < StandardError
  attr_reader :status
  def initialize(message = nil, status: nil)
    super(message)       # let StandardError store the message
    @status = status
  end
end
class NotFound < AppError; end

def fetch(id)
  raise NotFound.new("no #{id}", status: 404) if id.nil?
  "item #{id}"
rescue NotFound => e                 # a rescue on the whole method body
  "handled #{e.class.name} (#{e.status}): #{e.message}"
ensure                               # runs always, like finally
  puts "done"
end
puts fetch(nil)
```

Rules to remember:

- The error base class is `StandardError`. A bare `rescue` catches `StandardError` and its children, not every exception.
- `rescue A, B => e` catches either. The first matching `rescue` wins, so list the narrow class first. See the order in `Auth::KitController#callback`: `InvalidGrant`, then `Unavailable, RateLimited`, then the parent `Kit::Error`.
- `e.cause` is the error that was being handled when this one was raised. `ErrorMapping#timeout?` reads `error.cause.is_a?(Timeout::Error)`.
- `ensure` is `finally`. `retry` re-runs a `begin` block. `raise ... unless x` guards. `Integer("x", exception: false)` returns `nil` instead of raising.
- Java's checked exceptions do not exist. Any method can raise anything, and no signature says so. That is why this app gives every Kit error one parent, `Kit::Error`, so a caller can write `rescue Kit::Error` to catch all, or a precise class to catch one kind.

Typed errors are how the rest of the app tells "Kit is down" from "our token is bad" without reading message text. `Kit::Unavailable#kind` (`:timeout` or `:no_answer`) is decided from the exception class, never from message text.

`rescue_from` is a Rails feature that handles an error type for a whole controller. This app does not use it. Each action rescues what it needs, as in `Auth::KitController#callback`.

### Timeouts

`Timeout.timeout(seconds) { ... }` raises `Timeout::Error` in the calling thread if the block runs too long. It is the standard library's blunt tool. `RunCheckJob` wraps a whole check in one as a backstop, and `ContractDrift#probe` wraps each Kit call. Danger: the error lands at an arbitrary line, so any code that must finish (a token refresh) is run in its own thread. See "Threads" below.

## Value objects: Struct and Data

When you need a small immutable record, use `Data.define`:

```ruby
# try it
Point = Data.define(:x, :y)
a = Point.new(x: 1, y: 2)      # keyword form
b = Point.new(1, 2)            # positional form
puts a == b                    # true: compared by value
p a.with(y: 5)                 # a copy with one field changed
begin
  a.instance_variable_set(:@x, 9)
rescue FrozenError
  puts "frozen"                # it is immutable
end
```

Python's `@dataclass(frozen=True)`, Java's `record` and a TypeScript `readonly` interface are the same idea. Ruby's older `Struct.new(:x, :y)` is the mutable version, and it is used only in `spec/support/board_helpers.rb`.

Where: `Result = Data.define(:status, :evidence)` in `Canary::Checks::Base`, `Webhooks::Ingest::Result`, `Canary::IncidentRecorder::Result`, `Board::Summary::Sign`, `Entry` and `CheckRow`, and `Canary::Manifest::Check`. `Check = Data.define(...) do ... end` also takes a block, in which we add methods such as `check_class` and `scheduled?`.

`Comparable` is the Ruby mixin that gives `<`, `>`, `between?` and `clamp` to a class that defines `<=>`. This repo does not need it. We call `Integer#clamp` and `Time` comparison, both of which Ruby already has.

## Time

Plain Ruby has `Time.now`. Rails adds `Time.current`, which respects the Rails time zone, and the `ActiveSupport::Duration` helpers:

```bash
bash rd bin/rails runner 'puts 24.hours.inspect; puts 5.minutes.ago.class; puts Time.current.utc.iso8601'
```

`24.hours` is a duration, `5.minutes.ago` is a time, and `time.utc.iso8601` prints `2026-11-30T17:15:22Z`. A range can have an open end: `where(created_at: ..5.minutes.ago)` means "older than five minutes ago" (`Webhooks::Ingest.stale_unprocessed`).

`Process.clock_gettime(Process::CLOCK_MONOTONIC)` is a clock that only goes forward, so it is the right one for measuring duration. `Kit::Timing` uses it. Wall-clock `Time.now` can jump when the server's clock is corrected. It is like `performance.now()` in JavaScript or `time.monotonic()` in Python.

## Threads, Mutex and Queue

Ruby (the standard "CRuby") has real operating system threads, but a Global VM Lock lets only one run Ruby code at a time. Threads still help when code waits for the network or the disk, and they still race, because the lock can pass to another thread between two lines.

```ruby
# try it
results = []
lock = Mutex.new
threads = 3.times.map do |i|
  Thread.new do
    lock.synchronize { results << i }   # only one thread inside at a time
  end
end
threads.each(&:join)                   # wait for all
puts results.sort.inspect              # [0, 1, 2]

t = Thread.new { 21 * 2 }
puts t.value                           # 42: value waits and gives the block's result
```

`Thread#value` waits for the thread and returns its result. If the thread raised an error, `value` raises it again in the caller. `Kit::TokenManager.detached` is built on exactly that: run a block in a new thread, wait, and get its value or its error. It also sets `Thread.current.report_on_exception = false`, so a failure is not printed twice.

Why a thread at all? A token refresh must finish once Kit has sent a new token pair. If the caller is interrupted by a `Timeout` in the middle, the new pair would be lost and the old one is already dead. A separate thread is not interrupted. The long comment above `refresh_cycle` in [app/services/kit/token_manager.rb](code/app-other.md) tells the story, including why `Thread.handle_interrupt` was tried and did not work.

Compare: JavaScript has one thread and `await`. Python has threads under a GIL, much like Ruby. Java threads run in parallel with `synchronized` and `ReentrantLock`, which `Mutex#synchronize` mirrors.

`Queue` is a thread-safe queue (used in `token_manager_spec.rb` to hand a signal between threads). `Mutex` guards the list of posts in `spec/support/kit_oauth.rb`. This repo does not use `Concurrent::` (the `concurrent-ruby` gem) or `ObjectSpace` directly.

## Metaprogramming, lightly

Ruby can look at and change itself while running. The app uses a few small pieces, never clever ones:

- `"Canary::Checks::ContractDrift".constantize` turns a string into the class (Rails). `safe_constantize` returns `nil` instead of raising. `Canary::Manifest` uses both, to read the class name from the YAML file.
- `Canary::Checks::ContractDrift.name.demodulize.underscore` is `"contract_drift"`. `"contract_drift".camelize` is `"ContractDrift"`. See `Canary::Checks::Base.check_id`.
- `klass < Canary::Checks::Base` is true when `klass` is a subclass of `Base`. Classes are objects and they compare with `<`.
- `delegate :app, :checks, to: :current` in `Canary::Manifest` writes a class method for each name that forwards to `current`. It is a Rails shortcut that writes methods for you.
- `define_method(:perform, &block)` builds a method from a block. It is used in a spec (`spec/jobs/run_check_job_spec.rb`) to make a throwaway check class. `Class.new(Parent)` makes an anonymous class.
- `method_missing` answers a call to a method that does not exist. `spec/config/queue_spec.rb` uses it to build a fake that records whatever is called on it, with `respond_to_missing?` so `respond_to?` agrees.
- `send`, `public_send`, `instance_variable_get` read by name. They appear only in a few spec assertions.
- `Rails.autoloaders.each { |l| l.inflector.inflect("oauth" => "OAuth") }` teaches the class loader one spelling exception. See [02-rails](02-rails.md#autoloading-and-where-code-goes).

A **duck type** is "if it answers the methods I call, it will do". `Board::Summary.new` takes incidents that are any object with the `Incident` readers, and the property specs pass plain `Data` objects. Python and TypeScript (structural typing) work this way too. Java would need an interface.

## Gems and Bundler

A gem is a Ruby library. The `Gemfile` lists the gems we want. `bundle install` picks versions that work together and records them in `Gemfile.lock`, which is committed, so everyone gets the same versions. `bundle exec rspec` runs a command with exactly those gems. Gems in a `group :development, :test` block are left out of the production image (`BUNDLE_WITHOUT="development:test"` in the `Dockerfile`).

`Gemfile` is like `package.json`, `Gemfile.lock` is like `package-lock.json`, and `Bundler` is like `npm`. Python's `requirements.txt` plus `pip-tools` is the closest match. In Java it is Maven or Gradle.

The gems we added to what Rails generates, and why:

| Gem | Group | Why |
|---|---|---|
| `faraday` | all | HTTP client, only inside `app/lib/kit/` |
| `json_schemer` | all | checks Kit's answers against JSON Schemas |
| `rspec-rails` | development, test | the test framework |
| `dotenv-rails` | development, test | loads `.env` into `ENV` |
| `webmock` | test | blocks real HTTP in specs |

We removed `kamal`, because we deploy with Docker Compose behind the server's Caddy. `fugit` (the schedule parser used in `Canary::Manifest`) is not in the Gemfile. It comes in because Solid Queue depends on it. See [src/Gemfile](code/src-root.md).

`require "faraday"` loads a gem or a file by name. Your own classes under `app/` are not required by hand. Rails loads them for you (Zeitwerk, [02-rails](02-rails.md#autoloading-and-where-code-goes)).

## Reading ENV and files

`ENV["NAME"]` reads an environment variable, as a string or `nil`. `ENV.fetch("NAME")` raises if it is missing. `ENV.fetch("NAME", "default")` gives a default. In `Kit::OAuth` the variables are read at call time, not at load time, so a spec can set them around one example.

`Rails.root` is the app folder as a `Pathname`. `Rails.root.join("config/contracts")` builds a path. `path.read` and `path.binread` read the whole file.

## Style rules you will see

- Two-space indent, no semicolons, no `return` at the end.
- Double quotes for strings.
- Spaces inside the brackets of array literals: `[ a, b ]`.
- A trailing `if` or `unless` for a one-line guard.
- `bash rd bin/rubocop` checks all of it. The config is `src/.rubocop.yml`, based on `rubocop-rails-omakase`.

## Ruby only runs in Docker here

There is no Ruby on the Windows PC. Every Ruby command goes through `./rd` (`bash rd bundle exec rspec`), which runs the command in the official Ruby 3.4 image with `src/` mounted. `bash script/init.sh` starts the app the same way in a container named `ds-dev`. See [00-start-here](00-start-here.md).

## Ideas you might expect but will not find here

So you do not hunt for them: `ObjectSpace`, `Comparable`, `Concurrent::` classes, refinements, `rescue_from`, `prepend`, `module_function`, `Rack::Attack`, custom `Struct` subclasses and `retry_on`. The app has no need for them. Rails' own `rate_limit` does the job that `Rack::Attack` would do. A reader who knows them from other projects can skip them.
