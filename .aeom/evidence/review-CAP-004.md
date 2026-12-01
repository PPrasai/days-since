# Review: CAP-004 (Slice 3, Milestone Confetti) and Slice 4 Part B (token_health, milestone_correctness)

Reviewer: combined spec-compliance and code-quality review (Opus, fresh context), 2026-12-01. Read-only. No rspec run, no network.
Scope: uncommitted working tree against `.aeom/sprints/CAP-004-PARTB.md`, including the 23 binding amendments, the `external-apis` stack pack and `.aeom/book-notes-partb.md`.

**Verdict: CHANGES REQUIRED.** The code is sound and every amendment is built. One BLOCKER: the book chapters were never updated for this slice. Two IMPORTANT items: AC-044's frozen check runs only one token_health cell, and parallel burst jobs can create the Kit tag more than once.

## BLOCKER

### B1. Book chapters, glossary and live-check text not written for Slice 3 or Part B, and several now say false things
- `book/04-our-app.md:276-299`: both required sections are still the `TODO(implementer)` placeholders. The contract's Book obligations require two diagrams: event → Detector → Milestone insert → TagMilestoneJob → Kit → correctness check, and the token_health steps.
- These lines in `04-our-app.md` are now false:
  - `:18` says Part B is "not built".
  - `:90` says "the two handlers are stubs".
  - `:98` says the checks are "placeholders that record an error".
  - `:140` and `:330` say `milestone` prints "not built yet".
- `book/03-kit.md:21-22, :90` still say "`Kit::Client` does not have `create_tag` or `tag_subscriber` yet". Also missing from 03-kit: the duplicate-name [A] behaviour, the milestone approximation, and why we use `total_count` rather than a local counter.
- `book/02-rails.md:269` says "There is no `retry_on` on purpose", which the code now contradicts. Missing from 02-rails: `insert_all` returning rows for milestones, cross-database ids with no foreign key, the computed wait (KitRetry), and SQLite threads with transactional tests off.
- `book/glossary.md:87` says "`Milestones::Detector` is one [a stub]". The required terms milestone, threshold, burst, tag and overdue are absent.
- Failure: the Definition of Done ("every … book obligation") is not met. The owner learns from the book, and today it teaches the opposite of the code. `book_check.py` passes only because it checks the code sections, not the chapters. HANDOFF §0 step 4 plans this merge, but it must land before the evaluator marks anything and before any commit.
- Fix: merge `.aeom/book-notes-partb.md` into 04, 03, 02 and the glossary as hand-written prose, add the two diagrams, and correct the stale lines above. Use the stuck-milestone re-run commands from the notes.
- Book rule 3 sample: the `book/code/*.md` sections themselves are good. I sampled 10: kit_retry, tag_milestone_job, process_delivery_job, milestone model, detector, tagger, milestone_correctness, token_health, the migration, the kit.rake probe, the client tag methods and two spec sections (tag_milestone_job_spec, detector_spec). They are real line-by-line explanations of this code, not templated filler. Small defects are under MINOR.

## IMPORTANT

### I1. AC-044's frozen check file exercises only the 429 cell for token_health
- `src/spec/canary/checks/error_states_spec.rb:139-154`: only "token_health after a 429" (board example T9) is in the file AC-044 runs. The data cells for 429 with Retry-After, 503 and timeout are in `token_health_spec.rb:178-193`, and that file is not part of AC-044's check. None of them asserts the "open one incident" clause either.
- Failure: the evaluator runs `rspec spec/canary/checks/error_states_spec.rb` exactly as frozen. For token_health that selects only the 429 board cell. The item names 429, 503 and timeout for token_health, so AC-044 cannot honestly be marked from that run.
- Fix: in `error_states_spec.rb`, add `describe "token_health"` with `failures.each` (excluding the 422 row) and a 30 h `milestone_connection`. Each cell should assert one CheckRun with status `error`, `http_status` and reason, and `Incident.open_now.count == 1`. This mirrors the contract_drift group. Running it adds about 1 s.

