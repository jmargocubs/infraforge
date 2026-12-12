// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import InfraCore
@testable import InfraIntegrations
@testable import InfraStorage
@testable import InfraTransport

@Suite struct CoreTests {
    @Test func failedRefreshNeverTurnsMissingIntoAValue() {
        let now = Date()
        let live = Reading.live(5, at: now)
        guard case .cached(5, _, _) = live.failed("offline", now: now + 10, staleAfter: 60) else {
            Issue.record("expected cached"); return
        }
        guard case .stale(5, _, _) = live.failed("offline", now: now + 120, staleAfter: 60) else {
            Issue.record("expected stale"); return
        }
        let none = Reading<Int>.unavailable(reason: "never read")
        #expect(none.failed("offline", now: now, staleAfter: 60).value == nil)
    }

    @Test func redactorRemovesCommonSecrets() {
        let input = """
        Authorization: Bearer abcdefgh12345678 api_key=0123456789abcdef0123456789abcdef
        postgres://admin:hunter22@db user@example.com 192.168.1.20 nas.tail1234.ts.net
        PASSWORD="swordfish" myserver
        """
        let out = Redactor(known: ["myserver"]).redact(input)
        for secret in ["abcdefgh12345678", "0123456789abcdef", "hunter22", "user@example.com",
                       "192.168.1.20", "tail1234", "swordfish", "myserver"] {
            #expect(!out.contains(secret), "leaked \(secret): \(out)")
        }
    }

    @Test func dockerParsingDropsSecretBearingFields() throws {
        let json = #"""
        [{"Id":"0123456789abcdef","Names":["/web"],"Image":"nginx","State":"running","Status":"Up 1 hour (healthy)",
          "Command":"run --token=CANARY","Labels":{"com.docker.compose.project":"site","secret":"CANARY"},
          "Mounts":[{"Source":"/CANARY"}]}]
        """#
        let containers = try DockerQuickClient.decode(Data(json.utf8))
        #expect(containers.first?.name == "web" && containers.first?.project == "site")
        #expect(!String(decoding: try JSONEncoder().encode(containers), as: UTF8.self).contains("CANARY"))
    }

    @Test func dockerAPIVersionIsNegotiated() throws {
        #expect(try DockerQuickClient.negotiate(server: "1.57") == "1.56")
        #expect(try DockerQuickClient.negotiate(server: "1.43") == "1.43")
        #expect(throws: DockerError.unsupportedAPI("1.39")) { try DockerQuickClient.negotiate(server: "1.39") }
    }

    @Test func deviceKeyPersistsAndPinsRoundTrip() throws {
        let store = MemoryStore()
        let first = try DeviceKey.loadOrCreate(in: store)
        let second = try DeviceKey.loadOrCreate(in: store)
        #expect(first.publicKey == second.publicKey)
        #expect(first.publicKey.hasPrefix("ecdsa-sha2-nistp256 "))

        let pins = HostKeyPins(store: store)
        let endpoint = SSHEndpoint(host: "Server", username: "a")
        #expect(try pins.pinned(for: endpoint) == nil)
        try pins.pin(HostKey(openSSH: "ssh-ed25519 AAAA"), for: endpoint)
        #expect(try pins.pinned(for: SSHEndpoint(host: "server", username: "b"))?.openSSH == "ssh-ed25519 AAAA")
        try pins.forget(endpoint)
        #expect(try pins.pinned(for: endpoint) == nil)
    }

    @Test func unreadableStoredKeyIsAnErrorNotANewKey() throws {
        let store = MemoryStore()
        try store.write(Data("not a key".utf8), for: "ssh.device-key")
        #expect(throws: (any Error).self) { try DeviceKey.loadOrCreate(in: store) }
        #expect(try store.read("ssh.device-key") == Data("not a key".utf8))
    }
}
