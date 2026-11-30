# Deploying rails.pprasai.io

These are instructions and scripts only. Nothing here has been run against the VPS. Run each step yourself, in order.

## How it works

1. A push to `main` runs **ci** (`.github/workflows/ci.yml`): rspec, rubocop, brakeman, the book check and the contracts check.
2. If ci passes, **deploy** (`.github/workflows/deploy.yml`) builds the production image from `src/Dockerfile` and pushes it to GHCR as `ghcr.io/pprasai/days-since:<commit sha>`. It puts `deploy/compose.yaml` inside the image first, at `/rails/deploy/compose.yaml`.
3. deploy then connects to the VPS over SSH as `days-since-ci` and sends `deploy <sha>`. The VPS script:
   - pulls the image with the job's own GitHub token (sent over the SSH connection, never stored);
   - takes `compose.yaml` from the image;
   - starts the container in `/opt/pprasai/projects/days-since`;
   - waits for `http://127.0.0.1:8003/up`.

   If `/up` does not answer within 90 s, the script prints the app logs and **rolls back** to the previous commit.
4. The workflow smoke-tests `https://rails.pprasai.io/up`.

```
internet ─TLS─> host Caddy (rails.pprasai.io) ─> 127.0.0.1:8003
                 └─ Thruster (container port 80) ─> Puma (Rails + Solid Queue, one container)
                                                    └─ SQLite files in the volume days-since-storage
```

There is one container and no database server. Solid Queue runs inside Puma (`SOLID_QUEUE_IN_PUMA=1`), so the web and the jobs are the same process.

**Rolling back:** open an older successful `deploy` run and choose **Re-run jobs**. **Run workflow** redeploys the current `main`.

## One-time setup

- `PS>` lines run in PowerShell on your PC, from `D:\aeom projects\days-since`.
- `$` lines run on the VPS after `ssh pprasai`.

### 1. CI key (on your PC)

This key is separate from your admin and deploy keys, and it has **no passphrase**, because GitHub cannot type one.

```powershell
PS> ssh-keygen -t ed25519 -f $env:USERPROFILE\.ssh\ci@rails.pprasai.io -C "ci@rails.pprasai.io"
PS> ssh-keygen -y -f $env:USERPROFILE\.ssh\ci@rails.pprasai.io
# expect: a line starting "ssh-ed25519 ..." printed straight away
```

The private key (the file without `.pub`) goes only to GitHub, in step 5. Never copy it to the VPS.

### 2. CI user on the VPS

```powershell
PS> scp deploy\bootstrap-vps.sh deploy\deploy.sh pprasai:
PS> scp $env:USERPROFILE\.ssh\ci@rails.pprasai.io.pub pprasai:ci.pub
PS> ssh -t pprasai "sudo bash bootstrap-vps.sh ci.pub && rm bootstrap-vps.sh deploy.sh ci.pub"
# expect: "Done."
```

The script creates `days-since-ci`, which is not in the `sudo` or `docker` groups. Its key can only run a wrapper that accepts `deploy <40-character sha>`, and that wrapper runs `/usr/local/bin/days-since-deploy` as root, the single command its sudo rule allows. A leaked key can redeploy an existing commit of this repo, and nothing else. It is safe to run the script again.

Check it from a **new** window, keeping the old one open:

```powershell
PS> ssh -o IdentitiesOnly=yes -i $env:USERPROFILE\.ssh\ci@rails.pprasai.io days-since-ci@<VPS IP> deploy nope
# expect: usage: deploy <commit-sha>   (the key works and can do nothing else)
```

### 3. Secrets file

```bash
$ sudo install -m 600 -o root -g root /dev/null /opt/pprasai/projects/days-since/.env
$ sudo nano /opt/pprasai/projects/days-since/.env
```

Keep every value in single quotes, so Docker Compose does not read a `$` as a variable. Generate the random ones on the VPS and paste them in. Do not print them into a shared terminal log.

