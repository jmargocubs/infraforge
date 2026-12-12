// SPDX-License-Identifier: MPL-2.0
import Foundation
import InfraStorage
import InfraTransport
import Testing

/// Against Apple's OpenSSH server running unprivileged on loopback.
@Suite(.serialized) struct SSHTests {
    let key: DeviceKey
    init() throws { key = try DeviceKey.loadOrCreate(in: MemoryStore()) }

    let quick = SSHTimeouts(connect: .seconds(3), operation: .seconds(2))

    @Test func authenticatesWithDeviceKeyAndRunsCommand() async throws {
        let server = try await TestSSHD(authorizedKeys: [key.publicKey])
        let ssh = try await trustedConnection(to: server.endpoint, key: key)
        let result = try await ssh.run("printf out; printf err >&2; exit 3")
        #expect(result.text == "out")
        #expect(String(decoding: result.stderr, as: UTF8.self) == "err")
        #expect(result.exitStatus == 3)
        print("EVIDENCE device key backing: \(key.backing.rawValue)")
        await ssh.close()
    }

    @Test func unknownHostIsReportedWithTheSameFingerprintAsOpenSSH() async throws {
        let server = try await TestSSHD(authorizedKeys: [key.publicKey])
        let ssh = SSHConnection(endpoint: server.endpoint, key: key.nioKey, pinned: nil, timeouts: quick)
        do {
            _ = try await ssh.run("true")
            Issue.record("connected to an unpinned server")
        } catch SSHError.hostKeyUnknown(let hostKey) {
            #expect(try hostKey.fingerprint == server.hostFingerprint)
        }
        #expect(await ssh.handshakes == 0)
    }

    @Test func changedHostKeyBlocksTheConnection() async throws {
        let server = try await TestSSHD(authorizedKeys: [key.publicKey])
        let other = try await TestSSHD(authorizedKeys: [key.publicKey])
        let line = try String(contentsOfFile: other.hostKeyPath + ".pub", encoding: .utf8).split(separator: " ")
        let wrongPin = HostKey(openSSH: "\(line[0]) \(line[1])")
        let marker = server.directory.appendingPathComponent("ran").path
        let ssh = SSHConnection(endpoint: server.endpoint, key: key.nioKey, pinned: wrongPin, timeouts: quick)
        do {
            _ = try await ssh.run("touch '\(marker)'")
            Issue.record("connected despite a changed host key")
        } catch SSHError.hostKeyChanged(let pinned, let presented) {
            #expect(pinned == wrongPin && presented != wrongPin)
        }
        #expect(!FileManager.default.fileExists(atPath: marker))
    }

    @Test func unauthorizedKeyFailsPromptly() async throws {
        let stranger = try DeviceKey.loadOrCreate(in: MemoryStore())
        let server = try await TestSSHD(authorizedKeys: [key.publicKey])
        let ssh = try await trustedConnection(to: server.endpoint, key: stranger, timeouts: quick)
        await #expect(throws: SSHError.authenticationFailed) { try await ssh.connect() }
    }

    @Test func rsaOnlyHostKeyGivesAClearError() async throws {
        let server = try await TestSSHD(authorizedKeys: [key.publicKey], hostKeyType: "rsa")
        let ssh = SSHConnection(endpoint: server.endpoint, key: key.nioKey, pinned: nil, timeouts: quick)
        await #expect(throws: SSHError.noCompatibleAlgorithm) { try await ssh.connect() }
    }

    @Test func rootIsRefusedBeforeConnecting() async throws {
        let endpoint = SSHEndpoint(host: "127.0.0.1", port: 1, username: "root")
        let ssh = SSHConnection(endpoint: endpoint, key: key.nioKey, pinned: nil, timeouts: quick)
        await #expect(throws: SSHError.rootNotAllowed) { try await ssh.connect() }
    }

    @Test func oversizedOutputIsRejected() async throws {
        let server = try await TestSSHD(authorizedKeys: [key.publicKey])
        let ssh = try await trustedConnection(to: server.endpoint, key: key)
        await #expect(throws: SSHError.outputTooLarge) { try await ssh.run("head -c 100000 /dev/zero", limit: 1000) }
        #expect(try await ssh.run("echo ok").text == "ok\n")
        await ssh.close()
    }

    @Test func slowCommandTimesOutAndTheNextOneWorks() async throws {
        let server = try await TestSSHD(authorizedKeys: [key.publicKey])
        let ssh = try await trustedConnection(to: server.endpoint, key: key, timeouts: quick)
        let start = ContinuousClock.now
        await #expect(throws: SSHError.timedOut("command")) { try await ssh.run("sleep 30") }
        #expect(ContinuousClock.now - start < .seconds(5))
        #expect(try await ssh.run("echo ok").text == "ok\n")
        await ssh.close()
    }

