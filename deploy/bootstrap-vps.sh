#!/usr/bin/env bash
# One-time VPS setup for CI deploys. Run on the VPS as the admin user:
#   sudo bash bootstrap-vps.sh ci.pub
#
# Creates the user "days-since-ci". It is NOT in the docker or sudo groups. Its SSH key can only run
# a wrapper that validates "deploy <sha>" and then runs /usr/local/bin/days-since-deploy as root,
# the single command its sudo rule allows. The existing "deploy" user (site publishing) is untouched.
# Safe to re-run: it replaces the scripts and the authorized key.
set -euo pipefail

keyfile="${1:?pass the path of the days-since-ci public key file}"
pubkey="$(tr -d '\r' <"$keyfile" | head -1)"
[[ "$pubkey" == ssh-ed25519\ * ]] || { echo "expected an ssh-ed25519 public key" >&2; exit 1; }
here="$(cd "$(dirname "$0")" && pwd)"
user=days-since-ci

id "$user" >/dev/null 2>&1 || adduser --disabled-password --gecos "" "$user"

mkdir -p /opt/pprasai/projects
install -d -o root -g root -m 700 /opt/pprasai/projects/days-since
install -o root -g root -m 755 "$here/deploy.sh" /usr/local/bin/days-since-deploy

cat >/usr/local/bin/days-since-deploy-ssh <<'WRAP'
#!/usr/bin/env bash
# Forced command of the days-since-ci key: accept only "deploy <40-hex sha>".
set -euo pipefail
read -r verb tag extra <<<"${SSH_ORIGINAL_COMMAND:-}" || true
if [[ "${verb:-}" != deploy || ! "${tag:-}" =~ ^[0-9a-f]{40}$ || -n "${extra:-}" ]]; then
  echo "usage: deploy <commit-sha>" >&2
  exit 2
fi
exec sudo -n /usr/local/bin/days-since-deploy "$tag"
WRAP
chown root:root /usr/local/bin/days-since-deploy-ssh
chmod 755 /usr/local/bin/days-since-deploy-ssh

rule="$user ALL=(root) NOPASSWD: /usr/local/bin/days-since-deploy"
printf '%s\n' "$rule" >/etc/sudoers.d/days-since-ci.tmp
visudo -cf /etc/sudoers.d/days-since-ci.tmp >/dev/null
chmod 440 /etc/sudoers.d/days-since-ci.tmp
mv /etc/sudoers.d/days-since-ci.tmp /etc/sudoers.d/days-since-ci

# The key file and its folder belong to root, so the CI user cannot rewrite its own forced command.
install -d -o root -g root -m 755 "/home/$user/.ssh"
printf 'command="/usr/local/bin/days-since-deploy-ssh",no-pty,no-port-forwarding,no-agent-forwarding,no-X11-forwarding %s\n' \
  "$pubkey" >"/home/$user/.ssh/authorized_keys"
chown root:root "/home/$user/.ssh/authorized_keys"
chmod 644 "/home/$user/.ssh/authorized_keys"

# Let the user through sshd's AllowUsers list, if there is one. Only a line in the global part of the file
# (before any "Match" block) is changed, and only when the user is not on it yet.
conf=$(grep -lE '^\s*AllowUsers' /etc/ssh/sshd_config /etc/ssh/sshd_config.d/*.conf 2>/dev/null | head -1 || true)
if [[ -n "$conf" ]] && ! grep -qE "^\s*AllowUsers.*$user" "$conf"; then
  awk -v u="$user" '/^[[:space:]]*Match[[:space:]]/ { inmatch = 1 }
    !inmatch && !done && /^[[:space:]]*AllowUsers[[:space:]]/ { $0 = $0 " " u; done = 1 }
    { print }' "$conf" >"$conf.new"
  if cmp -s "$conf" "$conf.new"; then
    rm -f "$conf.new"
    echo "AllowUsers in $conf is inside a Match block; add $user by hand" >&2
  else
    cp "$conf" "$conf.bak" && mv "$conf.new" "$conf"
    sshd -t
    systemctl reload ssh 2>/dev/null || systemctl reload sshd
    echo "Added $user to AllowUsers in $conf"
  fi
fi

echo "Done. Next: create /opt/pprasai/projects/days-since/.env and log root in to ghcr.io (deploy/README.md steps 3 and 6)."
