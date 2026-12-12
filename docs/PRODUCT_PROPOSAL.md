# InfraForge: product proposal

*Your entire infrastructure. One app.*

**Revised 2026-12-04 after owner approval of Milestone 0.** The original proposal and research are preserved unchanged in [research/milestone-0](research/milestone-0/). Results of the connection test are in [MILESTONE_1_REPORT.md](MILESTONE_1_REPORT.md).

## Summary

InfraForge is a free, open-source, native iPhone and iPad app for monitoring, and later managing, a homelab. It connects straight to your servers over SSH and to services over their own APIs. It is not a web dashboard, a WebView wrapper, a media automation engine or a replacement for anything it connects to.

The long-term goal: open it at any time and understand virtually everything happening across your infrastructure.

## Approved decisions

| Topic | Decision |
|---|---|
| Name | InfraForge. `awslabs/InfraForge` exists on GitHub; no App Store title match found. Trademark check still needed before public release |
| Price and privacy | Free and open source. No subscriptions, paid integrations, server limits, mandatory cloud accounts, advertising or default telemetry |
| Stack | Swift 6, SwiftUI, iOS 26+ |
| License | MPL-2.0, approved in principle (see section 14 for verification status) |
| Companion service | None required now. An optional lightweight one stays possible if monitoring, history or notifications justify it |
| Existing monitoring | Integrate it rather than rebuild it |
| Expansion gates | Real-device acceptance, reliability, maintenance cost and demonstrated usefulness. No fixed waiting period |
| Safety | Read-only first; production access needs separate approval |
| Experience with competitors | Some were decent, but none was cohesive or useful enough to keep using, and many required payment. No more specific complaints are claimed |

## 1. Product specification

**Purpose:** answer "is everything all right, and if not, what's wrong?" in under five seconds, then let you follow the problem to its cause.

**Who it's for:** you first, then people running a few Linux servers with Docker and self-hosted media.

**Every screen follows these rules:**

- Every value shows how current it is. The states are **live**, **cached**, **stale**, **unavailable** and **unsupported**.
- Missing data is never shown as zero or as healthy. A dash always has a reason behind it.
- Problems come first. Healthy things take little space.
- The app never claims more than its source proves. For example, it won't tell you which Usenet provider to cancel.
- Each service is optional. With only one server added, the app must still feel complete.

**Cross-service diagnostics is a major differentiator.** Every explanation is labelled either **confirmed** (a source states the link) or **possible** (things happened together). InfraForge never invents causality.

**Not planned:** replacing connected apps; a general SSH terminal; playing media; a hosted backend of ours; Android.

## 2. Competitive differentiation

I have not used any of these apps. Facts marked † were checked today; the rest come from the saved [opportunity report](research/milestone-0/OPEN_SOURCE_PRODUCT_OPPORTUNITY_REPORT.md).

| App | What it does well | Why there is still room |
|---|---|---|
| Quartermaster | Very broad, native, connects directly | Closed source; paid to unlock everything |
| Helmarr | Polished media management | Closed source; paid |
| ServerBox† | Free, active, 9,140 stars, strong SSH and Docker tools | Built in Flutter, so not native; no media awareness; AGPL |
| ServerCat | Polished server monitoring | Closed source; paid features |
| Ruddarr† | Free, native, MIT, active | Deliberately limited to Sonarr and Radarr; push costs money |
| Harbour† | Open-source native Docker client | Requires Portainer; its App Store build is paid |
| Termix† | Very broad, Apache-2.0, 16,185 stars | Needs its own server |
| nzb360 | The most complete media controller | Android only; paid |
| LunaSea | Widely liked media controller | Discontinued in 2025 |
| Homelab Dashboard† | Native, Apache-2.0, 34 services | Development ended; last code update June 2026 |

**What we can offer that this list doesn't combine:** free, open source, native, no backend, and able to relate symptoms across layers. For example: *Sonarr imports are blocked (confirmed by Sonarr). Possibly related: the InfiniDysk mount is down, and its container restarted 12 minutes ago.*

**Corrections to the saved report.** I kept it exactly as written, but three points no longer hold:

- It missed Homelab Dashboard, which was a free, native, broad, open-source client.
- It described an official Portainer app called "Krill" as announced. I found no evidence connecting the two; the Krill app in the App Store is a different product.
- Its final ranking put Indexer Ledger first. Your decision to build this app supersedes that.

## 3. Initial navigation

