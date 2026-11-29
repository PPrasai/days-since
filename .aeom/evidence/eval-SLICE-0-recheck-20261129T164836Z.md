# Slice 0 re-check: F-1 and F-2

Evaluator: independent, fresh context, read-only on product code. Date: 2026-11-29 (UTC 16:48).
Scope: only the two failures from `eval-SLICE-0-20261129T163953Z.md`. No acceptance items were marked.

| Finding | Verdict |
|---|---|
| F-1 `live_checks.sh` defaults to localhost | **RESOLVED (PASS)** |
| F-2 `<html>` has no `lang` | **RESOLVED (PASS)** |

## F-1

Script now sets `base="${PUBLIC_BASE_URL:-https://rails.pprasai.io}"` and `site` prints `site: checking $base` first.

| Run (ds-dev up) | Output | Exit |
|---|---|---|
| `bash script/live_checks.sh site`, `PUBLIC_BASE_URL` unset | `site: checking https://rails.pprasai.io`, then `curl: (35) schannel ... handshake` (TLS inspection on this PC), `site: GET https://rails.pprasai.io/ failed` | 1 |
| `PUBLIC_BASE_URL=http://localhost:3000 ... site` | `site: checking http://localhost:3000`, `site: OK (http://localhost:3000/ has the footer and http://localhost:3000/up answers)` | 0 |
| `PUBLIC_BASE_URL=http://127.0.0.1:9 ... site` | `site: checking http://127.0.0.1:9`, `curl: (7) Failed to connect` | 1 |
| `bash script/live_checks.sh` (no arg, unset) | checks https://rails.pprasai.io (fails as above), 4x "not built yet" | 1 |

Nothing masks the default:
- `.env`: zero lines matching `PUBLIC_BASE_URL` (counted with grep -c; no values printed). The calling shell has no `PUBLIC_BASE_URL` either.
- `.env.example` line 11 now has it commented out (`# PUBLIC_BASE_URL=http://localhost:3000`).
- `build.json` `checks.live` is `bash script/live_checks.sh` with no env override.
- `.github/workflows/ci.yml` and `deploy.yml`: no reference to `PUBLIC_BASE_URL` or `live_checks`. No `init.sh` exists.
- Only other setter: `deploy/compose.yaml` sets `https://rails.pprasai.io` (production container). Docs (`book/04-our-app.md`, `deploy/README.md`) show the explicit localhost form for local use.

Not verified here: a passing run against real production (blocked by TLS inspection on this PC and by A-01 DNS/VPS). That is AC-006's live pass and stays with the owner.

## F-2

Playwright (Chromium) on http://localhost:3000/, fresh navigation at each width:

| Width | `documentElement.lang` | Console errors / warnings | Requests (all) | Failed | scrollWidth | Footer text |
|---|---|---|---|---|---|---|
| 390 x 844 | `en` (`<html lang="en">`) | 0 / 0 | 9, all 200 | 0 | 390 | present |
| 1280 x 800 | `en` | 0 / 0 | 9, all 200 | 0 | 1280 | present |

Page renders: h1 "Days Since", one-line description, footer "Days Since is independent, not made by Kit." No horizontal overflow.
Screenshots: `eval-SLICE-0-recheck-home-390.png`, `eval-SLICE-0-recheck-home-1280.png`.

Unchanged note (not a failure): `hello_controller.js` is still loaded on `/`.

## Verdict

Both earlier failures are fixed. Slice 0 has no open FAILs in the re-checked scope.
