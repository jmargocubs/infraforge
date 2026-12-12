#!/bin/sh
# Builds the Linux test server, runs the Linux tests and attack checks, then removes
# only the two containers it created. Publishes on loopback only.
#
# Note: the test server mounts this Mac's Docker socket. Tests print counts, not names.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
cleanup() {
    docker rm -f if-test-sshd if-test-canary >/dev/null 2>&1 || true
    rm -f "$work/key.json" "$work/openssh" "$work/openssh.pub" "$work/known_hosts"
    rmdir "$work" 2>/dev/null || true
}
trap cleanup EXIT INT TERM

ssh-keygen -q -t ecdsa -b 256 -N '' -m PEM -f "$work/openssh"
# The same throwaway key in the form DeviceKey stores.
raw=$(openssl ec -in "$work/openssh" -text -noout 2>/dev/null |
    awk '/^priv:/{f=1;next} /^pub:/{f=0} f' | tr -d ' :\n')
raw=$(printf '%s' "$raw" | tail -c 64)
while [ ${#raw} -lt 64 ]; do raw="00$raw"; done
printf '{"backing":"software","data":"%s"}' "$(printf '%s' "$raw" | xxd -r -p | base64)" >"$work/key.json"

docker build -q -t infraforge-test-sshd -f testenv/linux-sshd/Dockerfile . >/dev/null
docker run -d --name if-test-canary --label com.docker.compose.project=if-test \
    --label secret=CANARY-label -e API_KEY=CANARY-env alpine:3.22 \
    sh -c 'sleep 900 # CANARY-command' >/dev/null
docker run -d --name if-test-sshd -p 127.0.0.1::22 -p 127.0.0.1::2200 \
    -v /var/run/docker.sock:/var/run/docker.sock \
    -e PUBLIC_KEY="$(cat "$work/openssh.pub")" infraforge-test-sshd >/dev/null
port=$(docker port if-test-sshd 22/tcp | head -1 | sed 's/.*://')
chacha=$(docker port if-test-sshd 2200/tcp | head -1 | sed 's/.*://')
sleep 2

# What a thief holding the restricted key could try with an ordinary OpenSSH client.
as_thief() {
    ssh -i "$work/openssh" -p "$port" -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=5 \
        -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile="$work/known_hosts" "$@"
}
# Same, replacing the shell so that $! is ssh itself and killing it closes its ports.
exec_thief() {
    exec ssh -i "$work/openssh" -p "$port" -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=5 \
        -o ExitOnForwardFailure=yes \
        -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile="$work/known_hosts" "$@"
}
failures=0
check() { if [ "$1" = 0 ]; then echo "PASS  $2"; else echo "FAIL  $2"; failures=$((failures + 1)); fi; }

# Every refusal below has a control showing that the same route works when it should,
# so a broken connection cannot count as a pass.
out=$(as_thief infraforge@127.0.0.1 'id; cat /etc/passwd' 2>/dev/null || true)
case $out in '{"schema":1,'*) r=0 ;; *) r=1 ;; esac
check $r "arbitrary command is replaced by the report"
out=$(echo 'id' | as_thief -tt infraforge@127.0.0.1 2>&1 || true)
case $out in *uid=*) r=1 ;; *'PTY allocation request failed'*) r=0 ;; *) r=1 ;; esac
check $r "no interactive shell"
if echo 'ls /' | as_thief -s infraforge@127.0.0.1 sftp 2>/dev/null | grep -q '"schema"'; then r=0; else r=1; fi
check $r "sftp is replaced by the report"

# stays_up USER: does a reverse forward survive for three seconds?
stays_up() {
    (exec_thief -N -R 127.0.0.1:9999:127.0.0.1:22 "$1@127.0.0.1" 2>/dev/null) &
    pid=$!
    sleep 3
    if kill -0 $pid 2>/dev/null; then
        kill $pid
        wait $pid 2>/dev/null || true
        return 0
    fi
    return 1
}
if stays_up operator; then r=0; else r=1; fi
check $r "control: reverse forwarding works for an unrestricted account"
sleep 1
if stays_up infraforge; then r=1; else r=0; fi
check $r "reverse forwarding refused for the restricted key"

lport=$((20000 + $$ % 20000))
# reaches USER TARGET PATH: forward a local port and fetch PATH through it.
reaches() {
    lport=$((lport + 1))
    (exec_thief -N -L "$lport:$2" "$1@127.0.0.1" 2>/dev/null) &
    pid=$!
    sleep 2
    body=$(curl -s -m 3 "http://127.0.0.1:$lport$3" || true)
    kill $pid 2>/dev/null || true
    wait $pid 2>/dev/null || true
    case $body in [Oo][Kk]*) return 0 ;; *) return 1 ;; esac
}
if reaches infraforge 127.0.0.1:8989 /status.txt; then r=0; else r=1; fi
check $r "control: the listed port is reachable"
if reaches infraforge 127.0.0.1:7878 /status.txt; then r=1; else r=0; fi
check $r "an unlisted port is refused"
if reaches operator /var/run/docker.sock /_ping; then r=0; else r=1; fi
check $r "control: the docker socket can be forwarded by a docker-group account"
if reaches infraforge /var/run/docker.sock /_ping; then r=1; else r=0; fi
check $r "docker socket refused for the restricted key"

as_account() { docker exec if-test-sshd su infraforge -c "$1" >/dev/null 2>&1; }
if as_account true; then r=0; else r=1; fi
check $r "control: commands can be run as the account from the host"
if as_account 'echo x >>/var/lib/infraforge/.ssh/authorized_keys'; then r=1; else r=0; fi
check $r "account cannot edit its own key restrictions"
if as_account 'sudo -n /usr/local/libexec/infraforge-containers'; then r=0; else r=1; fi
check $r "control: the sudo rule runs the container script"
if as_account 'sudo -n /usr/local/libexec/infraforge-containers extra'; then r=1; else r=0; fi
check $r "sudo rule refuses arguments"
if as_account 'docker ps'; then r=1; else r=0; fi
check $r "account has no direct Docker access"

(cd Packages/InfraForgeKit &&
    IF_LINUX_PORT=$port IF_CHACHA_PORT=$chacha IF_KEY_FILE="$work/key.json" \
        swift test -j 2 --filter LinuxTests) || failures=$((failures + 1))

echo "failures: $failures"
[ "$failures" = 0 ]