**iPhone:** three tabs. **iPad:** the same three in a sidebar, with list and detail side by side.

| Tab | Contents |
|---|---|
| **Home** | Problems needing attention, then servers, now playing, and downloads |
| **Servers** | Each server → overview, containers, failed system services |
| **Services** | Each connected app → its own screen |

Settings opens from Home. Search and a fourth **Activity** tab come later, when there is enough to fill them.

```
Home                                      ⚙
┌──────────────────────────────────────────┐
│ NEEDS ATTENTION · 2                      │
│ ● Radarr    30 imports need manual action│
│ ● server-1  backup service failed        │
├──────────────────────────────────────────┤
│ server-1          live · 4s ago          │
│ CPU 5%   Memory 63%   Disk 55 GB free    │
│ 41 containers · all healthy              │
├──────────────────────────────────────────┤
│ NOW PLAYING · 1                          │
│ You Can See Everything  S01E01   Direct  │
├──────────────────────────────────────────┤
│ DOWNLOADS         cached · 6 min ago     │
│ Sonarr 4 in queue · Radarr 0             │
└──────────────────────────────────────────┘
```

Values above are illustrative.

## 4. Swift and SwiftUI architecture

Swift 6 with strict concurrency, SwiftUI, and the Observation framework. No view-model layer and no database in the first version.

| Module | Responsibility |
|---|---|
| `InfraCore` | Shared models, data states, problem rules. No networking or interface code. |
| `InfraTransport` | SSH, HTTPS, tunnelled HTTP, server identity checks |
| `InfraIntegrations` | One folder per service |
| `InfraStorage` | Settings as a file, secrets in Keychain, last known values as a file |
| `App` | SwiftUI screens |

Everything except `App` is a Swift package that builds and tests on the Mac directly. **Most tests therefore never start a simulator**, which matters on an 8 GB machine.

The type every screen depends on:

```swift
enum Reading<Value: Sendable>: Sendable {
    case live(Value, at: Date)
    case cached(Value, at: Date, reason: Problem)  // last refresh failed, value still recent
    case stale(Value, at: Date, reason: Problem)   // too old to rely on
    case unavailable(Problem)                      // should work, didn't
    case unsupported(String)                       // this source can't provide it
}
```

**Refresh rules:**

- Refresh only what is on screen, and only while the app is open.
- Server metrics every 5 seconds, services every 15–30 seconds.
- At most four requests at once per server (not yet built). Each has a timeout and is cancelled when you leave the screen.
- Failures back off up to 5 minutes; pulling to refresh retries immediately.

**Dependencies are Apple's only:** [`swift-nio-ssh`](https://github.com/apple/swift-nio-ssh) 0.15.3, `swift-nio`, `swift-nio-transport-services` and `swift-crypto`, plus what they pull in (all Apache-2.0). I rejected Citadel, which is easier to use, because it depends on a third-party fork of that library pinned to an old version range. That is the wrong trade for the code holding your server access.

## 5. Modular service integration

Each service declares what it can do, checks the version it is talking to, and reports only what that version supports.

```swift
protocol ServiceModule: Sendable {
    static var descriptor: ModuleDescriptor { get }    // name, icon, setup fields, tested versions
    func probe() async throws -> ServiceIdentity       // version and available capabilities
    func summary() async -> Reading<ServiceSummary>    // the Home card
    func problems() async -> Reading<[Problem]>        // items for "Needs attention"
}

protocol AdministrativeModule: ServiceModule {         // separate protocol, separate credential
    func actions() -> [AdminAction]
}
```

- You can add any number of copies of a service, on any server.
- A failing module affects only its own card.
- Modules ship inside the app. There is no plugin loading.

**A new service is accepted only if** it has a documented or source-verified API, you or a committed contributor runs it daily, it has test fixtures, and it answers a question Home should raise. Adding one means accepting its upkeep.

## 6. Server connections

| Method | Used for | Notes |
|---|---|---|
| **SSH** | Server metrics, Docker, tunnelling | Default |
| **Service API through the SSH tunnel** | Services that listen only on the server | No new open ports |
| **Service API over HTTPS** | Services behind Tailscale, Pangolin or Traefik | Normal certificate checks |
| **Tailscale** | Reaching the server from anywhere | Uses the installed Tailscale app; we embed nothing |

Tunnelled requests travel inside the SSH connection. The app does not open a local port on the phone, so other apps can't use your tunnel.

**SSH access has two levels, and the app names the one in use:**

