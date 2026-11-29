# 04. What Days Since does and how the parts fit

## What it is

A small real Kit app, watched by checks that run on their own, with a public page that counts the days since Kit surprised us. The page will show two signs, a row of checks, a timeline of every surprise, and this month's numbers. The full idea is in `PROJECT-INPUT.md`.

## Where we are: Slice 0, the walking skeleton

A walking skeleton is the thinnest path through every layer, run the way production will run it. Slice 0 has:

- a coming-soon page at `/` and a health check at `/up`;
- one real call to Kit (`bin/rails kit:ping`);
- the production image, the deploy files and the CI workflows;
- the test and check scripts the later slices will use.

It has no webhooks, no OAuth, no database tables of our own and no board yet. Those are Slices 1 to 5.

## The layers

```
browser -> Caddy (TLS) -> Thruster :80 -> Puma -> Rails
                                                  |- BoardController -> board/show.html.erb
                                                  '- Solid Queue (inside Puma, own SQLite file)

kit:ping -> Kit::Client -> Kit::Timing -> Faraday -> https://api.kit.com/v4/account
                |
                '- response checked by Kit::ResponseShapes against config/contracts/account_get.schema.json
```

One rule keeps this tidy: **only `app/lib/kit/` may talk to Kit.** No other file may name `api.kit.com`, Faraday or the `X-Kit-Api-Key` header. `spec/architecture/boundaries_spec.rb` fails the build if one does. The same spec fails if the words `anthropic` or `openai` appear anywhere in `src/`, because the app holds no LLM key.

## The flow of `kit:ping`

```
bin/rails kit:ping
  1. read KIT_TEST_ACCESS_TOKEN from the environment (stop with a message if empty)
  2. Kit::Client#account sends GET /v4/account with the Bearer header
  3. Kit::Timing logs one line: method, path, status, duration
  4. the client maps the status: 401, 422, 429, 5xx become typed errors
  5. a 2xx body must pass the ACCOUNT_GET schema, or Kit::ShapeDrift is raised
  6. print "HTTP <status>, account id <id>"   or   the error class, status and message
```

The token never appears in the output, in a log line or in an error message. Specs check all three.

## The contracts and their schemas

The frozen contracts in `.aeom/contracts/` hold the JSON Schemas that describe Kit's answers and our own. `python script/contracts.py write` copies each schema, byte for byte, into `src/config/contracts/`, and `python script/contracts.py check` fails if a copy drifts. Because those files are generated, `book_check.py` skips them and this chapter explains them once. The Ruby side loads the ones it needs in `Kit::ResponseShapes`. A schema is a lower bound: it lists the fields we read and allows the rest.

## The deploy path

Push to `main`, CI runs, the deploy workflow builds `ghcr.io/pprasai/days-since:<sha>` and asks the VPS to run it. The container listens on `127.0.0.1:8003` and the host Caddy forwards `rails.pprasai.io` to it. Nothing in this repo logs in to the VPS: the steps are written down in [deploy/README.md](../deploy/README.md) for the owner to run.

Some safety rules in that path:

- The workflow can read the repo and nothing else. Only the job that pushes the image may write packages. A manual run deploys only from `main`.
- `deploy.sh` reads `compose.yaml` out of the image and refuses it if it asks for `privileged`, `cap_add`, `pid:`, host networking or a host folder mount. The named volume is fine.
- From the moment the new compose file is in place, any failing command rolls back to the last good version, and the script waits for `/up` again to confirm that the old version is healthy.
- In production Rails assumes HTTPS (Caddy ends it), redirects plain HTTP, and answers only for `rails.pprasai.io`. `/up` is exempt from both rules, so the health check works over plain HTTP.

## Checks you can run

| What | Command |
|---|---|
| All specs | `bash rd bundle exec rspec` |
| Style | `bash rd bin/rubocop` |
| Security scan | `bash rd bin/brakeman --no-pager` |
| Book is current | `python script/book_check.py` |
| Schemas match contracts | `python script/contracts.py check` |
| Start the app | `bash script/init.sh`, then open http://localhost:3000 |
| Is production live | `bash script/live_checks.sh site` (checks https://rails.pprasai.io) |
| Is the local app up | `PUBLIC_BASE_URL=http://localhost:3000 bash script/live_checks.sh site` |
| One real Kit call | `bash rd bin/rails kit:ping` |

`script/live_checks.sh` defaults to production on purpose: a bare run can never pass against the dev server by accident. It prints the address it checked. It has four more subcommands (`refresh`, `round_trip`, `milestone`, `freshness`). They print "not built yet" and fail until their slice lands, so a green run of all of them means every check is real.
