# CAP-002 (Slice 2, Connect Kit): combined review (spec compliance, code quality, book rules)

Reviewer: Opus, fresh context, 2026-11-30. Read-only review of the staged diff against `.aeom/sprints/CAP-002.md`,
including both evaluator reviews (the second one's 30 amendments win). Specs and the gate were not run (the
implementer reports full gate green); every finding below is from reading the code and reasoning about it.

Verdict: **FIX FIRST** (one blocker, four important). The core security and correctness work is sound.

## BLOCKER

B1. `script/live_checks.sh:131-140`: a bare `bash script/live_checks.sh` runs `all`, and `all` now includes the
real `refresh`. `build.json#checks.live` is exactly that bare command and `build_gate.py --stage done` runs it, so an
automated gate run spends and rotates the owner's real refresh token and runs the real probe. The sprint (AC-014 row,
D-2) says this must never run unattended or from an automated loop.
Fix: `refresh` refuses unless an explicit opt-in is set (for example `AC014_SPEND_REAL_TOKEN=yes`). Without it, print
"refresh: needs the owner's go (D-2)" and return 1, so a bare run stays red instead of spending the token.

## IMPORTANT

I1. `script/live_checks.sh` and `.env.example` are modified but NOT staged (`git status`: ` M`). Everything else is
staged. Committing the staged set would ship the rake output format without its parser and without the three
encryption names and `ADMIN_PASSWORD` in `.env.example` (Scope 2).
Fix: stage both after B1.

I2. `src/app/services/kit/token_manager.rb:71,96-107`: step B (the probe) runs in the caller's thread. A
`Timeout::Error` that lands after the probe's 200 and before its commit throws away the probe's pair. Amendment 22
asks for the "200 received to commit" section to be protected in both steps. If Kit's reuse 200 invalidates step A's
pair (unknown, DIS-001 only shows the first access token still worked), the next refresh gets `invalid_grant` and
the connection is lost. The new test "keeps the first pair ... when a Timeout interrupts the probe call" covers only
a timeout before the 200 arrives.
Fix: `spent ? detached { probe(connection.id, spent) } : connection`. Keep the existing probe-timeout test, but
make it wait for the detached thread before asserting.

I3. `src/app/services/kit/token_manager.rb:37-44` (`connect_from_env!`): it spends the real `.env` refresh token,
then calls probe, account and total. If account or total fails (429, 5xx, timeout), it raises and stores nothing. The
new pair is lost and the owner's token is burnt, which cannot be undone (D-2). Also `src/lib/tasks/kit.rake:600`
requires `KIT_TEST_ACCESS_TOKEN` but never uses it.
Fix: read `account.id` and `subscriber_total` first with `KIT_TEST_ACCESS_TOKEN`, while it is still valid (about
2026-12-01 14:00 UTC), and only then refresh, probe and store. Or keep the order and retry account and total once
before giving up. Either way, add a spec for "account fails after the refresh".

I4. Book rule 3 (SPEC section 1, `book/README.md`): the spec chapters are template prose, not line-by-line
explanations. `book/code/spec.md` has 103 copies of "One example. It checks that <it string>. The lines run the setup
the sentence needs, make the call, then use `expect` to compare the result." The grammar is broken, for example "It
checks that makes no Kit request". It also has 26 copies of "The `describe` line only names the group; the examples
inside it are explained below". In each of those chunks the first example of the group is never explained.
Per file (template sentences / `it` blocks): token_manager_spec 25/29, auth_kit_spec 18/22, client_spec 19 (new
OAuth group plus regenerated older ones), kit_connection_spec 6/10, admin_kit_connection_spec 5/7, oauth_spec 5/6,
active_record_encryption_spec 6/6, kit_refresh_spec 7/8.
Sampled sections, judged:
- GOOD, specific to this code: `app/services/kit/token_manager.rb` (app-other.md:2171), `app/lib/kit/error_mapping.rb`
  (app-lib.md:650), `app/lib/kit.rb` (app-lib.md:5; chunks are coarser than the old prose but accurate),
  `lib/tasks/kit.rake` (lib.md:5), `spec/support/kit_oauth.rb` (spec.md:9567, no template sentences).
- WEAK, template: `spec/services/kit/token_manager_spec.rb` (spec.md:8904), `spec/requests/auth_kit_spec.rb`
  (8481), `spec/config/active_record_encryption_spec.rb` (7937), `spec/tasks/kit_refresh_spec.rb` (9670),
  `spec/models/kit_connection_spec.rb` (8153).
- INACCURATE: `app/controllers/auth/kit_controller.rb` (app-controllers.md, the callback paragraph) says a denial from
  Kit shows the "expired" page. The code renders `refused` ("Kit said no"). The three rescue branches (422/503/502)
  are not explained.
Fix: rewrite each templated example so it says what the setup builds, what is called and what each `expect`
proves. Start with the AC-011 state examples, the property, single flight, timeout safety and the log-filter
examples. Explain the first example in every describe chunk, and correct the controller paragraph.

## MINOR

M1. `token_manager.rb:151-156` (`detached`): the caller already holds a kit-pool connection (from `usable_connection`)
while the child checks out a second one. With many concurrent callers and a small pool this ends in
`ConnectionTimeoutError` (safe: nothing has been sent yet). If `fresh_token` is ever called inside a
`KitRecord.transaction`, the child waits 45 s for a writer lock its own parent holds. Fix: say in the header comment
"never call inside KitRecord.transaction", and optionally `KitRecord.connection_pool.release_connection` before
detaching.