| Level | Setup | What actually enforces read-only |
|---|---|---|
| **Restricted** (default for production) | Run the short setup script in `server-setup/` | **The server.** The key can only run one fixed report script and reach listed loopback ports |
| **Quick** (testing and trusted setups) | Add the app's public key to an account that can use Docker | **Only the app.** The account can do anything Docker can, which can mean root |

**This replaces the filtering proxy proposed at Milestone 0.** A path filter can block Docker operations but cannot remove secrets from the responses it allows. The report script picks the fields on the server, so environment variables, command lines, mounts and arbitrary labels never leave it. It needs no extra container and no port. Its limit: container logs need a separate, opt-in design (Milestone 2).

**Known limits:** Ed25519 and ECDSA keys only, no RSA; the server needs an AES-GCM cipher; no direct Docker socket forwarding (Quick mode uses `docker system dial-stdio`). Tailscale SSH is untested.

## 7. Security and threat model

| Threat | Protection |
|---|---|
| Phone lost or borrowed | SSH key generated in the Secure Enclave, so it can't be copied off the phone; Keychain items are device-only; Face ID app lock (not yet built) |
| Someone impersonates the server | Server key shown and saved on first connection; any change blocks the connection until you review it |
| A service's API key leaks | Keychain only; keys never appear in logs, web addresses we store, widgets or diagnostics |
| Accidental damage | No write operations exist in the first version. Later ones need a separate credential, Face ID and a confirmation naming the target |
| Unencrypted connections | Refused by default. Use the tunnel or HTTPS; exceptions are per service and labelled |
| Hostile content in logs or titles | Displayed as plain text with size limits; never run or opened automatically |
| Arbitrary commands | The app has a fixed command list. There is no field for typing a command |
| Malicious dependency | Apple packages only, versions pinned and committed in `Package.resolved` |
| Private details in public issues | Diagnostics are previewed before sharing, with hostnames, addresses and titles removed |

**A limit we must state honestly:** Sonarr, Radarr, Prowlarr and InfiniDysk keys give full access. I found no read-only option for them. For those services, "read-only" is a promise by the app, not something the server enforces.

Re-signing the app with a different certificate can make its Keychain data unreadable. The app must treat that as "reconnect this server", not as an error.

## 8. Northside capability inventory

Reviewed from the local Northside repository (widget v5.9.0). I did not contact production.

| Northside dashboard | What it shows | Where Northside gets it | New app |
|---|---|---|---|
| Command | Overall status, top problem | Combined from all sources | **First version** (Home) |
| Infrastructure / alerts | CPU, memory, disk, containers, services | Homebase, health checks | **First version** |
| Playback | Live Silo sessions, direct play or transcode | SiloScope | **First version**, from Silo directly |
| Automation | Sonarr/Radarr queues, blocked imports, calendar | Sonarr, Radarr | **First version** (queues); calendar later |
| Usenet | Speed, per-provider results, connections | InfiniDysk API and database | **Initial release** |
| Indexers | Grabs, failures, quotas | Prowlarr plus collected history | **Initial release** (current totals) |
| Network | Live rates, 24-hour history | Sampled every minute | Live in first version; history via Beszel |
| Library | Inventory, verification, recovery | Databases, Media Health Guardian | Later |
| IPTV | Connections, quality, viewing history | Kyro telemetry, Xtream account | Optional integration, later |

**Lessons to keep:**

- Missing values stay missing. Northside never turns "unknown" into zero.
- CPU use and system load are different numbers and need different labels.
- Overlapping repair counts must not be added together.
- Provider statistics are biased by priority order, so they show activity, not redundancy.
- Home Screen widgets can lag by minutes even when the server's data is fresh, so age must always be visible.

**What not to copy:** fixed paths and container names, reading other apps' databases, one large combined status file, and dependence on Homebase.

Northside should keep running. During testing it is also a useful second opinion: both should report the same thing.

## 9. Service API capability matrix

**Checked** means I read the project's current source or official documentation today. "Your version" comes from this week's InfiniDysk audit notes.

