# Glossary

One line for each term. It grows with the code.

| Term | Meaning |
|---|---|
| [A] (assumption) | An evidence tag: a claim nobody has seen proved. A decision resting only on [A] cannot be frozen. |
| Acceptance suite | The list of checks (AC-001 and so on) that define done. Only the evaluator marks items. |
| Accessible name | The text a screen reader says for an element, such as the `aria-label` of a sign. |
| Action | A public method of a controller that answers one kind of request. |
| Active Job | Rails' common interface for background jobs. |
| Active Support concern | A module with an `included do ... end` block that runs in the class that includes it. `KitRetry` is one. |
| Active Record encryption | Rails' built-in field encryption. We use it, not deterministic, for both Kit tokens. |
| Adapter | The part that connects Active Job (or Faraday) to a real engine: Solid Queue, `:test`, Net::HTTP. |
| Artifact | An AEOM document with an id, version and state, such as a contract or the SPEC. |
| `around_perform` | An Active Job hook that wraps `perform`. `KitRetry` uses it to swap Kit's error text for a fixed message. |
| Authorization code | The one-time value Kit puts in the callback address. The app swaps it for tokens, once. |
| Authorize URL | The Kit page (`app.kit.com/oauth/authorize`) where the owner approves. A browser address, never called by our code. |
| Autoloading | Rails finds a class from its name and file path, so we do not write `require` for our own code. |
| Baseline | The subscriber total at connect time. The milestone check counts from it. |
| Basic auth | The login box of the browser: a user name and password sent in the `Authorization` header. Used for `/admin`. |
| Bearer token | A token sent as `Authorization: Bearer <token>`. How the app calls Kit. |
| Beginless range | `...x` in Ruby: everything below `x`. `created_at: ...(now - 10.minutes)` means "older than 10 minutes". |
| Block | A chunk of code handed to a method, written `do ... end` or `{ ... }`. |
| Bundler | The tool that installs the gems in the Gemfile at the versions in `Gemfile.lock`. |
| Burst | One Kit read that passes several thresholds at once. The Detector records one row for each, all with the subscriber of that event. |
| Caddy | The web server on the VPS that handles HTTPS and forwards to our container. |
| Callback | The address Kit sends the owner's browser back to after approval, with `code` and `state`. |
| Canary | A check that runs on its own and warns us before a user would notice a problem. |
| Check | One test the app runs on a schedule, such as `contract_drift`. It answers pass, fail or error. |
| CheckRun | One saved result of one check, with masked evidence. |
| Constant-time compare | Comparing two secrets in the same time whatever they hold, so timing does not leak a guess. `ActiveSupport::SecurityUtils.secure_compare`. |
| Contract | A frozen document that describes one boundary, with schemas and tests. See `.aeom/contracts/`. |
| Controller | The class that receives a request and picks the answer. |
| CSP | Content Security Policy: a response header that lists what a page may load. |
| Cursor | An opaque string that marks where the next page of a Kit list starts. Passed back as `after`. |
| Data.define | Ruby's built-in immutable value object with named fields. |
| Detached thread | A thread that finishes its work even if the caller is interrupted. The token refresh runs in one. |
| Discovery | A file that records a fact the plan did not have. Written instead of patching quietly. |
| Drift | Kit's answer no longer matches the schema we recorded: a field is missing or has a new type. |
| E1 to E4 | Evidence classes. E1 a real run or capture, E2 documentation, E3 past project or source reading, E4 opinion. |
| Encryption at rest | Data is stored encrypted in the file, and decrypted only when the app reads it. |
| ERB | HTML with Ruby inside `<% %>` tags. |
| ETag | A fingerprint of a response body. A repeat request with it can get `304 Not Modified` when the body is the same. |
| Evaluator | The separate reviewer that drives the app and marks acceptance items with evidence. |
| Evidence | The ids, statuses and paths a check keeps. Never an email, token or body. |
| `executions` | The number of times an Active Job has run, this run included. `KitRetry` compares it with 4. |
| `exception(msg)` | A Ruby method that copies an error with a new message and keeps its class and extra fields. |
| Faraday | The Ruby HTTP client library. Only `app/lib/kit/` uses it. |
| Fixture | A real, captured answer from Kit, stored in `fixtures/external/` and never edited. |
| Freeze | The state after which an artifact changes only through a recorded change request. |
| Gate | The set of checks (`build_gate.py`) that must be green before a build session can end. |
| Gem | A Ruby library. |
| Hash | Ruby's dictionary type. |
| `have_been_enqueued` | An RSpec matcher that checks a job was queued, for example `have_been_enqueued.with(id)`. |
| HMAC | A hash made with a secret key. Kit's `v1` is HMAC-SHA256 of `t.raw body`; only someone with the secret can make a matching one. |
| Idempotency | Doing the same thing twice has the same result as doing it once. Our webhook handling is idempotent: a repeated event id changes nothing. |
| Incident | One failure story of one check. Open until a pass closes it. |
| Inflection | A rule that tells Zeitwerk how a file name becomes a constant. Ours maps `oauth` to `OAuth`. |
| `insert_all` with `unique_by` and `returning` | Rails writes many rows in one SQL statement. `unique_by` names the unique index that skips a duplicate row, and `returning` gives back the ids that were really inserted. In Rails 7 and later it also sets the timestamps. |
| `instance_double` | An RSpec fake that only allows the methods the real class has. |
| invalid_grant | The OAuth error Kit sends when a code or refresh token is no longer valid. The connection is then marked lost. |
| JSON Schema | A document that describes what a JSON value must look like. `json_schemer` runs it. |
| KitRetry | `app/jobs/concerns/kit_retry.rb`: retries Kit's 429 and 5xx up to 4 tries (waits 5, 10, 20 s or `Retry-After`) and withholds Kit's error text. |
| `limits_concurrency` | A Solid Queue setting: jobs with the same key run one at a time. `TagMilestoneJob` uses it. |
| Live item | An acceptance item that needs the deployed site or the owner, so the build cannot pass it alone. |
| Manifest | `config/app_manifest.yml`, the one list of what the app watches. |
| Median | The middle value of a sorted list. For two middle values we use their mean, rounded down. |
| Middleware | A piece in a chain that sees each request and response. `Kit::Timing` is one. |
| Milestone | A moment when the subscriber total reached a threshold after connecting. Stored as one `milestones` row, then tagged in Kit. |
| `milestone_correctness` | The canary check with two rules: no row untagged for over 10 minutes, and no reached threshold without a row. |
| Mixin | A module included into a class to add methods to it. |
| Module | A named group of methods and constants, used as a namespace or a mixin. |
| Mutex | A lock that lets one thread at a time into a piece of code. |
| OAuth | A way for the owner to let our app use their Kit account without giving us their password: Kit gives the app tokens after the owner approves. |
| Overdue | A milestone row with no `tagged_at` that is more than 10 minutes old. `milestone_correctness` fails on it. |
| p95 | The value 95 percent of measurements are at or under. Over 50 timings, sort them and take the 48th (nearest rank). |
| Partial | A small view file whose name starts with `_`, rendered inside another view. |
| `perform_enqueued_jobs(only:)` | An RSpec helper that runs the queued jobs of one class, so a spec can follow a chain of jobs. |
| Probe (reuse probe) | Sending a spent refresh token once more to see whether Kit refuses it. Result so far: Kit accepts it. |
| Puma | The Ruby web server. |
| Rake task | A command run with `bin/rails name`, such as `kit:ping`. |
| Rate limit (`rate_limit`) | A Rails controller macro that refuses too many requests. Used on `/admin`. |
| Raw body | The request body exactly as the bytes arrived, before any parsing. The signature is over this, so we read `request.raw_post`. |
| Recurring task | A job Solid Queue starts on a schedule, listed in `config/recurring.yml`. |
| Refresh token | The long-lived token used to get a new access token. Kit rotates it: each refresh gives a new one and spends the old one. |
| `refresh_reuse_accepted` | The stored flag from the probe: true, false, or empty when not tested. |
| Replay | Sending a copy of an old, validly signed request again. The 300 second window in `Webhooks::Signature` refuses it when it is old. |
| Request spec | A test that sends a request through the whole Rails stack. |
| `rescue_from` | A Rails macro that names what to do when a given error is raised, here inside a job. |
| Retry-After | A header (or our default of 60 s) that says how long to wait after a 429. `KitRetry` never waits less. |
| `retry_job` | An Active Job method that puts the current job back on the queue, with a wait. |
| Rotation | Getting a new refresh token with every refresh. Kit's docs say the old one then dies. In practice it still works. |
| Route | A rule that maps a URL to an action. |
| RSpec | The test framework. |
| Sequence diagram | A picture of who sends what to whom, in order. Used for each flow in chapter 04. |
| Session (Rails) | Data kept in a signed, encrypted cookie. We keep the OAuth `state` there. |
| Single flight | Only one caller does a job while others wait and reuse its result. Here: one token refresh at a time. |
| Slice | One step of the build order in the SPEC. Slice 0 is the walking skeleton. |
| Solid Cache | The cache stored in a SQLite table. Holds our Kit call counters. |
| Solid Queue | The job queue that keeps jobs in a SQLite table. |
| Spike | A small real experiment that turns an assumption into evidence. SPK-001 called the real Kit. |
| Sprint contract | The per-slice agreement on what will be built and how it will be judged. |
| State | A random value we keep in the session and expect back on the OAuth callback. It proves the callback belongs to a sign-in we started. |
| Stub (placeholder) | Code that exists so other code can call it, but does nothing yet. `Milestones::Detector` was one until Slice 3 made it real. |
| Symbol | A name that is its own value, like `:status`. |
| Tag | A label in Kit put on subscribers. Ours is `milestone-reader` (`milestone_tag` in the manifest). |
| `tagged_at` | The time Kit says the tag was applied. Stored on the milestone row. Empty means not tagged yet. |
| Tagger | `Milestones::Tagger`: finds or creates the tag, tags one subscriber, and returns the tag id and `tagged_at`. |
| `TagListIncomplete` | Raised when the first page of tags says there is more and our tag is not on it. Nothing is created and it is not retried. |
| Thread | A line of execution that runs beside others in the same program. |
| Threshold | One of the manifest's subscriber totals that earns a milestone: 100, 1000 and 1337. |
| Thruster | A small proxy in front of Puma in the production image, listening on port 80. |
| Timeout (Ruby) | `Timeout.timeout` raises an error in the calling thread when time runs out. |
| Token manager | `Kit::TokenManager`, the one owner of the stored tokens. |
| `token_health` | The hourly canary check that asks for a fresh token, calls `GET /v4/account` and fails when the login is lost, Kit says 401 or the reuse flag changes. |
| `travel_to` | A Rails test helper that freezes the clock at a chosen time inside a block. |
| Unprocessable | HTTP 422: the request was understood but its content is not acceptable. |
| UTC day | A calendar day in UTC. The board counts whole UTC days. |
| Walking skeleton | The thinnest end-to-end path through every layer, run as production will run it. |
| Webhook endpoint | A registration at Kit: a URL, a list of events and a signing secret. |
| Webhook secret | The key Kit signs deliveries with. Stored as `KIT_WEBHOOK_SECRET`. |
| WebMock | A gem that blocks real network calls in specs and lets us stub answers. |
| X-Kit-Signature | The delivery header `t=<unix seconds>,v1=<hex HMAC>`. |
| Zeitwerk | The Rails tool that does autoloading. |
