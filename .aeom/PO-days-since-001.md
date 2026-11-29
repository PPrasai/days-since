---
artifact_id: "PO-days-since-001"
artifact_type: product_overview
project: "days-since"
version: 0.1.2
state: frozen
risk_tier: high
depends_on: []
supersedes: null
owners: ["Parikshit Prasai"]
open_questions_remaining: 0
---

# Product Overview — Days Since

Source: owner's overview doc "Days Since: Kit app canary (Rails POC)" (https://claude.ai/artifact/2qqqoM3eNsFT8kzsgMcHpg, rev 13, read 2026-11-29), mirrored in `PROJECT-INPUT.md`. Mapped, not invented; gaps are in §9.

## Evidence Classes

`[E1]` measured · `[E2]` primary source · `[E3]` prior project · `[E4]` expert judgement (named) · `[A]` assumption (listed in §9).

## 1. Problem Statement

Teams that run many small integrations on someone else's platform spend human time keeping each one alive: an API field changes, a token silently expires, a webhook stops arriving, and nobody knows until a customer complains [E2 Kit job posting "Senior Software Engineer II, Agentic Apps", read 2026-11-29: "drive each app's maintenance toward zero human time", "measure reliability, time to fix and maintenance cost"]. Kit's own docs already disagree with themselves on token lifetime (172800 s in one example, 7200 s in another) [E2 developers.kit.com], and on 2026-11-29 a refresh token documented as single-use was accepted twice [E1 DIS-days-since-001]. Today the owner has no public, honest record of how often a small Kit app surprises its maintainer and how much human time each surprise costs.