| Service | Useful data | Access control | Notes | When |
|---|---|---|---|---|
| **Docker** | Containers, health, stats, logs | None built in; use the restricted report | Checked. Version 29.10 accepts API 1.40–1.57, so negotiate the version | First version |
| **Silo** | Sessions, history, host resources | **`admin:monitor:read` scope**, the best found | Checked on the main branch; your installed version must be confirmed. Contract becomes fixed at Silo 1.0 | First version |
| **Sonarr** | Queue, blocked imports, missing, calendar | Full-access key | Checked. Yours is 4.0.20. Version 5 is in prerelease and still includes the v3 API | First version |
| **Radarr** | Same | Full-access key | Checked. Yours is 6.4.4; latest stable is 7.0.3, still API v3 | First version |
| **InfiniDysk** | Providers, usage, queue, repairs, health | Full-access admin key | Checked at v2.0.0 (2 December). You run 2.0.0-beta.6, so confirm they match | Next |
| **Prowlarr** | Indexer status and statistics | Full-access key | Checked: API v1 | Next |
| **Beszel** | Metric history, container history, alerts | User account | Checked. Its API may change in minor releases | Next |
| **Tailscale** | Devices, online state | **`devices:core:read` scope** | Checked. Tokens last one hour | Later |
| **Traefik** | Routes and services | Whatever protects it | Checked. Read-only API, but reveals sensitive configuration | Later |
| **Pangolin** | Sites, resources | Permissions per key | Checked. Must be switched on; documented as subject to breaking changes | Later |
| **Plex** | Sessions, libraries | Account token | Checked. Plex now recommends a newer sign-in method. Northside notes say Plex isn't running | Later |
| **rclone** | Mounts, transfer statistics | Username and password | Checked. Can also change mounts, so tunnel only | Later |
| **Criteriarr** | Rules, pending approvals | Browser sign-in only | Checked in local source. Needs an API key feature from its owner first | Blocked |
| **systemd, cron, backups** | Failed services, timers, backup age | SSH | No API; read through the fixed status script | Failed services in first version |

## 10. Direct, SSH or companion

| Capability | Direct API | SSH | Needs something on a server |
|---|:-:|:-:|---|
| Current CPU, memory, disk, network | – | ✓ | No |
| Containers and logs | – | ✓ | No |
| Failed services, timer status | – | ✓ | No |
| Service queues, sessions, problems | ✓ | via tunnel | No |
| Mount present or missing | – | ✓ | No |
| Detecting a hung mount safely | – | risky | **Yes**; a check can itself hang |
| History while the app is closed | – | – | **Yes**: Beszel |
| Alerts while the app is closed | – | – | **Yes**: Beszel or existing scripts, through ntfy |
| Cron job run history | – | partial | **Yes**, unless the job already logs results |
| Linking a download to its final import | partial | – | **Yes**: needs stored history |
| Live widgets | limited | – | No, but see below |

**Conclusion: no companion is required now, and one is not ruled out.** Reconsider it only if you repeatedly need something in the last column that Beszel, ntfy and Northside can't provide. If that happens, it should be a small, read-only service that listens only on the server.

**What iOS allows:** Apple's documentation gives frequently viewed widgets roughly 40–70 refreshes a day, about every 15–60 minutes. Widgets will show the time of their data. Real-time alerts must come from a server.

## 11. Initial release

Built in order. Each step is usable on its own.

1. Secure connectivity and transport (**Milestone 1**).
2. Linux server monitoring: CPU, memory, disk, network, uptime, load.
3. Docker and Compose monitoring.
4. Silo playback.
5. Sonarr and Radarr: queues, blocked imports, missing counts.
6. A problem-first Home screen that unifies them.
7. InfiniDysk, Usenet provider activity and available usage statistics.
8. Prowlarr.
9. Mount and virtual storage status.
10. systemd services and timers.
11. Backup status, only where there is reliable evidence.

Read-only throughout. Provider statistics show activity and are never presented as redundancy or cancellation advice.

## 12. Roadmap

| Milestone | Result | Rough estimate |
|---|---|---|
| **1. Connection test** | SSH, tunnels, host identity, Docker, Keychain, signing, recovery | Code done; device checks open |
| **2. Servers and Docker** | Items 2–3, last-known data, app lock, iPhone and iPad layouts | 2–3 weeks |
| **3. Media and Home** | Items 4–6 | 1–2 weeks |
| **4. Usenet and indexers** | Items 7–8 | 2 weeks |
| **5. Storage and system health** | Items 9–11 | 2 weeks |
| **Later** | Customizable dashboards, widgets, historical charts, notifications, multi-server views, incident timelines, controlled administrative actions | By priority |

