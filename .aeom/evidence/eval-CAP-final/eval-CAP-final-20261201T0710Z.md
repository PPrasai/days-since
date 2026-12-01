# Evaluator report: AC-001, AC-003, AC-033 (2026-12-01 ~07:10 UTC)

Actor: evaluator:claude-opus-5-5, fresh context. Read-only on product code. Rules for this run: no Kit token spend,
no writes to Kit, no `kit:*` tasks, no live_checks.sh against real Kit. No secret was printed.

## AC-033 (live, should): FAIL (narrow: the 201 is not proven)

Evidence: the owner's pasted terminal output of the harness run at 2026-12-01 06:24 UTC
(`LIVE_MILESTONE_OK=1 bash script/live_checks.sh milestone`, owner-approved, real Kit dev account):

    milestone: running kit:milestone_probe (this tags the real Canary subscriber)
    milestone: OK (total_count=2 tag_id=26656762 tagged_at=2026-12-01T06:24:08Z)

I did not re-run it. Code path read: `script/live_checks.sh#milestone` -> `src/lib/tasks/kit.rake` `kit:milestone_probe`
-> `Kit::Client#subscriber_total`, `#subscribers`, `Milestones::Tagger.call` -> `#tags` / `#create_tag` / `#tag_subscriber`.

What the item demands vs what is proven:
- "read an integer total_count": PROVEN. SUBSCRIBERS_LIST_TOTAL schema gates the body; output total_count=2.
- "tagged_at from the tag call ... print both": PROVEN. TAGS_TAG_SUBSCRIBER schema gates the body; tagged_at printed.
  (Tagger.parse_time falls back to Time.current on an unparsable value with only a log warning; the printed value
  equals the run second, which is consistent with Kit's value but the fallback cannot be excluded from the output alone.)
- "get 201 ... from the tag call": NOT PROVEN. `ErrorMapping#raise_for_status!` accepts any 200..299; the probe never
  reads `client.last_status` and never prints the status. A 200 (Kit's already-tagged answer) passes identically.
  Inference only: tag_id 26656762 differs from the fixture's 26586596 and tagged_at equals the run time, so this was
  most likely a fresh tagging (201). That is inference, not observation, so per the playbook ("if unsure, it fails")
  the item fails.

Fix (for the builder, not done here): print `tag_status=<client.last_status>` from the probe and have
live_checks.sh require `tag_status=201`. Note a re-run against the same Canary subscriber will now get 200 (already
tagged), so the owner must untag the Canary subscriber (or use a fresh canary) before the confirming run.

## AC-001 (must): NOT MARKED (precondition cannot be established under this run's rules)

- `bash rd bundle exec rspec spec/db/seeds_spec.rb spec/requests/board_spec.rb`: 38 examples, 0 failures
  (rspec-seeds-board.txt).
- `bash script/init.sh` (re-seed, local), then http://localhost:3000/ in a browser (AC-001-local-1280.png):
  both signs with whole days (Kit 2, ours 1, state ok); 6 check rows matching config/app_manifest.yml; timeline lists
  BOTH seed entries ("Kit's token lifetime is not what its docs say", "Kit accepted the same refresh token twice"),
  cause Kit, "found while building"; This month block (Dec 2026: 0 incidents, "no fixes yet", 0 min); How this works;
  footer "Days Since is independent, not made by Kit."; 0 console errors, 0 warnings.
- Gap: every check row reads "not run yet". The item's given ("at least one run of every check recorded") needs
  `bin/rails canary:run_all`, which with the dev Kit connection calls the real Kit, including
  webhook_round_trip `create_subscriber` (a Kit write) and possibly a token refresh. Forbidden in this run, so the
  "last result and time" clause was not observed locally. CheckRun count in dev was 0.
- Production (read-only curl https://rails.pprasai.io/incidents.json and /, 07:04 UTC): all 6 rows have a real
  result and time (contract_drift pass, webhook_round_trip fail, signature_replay pass, token_health pass,
  milestone_correctness error, rate_budget pass); timeline shows only ONE seed entry (previous commit); two open
  unclassified incidents (ids 3, 4) put both signs on "investigating" (days 2 and 1 kept); footer and "How this works"
  present. So production does not satisfy AC-001 either: it needs the deploy of the second seed, and the open
  incidents classified/closed.

To pass: either the owner approves one local `canary:run_all` (Kit write via webhook_round_trip), then the evaluator
re-reads the local board; or deploy this commit and re-evaluate once production's signs are not investigating.

## AC-003 (must): NOT MARKED (not satisfiable now)

Its steps require `kit:connect_from_env`, overwriting the dev access token with "revoked", `canary:run[token_health]`
against real Kit, and `kit:refresh_now`, which spends and rotates the real refresh token (decision D-2, owner only).
All are forbidden in this run (no kit:* tasks, no token spend). It needs an owner-approved session with live Kit.
Partial observation only: production right now shows both signs "investigating" with day counts unchanged
(2 and 1) because incidents 3 and 4 are open with no cause, which matches the first clause; the classify and reset
clauses were not exercised.
