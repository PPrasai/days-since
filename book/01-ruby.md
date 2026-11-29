# 01. Ruby for a TypeScript and Python developer

This chapter grows with the code. Slice 0 introduces the Ruby you need to read the Kit client, the rake task and the specs. Each idea points at a real line in this repo.

## Everything is an object

In Ruby, numbers, strings, `nil` and classes are all objects, and you call methods on them with a dot. `"abc".upcase`, `5.times { ... }`, `nil.to_a`. There are no bare functions: even `puts` is a method that lives on every object.

You can leave the brackets off a call: `puts "hi"` is the same as `puts("hi")`. Rails code leaves them off a lot. We keep them when it makes the code clearer.

The last expression in a method is its return value. There is usually no `return`. See `Kit::Client#retry_after` in [app/lib/kit/client.rb](code/app-lib.md).

## Classes and modules

A `class` makes objects. `class Unauthorized < Error; end` makes a class that inherits from `Error`; the `;` lets us put the empty body on one line. See the error classes in [app/lib/kit.rb](code/app-lib.md).

A `module` is a named bag of methods and constants. It has two uses:

- as a **namespace**, to group things under one name: `module Kit` holds `Kit::Client`, `Kit::Timing` and `Kit::Error`;
- as a **mixin**, a set of methods you add to a class. In `spec/support/fixtures.rb`, `FixtureHelpers` is added to every spec with `config.include`.

`Kit::Client` is a constant lookup: `Kit` is a module, `::` reaches inside it, and `Client` is a class.

Instance variables start with `@`: `@logger` belongs to one object. `attr_reader :status` writes the getter method `status` for us. The constructor is a method called `initialize`.

## Symbols and hashes

A symbol is a name that is its own value: `:status`, `:solid_queue`. Think of a string constant that is cheap to compare. Configuration is full of them.

A hash is a dictionary: `{ "Authorization" => "Bearer ..." }` uses strings as keys with the `=>` arrow. The short form `{ status: 429 }` means the key is the symbol `:status`. JSON parsed with `JSON.parse` gives string keys, so we write `body["errors"]`, not `body[:errors]`.

`hash.dig("account", "id")` reads two levels deep and gives `nil` instead of crashing if a level is missing. The `kit:ping` task uses it ([lib/tasks/kit.rake](code/lib.md)).

`hash.fetch("body")` is the strict version of `hash["body"]`: it raises if the key is missing. We use it in the spec helper so a wrong fixture name fails loudly.

## Keyword arguments

`def initialize(access_token:, logger: Rails.logger)` takes two named arguments. `access_token:` has no default, so it is required. `logger:` has a default. You call it as `Kit::Client.new(access_token: token)`. This is like passing an object in TypeScript, but Ruby checks the names for you and raises `ArgumentError` for a missing or unknown one.

## Blocks

A block is a chunk of code you hand to a method. It is written with `do ... end` or `{ ... }`, and its parameters sit between bars:

```ruby
errors.map { |e| e["data_pointer"] }
```

That is like `errors.map(e => e["data_pointer"])` in TypeScript. The method decides when to run the block. `Faraday.new(...) do |f| ... end` runs it to let us set up the connection. `response.on_complete { ... }` runs it when the response arrives. `before do ... end` in a spec runs it before each example.

Many Rails settings are just a block: `Rails.application.configure do ... end`.

## nil and truthiness

Only `nil` and `false` are false. `0` and `""` are true. `value || default` gives the default when the value is `nil`. `Integer("17", exception: false)` gives `nil` for bad text instead of raising, so `Integer(header, exception: false) || 60` is "the number, or 60".

`x if condition` runs `x` only when the condition holds. `plugin :solid_queue if ENV["SOLID_QUEUE_IN_PUMA"] || ...` in `config/puma.rb` is an example.

## Errors and exceptions

`raise Unavailable, "message"` stops the method and throws an error. `rescue` catches it. A method body can have its own `rescue` at the end, without a `begin`, as in `Kit::Client#get`. A bare `raise` inside a `rescue` throws the same error again, as `Kit::Timing` does after it has logged.

Every error class inherits from `StandardError`. We give all Kit errors one parent, `Kit::Error`, so a caller can write `rescue Kit::Error` to catch the lot, or a precise class to catch one kind. Typed errors are how the rest of the app can tell "Kit is down" from "our token is bad" without reading message text.

A method name that ends in `!`, like `check!`, is a Ruby habit for "this raises when something is wrong".

## Strings

`"Bearer #{token}"` puts a value into a double-quoted string. Single-quoted strings do not interpolate. `.freeze` makes a string unchangeable, which we do for constants. `%i[ windows jruby ]` is a short way to write a list of symbols.

## Gems and Bundler

A gem is a Ruby library. The `Gemfile` lists the gems we want. `bundle install` picks versions that work together and records them in `Gemfile.lock`, which is committed, so everyone gets the same versions. `bundle exec rspec` runs a command with exactly those gems. Gems in a `group :development, :test` block are left out of the production image.

Slice 0 changed the Gemfile in two ways. We removed `kamal`, because we deploy with Docker Compose behind the server's Caddy. We added `json_schemer`, to check Kit's answers against JSON Schemas. No other gem was added. See [src/Gemfile](code/src-root.md).

## Ruby only runs in Docker here

There is no Ruby on the Windows PC. Every Ruby command goes through `./rd` (`bash rd bundle exec rspec`), which runs the command in the official Ruby image with `src/` mounted. `bash script/init.sh` starts the app the same way in a container named `ds-dev`.
