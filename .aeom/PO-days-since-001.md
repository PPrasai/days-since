---
artifact_id: "PO-days-since-001"            # Harness-assigned on copy, e.g. "PO-<project>-001". Stable forever.
artifact_type: product_overview
project: "days-since"
version: 0.1.0
state: draft               # Governed by schemas/artifact_state_machine.json. Do not edit by hand.
risk_tier: high            # Product Overview gates everything downstream. Default high.
depends_on: []             # Artifact IDs this document derives from (e.g. VISION artifact).
supersedes: null
owners: ["Parikshit Prasai"]                 # Named humans accountable for approval.
open_questions_remaining: null   # Integer. Harness blocks draft→review while > 0 unresolved blocking questions.
---

# Product Overview — <Product Name>

> **MASTER MOLD — INSTRUCTIONS TO THE REASONING ENGINE**
> This template is a forcing function, not a form. You may not delete sections. A section that does not apply must state `N/A — <reason>` and that reason will be challenged in Product Review. Every factual claim MUST carry an evidence tag (see Evidence Classes below). A claim without a tag is an **assumption** and must be moved to §9. This document describes the *problem and product*, never the *technical solution* — any sentence naming a language, framework, or vendor is a defect (route it to the Feasibility Matrix).

## Evidence Classes (used throughout all AEOM artifacts)

Tag every claim: `[E1]` measured evidence (benchmark, telemetry, spike result) · `[E2]` primary source (user research, contract, regulation, vendor doc) · `[E3]` prior-project institutional knowledge (cite artifact ID) · `[E4]` expert judgement (cite who) · `[A]` assumption — must appear in §9 with a resolution plan.

---

## 1. Problem Statement

State the problem in ≤ 5 sentences, without mentioning the product. Who suffers, how badly, how often, and what they do today instead.

- **Who has this problem:**
- **Cost of the problem today (quantified, with evidence tag):**
- **Why now:**

## 2. Target Users & Stakeholders

| User / Stakeholder | Role | Primary Need | Evidence |
|---|---|---|---|
| | | | |

## 3. Product Definition

One paragraph: what the product is, in language a non-engineer stakeholder would sign off on.

## 4. Core Capabilities (What, never How)

List capabilities as user-observable outcomes. Each row becomes an input to Capability Planning.

| ID | Capability | User Outcome | Priority (MoSCoW) | Evidence of Need |
|---|---|---|---|---|
| CAP-001 | | | | |

## 5. Explicit Non-Goals

> Forcing function: minimum **3 entries**. A product overview with no non-goals has not made decisions.

| Non-Goal | Why excluded | Revisit condition |
|---|---|---|

## 6. Constraints (Inputs to the Feasibility Matrix)

These constraints are the *only* legitimate drivers of stack selection downstream. Be exhaustive; a constraint missing here will surface as a mid-implementation Discovery at 10× the cost.

- **Regulatory / compliance:**
- **Data residency & privacy:**
- **Scale expectations (users, throughput, data volume — with evidence):**
- **Latency / availability targets:**
- **Budget & operating cost ceiling:**
- **Team skills & hiring reality:**
- **Timeline & hard deadlines:**
- **Integration obligations (systems that must be talked to):**

## 7. Success Metrics

| Metric | Baseline | Target | Measurement method (deterministic where possible) |
|---|---|---|---|

## 8. Risks (Product-level)

| ID | Risk | Likelihood | Impact | Mitigation / Owner |
|---|---|---|---|---|

## 9. Assumptions & Open Questions  ⚠ FREEZE GATE

> **Forcing function:** every `[A]`-tagged claim from any section above must appear here. This artifact cannot pass `review → approved` while any **blocking** question is unresolved. Non-blocking assumptions may survive freezing only with an owner and a validation plan (Discovery or Spike).

| ID | Assumption / Question | Blocking? | Resolution path (Brainstorm Q&A / Discovery / Spike) | Owner | Status |
|---|---|---|---|---|---|

## 10. Review Log

Populated by the Harness. Reviewers append; they never edit sections above.

| Date | Reviewer domain | Verdict | Issues raised (IDs) |
|---|---|---|---|
