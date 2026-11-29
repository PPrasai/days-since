# Files at the top of src/

Build and tooling files that sit next to the app: the Gemfile, the Dockerfile and a few dotfiles.

### src/.dockerignore
<!-- sha: 935f2847e8aa -->

Tells Docker which files to leave out of the build context, so secrets, logs and databases never get copied into the image. Rails generated it. We removed the old Kamal lines. Every group of lines below is one rule set.

```
# See https://docs.docker.com/engine/reference/builder/#dockerignore-file for more about ignoring files.

# Ignore git directory.
/.git/
/.gitignore
```

Never copy the git folder.

```
# Ignore bundler config.
/.bundle
```

Skip local Bundler settings.

```
# Ignore all environment files.
/.env*
```

Skip every `.env` file. This is the line that keeps secrets out of the image.

```
# Ignore all default key files.
/config/master.key
/config/credentials/*.key
```

Skip Rails master keys, in case one exists.

```
# Ignore all logfiles and tempfiles.
/log/*
/tmp/*
!/log/.keep
!/tmp/.keep
```

Skip logs and temp files, but keep the folders with their `.keep` placeholder.

```
# Ignore pidfiles, but keep the directory.
/tmp/pids/*
!/tmp/pids/.keep
```

Skip pid files, such as a stale `server.pid`.

```
# Ignore storage (uploaded files in development and any SQLite databases).
/storage/*
!/storage/.keep
/tmp/storage/*
!/tmp/storage/.keep
```

Skip the SQLite files. Production data lives in a Docker volume, never in the image.

```
# Ignore assets.
/node_modules/
/app/assets/builds/*
!/app/assets/builds/.keep
/public/assets
```

Skip compiled assets. The image builds its own.

```
# Ignore CI service files.
/.github

# Ignore development files
/.devcontainer

# Ignore Docker-related files
/.dockerignore
/Dockerfile*
```

Skip `.github/`, devcontainer files, and the Dockerfile itself.

### src/.github/dependabot.yml
<!-- sha: 4a6698dbb7e8 -->

Rails generated this Dependabot setup. It does nothing here: GitHub only reads `.github/` at the top of the repository, and this copy sits inside `src/`. We do not edit it.

### src/.github/workflows/ci.yml
<!-- sha: e670aecbb7d6 -->

Rails' default CI workflow. It does nothing here for the same reason: GitHub only reads workflows from the repository's top-level `.github/workflows/`. The real CI is `/.github/workflows/ci.yml`, which runs rspec, rubocop, brakeman, the book check and the contracts check. We do not edit this copy.

### src/.rspec
<!-- sha: 59cb44b82275 -->

RSpec reads this file for default command line options. It has one line, `--require spec_helper`, so every spec loads the basic RSpec settings. Each spec file asks for `rails_helper` itself when it needs Rails.

### src/.rubocop.yml
<!-- sha: 474497601d8f -->

RuboCop is the Ruby style checker. This file tells it to use Rails' own "omakase" (chef's choice) style and nothing else. `bin/rubocop` runs it, and CI runs it. We have not changed the rules.

### src/.ruby-version
<!-- sha: 2b4c1c4c2fc5 -->

One line: the Ruby version this app needs, `ruby-3.4.13`. Tools like the Dockerfile and GitHub's Ruby setup step read it. Change it only when we upgrade Ruby.

### src/Dockerfile
<!-- sha: faeae0a0ea7c -->

Recipe for the production image. It has three stages: `base` (shared), `build` (compiles things, then is thrown away) and the final stage (what actually runs). Rails generated it. We changed the header comments, set `BUNDLE_WITHOUT` to `development:test`, and added the optional certificate step.

```
# syntax=docker/dockerfile:1
# check=error=true

# This Dockerfile is for production, not development (development runs through ./rd and script/init.sh).
# Build and run it by hand:
#   docker build -t days-since ./src
#   docker run --rm -p 8080:80 -e SECRET_KEY_BASE=dummy -e SOLID_QUEUE_IN_PUMA=1 days-since
# Thruster listens on port 80 and forwards to Puma. deploy/compose.yaml publishes it on 127.0.0.1:8003.

# For a containerized dev environment, see Dev Containers: https://guides.rubyonrails.org/getting_started_with_devcontainer.html
```

