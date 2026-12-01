# 05. How this app was planned and built with AEOM

AEOM (the Agentic Engineering Operating Model) is the method behind this repo. It lives in the sibling folder `aeom/`. This chapter explains only the parts you see inside `days-since/.aeom/`, so you can read the plan files and understand why the code looks as it does.

The short version: **write down what is true before you write code, freeze it, and let scripts, not memory, check that the code still agrees.**

## The ideas in five lines

- Work is split into **artifacts**: documents with a header (id, version, state, owner) and a fixed shape.
- Every artifact has a **state**. It moves from draft to review to frozen. Only the script `check_transition.py` may change it, so nobody can quietly skip a review.
- Every claim carries an **evidence tag**: **[E1]** a real run or capture, **[E2]** documentation, **[E3]** a past project or reasoning from a source, **[E4]** an opinion, **[A]** an assumption. A decision that rests on [A] alone cannot be frozen. You must first run a **Spike**: a small real experiment that turns the assumption into an [E1].
- When the code needs a fact the plan does not have, we write a **Discovery** instead of patching quietly.
- Done is not "I think it works". Done is the **acceptance suite** going green, judged by a separate evaluator.

If you know Git and CI, think of artifacts as the specs that CI checks the code against.

## The files in `.aeom/`

| File or folder | What it is | Read it when |
|---|---|---|
| `PO-days-since-001.md` | Product Overview: the problem, who it is for, capabilities (CAP-001 and so on), non-goals, risks, assumptions | you ask "why does this app exist" |
| `FM-days-since-001.md` | Feasibility Matrix: why Ruby, Rails, SQLite and Solid Queue were chosen, with the options that lost | you ask "why this stack" |
| `architecture/AS-days-since-001.md` | Architecture Specification: layers, data, quality scenarios (QA-01 and so on), decisions (ADR-04 and so on) | you ask "where does this code belong" |
| `contracts/CON-days-since-001.md` | Kit's HTTP surface as we use it: client, token rules, error mapping | `app/lib/kit/` and `TokenManager` |
| `contracts/CON-days-since-002.md` | The webhook: signature, dedupe, the response codes | `WebhooksController`, `Webhooks::*` |
| `contracts/CON-days-since-003.md` | The canary, the board and the JSON: checks, incidents, the milestone rule (section 2.4) | `app/services/canary`, `board` |
| `SPEC-days-since-001.md` | The implementation strategy: build order in slices, what done means, risks, the knobs (section 5) | you ask "what is built next" |
| `acceptance/ACC-days-since-001.md` | The acceptance suite: items AC-001 and so on, each with steps and expected results | you ask "what does done mean" |
| `spikes/SPK-days-since-001.md` | The experiment that proved the webhook signature and tried the token reuse question | you ask "how do we know that about Kit" |
| `discoveries/DIS-days-since-00x.md` | Things we learned during the build that the plan did not say | you ask "what surprised us" |
| `sprints/CAP-00x.md` | One sprint contract per slice: what will be built and how it will be judged | you read a slice's history |
| `evidence/` | Gate reports, evaluator verdicts, review notes, screenshots | you want proof for a claim |
| `HANDOFF.md`, `progress.md`, `PLAN.md` | A running log of where the build is and what the owner must do next | you start a session |
| `build.json` | The commands that the gates run, and the paths locked from the build agent | you ask "what does green mean" |
| `ledger.json`, `acceptance/acceptance.json` | The machine state. Scripts write them | never edit them by hand |

Contracts also exist in machine form. `script/contracts.py write` copies the schemas out of the contracts into `src/config/contracts/*.json`, and `check` fails if they drift apart. That is why the book does not explain those JSON files line by line: they are copies.

## The order things happened in

1. **Product Overview** and **Feasibility Matrix** were written and frozen first. This is where "use Rails, SQLite and Solid Queue" came from.
2. **Architecture** fixed the layers and the quality scenarios, each with a check you can run.
3. A **Spike** (SPK-001, 2026-11-29) called the real Kit API. It found the webhook signature scheme and tried the refresh token twice. This replaced assumptions with [E1] facts.
4. **Contracts** were written from that evidence and frozen. The Spike's results appear in them as normative text.
5. The **Implementation Strategy** (the SPEC) set the slices and the definition of done.
6. A **readiness check** confirmed the acceptance suite is frozen, `build.json` is bound and the fixtures are real. The AEOM rule is then a hard stop: planning ends, and the owner starts the build in a new session.
7. **Build**, one slice at a time (next section).

## The build loop

Each slice goes through the same steps:

