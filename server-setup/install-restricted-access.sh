#!/bin/sh
# SPDX-License-Identifier: MPL-2.0
# Creates a locked-down "infraforge" account. Read this before running it with sudo.
#
#   sudo ./install-restricted-access.sh 'ecdsa-sha2-nistp256 AAAA... infraforge' [host:port ...]
#
# Each host:port is a loopback service the key may tunnel to (for example 127.0.0.1:8989).
# Remove with: sudo userdel -r infraforge; sudo rm /etc/sudoers.d/infraforge \
#   /usr/local/libexec/infraforge-report /usr/local/libexec/infraforge-containers
set -eu

[ "$(id -u)" = 0 ] || { echo "Run with sudo." >&2; exit 1; }
[ $# -ge 1 ] || { echo "Usage: $0 'public-key' [127.0.0.1:port ...]" >&2; exit 1; }
key=$1
shift
here=$(cd "$(dirname "$0")" && pwd)
user=infraforge
home=/var/lib/infraforge

newline='
'
case "$key" in
    *"$newline"*) echo "The public key must be a single line." >&2; exit 1 ;;
    "ecdsa-sha2-nistp256 "* | "ssh-ed25519 "*) ;;
    *) echo "Expected an ECDSA P-256 or Ed25519 public key." >&2; exit 1 ;;
esac

# With "restrict" alone nothing can be forwarded. permitlisten pins reverse forwarding to a
# privileged port the account cannot bind.
options='restrict,command="/usr/local/libexec/infraforge-report"'
if [ $# -gt 0 ]; then
    options="$options,port-forwarding,permitlisten=\"localhost:1\""
    for target in "$@"; do
        printf '%s\n' "$target" | grep -Eq '^(127\.0\.0\.1|localhost):[0-9]{1,5}$' ||
            { echo "Only loopback targets are allowed: $target" >&2; exit 1; }
        options="$options,permitopen=\"$target\""
    done
fi

if ! id "$user" >/dev/null 2>&1; then
    if command -v useradd >/dev/null 2>&1; then
        useradd --system --create-home --home-dir "$home" --shell /bin/sh "$user"
    else
        adduser -S -D -h "$home" -s /bin/sh "$user"
    fi
fi
# No usable password, but not "locked": sshd without PAM refuses locked accounts outright.
echo "$user:*" | chpasswd -e >/dev/null 2>&1

install -d -m 755 /usr/local/libexec
install -o root -g root -m 755 "$here/infraforge-report" /usr/local/libexec/infraforge-report
install -o root -g root -m 755 "$here/infraforge-containers" /usr/local/libexec/infraforge-containers

# Root owns the key file and its directories, so the account cannot loosen its own limits.
install -d -o root -g root -m 755 "$home" "$home/.ssh"
printf '%s %s\n' "$options" "$key" >"$home/.ssh/authorized_keys"
chown root:root "$home/.ssh/authorized_keys"
chmod 644 "$home/.ssh/authorized_keys"

sudoers=$(mktemp)
echo "$user ALL=(root) NOPASSWD: /usr/local/libexec/infraforge-containers \"\"" >"$sudoers"
visudo -cf "$sudoers" >/dev/null
install -o root -g root -m 440 "$sudoers" /etc/sudoers.d/infraforge
rm -f "$sudoers"

echo "Installed. Account: $user"
