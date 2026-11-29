# bin/

Small scripts that start Rails tools. Rails generated all of them and we have not changed any.

### src/bin/brakeman
<!-- sha: 7825743df15f -->

Runs Brakeman, a scanner that looks for security mistakes in Rails code. CI runs `bin/brakeman --no-pager`.

### src/bin/bundler-audit
<!-- sha: 484ba9033e36 -->

Runs bundler-audit, which checks our gems against a list of known security problems.

### src/bin/ci
<!-- sha: ee240fa535e8 -->

Runs the steps in `config/ci.rb` one after another. It is Rails' own local CI runner. We use the GitHub workflow and our `build_gate` instead.

### src/bin/dev
<!-- sha: bdf0071bfce9 -->

Starts the Rails server. It is the command to run when you want the app by hand. In this project, `script/init.sh` starts the server inside Docker instead.

### src/bin/docker-entrypoint
<!-- sha: e6f4e69ab211 -->

The first command the production container runs. When the container is about to start the Rails server, it runs `db:prepare` first, so the SQLite files exist and are up to date. Then it runs the real command with `exec`.

### src/bin/importmap
<!-- sha: aaaf65c0637a -->

The command line tool for importmap-rails, used to pin or audit JavaScript packages. We have no packages to pin yet.

### src/bin/jobs
<!-- sha: 7b51c14b8871 -->

Starts Solid Queue on its own, outside Puma. We run Solid Queue inside Puma, so we do not use this.

### src/bin/rails
<!-- sha: 0862d7bc09d5 -->

The `rails` command. Every `bin/rails ...` call goes through this file.

### src/bin/rake
<!-- sha: 5943c3811dc3 -->

The `rake` command, with Rails loaded.

### src/bin/rubocop
<!-- sha: 62c9fd756813 -->

Runs RuboCop with the same settings every time.

### src/bin/setup
<!-- sha: 0f5b139524ce -->

Sets up a fresh checkout: installs gems, prepares the database and starts the server. We use `script/init.sh` and Docker instead, so we do not run it.

### src/bin/thrust
<!-- sha: ed1176b4df35 -->

Starts Thruster, a small proxy that sits in front of Puma in the production image. It listens on port 80, caches and compresses, and forwards to Rails. The Dockerfile's last line calls it.

