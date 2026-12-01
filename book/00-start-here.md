# 00. Start here

You know TypeScript, Python and Java. You do not know Ruby or Rails yet. This page tells you what to read, in what order, and gives you one exercise that ties it all together.

## The reading path

Do not read the book front to back in one sitting. Use this order.

1. **[01-ruby](01-ruby.md)** (about 1 hour, with the examples run). Every `# try it` block can be pasted and run. Skim the sections you already feel sure about, but do read "nil and truthiness", "Blocks, procs and lambdas" and "Threads, Mutex and Queue". Those are where the app surprises a Java or TypeScript reader most.
2. **[02-rails](02-rails.md)**. Read "how Rails starts", "routes", "controllers" and "autoloading and where code goes" first. Come back to the rest when a line in `book/code/` points at it.
3. **[03-kit](03-kit.md)**. What Kit does for us. Read it before `04`, because the app is built around Kit's behaviour and its surprises.
4. **[04-our-app](04-our-app.md)**. How the parts fit, with one diagram per flow. After this you can find any file.
5. **`code/`**. Line by line, one file per folder. Use it as a reference, not a story.
6. **[05-aeom](05-aeom.md)**. Why the repo has a `.aeom/` folder, and how the plan became this code. Read it when you wonder why something is so strict.
7. **[glossary](glossary.md)**. Keep it open in a tab. Any word you do not know is probably there.

If you only have 30 minutes: the top of 04 ("Where we are" and "The layers"), then the surprises list at the end of 03.

## How to use the line-by-line files

`book/code/` has one Markdown file per folder of `src/`:

| File | Covers |
|---|---|
| `app-controllers.md` | `src/app/controllers/` |
| `app-lib.md` | `src/app/lib/` (the Kit client, OAuth, contracts) |
| `app-other.md` | models, services, jobs, helpers |
| `app-views.md` | the pages (`.erb`) |
| `config.md`, `db.md`, `lib.md`, `bin.md`, `public.md`, `src-root.md` | config, database, rake tasks, scripts, static files, root files |
| `spec.md` | the tests |

Each file has a section headed `### src/<path>`. It quotes the code, then explains it. To read a file, open its section, read the quoted code, then the explanation. When the explanation links to a chapter, follow it once, then come back.

A good habit: open the real file next to the section. The sections contain a hash, and `python script/book_check.py` fails if the code changes and the section does not, so the book cannot silently go stale.

## Run the app and the specs

Ruby runs only inside Docker, through a script called `rd`. From the project root, in Git Bash:

```bash
bash rd ruby -v                         # prints the Ruby version, proves Docker works
bash rd bin/rails runner 'puts Rails.version'
bash rd bundle exec rspec --tag ~live   # all the specs, skipping the live ones
bash rd bundle exec rspec spec/lib/webhooks/signature_spec.rb   # one file
bash rd bin/rubocop                     # style check
bash script/init.sh                     # start the dev server on http://localhost:3000
```

`rd` mounts `src/` into a `ruby:3.4` container, loads `.env`, and runs your command. Anything you type after `bash rd` is run inside. The `live` tag marks specs that call the real Kit API, so skip them unless you mean it.

Two things never to run casually: `LIVE_REFRESH_OK=1 bash script/live_checks.sh refresh` and `bin/rails kit:connect_from_env`. They spend the real Kit refresh token. See [04-our-app](04-our-app.md#rake-tasks-and-the-live-check).

## Exercise: trace one request end to end

Goal: follow one Kit webhook from the network to the database. It touches routing, a controller, a service, a model, a job and a spec. You will not run anything real. You will read.

Open these files in order. For each, find the line named in the step.

1. **`src/config/routes.rb`**: find the line that sends `POST /webhooks/kit` to a controller. What is the controller and action called?
2. **`src/app/controllers/webhooks_controller.rb`**: find where the controller reads the raw body. Why is it not using `params`? (Answer: [03-kit](03-kit.md#deliveries-the-calls-to-us) and DIS-days-since-002.)
3. **`src/app/services/webhooks/signature.rb`**: follow the five steps in order. Which check comes before the hash is computed, and why? Which call compares in constant time?
4. **`src/app/services/webhooks/ingest.rb`**: find where an event id is stored. What happens the second time the same id arrives?
5. **`src/app/models/webhook_event.rb`** and **`src/db/schema.rb`**: find the unique index. It is what makes the dedupe true even when two requests race.
6. **`src/app/jobs/process_delivery_job.rb`**: find where the job dispatches by event type. Which handler calls Kit and queues a tag job? (`Milestones::Detector`, see chapter 04.)
7. **`src/spec/requests/webhooks_signature_spec.rb`**: find the example for a "stale" timestamp (301 seconds old). What status does it expect?

Then run it for real:

```bash
bash rd bundle exec rspec spec/lib/webhooks spec/requests/webhooks_signature_spec.rb
```

If any step sends you somewhere you cannot read, go to the section for that file in `book/code/`. When you can answer all seven questions without looking, you understand the shape of every other request in the app.

A second exercise, shorter: trace "the owner connects Kit". Start at `/auth/kit` in `routes.rb` and follow [04-our-app](04-our-app.md#flow-1-the-owner-connects-once). The files are `Auth::KitController`, `Kit::OAuth`, `Kit::TokenManager` and `KitConnection`.

## When you are stuck

- A word you do not know: [glossary](glossary.md).
- A Ruby symbol or syntax you cannot read: search 01-ruby for it, or run it in `bash rd ruby -e '...'`.
- "Why is it done this way?": look for a surprise entry in [02-rails](02-rails.md) or [03-kit](03-kit.md), then the Discoveries in [05-aeom](05-aeom.md#discoveries-the-rule-that-kept-us-honest).
- "Is this fact true?": every Kit claim has an evidence tag and a fixture name. Open the fixture.