- **Who has this problem:** maintainers of small apps built on Kit's API, and the Kit Apps squad that owns a catalog of such apps [E2 job posting].
- **Cost of the problem today:** unmeasured for this app; at the owner's employer, manual triage of production issues took from one day to a week per issue before agent monitoring [E4 Parikshit Prasai, 2026-11-29].
- **Why now:** the owner is applying to the Kit Agentic Apps role and has said publicly (CV, cover letter) that this app is live at rails.pprasai.io by 2026-12-01 [E2 owner's CV and letter, 2026-11-29].

## 2. Target Users & Stakeholders

| User / Stakeholder | Role | Primary Need | Evidence |
|---|---|---|---|
| Kit hiring team / Apps squad | Reader of the public page and repo | See, in two minutes, a working small version of "maintenance toward zero human time" | [E2 job posting] |
| Owner (Parikshit) | Maintainer, approver of every merge | Be told about a break before anyone else, with evidence and a drafted fix | [E2 overview doc §The agent loop] |
| Creator connecting Kit (the owner's own test account in this POC) | Installs the app via OAuth | Their milestone subscriber gets tagged exactly once; nothing else on their list changes | [E2 overview doc §The idea] |

## 3. Product Definition

Days Since is a tiny real Kit app ("Milestone Confetti": tags the subscriber who takes a list to 100, 1,000 or 1,337) wrapped in a canary that checks it every night and on every webhook, turns any failure into an incident with its evidence, and hands the investigation to an agent that drafts the fix for a human to merge. A public page shaped like a factory safety board shows "Days since Kit surprised us" next to "Days since we surprised ourselves", the checks, and an honest timeline of every surprise with its time to fix and human minutes [E2 overview doc].

## 4. Core Capabilities (What, never How)

| ID | Capability | User Outcome | Priority (MoSCoW) | Evidence of Need |
|---|---|---|---|---|
| CAP-001 | Public safety board | Anyone opening the site sees both counters, every check's last result and time, the incident timeline, this month's numbers and a "how this works" section; footer says it is independent, not made by Kit | Must | [E2 overview doc §The public page] |
| CAP-002 | Connect Kit | A creator authorizes the app with Kit; access keeps working across token expiry without them doing anything; a lost authorization is reported, not silent | Must | [E2 overview doc §checks "Token health"] [E1 fixtures/external/kit/oauth_token*.json] |
| CAP-003 | Receive Kit events safely | Every genuine Kit event is processed once; forged, stale (>5 min) or replayed deliveries are refused; Kit always gets an answer within its 10 s limit | Must | [E2 developers.kit.com webhooks] [E1 SPK-days-since-001] |
| CAP-004 | Milestone Confetti | When the connected list reaches 100, 1,000 or 1,337 subscribers, the subscriber who crossed it is tagged as the milestone reader, exactly once | Must | [E2 overview doc §The idea] |
| CAP-005 | Canary checks from one manifest | Checks are declared in one app manifest and run on schedule or per event: contract drift, webhook round trip, signature/replay, token health, rate budget, milestone correctness | Must (rate budget: Should) | [E2 overview doc §What the canary checks] |
| CAP-006 | Incidents with evidence | A failed check opens one incident (not one per run) with the request, response, fixture diff and a plain-language note; recovery closes it; the owner classifies the cause (Kit / ours / infrastructure) and the right counter moves | Must | [E2 overview doc §The agent loop steps 1, 4] |
| CAP-007 | Agent drafts the fix | A new incident triggers an agent that writes its findings and, when confident, opens a draft PR; it never merges, never changes thresholds or the manifest, never sees secrets | Should | [E2 overview doc §The agent loop; owner decision 2026-11-29: Claude Code GitHub Action on owner's subscription, capped] |
| CAP-008 | Planted-failure evals | A handful of planted failures (renamed field, dead token, bad signature, slow endpoint) show whether the agent classifies them right | Could | [E2 overview doc §Evals] |
| CAP-009 | Shared load test | 1,000 recorded events replayed in deliveries of 100 show the endpoint keeps up | Could | [E2 overview doc §checks "Load test"] |
| CAP-010 | Delivery reconciliation | Compare Kit's delivery history with what was processed | Won't (this release) | [E2 overview doc]; no delivery-history endpoint found in the captured API surface [A-04] |

## 5. Explicit Non-Goals

| Non-Goal | Why excluded | Revisit condition |
|---|---|---|
| Listing in the Kit App Store or onboarding other creators | Draft app works on the owner's account only [E2 Kit app page, 2026-11-29]; review takes longer than the deadline | After the application, if Kit asks |
| An LLM inside the running app (incident notes by a hosted model) | Owner has no budget for model API keys [E2 owner, 2026-11-29]; notes are templates | A free or local model becomes reachable from the server |
| Fine-tuning a model for incident notes | No incident data exists yet [E1 zero incidents on 2026-11-29] | ≥100 real incidents with owner-approved notes |
| Storing subscriber emails or full webhook payloads | Privacy; the page and checks need ids and counts only | Never for this POC |
| Agent auto-merge | A human owns every merge [E2 overview doc] | Never |
| Delivery reconciliation (CAP-010) | No delivery-history API observed [A-04] | Kit documents one |

## 6. Constraints (Inputs to the Feasibility Matrix)

- **Regulatory / compliance:** none beyond privacy hygiene; the only subscribers are the owner's canary addresses [E1 fixtures].
- **Data residency & privacy:** no subscriber emails at rest; secrets only in environment, never in the repo [E2 owner, 2026-11-29]; fixtures masked [E1 commit 5c133f0].
- **Scale expectations:** one connected account, tens of subscribers, a few events a day; load test target 1,000 events in deliveries of 100 [E2 overview doc] [E2 developers.kit.com: up to 100 events per delivery].
- **Latency / availability targets:** webhook answered within Kit's 10 s response limit and 5 s connect limit [E2 developers.kit.com]; page best-effort.
- **Budget & operating cost ceiling:** no new spend; runs on the owner's existing server; agent runs use the owner's existing Claude subscription [E2 owner, 2026-11-29]. Kit Creator trial ends 2026-12-13 [E1 fixtures/external/kit/account_get.json].
- **Team skills & hiring reality:** one owner, strong in TypeScript/Python/Java, learning Rails; built through the AEOM harness with coding agents [E2 owner, 2026-11-29]. The stack was pre-committed by the owner for the application and is validated in the FM.
- **Timeline & hard deadlines:** live at rails.pprasai.io by 2026-12-01 [E2 owner's CV].
- **Integration obligations:** Kit API v4 + OAuth + webhooks [E1 fixtures]; GitHub for repo, PRs and the agent workflow [E2 overview doc].

## 7. Success Metrics

| Metric | Baseline | Target | Measurement method (deterministic where possible) |
|---|---|---|---|
| Site live | not deployed | `GET https://rails.pprasai.io/` = 200 by 2026-12-01 | curl in the live acceptance items |
| Must checks running on schedule | 0 | every Must check has a result < 26 h old | page's check row + `checks:status` task |
| Webhook answer time | n/a | p95 < 1 s, max < 10 s | request log timings on the delivery endpoint |
| Duplicate milestone tags | n/a | 0 | milestone-correctness check |
| Time to fix (median) | n/a | shown on page, honest | incident opened_at → closed_at |
| Human minutes per incident | n/a | shown on page, honest | owner-entered on close; PR review timestamps when a PR exists |

## 8. Risks (Product-level)

| ID | Risk | Likelihood | Impact | Mitigation / Owner |
|---|---|---|---|---|
| R-01 | Not live by 2026-12-01 | Medium | High (CV claim) | Walking skeleton with the page deployed first; Should/Could cut first. Owner |
| R-02 | Server or DNS for rails.pprasai.io not ready | Medium | High | Confirm in §9 A-01 before the deploy slice. Owner |
| R-03 | Trial ends 2026-12-13 and the free plan lacks API/webhooks | Medium | Medium | Checks report it as an incident; decide plan before 2026-12-13. Owner |
| R-04 | Webhook endpoint 6030 gets disabled by Kit while the site is down | Medium | Low | Round-trip check detects it; re-create via API. Owner |
| R-05 | Agent runs exhaust the owner's subscription limits | Low | Low | Caps in CAP-007; template note always exists. Owner |

## 9. Assumptions & Open Questions  ⚠ FREEZE GATE

| ID | Assumption / Question | Blocking? | Resolution path | Owner | Status |
|---|---|---|---|---|---|
| A-01 | rails.pprasai.io can run on the owner's existing (PetCare) server and DNS can point there | No (blocks only the deploy slice) | Owner confirms before Slice 0 deploy | Parikshit Prasai | Open |
| A-02 | Repo is public on GitHub under PPrasai | No | Owner confirms; recommended | Parikshit Prasai | Open |
| A-03 | Counters move on owner classification: cause "kit" resets the Kit sign; "ours" or "infrastructure" resets the ourselves sign; an open unclassified incident shows "investigating" on both signs without resetting either; an incident that recovers before classification closes as "cause pending", resets neither sign, and is listed on the timeline until classified (resolves ISS-PO-01) | No | Owner-delegated product rule, reviewable on the page | Parikshit Prasai | Accepted for POC |
| A-04 | Kit exposes no delivery-history API usable for reconciliation | No | CAP-010 is Won't; revisit if found | Parikshit Prasai | Accepted |
| A-05 | Kit's webhook retry policy on non-2xx is unknown | No | Design is idempotent (dedupe on event id) so retries are safe either way | Parikshit Prasai | Accepted |

## 10. Review Log

| Date | Reviewer domain | Verdict | Issues raised (IDs) |
|---|---|---|---|
| 2026-11-29 | quality | revise | ISS-PO-01: CAP-006/A-03 leave counter behaviour undefined for an incident that recovers before classification |
| 2026-11-29 | quality | approve (v0.1.1) | ISS-PO-01 resolved in §9 A-03 |
| 2026-11-29 | architecture | approve (v0.1.1) | none; capabilities are observable and §6 constraints are complete enough to drive the FM |