### I2. A burst queues parallel TagMilestoneJobs that can each create the tag
- `src/app/services/milestones/detector.rb:43` queues one job per row. A burst of 100, 1000 and 1337 gives three jobs, and Solid Queue runs 3 worker threads (`config/queue.yml`).
- `src/app/services/milestones/tagger.rb:21-27`: each job lists the tags, finds none and calls `create_tag`.
- Failure: the first milestone, or any burst, can send up to three `POST /v4/tags` at the same moment. Kit's answer for a duplicate name is [A] (Ambiguity 3). If Kit answers 201 each time, the owner's account gets duplicate `milestone-reader` tags and subscribers spread across them. `find_tag` picks the lowest id later, so the readers already tagged sit on the other tags. The owner-run AC-033 probe is sequential, so it cannot reveal this.
- Fix (cheap, no schema change), either:
  - add `limits_concurrency to: 1, key: "kit_milestone_tag"` (Solid Queue) to `TagMilestoneJob`; or
  - have the Detector queue one job per insert batch that tags each row in turn.

  Add one spec asserting `create_tag` is requested at most once across the three D4 jobs.

## MINOR

- M1 `src/app/services/milestones/detector.rb:37` and `book/code/app-other.md:394-398`, `:239`: the comment "insert_all skips Active Record's timestamps" is wrong for Rails 7+, which sets `created_at`/`updated_at` by default. Amendment 14 says so, and the D7 guard spec inserts without times into `null: false` columns and passes, which proves it. The code still works because the explicit values win, but the book teaches a falsehood. The same claim appears in `book-notes-partb.md:25`. Fix the comment and the book text.
- M2 `src/app/jobs/process_delivery_job.rb`: Kit text can still reach the log and Solid Queue's failed table on the webhook path. `Kit::Unauthorized` from the Detector's total read carries Kit's 401 body text (`error_mapping.rb:41,74`), and Active Job logs it. `TagMilestoneJob` withholds the text, but this job does not. Fix: move the `rescue Kit::Error => e; raise e.exception("…withheld")` wrapper into `KitRetry` (`around_perform`) so both jobs share it.
- M3 `src/spec/services/milestones/detector_spec.rb:209`: D7 sits inside the `:property` group. Amendment 13 says D7 stays untagged. This is harmless today because `spec_helper` excludes only `:live`, but a later `--tag ~property` fast run would lose the plain race check. Move D7 and its guard out to an untagged group with the same hooks.
- M4 `detector_spec.rb:264`: in the D7 guard, `thread.join(20)` ignores the timeout result, unlike `run_together`. Raise on nil.
- M5 `src/app/services/canary/note_templates.rb:79-89`: a token-URL 401 (step `refresh`) gets the title "Kit refused the access token" and the summary "…access token with HTTP 401". At that step Kit refused the client credentials or refresh token. Branch on `evidence["step"]` so the public note does not misname the fault.
- M6 `book/code/lib.md`: the paragraph "The `kit` tasks. `ping` makes one real GET … below are Slice 2." appears twice, once after `ping` and again after `refresh_now`. The `refresh_now` block has no explanation of its own (rule: nothing copied between sections).
- M7 `book/code/spec.md` (spec_helper section): "We have not changed it" is false. `filter_run_excluding :live` and `fail_if_no_examples` were added (Slice 2).
- M8 Test cost: fast rspec went from about 146 s to 168 s (limit 300), so the margin is fine. The contract asked for the `--profile 15` slowest new examples to be recorded. `book-notes-partb.md:43` records only a total, so record the list.
- M9 `src/spec/services/kit/token_manager_spec.rb:216`: the AC-013 spy runs with 30 h left, where `fresh_token` would not refresh anyway. It shows token_health does not call `refresh!` directly, which is what resolution 19 asks, and that is acceptable. Noted only.