The first two lines switch on the current Dockerfile syntax and make Docker treat warnings as errors. The comment block that follows (ours) shows how to build and run by hand and says Thruster is on port 80.

```
# Make sure RUBY_VERSION matches the Ruby version in .ruby-version
ARG RUBY_VERSION=3.4.13
FROM docker.io/library/ruby:$RUBY_VERSION-slim AS base
```

The Ruby version, as an argument, matching `.ruby-version`. `FROM` starts the `base` stage from the official slim Ruby image.

```
# Rails app lives here
WORKDIR /rails
```

`WORKDIR` sets the folder where the app lives inside the image: `/rails`.

```
# Install base packages
RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y curl libjemalloc2 sqlite3 && \
    ln -s /usr/lib/$(uname -m)-linux-gnu/libjemalloc.so.2 /usr/local/lib/libjemalloc.so && \
    rm -rf /var/lib/apt/lists /var/cache/apt/archives
```

Installs the few programs the running app needs: `curl` (the compose health check uses it), `libjemalloc2` (a memory allocator that uses less memory) and `sqlite3`. The `rm -rf` at the end removes the package lists to keep the image small.

```
# Set production environment variables and enable jemalloc for reduced memory usage and latency.
ENV RAILS_ENV="production" \
    BUNDLE_DEPLOYMENT="1" \
    BUNDLE_PATH="/usr/local/bundle" \
    BUNDLE_WITHOUT="development:test" \
    LD_PRELOAD="/usr/local/lib/libjemalloc.so"
```

Environment variables for every stage. `RAILS_ENV=production` runs the app in production mode. `BUNDLE_DEPLOYMENT=1` demands the exact versions in `Gemfile.lock`. `BUNDLE_WITHOUT="development:test"` leaves out the test and development gems, so rspec and webmock are not in the image. `LD_PRELOAD` turns on jemalloc.

```
# Throw-away build stage to reduce size of final image
FROM base AS build
```

Starts the `build` stage from `base`. Whatever is installed here (compilers) will not be in the final image.

```
# Install packages needed to build gems
RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y build-essential git libyaml-dev pkg-config && \
    rm -rf /var/lib/apt/lists /var/cache/apt/archives
```

Compilers and headers that some gems need to build native code.

```
# Install application gems
COPY vendor/* ./vendor/
COPY Gemfile Gemfile.lock ./
```

Copies only the Gemfile and lock file first. Docker caches each step, so the slow gem install is skipped unless the gems change.

```
# Optional build secret "extra_ca": one extra root certificate, for a network that inspects TLS (the owner's PC).
# CI and the VPS pass nothing, so this step is the plain `bundle install` there. Local build:
#   docker build --secret id=extra_ca,src=$HOME/.certs/norton-root.pem -t days-since ./src
RUN --mount=type=secret,id=extra_ca,required=false \
    if [ -f /run/secrets/extra_ca ]; then \
      cat /etc/ssl/certs/ca-certificates.crt /run/secrets/extra_ca > /tmp/ca-with-extra.pem; \
      export SSL_CERT_FILE=/tmp/ca-with-extra.pem; \
    fi && \
    bundle install && \
    rm -rf ~/.bundle/ "${BUNDLE_PATH}"/ruby/*/cache "${BUNDLE_PATH}"/ruby/*/bundler/gems/*/.git /tmp/ca-with-extra.pem && \
    # -j 1 disable parallel compilation to avoid a QEMU bug: https://github.com/rails/bootsnap/issues/495
    bundle exec bootsnap precompile -j 1 --gemfile
```

**Our addition.** The owner's PC has a security program that inspects HTTPS, so inside a build the certificate check for rubygems.org fails. If a build secret named `extra_ca` is given, this step joins that certificate to the normal ones and points `SSL_CERT_FILE` at the result, only for this step. CI and the server pass no secret, so there it is a plain `bundle install`. After installing, it cleans caches and precompiles gem code with Bootsnap.

```
# Copy application code
COPY . .
```

