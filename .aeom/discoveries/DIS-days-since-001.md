---
artifact_id: "DIS-days-since-001"
artifact_type: discovery
project: "days-since"
version: 0.1.0
state: frozen
risk_tier: medium
depends_on: ["PO-days-since-001"]
supersedes: null
owners: ["Parikshit Prasai"]
discovered_during: "planning:fixture-capture kit.oauth.refresh"
implementation_paused: false
root_cause: external_api_reality
found_by: planning
---

# Discovery — Kit accepted the same refresh token twice

## 1. What Was Being Attempted

Capturing a real `grant_type=refresh_token` response for the token-health check.

## 2. What Was Discovered (observed facts only, evidence-tagged)

- Kit's docs say refresh tokens are single-use [E2 developers.kit.com].
- On 2026-11-29 the same refresh token was exchanged twice in a row; both calls returned HTTP 200 with a new token pair [E1 fixtures/external/kit/oauth_token.refresh.json, oauth_token.refresh_reused.json].
- The access token from the first exchange still worked afterwards (`GET /v4/account` → 200) [E1 2026-11-29].
- `expires_in` was 172799 on the code exchange and 172800 on the refresh; the docs show both 172800 and 7200 in different examples [E1 fixtures] [E2 docs].

## 3. Impacted Knowledge

| Artifact ID | Section | Nature of impact | Blocking? |
|---|---|---|---|
| PO-days-since-001 | §1, CAP-002 | incomplete: reuse behaviour differs from docs | No |

## 4. Proposed Knowledge Update

Do not rely on either behaviour: always store the newest refresh token atomically, and make the token-health check record whether reuse is still accepted (a change either way is a "Kit surprised us" incident). Log both findings on the public timeline as the first entries, cause "kit", found while building.

## 5. Governance Triage (Harness/authority completes)

| Field | Value |
|---|---|
| Risk tier assigned | medium |
| Action | accept & document; feeds CON-days-since-001 and the timeline seed |
| change_requested raised on | none (PO not yet frozen when found; folded into PO §1) |
| Implementation resume condition | n/a |

## 6. Lesson for the Harness (AIP-aeom-core-007)

| Field | Value |
|---|---|
| Generalizable lesson | Capture the refresh-token exchange twice with the same token; vendor "single-use" claims may not hold. |
| Gotcha pack | project-only |
| Acceptance item class that would have caught it earlier | requires_live item on token refresh |
| Appended to pack on | n/a |

## 7. Review Log

| Date | Reviewer domain | Verdict | Issues raised (IDs) |
|---|---|---|---|
| 2026-11-29 | architecture | approve | none |
