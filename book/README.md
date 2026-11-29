# The Days Since book

This book explains everything in this repo, from zero. It's written for Parikshit: strong in TypeScript, Python and Java, new to Ruby and Rails. It should read like a patient colleague explaining things, in plain words and short sentences, with no long dashes.

## Chapters

| File | What it covers |
|---|---|
| `01-ruby.md` | Ruby for a TypeScript/Python developer: objects, blocks, symbols, hashes, modules, `nil`, gems and Bundler. Every idea is tied to a line in our code. |
| `02-rails.md` | Rails the way this app uses it: MVC, routes, controllers, Active Record, migrations, jobs (Solid Queue), Hotwire, credentials, environments, RSpec. |
| `03-kit.md` | Kit's API as we found it: OAuth, tokens, webhooks and signatures, rate limits, and every surprise, with links to the real fixtures. |
| `04-our-app.md` | What Days Since does and how the parts fit: the manifest, checks, incidents, the page and the agent loop. Includes one diagram per flow. |
| `05-aeom.md` | How the app was planned and built with AEOM: the artifacts in `.aeom/`, the gates, and why each decision was made. |
| `code/` | **A walkthrough of every file in `src/`, line by line**, one Markdown file per folder (for example `code/app-models.md`). |
| `glossary.md` | Every term, from "block" to "HMAC", in one line each. |

## Rules for whoever changes the code (agents included)

1. **Every commit that adds or changes a file under `src/` updates the book in the same commit.**
2. Each code file has its own section in `book/code/*.md`, headed exactly `### src/<path>`, followed on the next line by `<!-- sha: <first 12 hex of the file's SHA-256> -->`.
3. **Files we wrote:** explain every line or every small group of lines. Say what it does, why it's there, and what the Ruby or Rails feature is called, then link to the chapter that teaches it. Quote the code in a fenced block, then explain it.
4. **Files Rails generated and we haven't touched:** a short paragraph is enough. Say what the file is for, and whether we'll ever need to edit it.
   The JSON files in `src/config/contracts/` are the one exception: `script/contracts.py write` copies them from the contracts in `.aeom/contracts/`, so the book explains them once, in `04-our-app.md`, and `book_check.py` skips them.
5. When something surprised us, such as Kit behaving differently from its docs or a Rails gotcha, add it to `03-kit.md` or `02-rails.md` with the evidence.
6. `python script/book_check.py` must pass. It fails when a file under `src/` has no section, or when a section's sha no longer matches the file, meaning the explanation is stale. It is part of the build's fast checks.