Now the whole app is copied in. This includes `deploy/compose.yaml`, which the deploy workflow places in `src/deploy/` first.

```
# Precompile bootsnap code for faster boot times.
# -j 1 disable parallel compilation to avoid a QEMU bug: https://github.com/rails/bootsnap/issues/495
RUN bundle exec bootsnap precompile -j 1 app/ lib/
```

Precompiles our own Ruby code for faster starts.

```
# Precompiling assets for production without requiring secret RAILS_MASTER_KEY
RUN SECRET_KEY_BASE_DUMMY=1 ./bin/rails assets:precompile
```

Builds the fingerprinted CSS and JS files. `SECRET_KEY_BASE_DUMMY=1` lets this run without a real secret.

```
# Final stage for app image
FROM base

# Run and own only the runtime files as a non-root user for security
RUN groupadd --system --gid 1000 rails && \
    useradd rails --uid 1000 --gid 1000 --create-home --shell /bin/bash
USER 1000:1000
```

The final stage starts again from `base`. It creates a user called `rails` (id 1000) and switches to it, so the app does not run as root.

```
# Copy built artifacts: gems, application
COPY --chown=rails:rails --from=build "${BUNDLE_PATH}" "${BUNDLE_PATH}"
COPY --chown=rails:rails --from=build /rails /rails
```

Copies the installed gems and the app from the `build` stage, owned by `rails`.

```
# Entrypoint prepares the database.
ENTRYPOINT ["/rails/bin/docker-entrypoint"]
```

`ENTRYPOINT` is the script that runs first. `bin/docker-entrypoint` prepares the database, then runs the command.

```
# Start server via Thruster by default, this can be overwritten at runtime
EXPOSE 80
CMD ["./bin/thrust", "./bin/rails", "server"]
```

`EXPOSE 80` documents the port. `CMD` is the default command: Thruster, which starts `bin/rails server` (Puma). The compose file publishes container port 80 on `127.0.0.1:8003`.

### src/Gemfile
<!-- sha: f988c1536696 -->

