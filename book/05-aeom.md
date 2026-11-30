# 05-aeom

_To be written alongside the code. Scope: How the app was planned and built with AEOM: the artifacts in `.aeom/`, the gates, and why each decision was made._

## Slice 4 part A: what the review decided

The review of the sprint contract settled the open points before the build: no retry inside a check, drift beats error, each check stops starting Kit calls when less than one call worst case is left, counts live in `Rails.cache`, and recurring tasks come from a generated `config/recurring.yml` (A-AS-03, read from the Solid Queue 1.7.2 source). The seed for the second DIS-001 entry waits for the owner (D-4). The boundaries spec holds the rules that came out of it: who may write `Incident` and `CheckRun`, and the one file that may use `Net::HTTP`.

## Slice 5: the board

The evaluator review of CAP-001 won over the draft: the CSP is a board-only policy (no global initializer), the board inherits `ActionController::Base`, and the counter rules are written as an oracle in the specs. The board halves of three older items are now in place: AC-024 (a failing round trip shows as failing), AC-044 (every Kit failure shows as `error`) and AC-053 (no email or token on the page or the JSON). AC-001, AC-003 and AC-006 stay open because they need the live site or the owner.

## Property specs

A property spec checks a rule over many generated cases instead of a few chosen ones. Ours use 200 or more cases made with `Random.new(1)` passed in by hand, so a failure repeats, and they compare each case with a separately written oracle.