## Checked and fine (no action)

- **Idempotency and races:** pending thresholds are computed before any token or Kit call (amendment 15, and D5 covers a lost connection with nothing pending). There is one `insert_all … unique_by … returning` with no wrapping transaction, and jobs are queued only for returned ids (`detector.rb:42-46`). The burst gets one correctness run. The baseline test is a strict `>` (I-10). Times go through `Time.current`, stored as UTC, and `Time.iso8601(v).utc`. Thread tests use `executor.wrap`, a 20 s join, non-transactional cleanup of Milestone, KitConnection and WebhookEvent, and `clear_enqueued_jobs`. The guard proves the test can tell.
- **Tag lookup:** `strip.casecmp?`, lowest id, a 422 triggers a re-list then a re-raise, and `TagListIncomplete` on `has_next_page` creates nothing. Any 2xx from `create_tag` is accepted. Path ids go through `Integer(v.to_s, 10)`, and the spec covers `"1/../x"`, nil and 1.5 with no request sent.
- **KitRetry:** `rescue_from` plus `retry_job` with no jitter. `executions` 1, 2, 3 gives 5, 10 and 20 s, or `retry_after` when larger (60 by default, 30 when the header says so), and the 4th try raises. J6 drives each retry from the adapter with `ActiveJob::Base.execute`, checking the waits, 4 requests, no 5th enqueue, and `tagged_at` nil. Both jobs pin `rescue_handlers` to exactly the two classes.
- **Checks:** token_health calls only `fresh_token`. Its steps are exactly `refresh` and `account`. Evidence has eight keys and no token, name or Kit text. On not_connected the check itself returns `{reason, error_class}`. The previous-run flag comes from `where.not(status: "error")`, boolean only. milestone_correctness: an age of exactly 10 min passes, the age is floored, the lists are sorted, a fail beats an error, ConnectionLost is an error with no Kit call, and the evidence has no `kit_subscriber_id`. Evidence.mask is applied on save, and P1, D12, J8 and the T privacy example capture the whole log.
- **Migration:** `20261201100000`, additive, one table, no foreign key, a unique index, reversible `change`. `git diff` on `kit_schema.rb` and `queue_schema.rb` is empty. `bin/docker-entrypoint` runs `db:prepare`. This is safe on the live SQLite volume.
- **Live scripts:** `live_checks.sh milestone` refuses unless `LIVE_MILESTONE_OK=1` and never reaches `./rd`, which `script/test_live_checks_milestone.sh` checks with a fake rd. The rake task refuses on its own as well (spec covers unset and "yes"). The probe tags only an active `first_name == "Canary"` on page 1, prints the four keys and the class only, and never prints a token. `rd` forwards only `LIVE_MILESTONE_OK`.
- **Locked paths:** acceptance, contracts, fixtures, `src/config/contracts`, `build.json` and the manifest are untouched by this work. The `acceptance.json` diff holds only the evaluator's earlier AC-010 and AC-014 marks. There is no CRLF in text files.

## Amendments: status

All 23 were confirmed in code and specs, except these, which I could not confirm:

- **A1:** the owner confirms /admin shows `active` before recurring tasks are enabled. This is an owner step, not verifiable here.
- **A3 (second half):** "log a Discovery if AC-033 contradicts". This waits for the owner's live run.
- **22 (process part):** I could not confirm that `db:migrate:primary` was the command used, or that the migrate, rollback, migrate round trip on a copy of the dev file actually ran. The outcome (`kit_schema.rb` unchanged) is confirmed. There is no round-trip evidence file.
- **23 (measurement part):** there is no `--profile` evidence beyond the implementer's note of about 30 s. D9 at 200 cases and D10 at 15 cases are confirmed in code.
- **13 (one detail):** D7 is tagged `:property`, contrary to the amendment (see M3). Everything else in 13 is confirmed.
