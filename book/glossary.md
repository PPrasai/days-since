# Glossary

One line for each term. It grows with the code.

| Term | Meaning |
|---|---|
| Accessible name | The text a screen reader says for an element, such as the `aria-label` of a sign. |
| Action | A public method of a controller that answers one kind of request. |
| Active Job | Rails' common interface for background jobs. |
| Adapter | The part that connects Active Job (or Faraday) to a real engine: Solid Queue, `:test`, Net::HTTP. |
| Authorization code | The one-time value Kit puts in the callback address. The app swaps it for tokens, once. |
| Autoloading | Rails finds a class from its name and file path, so we do not write `require` for our own code. |
| Baseline | The subscriber total at connect time. The milestone check counts from it. |
| Basic auth | The login box of the browser: a user name and password sent in the `Authorization` header. Used for `/admin`. |
| Block | A chunk of code handed to a method, written `do ... end` or `{ ... }`. |
| Bundler | The tool that installs the gems in the Gemfile at the versions in `Gemfile.lock`. |
| Caddy | The web server on the VPS that handles HTTPS and forwards to our container. |
| Canary | A check that runs on its own and warns us before a user would notice a problem. |
| Check | One test the app runs on a schedule, such as `contract_drift`. It answers pass, fail or error. |
| CheckRun | One saved result of one check, with masked evidence. |
| Constant-time compare | Comparing two secrets in the same time whatever they hold, so timing does not leak a guess. `ActiveSupport::SecurityUtils.secure_compare`. |
| Contract | A frozen document that describes one boundary, with schemas and tests. See `.aeom/contracts/`. |
| Controller | The class that receives a request and picks the answer. |
| CSP | Content Security Policy: a response header that lists what a page may load. |
| Drift | Kit's answer no longer matches the schema we recorded: a field is missing or has a new type. |
| Encryption at rest | Data is stored encrypted in the file, and decrypted only when the app reads it. |
| ERB | HTML with Ruby inside `<% %>` tags. |
| ETag | A fingerprint of a response body. A repeat request with it can get `304 Not Modified` when the body is the same. |
| Evidence | The ids, statuses and paths a check keeps. Never an email, token or body. |
| Faraday | The Ruby HTTP client library. Only `app/lib/kit/` uses it. |
| Fixture | A real, captured answer from Kit, stored in `fixtures/external/` and never edited. |
| Gem | A Ruby library. |
| Hash | Ruby's dictionary type. |
| HMAC | A hash made with a secret key. Kit's `v1` is HMAC-SHA256 of `t.raw body`; only someone with the secret can make a matching one. |
| Idempotency | Doing the same thing twice has the same result as doing it once. Our webhook handling is idempotent: a repeated event id changes nothing. |
| Incident | One failure story of one check. Open until a pass closes it. |
| invalid_grant | The OAuth error Kit sends when a code or refresh token is no longer valid. The connection is then marked lost. |
| JSON Schema | A document that describes what a JSON value must look like. `json_schemer` runs it. |
| Manifest | `config/app_manifest.yml`, the one list of what the app watches. |
| Median | The middle value of a sorted list. For two middle values we use their mean, rounded down. |
| Middleware | A piece in a chain that sees each request and response. `Kit::Timing` is one. |
| Module | A named group of methods and constants, used as a namespace or a mixin. |
| OAuth | A way for the owner to let our app use their Kit account without giving us their password: Kit gives the app tokens after the owner approves. |
| p95 | The value 95 percent of measurements are at or under. Over 50 timings, sort them and take the 48th (nearest rank). |
| Puma | The Ruby web server. |
| Rake task | A command run with `bin/rails name`, such as `kit:ping`. |
| Raw body | The request body exactly as the bytes arrived, before any parsing. The signature is over this, so we read `request.raw_post`. |
| Recurring task | A job Solid Queue starts on a schedule, listed in `config/recurring.yml`. |
| Refresh token | The long-lived token used to get a new access token. Kit rotates it: each refresh gives a new one and spends the old one. |
| Replay | Sending a copy of an old, validly signed request again. The 300 second window in `Webhooks::Signature` refuses it when it is old. |
| Request spec | A test that sends a request through the whole Rails stack. |
| Route | A rule that maps a URL to an action. |
| RSpec | The test framework. |
| Single flight | Only one caller does a job while others wait and reuse its result. Here: one token refresh at a time. |
| Slice | One step of the build order in the SPEC. Slice 0 is the walking skeleton. |
| Solid Queue | The job queue that keeps jobs in a SQLite table. |
| State | A random value we keep in the session and expect back on the OAuth callback. It proves the callback belongs to a sign-in we started. |
| Symbol | A name that is its own value, like `:status`. |
| Thruster | A small proxy in front of Puma in the production image, listening on port 80. |
| UTC day | A calendar day in UTC. The board counts whole UTC days. |
| Walking skeleton | The thinnest end-to-end path through every layer, run as production will run it. |
| WebMock | A gem that blocks real network calls in specs and lets us stub answers. |
| Zeitwerk | The Rails tool that does autoloading. |
