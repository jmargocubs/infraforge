# Milestone 1: connection proof of concept

**2026-12-04. Status: the code is built and tested on the Mac and against a Linux container. Nothing has run on an iPhone yet.** No production system was contacted. Nothing was published.

## Status words

- **Tested:** an automated check ran and passed.
- **Implemented, not run:** code exists and compiles, but has never executed.
- **Proposed:** not written.
- **Unverified:** unknown.

## Results

| Area | Status | Evidence or gap |
|---|---|---|
| Public-key SSH sign-in | Tested | Against macOS OpenSSH 10.3 and Alpine OpenSSH |
| Secure Enclave key for SSH | Tested **on the Mac only** | The test run reported `secureEnclave` as the backing |
| Host key approval and pinning | Tested | Fingerprint equals `ssh-keygen -lf` |
| Changed host key rejected | Tested | Blocked before the command ran |
| Wrong client key, `root` user | Tested | Both refused |
| RSA-only host key, ChaCha-only server | Tested | Clear "no compatible algorithm" error. These servers **cannot** be used |
| HTTP through an SSH tunnel | Tested | Success, 404, closed port, header injection refused; no local port opened |
| Command timeout | Tested | Fails at the limit; next request works |
| Cancelling a running command | Tested | Returns within 1 s; connection kept |
| Cancelling while still connecting | Implemented, not run | |
| Connect timeout, closed port | Tested | |
| Recovery after server restart | Tested | |
| Recovery after a silent network stall | Tested | Simulated with a relay that stops forwarding |
| Docker, Quick access | Tested | `docker system dial-stdio`, API 1.56 negotiated; app drops command, env, mounts and other labels |
| Docker and host facts, Restricted access | Tested | Planted secrets in env, label and command did not leave the server |
| Restricted key abuse | Tested | See below |
| Keychain storage | **Implemented, not run** | Package tests use an in-memory store |
| Signing and re-signing | **Unverified** | Needs your iPhone |
| Probe app | **Built, never launched** | Unsigned arm64 IPA, iOS 26.0+, iPhone and iPad |
| Redaction | Tested for listed patterns | Pattern based; can miss things |
| App-switcher privacy cover | Implemented, not run | Does not affect screenshots you take |

### Counts

- `just test`: 20 tests pass, three consecutive runs; the 5 Linux tests are skipped there.
- `just test-linux`: 5 tests and 14 shell checks pass.

### Restricted key attacks (ordinary OpenSSH client holding the key)

Refused: other commands, interactive shell, SFTP, reverse forwarding, unlisted ports, forwarding the Docker socket, editing its own restrictions, extra arguments to the sudo rule, direct `docker`. Each forwarding and sudo refusal has a control proving the same route works when allowed.

## What changed from the proposal

- **No Docker filtering proxy.** A server-side report script is used instead, because a proxy cannot strip secrets from allowed responses.
- **`swift-nio-transport-services` added** (Apple) so iOS uses Apple's network stack.

## Problems found and fixed during testing

1. A server going away mid-session was reported as "Unexpected SSH response". It now reports unreachable or disconnected.
2. The test suite hung: Foundation's `waitUntilExit` missed a child exiting. This was in the test harness only.
3. The first attack checks could pass on a broken connection. Adding controls exposed leftover `ssh` processes holding ports, and one wrong expectation.
4. The test server did not survive a restart.

## Limitations

- Linux testing used **Alpine on ARM64 only**. Ubuntu, Debian and AMD64 are untested, including the installer.
- No RSA keys. No jump hosts. Tailscale SSH untested.
- No keepalives: a dead connection is noticed when the next request times out.
- No per-server request limit; concurrent use of one connection is not specifically tested.
- Requests are retried once after a dropped connection. Any future write action must not use this path.
- Container logs are readable only in Quick access, and the probe does not show them. Restricted logs are proposed for Milestone 2.
- Restricted access does not make a tunnelled service read-only. Arr and InfiniDysk keys grant full control.
- The Linux tests mount the Mac's Docker socket into a temporary container and count all local containers; names are not printed.
- iOS 26 minimum is compatible with the iPhone seen from this Mac (iOS 27.3). **Your iPad's version is unknown.**

## License and distribution

All linked packages are Apache-2.0 (with MIT and BSD parts inside `swift-nio`), compatible with MPL-2.0. See `THIRD_PARTY_NOTICES.md`. BoringSSL symbols were not found in the iOS binary. Open before distribution: in-app acknowledgements and source link, encryption export declaration.

## Remaining blockers

1. Install the probe on your iPhone and run [DEVICE_TEST.md](DEVICE_TEST.md). This is the only way to settle Keychain, signing, Secure Enclave on iOS, Local Network permission and network switching.
2. Your approval to open the temporary test port on your own network for that session.
3. Before any production connection: items above, plus a Debian or Ubuntu run of the installer matching your server, your review of `server-setup/`, and separate approval.

## Environment notes

- The Mac had 8–10 GiB free disk. This will become a constraint.
- No signing identity exists on this Mac, so device builds are unsigned.
- No GitHub Actions workflow was added (macOS minutes on a private repository cost money).
