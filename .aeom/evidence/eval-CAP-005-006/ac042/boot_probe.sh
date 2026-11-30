#!/usr/bin/env bash
# Boots the real app (rails runner, development) with config/app_manifest.yml replaced by a read-only bind mount.
# Product files are not changed. Usage: boot_probe.sh <manifest file or "shipped">
P="/d/aeom projects/days-since"; cd "$P"
M=""; [ "$1" != "shipped" ] && M="-v $(cygpath -w "$1"):/app/config/app_manifest.yml:ro"
MSYS_NO_PATHCONV=1 docker run --rm -v "$(pwd -W)/src:/app" -v "$(pwd -W)/fixtures:/fixtures:ro" -v ds-bundle:/usr/local/bundle \
  -v "$HOME/.certs/norton-root.pem:/usr/local/share/ca-certificates/norton.crt:ro" \
  $M -e TEST_DATABASE=/tmp/test.sqlite3 --env-file .env -w /app ruby:3.4 \
  bash -c 'update-ca-certificates >/dev/null 2>&1; bin/rails runner "puts %(BOOTED: #{Canary::Manifest.checks.map(&:id).join(%(,))})" 2>&1 | grep -v "^\s*/usr/local/bundle" | head -25; echo "EXIT=${PIPESTATUS[0]}"'
