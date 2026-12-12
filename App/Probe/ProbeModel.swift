// SPDX-License-Identifier: MPL-2.0
import Foundation
import InfraCore
import InfraIntegrations
import InfraStorage
import InfraTransport
import Observation

@MainActor @Observable
final class ProbeModel {
    var host = UserDefaults.standard.string(forKey: "host") ?? ""
    var port = UserDefaults.standard.string(forKey: "port") ?? "22"
    var username = UserDefaults.standard.string(forKey: "username") ?? "infraforge"
    var servicePort = UserDefaults.standard.string(forKey: "servicePort") ?? "8989"
    var servicePath = "/status.txt"

    private(set) var log: [String] = []
    private(set) var publicKey = ""
    private(set) var keyStatus = ""
    private(set) var unknownHost: HostKey?
    private(set) var changedHost = false
    private(set) var running = false

    private let store = KeychainStore(service: "app.infraforge.probe")
    private var key: DeviceKey?
    private var connection: SSHConnection?
    private var task: Task<Void, Never>?

    private var endpoint: SSHEndpoint {
        SSHEndpoint(
            host: host.trimmingCharacters(in: .whitespaces), port: Int(port) ?? 22,
            username: username.trimmingCharacters(in: .whitespaces))
    }

    init() { loadKey() }

    /// Reports whether the Keychain kept the key since the last launch or re-signing.
    private func loadKey() {
        do {
            let existed = try store.read("ssh.device-key") != nil
            let key = try DeviceKey.loadOrCreate(in: store)
            self.key = key
            publicKey = key.publicKey
            keyStatus = "\(key.backing == .secureEnclave ? "Secure Enclave" : "Software") key, "
                + (existed ? "loaded from an earlier launch" : "created now")
        } catch let error as KeychainError {
            keyStatus = "Keychain error \(error.status)"
        } catch {
            keyStatus = "The stored key cannot be used on this install: \(error.localizedDescription)"
        }
        add("Key: \(keyStatus)")
    }

    private func add(_ line: String) {
        log.append("\(Date.now.formatted(date: .omitted, time: .standard))  \(line)")
    }

    var shareableLog: String {
        Redactor(known: [host, username]).redact(log.joined(separator: "\n"))
    }

    func cancel() { task?.cancel() }

    func settingsChanged() {
        UserDefaults.standard.set(host, forKey: "host")
        UserDefaults.standard.set(port, forKey: "port")
        UserDefaults.standard.set(username, forKey: "username")
        UserDefaults.standard.set(servicePort, forKey: "servicePort")
        let old = connection
        connection = nil
        unknownHost = nil
        changedHost = false
        Task { await old?.close() }
    }

    private func ssh() throws -> SSHConnection {
        if let connection { return connection }
        guard let key else { throw SSHError.authenticationFailed }
        let made = SSHConnection(
            endpoint: endpoint, key: key.nioKey, pinned: try HostKeyPins(store: store).pinned(for: endpoint))
        connection = made
        return made
    }

    func trustHost() {
        guard let unknownHost else { return }
        do {
            try HostKeyPins(store: store).pin(unknownHost, for: endpoint)
            add("Pinned \(unknownHost.algorithm) host key")
            self.unknownHost = nil
            connection = nil
        } catch {
            add("Could not save the host key")
        }
    }

    func forgetHost() {
        try? HostKeyPins(store: store).forget(endpoint)
        add("Removed the pinned host key")
        settingsChanged()
    }

    private func run(_ name: String, _ body: @escaping (SSHConnection) async throws -> String) {
        guard !running else { return }
        running = true
        task = Task {
            let start = ContinuousClock.now
            do {
                let ssh = try ssh()
                let outcome = try await body(ssh)
                let handshakes = await ssh.handshakes
                add("OK \(name): \(outcome) (\(elapsed(start)), handshakes \(handshakes))")
            } catch is CancellationError {
                add("CANCELLED \(name) (\(elapsed(start)))")
            } catch let error as SSHError {
                if case .hostKeyUnknown(let key) = error { unknownHost = key }
                if case .hostKeyChanged(_, let presented) = error {
                    changedHost = true
                    add("Presented fingerprint \(presented.fingerprint)")
                }
                add("FAIL \(name): \(error.summary) (\(elapsed(start)))")
            } catch {
                add("FAIL \(name): \(error) (\(elapsed(start)))")
            }
            running = false
        }
    }

    private func elapsed(_ start: ContinuousClock.Instant) -> String {
        (ContinuousClock.now - start).formatted(.units(allowed: [.seconds, .milliseconds], width: .narrow))
    }

    func report() {
        run("restricted report") { ssh in
            let report = try await RestrictedReport.fetch(over: ssh)
            return "\(report.containers.map { "\($0.count) containers" } ?? "Docker unavailable")"
        }
    }

    func tunnel() {
        let port = Int(servicePort) ?? 0
        let path = servicePath
        run("tunnel") { ssh in
            let response = try await ssh.httpGet(host: "127.0.0.1", port: port, path: path)
            return "HTTP \(response.status), \(response.body.count) bytes"
        }
    }

    func quickDocker() {
        run("quick Docker") { ssh in
            "\(try await DockerQuickClient(ssh: ssh).containers().count) containers"
        }
    }

    /// Needs an account with a normal shell; the restricted account runs its report instead.
    func slowCommand() {
        run("slow command") { ssh in
            _ = try await ssh.run("sleep 60")
            return "finished"
        }
    }
}
