#!/bin/sh
# Starts the disposable Linux test server reachable from your phone.
# This OPENS A PORT on the address you give. Run it only when you intend to, then stop it:
#   scripts/device-test-server.sh <this-mac-lan-ip> '<phone public key>'
#   docker rm -f if-device-sshd
set -eu
cd "$(dirname "$0")/.."
[ $# -eq 2 ] || { echo "Usage: $0 <lan-ip> '<public key>'" >&2; exit 1; }
case $1 in 0.0.0.0 | '::') echo "Give one specific address." >&2; exit 1 ;; esac
docker build -q -t infraforge-test-sshd -f testenv/linux-sshd/Dockerfile . >/dev/null
docker run -d --name if-device-sshd -p "$1:2222:22" -v /var/run/docker.sock:/var/run/docker.sock \
    -e PUBLIC_KEY="$2" infraforge-test-sshd >/dev/null
sleep 2
echo "Listening on $1:2222. Accounts: infraforge (restricted), operator (quick)."
docker exec if-device-sshd ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub
docker exec if-device-sshd ssh-keygen -lf /etc/ssh/ssh_host_ecdsa_key.pub
