# iPhone test steps (Milestone 1)

Nothing here touches a production server. The test server is a disposable container on the Mac.

1. Install `InfraForgeProbe-…-unsigned.ipa` with your usual signing tool.
2. Open it. Note the "This device's key" line (expected: Secure Enclave, created now). Tap **Copy public key** and send it to the Mac.
3. On the Mac, only when ready to open a port on your own network:
   `scripts/device-test-server.sh <mac LAN or Tailscale IP> '<public key>'`
   It mounts the Mac's Docker socket, so use a trusted network and remove it afterwards: `docker rm -f if-device-sshd`.
4. In the app: host = that IP, port `2222`, user `infraforge`, tunnel port `8989`.

| # | Action | Expected |
|---|---|---|
| 1 | Restricted report | "New server" with a fingerprint matching one the script printed |
| 2 | Trust this server, then Restricted report | Container count |
| 3 | Tunnel to service | HTTP 200 |
| 4 | Change user to `operator`, Docker (quick access) | Container count |
| 5 | As `operator`, Slow command | Times out after about 15 s |
| 6 | Slow command, then Cancel | Cancels at once; next check works |
| 7 | On the Mac: `docker restart if-device-sshd` | Next check reconnects; same host key, no trust prompt |
| 8 | Remove the container and run the script again (new host key) | "Identity changed. Connection blocked." |
| 9 | Airplane mode, check, restore | Clear failure, then recovery |
| 10 | Switch Wi-Fi to cellular with Tailscale | Recovers on the next check |
| 11 | Background the app for 10 minutes, then check | Recovers |
| 12 | Force quit and reopen | Key "loaded from an earlier launch"; no trust prompt |
| 13 | **Re-sign and reinstall over the top** | Record what the key line says |
| 14 | Delete the app, reinstall | Record whether the key survived |
| 15 | First launch on iOS | Allow Local Network access; also try denying it |

Send back **Share redacted results**, after reading it through.