| Name | Where it comes from |
|---|---|
| `SECRET_KEY_BASE` | `openssl rand -hex 64` |
| `ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY`, `ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY`, `ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT` | `openssl rand -hex 32` for each (required from Slice 2: production refuses to boot without them) |
| `ADMIN_PASSWORD` | a long random password |
| `KIT_CLIENT_ID`, `KIT_CLIENT_SECRET` | the Kit app in the Kit developer settings |
| `KIT_REDIRECT_URI` | `https://rails.pprasai.io/auth/kit/callback` |
| `KIT_WEBHOOK_SECRET`, `KIT_WEBHOOK_ENDPOINT_ID` | the webhook endpoint from Slice 1 (the endpoint id is `6030`) |
| `CANARY_EMAIL_TEMPLATE` | a plus-address of your mailbox with a `{n}` slot (SPEC section 5.3) |

`compose.yaml` itself sets `RAILS_ENV`, `SOLID_QUEUE_IN_PUMA` and `PUBLIC_BASE_URL`. From Slice 2 the app does not start in production without `SECRET_KEY_BASE` and the three `ACTIVE_RECORD_ENCRYPTION_*` keys (the error names the blank one). Add `ADMIN_PASSWORD` and the `KIT_CLIENT_*` values before you connect to Kit. Never put `KIT_TEST_ACCESS_TOKEN`, `KIT_TEST_REFRESH_TOKEN` or `KIT_API_KEY` here: they are for local work only.

### 4. DNS and Caddy

At Hostinger, add an A record `rails` for `pprasai.io` pointing at the VPS IP, unless the wildcard record already covers it.

Add the block from `deploy/Caddyfile` to `D:\pprasai.io\deploy\Caddyfile` (this repo does not touch that file), then install it the same way as for PetCare:

```powershell
PS> scp D:\pprasai.io\deploy\Caddyfile pprasai:~/Caddyfile
```

```bash
$ sudo install -m 644 -o root -g root ~/Caddyfile /etc/caddy/Caddyfile && rm ~/Caddyfile
$ sudo -u caddy caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile
$ sudo systemctl reload caddy
```

Until the first deploy, the site answers 502. That is expected.

### 5. GitHub secrets and variables (on your PC)

```powershell
PS> gh secret set DEPLOY_SSH_KEY -R PPrasai/days-since --body (Get-Content $env:USERPROFILE\.ssh\ci@rails.pprasai.io -Raw)
PS> ssh-keyscan -t ed25519 <VPS IP> | gh secret set DEPLOY_KNOWN_HOSTS -R PPrasai/days-since
PS> gh variable set DEPLOY_HOST -R PPrasai/days-since --body "<VPS IP>"
PS> gh variable set DEPLOY_ENABLED -R PPrasai/days-since --body true
```

SSH is on port 22, so `DEPLOY_PORT` is not needed.

### 6. First deploy

The image is private on GHCR by default. The pull uses the job's own token, which can read this repo's packages, so no extra setting is needed.

Go to GitHub, Actions, `deploy`, **Run workflow**. When it is green, open https://rails.pprasai.io, or run `bash script/live_checks.sh site`, which checks production by default and prints the address. For a local app, set `PUBLIC_BASE_URL=http://localhost:3000`.

### Applying `.env` changes

Docker Compose does not notice edits to `.env`, so recreate the container on the current version:

```bash
$ sudo bash -c 'cd /opt/pprasai/projects/days-since && DAYS_SINCE_TAG=$(cat .deployed-tag) docker compose up -d --force-recreate'
```

## Checking it by hand

```bash
$ sudo docker compose -p days-since ps
$ sudo docker compose -p days-since logs --tail 100 app
$ sudo cat /opt/pprasai/projects/days-since/.deployed-tag
```

## Building the image on your PC

```powershell
PS> docker build -t days-since ./src
```

If your network inspects TLS (as the owner's PC does) and `bundle install` fails on the certificate, pass the extra root certificate as a build secret. It is used only for that one step:

```powershell
PS> docker build --secret id=extra_ca,src=$env:USERPROFILE\.certs\norton-root.pem -t days-since ./src
PS> docker run --rm -p 8080:80 -e SECRET_KEY_BASE=dummy -e SOLID_QUEUE_IN_PUMA=1 days-since
PS> curl.exe -fsS http://localhost:8080/up
```

## Notes

- **Backups:** the SQLite files live in the Docker volume `days-since-storage`. Nothing backs it up yet. Add it to the VPS backup before real data matters.
- **Why compose.yaml travels in the image:** the SSH wrapper accepts only `deploy <sha>`, so the VPS cannot fetch files from the repo. Baking the file into the image keeps compose and code in step.
