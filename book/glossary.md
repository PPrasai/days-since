# Glossary

One line for each term. It grows with the code.

| Term | Meaning |
|---|---|
| Action | A public method of a controller that answers one kind of request. |
| Active Job | Rails' common interface for background jobs. |
| Adapter | The part that connects Active Job (or Faraday) to a real engine: Solid Queue, `:test`, Net::HTTP. |
| Autoloading | Rails finds a class from its name and file path, so we do not write `require` for our own code. |
| Block | A chunk of code handed to a method, written `do ... end` or `{ ... }`. |
| Bundler | The tool that installs the gems in the Gemfile at the versions in `Gemfile.lock`. |
| Caddy | The web server on the VPS that handles HTTPS and forwards to our container. |
| Canary | A check that runs on its own and warns us before a user would notice a problem. |
| Contract | A frozen document that describes one boundary, with schemas and tests. See `.aeom/contracts/`. |
| Controller | The class that receives a request and picks the answer. |
| Drift | Kit's answer no longer matches the schema we recorded: a field is missing or has a new type. |
| ERB | HTML with Ruby inside `<% %>` tags. |
| Faraday | The Ruby HTTP client library. Only `app/lib/kit/` uses it. |
| Fixture | A real, captured answer from Kit, stored in `fixtures/external/` and never edited. |
| Gem | A Ruby library. |
| Hash | Ruby's dictionary type. |
| JSON Schema | A document that describes what a JSON value must look like. `json_schemer` runs it. |
| Middleware | A piece in a chain that sees each request and response. `Kit::Timing` is one. |
| Module | A named group of methods and constants, used as a namespace or a mixin. |
| Puma | The Ruby web server. |
| Rake task | A command run with `bin/rails name`, such as `kit:ping`. |
| Request spec | A test that sends a request through the whole Rails stack. |
| Route | A rule that maps a URL to an action. |
| RSpec | The test framework. |
| Slice | One step of the build order in the SPEC. Slice 0 is the walking skeleton. |
| Solid Queue | The job queue that keeps jobs in a SQLite table. |
| Symbol | A name that is its own value, like `:status`. |
| Thruster | A small proxy in front of Puma in the production image, listening on port 80. |
| Walking skeleton | The thinnest end-to-end path through every layer, run as production will run it. |
| WebMock | A gem that blocks real network calls in specs and lets us stub answers. |
| Zeitwerk | The Rails tool that does autoloading. |