1. `build_session.py start`. While a session is active, hooks stop the build agent from editing locked paths: the acceptance suite, `build.json`, `external_deps.json`, the frozen contract files and `aeom/`.
2. A fresh **implementer** writes a failing test first (TDD), then the code. After every code edit the hooks run the fast checks: rspec without live tests, `book_check.py` and `contracts.py check`.
3. The **gate**, `build_gate.py`, runs the full set: rspec, rubocop, brakeman, the book check, contract validation, fixture validation, the Kit client replay and the property specs. It writes a JSON report in `.aeom/evidence/`. The session cannot end while the gate is red.
4. A **review** by a different, stronger model reads the slice against the spec and the code quality (for example `evidence/review-CAP-002.md`).
5. An **evaluator** judges the slice against the acceptance items like a sceptical user. It may drive the real app in a browser. It writes verdicts with evidence, and only the evaluator marks an item. The implementer never marks its own work.
6. `build_session.py end --note ...` appends to `progress.md`.

Some acceptance items are **live**: they need the deployed site or the owner at the keyboard (for example approving at Kit). The build cannot pass those alone, so they wait for the owner.

## Discoveries: the rule that kept us honest

When the code met a fact that the plan did not have, the answer was a Discovery file, not a quiet patch. There are three so far.

| Id | Short story |
|---|---|
| DIS-days-since-001 | Kit accepted the same refresh token twice. Docs say the old one dies. The token rules and `refresh_reuse_accepted` came from this ([03-kit](03-kit.md#rotation-and-the-reuse-probe)). |
| DIS-days-since-002 | Rails 8 parses a JSON body before the webhook controller runs. That breaks the signature check on raw bytes and logs personal data, so the webhook controller stops it. See [02-rails](02-rails.md). |
| DIS-days-since-003 | `Canary::RoundTrip.observe` stays an empty method on purpose. The check and the web process can be different processes, so the saved `WebhookEvent` row is the proof. |

A Discovery lists observed facts with evidence tags, names the artifacts it affects and proposes a change. High-tier changes need the owner. Frozen files change only through a recorded change request.

## Decisions that came from reviews

**Slice 4 part A.** The sprint review settled these before the build: no retry inside a check, drift beats error, each check stops starting Kit calls when less than one call, worst case, is left in the budget, counts live in `Rails.cache`, and recurring tasks come from a generated `config/recurring.yml` (A-AS-03, read from the Solid Queue 1.7.2 source). The boundaries spec holds the rules that came out of it: who may write `Incident` and `CheckRun`, and the one file that may use `Net::HTTP`.

**Slice 5, the board.** The evaluator review of CAP-001 won over the draft: the CSP is a board-only policy (no global initializer), the board inherits `ActionController::Base`, and the counter rules are written as an oracle in the specs. The board halves of three older items are in place: AC-024 (a failing round trip shows as failing), AC-044 (every Kit failure shows as `error`) and AC-053 (no email or token on the page or the JSON). AC-001, AC-003 and AC-006 stay open because they need the live site or the owner.

**Slice 2, connect Kit.** The Opus review (`evidence/review-CAP-002.md`) led to these fixes: the live refresh script refuses to run unless `LIVE_REFRESH_OK=1`, so a bare run cannot spend the real refresh token; the reuse probe runs in its own thread like the refresh; `connect_from_env!` reads the account before it spends the refresh token. Two deviations from the plan are recorded in `HANDOFF.md`: the detached thread (a `Thread.handle_interrupt` mask does not survive Rails SQL calls) and the `OAuth` inflection.

## Property specs

A property spec checks a rule over many generated cases instead of a few chosen ones. Ours use 200 or more cases made with `Random.new(1)` passed in by hand, so a failure repeats, and they compare each case with a separately written oracle. Run them with `bash rd bundle exec rspec --tag property`.

## The book is part of the gate

`python script/book_check.py` fails when a file under `src/` has no section in `book/code/`, or when a section's hash no longer matches its file. So an explanation can never quietly go stale. It is a fast check run after every edit, and it is in the gate.

## Rules that matter when you change the code

- Only files under `app/lib/kit/` may talk to Kit. `spec/architecture/boundaries_spec.rb` enforces it.
- Every external shape has a **real captured fixture**. Never design against a guessed shape.
- The app holds no LLM key (enforced by the same spec).
- Secrets come from the environment only, and never go into fixtures, evidence, logs or the book.
- Commits in this repo keep the Claude co-author lines.
- Stop and write a Discovery if the code needs a fact the plan lacks. Stop and ask the owner for anything high-tier, or any live item.