    @Test func cancellationReturnsImmediatelyAndKeepsTheConnection() async throws {
        let server = try await TestSSHD(authorizedKeys: [key.publicKey])
        let ssh = try await trustedConnection(to: server.endpoint, key: key)
        try await ssh.connect()
        let task = Task { try await ssh.run("sleep 30") }
        try await Task.sleep(for: .milliseconds(300))
        let start = ContinuousClock.now
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(ContinuousClock.now - start < .seconds(1))
        #expect(try await ssh.run("echo ok").text == "ok\n")
        #expect(await ssh.handshakes == 1)
        await ssh.close()
    }

    @Test func connectTimesOutAgainstASilentServer() async throws {
        let port = freePort()
        let silent = try LocalProcess("/usr/bin/python3", ["-I", "-c", silentServerScript, "\(port)"])
        try await waitForPort(port)
        defer { silent.stop() }
        let endpoint = SSHEndpoint(host: "127.0.0.1", port: port, username: "nobody")
        let ssh = SSHConnection(endpoint: endpoint, key: key.nioKey, pinned: nil, timeouts: quick)
        let start = ContinuousClock.now
        await #expect(throws: SSHError.timedOut("connect")) { try await ssh.connect() }
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    @Test func closedPortIsUnreachable() async throws {
        let endpoint = SSHEndpoint(host: "127.0.0.1", port: freePort(), username: "nobody")
        let ssh = SSHConnection(endpoint: endpoint, key: key.nioKey, pinned: nil, timeouts: quick)
        do {
            try await ssh.connect()
            Issue.record("connected to a closed port")
        } catch SSHError.unreachable {
        } catch {
            Issue.record("unexpected: \(error)")
        }
    }

    @Test func tunnelsHTTPToALoopbackService() async throws {
        let server = try await TestSSHD(authorizedKeys: [key.publicKey])
        let web = server.directory.appendingPathComponent("web")
        try FileManager.default.createDirectory(at: web, withIntermediateDirectories: true)
        try Data("hello through ssh".utf8).write(to: web.appendingPathComponent("status.txt"))
        let port = freePort()
        let http = try LocalProcess(
            "/usr/bin/python3", ["-I", "-m", "http.server", "\(port)", "--bind", "127.0.0.1", "--directory", web.path])
        try await waitForPort(port)
        defer { http.stop() }

        let ssh = try await trustedConnection(to: server.endpoint, key: key)
        let response = try await ssh.httpGet(host: "127.0.0.1", port: port, path: "/status.txt")
        #expect(response.status == 200)
        #expect(String(decoding: response.body, as: UTF8.self) == "hello through ssh")
        #expect(try await ssh.httpGet(host: "127.0.0.1", port: port, path: "/missing").status == 404)

        do {
            _ = try await ssh.httpGet(host: "127.0.0.1", port: freePort(), path: "/")
            Issue.record("reached a closed port")
        } catch SSHError.channelRefused {
        } catch {
            Issue.record("unexpected: \(error)")
        }
        await #expect(throws: SSHError.protocolFailure("invalid request")) {
            try await ssh.httpGet(host: "127.0.0.1", port: port, path: "/", headers: ["X": "a\r\nInjected: 1"])
        }
        #expect(await ssh.handshakes == 1)
        await ssh.close()
    }

    @Test func reconnectsAfterTheServerRestarts() async throws {
        let server = try await TestSSHD(authorizedKeys: [key.publicKey])
        let ssh = try await trustedConnection(to: server.endpoint, key: key, timeouts: quick)
        _ = try await ssh.run("true")
        try server.stop()
        try await Task.sleep(for: .milliseconds(300))
        do {
            _ = try await ssh.run("true")
            Issue.record("succeeded with the server down")
        } catch let error as SSHError {
            print("EVIDENCE server down: \(error)")
            switch error {
            case .unreachable, .disconnected: break
            default: Issue.record("misleading error: \(error)")
            }
        }
        try await server.start()
        #expect(try await ssh.run("echo back").text == "back\n")
        #expect(await ssh.handshakes == 2)
        await ssh.close()
    }

    @Test func recoversAfterTheNetworkSilentlyStalls() async throws {
        let server = try await TestSSHD(authorizedKeys: [key.publicKey])
        let port = freePort()
        let flag = server.directory.appendingPathComponent("stall").path
        let relay = try LocalProcess("/usr/bin/python3", ["-I", "-c", relayScript, "\(port)", "\(server.port)", flag])
        try await waitForPort(port)
        defer { relay.stop() }
        let endpoint = SSHEndpoint(host: "127.0.0.1", port: port, username: NSUserName())
        let ssh = try await trustedConnection(to: endpoint, key: key, timeouts: quick)
        _ = try await ssh.run("true")

        FileManager.default.createFile(atPath: flag, contents: nil)
        await #expect(throws: SSHError.self) { try await ssh.run("true") }
        try FileManager.default.removeItem(atPath: flag)
        #expect(try await ssh.run("echo back").text == "back\n")
        await ssh.close()
    }
}
