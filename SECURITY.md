# Security

## Access levels

| | Restricted | Quick |
|---|---|---|
| Read-only enforced by | **The server** | **The app only** |
| Key can | run one fixed report; tunnel to listed loopback ports | everything the account can |
| Secrets leaving the server | only the fields the report script selects | whatever Docker returns; the app discards most |
| Production use | intended default | not recommended |

Restricted access limits the SSH key, not the services behind a tunnel. Sonarr, Radarr, Prowlarr and InfiniDysk API keys grant full control, so a listed port plus such a key is **not** server-enforced read-only.

The report includes container names, image references and Compose project and service names. Do not put secrets in those.

## What the app enforces

- Host keys are approved once and pinned; a changed key blocks the connection.
- Signing in as `root` is refused (by user name only; a UID 0 alias is not detected).
- The SSH key is made in the Secure Enclave where available.
- No listening ports are opened on the device.
- Shared diagnostics pass through a redactor. It is pattern based and can miss secrets.

## Not yet built

App lock (Face ID), caches (none exist yet), per-server request limits, SSH keepalives, in-app acknowledgements.

## Reporting

The repository is private. Before public release, add a private reporting channel here.