M2. `config/initializers/active_record_encryption.rb:161,179`: "build" mode is chosen by `SECRET_KEY_BASE_DUMMY`
at runtime. If that variable ever reaches the VPS env, production boots with keys derived from a dummy secret
instead of failing. Fix: add one line to `deploy/README.md` saying never set it at runtime. Or, in build mode, set
keys that raise on use.

M3. `spec/requests/admin_kit_connection_spec.rb:79-81`: the "connected" board case only asserts that the other two
phrases are absent. Add a positive assertion of the connected text (or the board's facts).

M4. `spec/services/kit/token_manager_spec.rb:343-355` (new 32, first example): after the Timeout is raised into the
main thread, `row.reload` races the detached thread's update (the connection is shared under `lock_thread`).
Low-probability flake. Fix: poll for `refresh_token == "refresh-new-1"` for up to 1 s.

M5. `token_manager_spec.rb:391-405`: the 10x loop does not force the two threads to overlap. The example at 407
does force it, so coverage holds. Optional: use the `entered` queue in the loop too.

M6. `token_manager_spec.rb:451`: `ActiveRecord::Base.connection` is soft-deprecated in Rails 8 (`lease_connection`).
Check for deprecation noise.

M7. `token_manager.rb` step B: a forced `refresh!` that runs between another cycle's step A and step B can be
overwritten by that cycle's probe pair. This only happens when someone runs a manual refresh at the same moment. Note
it in the book; no code change needed now.

## Checked and sound (no action)

- State: `session.delete` is the first statement; blank on either side is rejected; `secure_compare` runs on
  `to_s` of both; the 422 renders use integers; the state check happens before `error`/`code` and before any Kit
  call; the redirect goes only to `admin_path` with no `return_to`; `authorize` builds the Location from env plus
  a code constant only.
- `Auth::KitController < Admin::BaseController`, `skip_before_action :authenticate, only: :callback`. It inherits
  no_store and the rate limit. The 503 misconfiguration page comes after auth. Routes are GET only.
  `allow_other_host: true` appears once; `app.kit.com` only appears in `app/lib/kit/`, with seeded violations.
- Log filtering: anchored `/\Acode\z/` and `/\Astate\z/`, plus `filter_redirect` for `/oauth/authorize`. Red-first by
  reasoning: without the filters, `abc-code-123` (in FAKE_VALUES) and the session states would appear on the
  `Started GET` line (Rails uses `filtered_path`) and on the `Parameters:` line. Without `filter_redirect` the
  state would be on the `Redirected to` line. So both log examples go red, and the spec is a real detector.
- Drift messages from the OAuth schemas keep only JSON pointers (`secret: true`). `InvalidGrant` messages are Kit's
  `error_description` only. Other 400s and token-URL 401s echo no body.
- Encryption: `encrypts` is non-deterministic and `support_unencrypted_data = false`. `filter_attributes` covers both
  tokens. Production requires all three keys, and the boot error names the variable. Dev keys are derived from the
  local secret, and no dev or prod literal is in the repo (text rule). The raw-file plus WAL scan runs after a
  checkpoint.
- 24 h window: strict `<`. A past expiry refreshes. `expires_at = now + expires_in` from the response. The property
  test (206 cases, `Random.new(1)`, fixed edges at 0, 86399, 86400, 86401) goes through `fresh_token`.
- `invalid_grant` on the real refresh: `lost` is written in step A's block, the block returns normally (commit), the
  error is raised afterwards, the tokens are kept and exactly one POST is sent. The probe's `invalid_grant` never
  marks lost. `ConnectionLost` and `NotConnected` are raised with no Kit call.
- Detached step A (a deviation from amendment 22's `handle_interrupt`, with the reason given in code and book):
  sound for step A. `Timeout` interrupts only the caller's join; the thread finishes and commits, so no step A pair
  is lost. The thread is bounded by the Faraday 5 s + 10 s timeouts, so it does not leak. `report_on_exception =
  false`, and errors re-raise through `value`. `executor.wrap` returns the connection. In tests the
  transactional-fixture `lock_thread` shares the connection, so in-transaction rows are visible. Step B: see I2.
- Kit database wiring: `kit` config in dev, test (path derived from `TEST_DATABASE`) and production
  (`storage/production_kit.sqlite3`, inside the `days-since-storage` volume). `db/kit_schema.rb` and `db/kit_migrate/`
  are not excluded by `.dockerignore`. `bin/docker-entrypoint`'s `db:prepare` creates and loads every configured
  database. CI and `./rd` (fresh `/tmp` DB) rely on `maintain_test_schema!`, which runs `db:test:prepare` for all
  test configs. The full gate being green under `./rd` confirms this path.
- `Canary::KitAccess`: `client` goes through `fresh_token`; `connection_state` gives exactly four keys and no token.
  It is tested from real rows.
- Rake: tasks run only on invoke; `connect_from_env` refuses outside development before any call; output is fixed
  `key=value` lines and holds no token. `fail_if_no_examples = true` is added.
- Scope: nothing beyond the amended scope. `subscriber_total` is reused. There is no DashboardController (panel
  partial on `admin/incidents#index`).
- AC commands: AC-011 (whole `auth_kit_spec.rb`), AC-013 (whole file and `--tag property`), and the AC-012
  `-e invalid_grant` step (4 examples selected) all look able to pass as written. AC-010, AC-012 and AC-014 stay
  unmarked per the deferral table.
