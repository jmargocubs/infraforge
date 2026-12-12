// SPDX-License-Identifier: MPL-2.0
import Foundation
import InfraIntegrations
import InfraStorage
import InfraTransport
import Testing

/// Against the Linux container in `testenv/`. Run with `scripts/test-linux.sh`.
private let environment = ProcessInfo.processInfo.environment

@Suite(.serialized, .enabled(if: environment["IF_LINUX_PORT"] != nil)) struct LinuxTests {
    func connection(user: String, host: Int? = nil) async throws -> SSHConnection {
        // The container's authorized key is a throwaway software key written by the script.
        let store = MemoryStore()
        try store.write(Data(contentsOf: URL(fileURLWithPath: environment["IF_KEY_FILE"]!)), for: "ssh.device-key")
        let key = try DeviceKey.loadOrCreate(in: store)
        let port = host ?? Int(environment["IF_LINUX_PORT"]!)!
        return try await trustedConnection(
            to: SSHEndpoint(host: "127.0.0.1", port: port, username: user), key: key)
    }

    @Test func restrictedReportHasContainersAndNoSecrets() async throws {
        let ssh = try await connection(user: "infraforge")
        let raw = try await ssh.run("report")
        #expect(!raw.text.contains("CANARY"))
        let report = try RestrictedReport.parse(raw.stdout)
        #expect(report.kernel.hasPrefix("Linux"))
        let canary = report.containers?.first { $0.name == "if-test-canary" }
        #expect(canary?.state == "running" && canary?.project == "if-test")
        print("EVIDENCE restricted: kernel=\(report.kernel) containers=\(report.containers?.count ?? -1)")
        await ssh.close()
    }

    @Test func restrictedKeyCannotRunOtherCommandsOrReachDocker() async throws {
        let ssh = try await connection(user: "infraforge")
        let result = try await ssh.run("cat /etc/shadow; docker inspect if-test-canary; touch /tmp/owned")
        #expect(result.text.hasPrefix(#"{"schema":1,"#))
        #expect(!result.text.contains("CANARY") && !result.text.contains("root:"))
        await #expect(throws: (any Error).self) {
            try await ssh.httpGet(viaCommand: "docker system dial-stdio", path: "/containers/if-test-canary/json")
        }
        await ssh.close()
    }

    @Test func restrictedKeyTunnelsOnlyToListedPorts() async throws {
        let ssh = try await connection(user: "infraforge")
        let allowed = try await ssh.httpGet(host: "127.0.0.1", port: 8989, path: "/status.txt")
        #expect(allowed.status == 200)
        for (host, port) in [("127.0.0.1", 7878), ("1.1.1.1", 80)] {
            do {
                _ = try await ssh.httpGet(host: host, port: port, path: "/")
                Issue.record("forwarded to \(host):\(port)")
            } catch SSHError.channelRefused {
            } catch {
                Issue.record("unexpected: \(error)")
            }
        }
        await ssh.close()
    }

    @Test func quickAccessReadsDockerAndTheAppDropsSecrets() async throws {
        let ssh = try await connection(user: "operator")
        let docker = DockerQuickClient(ssh: ssh)
        let version = try await docker.apiVersion()
        let containers = try await docker.containers()
        #expect(containers.contains { $0.name == "if-test-canary" })
        #expect(!String(decoding: try JSONEncoder().encode(containers), as: UTF8.self).contains("CANARY"))
        // Server-side this account can still read everything: quick access is app-enforced only.
        let inspect = try await ssh.httpGet(
            viaCommand: "docker system dial-stdio", path: "/v\(version)/containers/if-test-canary/json")
        #expect(String(decoding: inspect.body, as: UTF8.self).contains("CANARY"))
        print("EVIDENCE quick: API \(version) containers=\(containers.count)")
        await ssh.close()
    }

    @Test func serverWithoutASupportedCipherFailsClearly() async throws {
        await #expect(throws: SSHError.noCompatibleAlgorithm) {
            _ = try await connection(user: "operator", host: Int(environment["IF_CHACHA_PORT"]!)!)
        }
    }
}
