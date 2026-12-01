# Change record CR-days-since-001 (D-16): AC-044 and CON-001, 422 evidence carries status and error class

- Date: 2026-12-01. Prepared by harness:claude-opus-5-5. Status: READY FOR OWNER (no transition executed yet, see "Why not executed").
- Discovery: `.aeom/discoveries/DIS-days-since-004.md` (draft, root cause spec_error).
- Owner decision: D-16, owner Parikshit Prasai answered "yes, go with recommendation" in chat on 2026-12-01. Recommendation = keep the privacy rule (no Kit free text in evidence) and change the wording so the 422 evidence carries the HTTP status and the error class, not Kit's message text.
- Impacted: ACC-days-since-001 (high, frozen, v0.1.2), CON-days-since-001 (high, frozen, v0.1.2). Downstream that depends on them: SPEC-days-since-001 (flag only; no SPEC text changes). Not changed: sprint contract `.aeom/sprints/CAP-005-006.md` test 23 is historical (it said "masked message"); the built code and spec already follow the new wording.

## Exact wording

### 1. ACC-days-since-001, `.aeom/acceptance/acceptance.json`, item AC-044, field `then`

Old:
> THE SYSTEM SHALL record the check as error (or fail, for the 422) with the status, the timeout or Kit's 422 message in the evidence, open one incident, and the board SHALL show the check as error, never as pass and never blank

New:
> THE SYSTEM SHALL record the check as error (or fail, for the 422) with the status or the timeout in the evidence (for the 422: the HTTP status 422 and the error class `rejected`, never Kit's message text), open one incident, and the board SHALL show the check as error, never as pass and never blank

### 2. CON-days-since-001, `.aeom/contracts/CON-days-since-001.md` line 432, row `kit.subscribers.create`, last cell

Old:
> 422 → `webhook_round_trip` fails with Kit's message; 429/5xx → check `error`

New:
> 422 → `webhook_round_trip` fails with evidence `http_status: 422` and `failure: rejected` (never Kit's message text); 429/5xx → check `error`

Match with the build (verified 2026-12-01): `src/app/services/canary/checks/webhook_round_trip.rb` rescues `Kit::Unprocessable` with `failure: "rejected", "http_status" => 422`; `src/spec/canary/checks/error_states_spec.rb:121-129` asserts exactly that and that evidence has no `message` key. One run: 28 examples, 0 failures, exit 0 (`.aeom/evidence/AC-044/output-20261201.txt`).

Optional, same revision (owner choice, not part of D-16): AC-023 `given` says "endpoint 6030 is active"; 6153 replaced it (DIS-days-since-005, D-19). AC-023 was marked PASS with a note about this.

## Why not executed by the agent

1. No sanctioned script edits acceptance item text. `acceptance.py` has only init / validate / seal / mark / status; item wording is changed by hand in `revise`, then sealed.
2. Build session #1 is active (`.aeom/build_session.json`), so the hooks deny edits to `.aeom/acceptance/**` and `.aeom/contracts/**` (`build.json#locked_paths`).
3. Raising the change now would move the suite out of `frozen` with nobody able to edit it, and `acceptance.py mark` refuses verdicts against an unfrozen suite (would block AC-033, AC-001, AC-003 marks). Both transitions were dry-run: legal (would be ledger seq 49).

## Owner steps (from `D:\aeom projects\days-since`, in order)

```
# 0. End the build session (or do this between sessions)
python ../aeom/scripts/build_session.py end --project . --note "pause for CR-days-since-001 (D-16)"

# 1. Raise the change on both artifacts
python ../aeom/scripts/check_transition.py --artifact .aeom/acceptance/ACC-days-since-001.md --trigger raise_change_request --actor "Parikshit Prasai" --evidence .aeom/discoveries/DIS-days-since-004.md --evidence .aeom/changes/CR-days-since-001-D16.md
python ../aeom/scripts/check_transition.py --artifact .aeom/contracts/CON-days-since-001.md --trigger raise_change_request --actor "Parikshit Prasai" --evidence .aeom/discoveries/DIS-days-since-004.md --evidence .aeom/changes/CR-days-since-001-D16.md

# 2. Approve (high tier = named owner). Guards: approval recorded (this decision), downstream flagged (SPEC-days-since-001, named in rationale). Minor bump to 0.2.0.
python ../aeom/scripts/check_transition.py --artifact .aeom/acceptance/ACC-days-since-001.md --trigger change_approved --actor "Parikshit Prasai" --authority "named_human_owner: Parikshit Prasai" --attest --rationale "D-16: owner approved 2026-12-01 in chat ('yes, go with recommendation'): keep the privacy rule, 422 evidence carries status + error class, not Kit text. Downstream flagged: SPEC-days-since-001 (no text change). CR-days-since-001."
python ../aeom/scripts/check_transition.py --artifact .aeom/contracts/CON-days-since-001.md --trigger change_approved --actor "Parikshit Prasai" --authority "named_human_owner: Parikshit Prasai" --attest --rationale "<same as above>"

# 3. Apply the two exact edits above by hand (artifacts are now in revise). Add a Review Log row in ACC and CON-001 citing CR-days-since-001.
# 4. Seal and lint
python ../aeom/scripts/acceptance.py seal --project .
python ../aeom/scripts/acceptance.py validate --project .
python ../aeom/scripts/lint_frontmatter.py .aeom/acceptance/ACC-days-since-001.md
python ../aeom/scripts/lint_frontmatter.py .aeom/contracts/CON-days-since-001.md

# 5. Back to frozen, for each artifact (ACC then CON-001): resubmit -> review -> approved -> frozen
python ../aeom/scripts/check_transition.py --artifact <artifact> --trigger resubmit --actor "Parikshit Prasai" --attest
python ../aeom/scripts/check_transition.py --artifact <artifact> --trigger all_reviews_approve --actor "Parikshit Prasai" --attest
python ../aeom/scripts/check_transition.py --artifact <artifact> --trigger freeze --actor "Parikshit Prasai" --authority "named_human_owner: Parikshit Prasai" --attest

# 6. Start the build session again, then an evaluator marks AC-044 against the re-frozen suite
python ../aeom/scripts/build_session.py start --project . --note "resume after CR-days-since-001"
bash rd bundle exec rspec spec/canary/checks/error_states_spec.rb > .aeom/evidence/AC-044/output.txt
python ../aeom/scripts/acceptance.py mark --project . --item AC-044 --pass --actor evaluator:claude-opus-5-5 --evidence .aeom/evidence/AC-044/output.txt --notes "Re-frozen wording (CR-days-since-001): 422 evidence = http_status 422 + failure rejected, no Kit message; spec asserts it"
```

Step 5 `all_reviews_approve` needs the product (ACC) and architecture/quality (CON-001) reviewer verdicts for a high-tier artifact; an Opus agent can do that one combined review of the two-line change if you ask, but the freeze sign-off is yours. Afterwards DIS-days-since-004 can move on through its own lifecycle.
