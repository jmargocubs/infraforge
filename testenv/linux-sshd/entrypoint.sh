#!/bin/sh
# Sets up a restricted account (via the real installer) and a quick-access account.
set -eu
: "${PUBLIC_KEY:?}"

ssh-keygen -A >/dev/null
/opt/setup/install-restricted-access.sh "$PUBLIC_KEY" 127.0.0.1:8989

gid=$(stat -c %g /var/run/docker.sock)
group=$(getent group "$gid" | cut -d: -f1)
[ -n "$group" ] || { addgroup -g "$gid" dockersock; group=dockersock; }
id operator >/dev/null 2>&1 || adduser -D -s /bin/sh operator
echo 'operator:*' | chpasswd -e >/dev/null 2>&1
[ "$group" = root ] && chgrp docker /var/run/docker.sock 2>/dev/null && group=docker
id -nG operator | tr " " "\n" | grep -qx "$group" || addgroup operator "$group"
mkdir -p /home/operator/.ssh
echo "$PUBLIC_KEY" >/home/operator/.ssh/authorized_keys
chown -R operator /home/operator/.ssh

mkdir -p /srv/web
echo ok >/srv/web/status.txt
python3 -m http.server 8989 --bind 127.0.0.1 --directory /srv/web >/dev/null 2>&1 &
python3 -m http.server 7878 --bind 127.0.0.1 --directory /srv/web >/dev/null 2>&1 &

# AllowTcpForwarding is off by default on Alpine.
common="-o PasswordAuthentication=no -o KbdInteractiveAuthentication=no -o AllowTcpForwarding=yes"
/usr/sbin/sshd -o Port=2200 -o Ciphers=chacha20-poly1305@openssh.com $common
exec /usr/sbin/sshd -D -e -o Port=22 $common