**Later integration candidates** (not commitments): Plex, Jellyfin, Emby, Criteriarr, Seerr, Scryer, SABnzbd, NZBGet, AltMount, qBittorrent, rclone, Tailscale, Pangolin, Traefik, Beszel, Uptime Kuma, Proxmox, Unraid, IPTV.

**Gate before expanding:** the previous step is accepted on a real device, works reliably, costs little to maintain and is actually being used. Stop and rethink if maintenance starts to outweigh improvement.

## 13. Real-device testing

| Layer | Method |
|---|---|
| Parsing, data states, problem rules | Package tests on the Mac with generated fixtures |
| SSH behaviour | A small test SSH server running inside the tests: wrong key, changed identity, slow reply, dropped connection |
| Service versions | Hand-written fixtures per supported version, containing no personal data |
| Interface | SwiftUI previews; no simulator without approval |
| Real use | Your iPhone and iPad |

**Device checklist for each build:** Wi-Fi, cellular with Tailscale, moving between the two, airplane mode, server offline, changed server key, wrong API key, app in the background for an hour, large text, VoiceOver, and battery use over a day.

Connecting a test build to any production server **needs separate approval**. Until then, testing uses isolated local services. The first connection should use a dedicated Restricted key.

## 14. Distribution and license

| Option | Cost | Limits |
|---|---|---|
| **Your existing sideload route** | Free to the project | Widget data sharing and Keychain depend on the signing certificate. Best for now |
| **TestFlight** | Apple Developer Program, $99/year | Easier for testers; needs Apple review for outside testers |
| **App Store** | Same | Widest reach; add later if others want it |
| **Build from source** | Free | With a free Apple account, the app must be reinstalled every 7 days |

Push notifications would need a paid Apple account and a server we operate, so ntfy replaces them.

**Publishing stays off** until the owner explicitly approves it, overriding the general auto-publish rule. InfraForge is not registered with the publisher.

**License verification so far:** every linked dependency is Apache-2.0, plus MIT and BSD components inside `swift-nio`; all are compatible with MPL-2.0 for a combined app. Firefox for iOS ships through the App Store under MPL-2.0. Still required before distribution: in-app acknowledgements, a source-code link, an encryption export declaration, and legal review if desired. This is not legal advice.

| License | Effect |
|---|---|
| MIT or Apache-2.0 | Anyone may sell a closed copy |
| **MPL-2.0 (chosen)** | Changes to our files must stay open; works with the App Store |
| GPL or AGPL | Strongest sharing terms; conflicts with App Store terms once others contribute |

Keep the name and icon outside the license so that copies must use their own. Don't reuse code from ServerBox, Harbour, Silo or Cineforgarr, which are all AGPL. Homelab Dashboard's Apache-2.0 code could be reused with attribution, but I recommend against it.

## 15. Repository

Private GitHub repository `jmargocubs/infraforge`, separate from Cineforgarr.

```
App/Probe/                 Milestone 1 test app (disposable)
Packages/InfraForgeKit/    InfraCore, InfraTransport, InfraStorage, InfraIntegrations, tests
server-setup/              restricted-access installer and report scripts
testenv/                   throwaway Linux test server
scripts/                   Linux tests, IPA build, device test server
docs/                      proposal, milestone reports, preserved research
```

## What remains unverified

See [MILESTONE_1_REPORT.md](MILESTONE_1_REPORT.md).

## Main sources

[Homelab Dashboard](https://github.com/JohnnWi/homelab-project) · [swift-nio-ssh](https://github.com/apple/swift-nio-ssh) · [Citadel](https://github.com/orlandos-nl/Citadel) · [Docker API versions](https://docs.docker.com/engine/api/) · [Docker security](https://docs.docker.com/engine/security/) · [Silo API keys](https://github.com/Silo-Server/silo-server/blob/main/docs/api-keys-api.md) · [InfiniDysk](https://github.com/infinidysk/infinidysk) · [Beszel API](https://beszel.dev/guide/rest-api) · [Tailscale scopes](https://tailscale.com/docs/reference/trust-credentials) · [Traefik API](https://doc.traefik.io/traefik/reference/install-configuration/api-dashboard/) · [Pangolin API](https://docs.pangolin.net/manage/integration-api) · [Plex API](https://developer.plex.tv/pms/) · [rclone API](https://rclone.org/rc/) · [Apple widget refresh limits](https://developer.apple.com/documentation/widgetkit/keeping-a-widget-up-to-date) · [Apple memberships](https://developer.apple.com/support/compare-memberships/)
