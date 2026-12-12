// SPDX-License-Identifier: MPL-2.0
import CryptoKit
import Foundation
import InfraStorage
import InfraTransport
import NIOSSH

/// Real processes on loopback only: OpenSSH's own sshd, plus small Python servers.
/// Exit is observed through `terminationHandler`; `waitUntilExit` can hang off the main thread.
final class LocalProcess {
    let process = Process()
    private let exited = DispatchSemaphore(value: 0)

    init(_ executable: String, _ arguments: [String], output: Pipe? = nil) throws {
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = output ?? FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [exited] _ in exited.signal() }
        try process.run()
    }

    func wait() {
        exited.wait()
        exited.signal()
    }

    func stop() {
        if process.isRunning { process.terminate() }
        if exited.wait(timeout: .now() + 2) == .timedOut {
            kill(process.processIdentifier, SIGKILL)
            exited.wait()
        }
        exited.signal()
    }

    deinit { stop() }
}

func freePort() -> Int {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    defer { close(fd) }
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    withUnsafeMutablePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            _ = bind(fd, $0, length)
            _ = getsockname(fd, $0, &length)
        }
    }
    return Int(UInt16(bigEndian: address.sin_port))
}

func waitForPort(_ port: Int) async throws {
    for _ in 0..<100 {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = UInt16(port).bigEndian
        let connected = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
            }
        }
        close(fd)
        if connected { return }
        try await Task.sleep(for: .milliseconds(50))
    }
    throw SSHError.unreachable("test server did not start")
}

func shell(_ executable: String, _ arguments: [String]) throws -> String {
    let pipe = Pipe()
    let process = try LocalProcess(executable, arguments, output: pipe)
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.wait()
    return String(decoding: data, as: UTF8.self)
}

final class TestSSHD {
    let directory: URL
    let port = freePort()
    private var server: LocalProcess?
    var hostKeyPath: String { directory.appendingPathComponent("host_key").path }

    init(authorizedKeys: [String], hostKeyType: String = "ed25519") async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("if-sshd-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        _ = try shell("/usr/bin/ssh-keygen", ["-q", "-t", hostKeyType, "-N", "", "-f", hostKeyPath])
        try authorizedKeys.joined(separator: "\n").appending("\n")
            .write(to: directory.appendingPathComponent("authorized_keys"), atomically: true, encoding: .utf8)
        try """
        Port \(port)
        ListenAddress 127.0.0.1
        HostKey \(hostKeyPath)
        AuthorizedKeysFile \(directory.path)/authorized_keys
        PidFile \(directory.path)/sshd.pid
        PubkeyAuthentication yes
        PasswordAuthentication no
        KbdInteractiveAuthentication no
        UsePAM no
        StrictModes no
        """.write(to: directory.appendingPathComponent("sshd_config"), atomically: true, encoding: .utf8)
        try await start()
    }

    func start() async throws {
        server = try LocalProcess("/usr/sbin/sshd", ["-D", "-e", "-f", directory.appendingPathComponent("sshd_config").path])
        try await waitForPort(port)
    }

    /// Stops the listener and every session process it spawned.
    func stop() throws {
        guard let server, server.process.isRunning else { return }
        let children = try shell("/usr/bin/pgrep", ["-P", "\(server.process.processIdentifier)"])
        server.stop()
        for pid in children.split(separator: "\n").compactMap({ pid_t($0) }) { kill(pid, SIGKILL) }
    }

    var hostFingerprint: String {
        get throws {
            let line = try shell("/usr/bin/ssh-keygen", ["-lf", hostKeyPath + ".pub"])
            return String(line.split(separator: " ")[1])
        }
    }

    var endpoint: SSHEndpoint { SSHEndpoint(host: "127.0.0.1", port: port, username: NSUserName()) }

    deinit {
        try? stop()
        try? FileManager.default.removeItem(at: directory)
    }
}

/// Connects the way the app does: learn the key, then pin it.
func trustedConnection(
    to endpoint: SSHEndpoint, key: DeviceKey, timeouts: SSHTimeouts = .init()
) async throws -> SSHConnection {
    do {
        try await SSHConnection(endpoint: endpoint, key: key.nioKey, pinned: nil, timeouts: timeouts).connect()
        throw SSHError.protocolFailure("connected without a pinned key")
    } catch SSHError.hostKeyUnknown(let hostKey) {
        return SSHConnection(endpoint: endpoint, key: key.nioKey, pinned: hostKey, timeouts: timeouts)
    }
}

/// A TCP relay that can silently stop forwarding, like a network that vanished.
let relayScript = """
import socket, sys, threading, os
listen, target, flag = int(sys.argv[1]), int(sys.argv[2]), sys.argv[3]
s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(('127.0.0.1', listen)); s.listen()
def pump(a, b):
    while True:
        try: data = a.recv(65536)
        except OSError: break
        if not data: break
        if os.path.exists(flag): continue
        try: b.sendall(data)
        except OSError: break
    for x in (a, b):
        try: x.shutdown(socket.SHUT_RDWR)
        except OSError: pass
while True:
    c, _ = s.accept()
    u = socket.create_connection(('127.0.0.1', target))
    for a, b in ((c, u), (u, c)): threading.Thread(target=pump, args=(a, b), daemon=True).start()
"""

let silentServerScript = """
import socket, sys, time
s = socket.socket(); s.bind(('127.0.0.1', int(sys.argv[1]))); s.listen()
held = []
while True: held.append(s.accept())
"""
