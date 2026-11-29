#!/usr/bin/env bash
# Run any Ruby/Rails command inside Docker, so Ruby isn't needed on Windows.
#   ./rd bin/rails g model Foo      ./rd bundle exec rspec      ./rd bin/dev  (serves https://localhost:3000)
cd "$(dirname "$0")"
TTY=""; [ -t 0 ] && TTY="-it"
MSYS_NO_PATHCONV=1 exec docker run --rm $TTY \
  -v "$(pwd -W 2>/dev/null || pwd)/src:/app" \
  -v ds-bundle:/usr/local/bundle \
  -v "$HOME/.certs/norton-root.pem:/usr/local/share/ca-certificates/norton.crt:ro" \
  --env-file .env -p 3000:3000 -w /app ruby:3.4 \
  bash -c 'update-ca-certificates >/dev/null 2>&1; export SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt; exec "$@"' _ "$@"