The list of gems (Ruby libraries) the app needs. Bundler reads it, picks versions that work together, and records them in `Gemfile.lock`. This file was generated by Rails and we changed three things: we removed `kamal`, we added `json_schemer`, and we kept `faraday` with a comment. See [gems and Bundler](../01-ruby.md#gems-and-bundler).

```
source "https://rubygems.org"
```

Where gems come from. `source` is a Bundler method; this line says rubygems.org.

```
# Bundle edge Rails instead: gem "rails", github: "rails/rails", branch: "main"
gem "rails", "~> 8.1.4", ">= 8.1.4.1"
```

Rails itself. `~> 8.1.4` means "8.1.4 or a later 8.1 patch, never 8.2". The second part, `>= 8.1.4.1`, demands the security patch.

```
# The modern asset pipeline for Rails [https://github.com/rails/propshaft]
gem "propshaft"
```

Propshaft serves our CSS and JavaScript files. It adds a fingerprint to each file name (like `application-9db6a9d4.css`) so browsers cache them safely. The `#` lines above each gem are comments from Rails.

```
# Use sqlite3 as the database for Active Record
gem "sqlite3", ">= 2.1"
```

The SQLite driver. SQLite keeps a whole database in one file, which suits a small app on one server.

```
# Use the Puma web server [https://github.com/puma/puma]
gem "puma", ">= 5.0"
```

Puma, the web server. It also hosts Solid Queue in our setup.

```
# Use JavaScript with ESM import maps [https://github.com/rails/importmap-rails]
gem "importmap-rails"
```

Lets the browser load JavaScript modules straight from our server, with no Node.js or bundler. `config/importmap.rb` is its settings file.

```
# Hotwire's SPA-like page accelerator [https://turbo.hotwired.dev]
gem "turbo-rails"
```

Turbo makes links and forms feel instant by swapping page parts instead of reloading. Part of Hotwire.

```
# Hotwire's modest JavaScript framework [https://stimulus.hotwired.dev]
gem "stimulus-rails"
```

Stimulus is a small framework for adding behaviour to HTML. Also part of Hotwire.

```
# Use Active Model has_secure_password [https://guides.rubyonrails.org/active_model_basics.html#securepassword]
# gem "bcrypt", "~> 3.1.7"
```

A commented-out gem for password hashing. We use HTTP basic auth for `/admin` instead (AS section 6), so it stays off.

```
# Windows does not include zoneinfo files, so bundle the tzinfo-data gem
gem "tzinfo-data", platforms: %i[ windows jruby ]
```

Windows has no time zone database, so this gem supplies one. `platforms:` limits it to Windows and JRuby. It is `%i[ windows jruby ]`, a list of symbols. See [symbols](../01-ruby.md#symbols-and-hashes).

```
# Use the database-backed adapters for Rails.cache, Active Job, and Action Cable
gem "solid_cache"
gem "solid_queue"
gem "solid_cable"
```

Three gems that store the cache, the job queue and websocket messages in the SQLite database, so we need no Redis. `solid_queue` is the one we use now.

```
# Reduces boot times through caching; required in config/boot.rb
gem "bootsnap", require: false
```

Makes the app boot faster by caching slow work. `require: false` means Bundler installs it but does not load it; `config/boot.rb` loads it.

```
# Add HTTP asset caching/compression and X-Sendfile acceleration to Puma [https://github.com/basecamp/thruster/]
gem "thruster", require: false
```

The small proxy in front of Puma in the production image. `bin/thrust` starts it.

```
group :development, :test do
  # See https://guides.rubyonrails.org/debugging_rails_applications.html#debugging-with-the-debug-gem
  gem "debug", platforms: %i[ mri windows ], require: "debug/prelude"

  # Audits gems for known security defects (use config/bundler-audit.yml to ignore issues)
  gem "bundler-audit", require: false

  # Static analysis for security vulnerabilities [https://brakemanscanner.org/]
  gem "brakeman", require: false

  # Omakase Ruby styling [https://github.com/rails/rubocop-rails-omakase/]
  gem "rubocop-rails-omakase", require: false
end
```

A `group` block: the gems inside are installed only for development and test. The production image sets `BUNDLE_WITHOUT="development:test"`, so none of these reach it. Inside: `debug` (a debugger), `bundler-audit` and `brakeman` (security scanners) and `rubocop-rails-omakase` (the style checker).

```
group :development do
  # Use console on exceptions pages [https://github.com/rails/web-console]
  gem "web-console"
end
```

Only in development: `web-console`, the in-page Ruby console shown on error pages.

```
# HTTP client for every call to Kit (only app/lib/kit/ may use it)
gem "faraday", "~> 2.12"
```

Faraday is the HTTP client. Only `app/lib/kit/` may use it (rule I-09). It was added before Slice 0. The version `~> 2.12` allows 2.x releases from 2.12 on.

```
# Checks Kit responses against the JSON Schemas in config/contracts/ at runtime
gem "json_schemer", "~> 2.4"
```

**New in Slice 0.** `json_schemer` checks a parsed JSON response against a JSON Schema at runtime. We need it because the rule is "parse, never cast": every Kit response must pass its schema before the app uses it (`Kit::ResponseShapes`). The schemas are in `config/contracts/`.

```
group :development, :test do
  gem "dotenv-rails"
  gem "rspec-rails", "~> 8.0"
end
```

A second `development, test` group. `dotenv-rails` reads a `.env` file into the environment in development, and `rspec-rails` is the test framework.

```
group :test do
  gem "webmock"
end
```

Only for tests: `webmock` blocks real network calls in specs and lets us stub Kit's answers.

### src/README.md
<!-- sha: cb08e48b7df3 -->

The README Rails generates. It is a blank template. The real explanation of the project is this book.

### src/Rakefile
<!-- sha: 895c6a69d01c -->

Rake is Ruby's task runner. This file loads Rails' built-in tasks, such as `db:prepare`. Our own task, `kit:ping`, is in `lib/tasks/kit.rake` and is picked up from there. We never edit this file.

### src/config.ru
<!-- sha: 1a5090e57cf9 -->

The file any Rack server reads to find the app. It loads the Rails environment and runs the app. We never edit it.

