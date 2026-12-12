// SPDX-License-Identifier: MPL-2.0
import Foundation
import NIOCore
import NIOHTTP1
import NIOSSH
import NIOTransportServices

/// One SSH connection to one server. It reconnects on the next request after a loss,
/// and never opens a listening port on this device.
public actor SSHConnection {
    public nonisolated let endpoint: SSHEndpoint
    private let key: NIOSSHPrivateKey
    private let pinned: HostKey?
    private let timeouts: SSHTimeouts
    private var channel: (any Channel)?
    private var connecting: Task<any Channel, any Error>?
    /// Number of successful handshakes; lets callers and tests observe reconnection.
    public private(set) var handshakes = 0

    /// - Parameter pinned: the approved host key. With nil, connecting throws
    ///   `SSHError.hostKeyUnknown` so the caller can ask the user and pin it.
    public init(endpoint: SSHEndpoint, key: NIOSSHPrivateKey, pinned: HostKey?, timeouts: SSHTimeouts = .init()) {
        self.endpoint = endpoint
        self.key = key
        self.pinned = pinned
        self.timeouts = timeouts
    }

    public var isConnected: Bool { channel?.isActive ?? false }

    public func connect() async throws {
        _ = try await activeChannel()
    }

    public func close() {
        connecting?.cancel()
        channel?.close(promise: nil)
        channel = nil
    }

    // MARK: Operations (all read-only requests, safe to retry once)

    public func run(_ command: String, limit: Int = 1_000_000) async throws -> CommandResult {
        try await perform("command") { parent in
            let done = Completion<CommandResult>()
            return try await Self.withChild(of: parent, type: .session) { child in
                try child.pipeline.syncOperations.addHandler(ExecHandler(command: command, limit: limit, done: done))
            } use: { _ in
                try await done.value()
            }
        }
    }

    /// HTTP GET to a service that listens on the server, carried inside SSH.
    public func httpGet(
        host: String, port: Int, path: String, headers: [String: String] = [:], limit: Int = 4_000_000
    ) async throws -> HTTPResponse {
        let originator = try SocketAddress(ipAddress: "127.0.0.1", port: 0)
        let type = SSHChannelType.directTCPIP(
            .init(targetHost: host, targetPort: port, originatorAddress: originator))
        return try await http(type: type, command: nil, host: "\(host):\(port)", path: path, headers: headers, limit: limit)
    }

    /// HTTP GET over the stdin and stdout of a remote command (`docker system dial-stdio`).
    public func httpGet(
        viaCommand command: String, path: String, headers: [String: String] = [:], limit: Int = 4_000_000
    ) async throws -> HTTPResponse {
        try await http(type: .session, command: command, host: "docker", path: path, headers: headers, limit: limit)
    }

    private func http(
        type: SSHChannelType, command: String?, host: String, path: String, headers: [String: String], limit: Int
    ) async throws -> HTTPResponse {
        // Reject header and request-line injection from stored or server-provided values.
        let values = [path, host] + headers.flatMap { [$0.key, $0.value] }
        guard values.allSatisfy({ !$0.contains(where: \.isNewline) }), path.hasPrefix("/"), !path.contains(" ")
        else { throw SSHError.protocolFailure("invalid request") }

        return try await perform("request") { parent in
            let done = Completion<HTTPResponse>()
            return try await Self.withChild(of: parent, type: type) { child in
                let sync = child.pipeline.syncOperations
                try sync.addHandler(ByteStreamHandler(command: command))
                try sync.addHTTPClientHandlers()
                try sync.addHandler(HTTPResponseHandler(limit: limit, done: done))
            } use: { child in
                var head = HTTPRequestHead(version: .http1_1, method: .GET, uri: path)
                head.headers.add(name: "Host", value: host)
                head.headers.add(name: "Connection", value: "close")
                for (name, value) in headers { head.headers.add(name: name, value: value) }
                let request = head
                child.eventLoop.execute {
                    child.write(HTTPClientRequestPart.head(request), promise: nil)
                    child.writeAndFlush(HTTPClientRequestPart.end(nil), promise: nil)
                }
                return try await done.value()
            }
        }
    }

    // MARK: Connection management

    private func perform<T: Sendable>(
        _ name: String, _ body: @escaping @Sendable (any Channel) async throws -> T
    ) async throws -> T {
        var retried = false
        while true {
            let reused = isConnected
            let parent = try await activeChannel()
            do {
                return try await withTimeout(timeouts.operation, name) { try await body(parent) }
            } catch let error as SSHError {
                switch error {
                case .timedOut:
                    // A silent network looks like a slow command, so start fresh next time.
                    discard(parent)
                case .disconnected:
                    discard(parent)
                    if reused && !retried {
                        retried = true
                        continue
                    }
                default:
                    break
                }
                throw error
            }
        }
    }

    private func discard(_ old: any Channel) {
        old.close(promise: nil)
        if channel === old { channel = nil }
    }

    private func activeChannel() async throws -> any Channel {
        if let channel, channel.isActive { return channel }
        if let connecting { return try await connecting.value }
        guard endpoint.username.trimmingCharacters(in: .whitespaces).lowercased() != "root" else {
            throw SSHError.rootNotAllowed
        }
        let task = Task { [endpoint, key, pinned, timeouts] in
            try await Self.open(endpoint: endpoint, key: key, pinned: pinned, timeouts: timeouts)
        }
        connecting = task
        defer { connecting = nil }
        let opened = try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
        channel = opened
        handshakes += 1
        return opened
    }

    private static func open(
        endpoint: SSHEndpoint, key: NIOSSHPrivateKey, pinned: HostKey?, timeouts: SSHTimeouts
    ) async throws -> any Channel {
        let ready = Completion<Void>()
        let bootstrap = NIOTSConnectionBootstrap(group: NIOTSEventLoopGroup.singleton)
            .connectTimeout(.nanoseconds(timeouts.connect.nanoseconds))
            .channelOption(NIOTSChannelOptions.waitForActivity, value: false)
            .channelInitializer { channel in
                channel.eventLoop.makeCompletedFuture {
                    let ssh = NIOSSHHandler(
                        role: .client(.init(
                            userAuthDelegate: KeyAuthDelegate(username: endpoint.username, key: key, ready: ready),
                            serverAuthDelegate: PinnedHostKeyDelegate(pinned: pinned, ready: ready))),
                        allocator: channel.allocator,
                        inboundChildChannelInitializer: nil)
                    try channel.pipeline.syncOperations.addHandler(ssh)
                    try channel.pipeline.syncOperations.addHandler(SessionHandler(ready: ready))
                }
            }

        let connected = Completion<any Channel>()
        let future = bootstrap.connect(host: endpoint.host, port: endpoint.port)
        future.whenComplete { result in
            switch result {
            case .success(let channel): connected.succeed(channel)
            case .failure(let error): connected.fail(SSHError.unreachable(String(describing: type(of: error))))
            }
        }
        // Close a socket that finishes connecting after we stopped waiting.
        let abandon: @Sendable () -> Void = { future.whenSuccess { $0.close(promise: nil) } }

        do {
            return try await withTimeout(timeouts.connect, "connect") {
                let channel = try await connected.value()
                try await ready.value()
                return channel
            }
        } catch {
            abandon()
            throw error
        }
    }

    private static func withChild<T: Sendable>(
        of parent: any Channel,
        type: SSHChannelType,
        setup: @escaping @Sendable (any Channel) throws -> Void,
        use: (any Channel) async throws -> T
    ) async throws -> T {
        let promise = parent.eventLoop.makePromise(of: (any Channel).self)
        parent.eventLoop.execute {
            do {
                let ssh = try parent.pipeline.syncOperations.handler(type: NIOSSHHandler.self)
                ssh.createChannel(promise, channelType: type) { child, _ in
                    child.eventLoop.makeCompletedFuture { try setup(child) }
                }
            } catch {
                promise.fail(error)
            }
        }
        let child: any Channel
        do {
            child = try await promise.futureResult.cancellableValue()
        } catch let error as NIOSSHError {
            throw SSHError.channelRefused(String(describing: error.type))
        } catch is CancellationError {
            promise.futureResult.whenSuccess { $0.close(promise: nil) }
            throw CancellationError()
        } catch {
            throw parent.isActive ? SSHError.channelRefused("open") : SSHError.disconnected
        }
        defer { child.close(promise: nil) }
        return try await use(child)
    }
}

extension Duration {
    var nanoseconds: Int64 {
        components.seconds * 1_000_000_000 + components.attoseconds / 1_000_000_000
    }
}
