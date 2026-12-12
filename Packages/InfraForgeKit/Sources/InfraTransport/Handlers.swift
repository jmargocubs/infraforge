// SPDX-License-Identifier: MPL-2.0
import Foundation
import NIOCore
import NIOHTTP1
import NIOSSH

/// Offers the device key exactly once; a second request means it was rejected.
final class KeyAuthDelegate: NIOSSHClientUserAuthenticationDelegate {
    private let username: String
    private let key: NIOSSHPrivateKey
    private let ready: Completion<Void>
    private var offered = false

    init(username: String, key: NIOSSHPrivateKey, ready: Completion<Void>) {
        self.username = username
        self.key = key
        self.ready = ready
    }

    func nextAuthenticationType(
        availableMethods: NIOSSHAvailableUserAuthenticationMethods,
        nextChallengePromise: EventLoopPromise<NIOSSHUserAuthenticationOffer?>
    ) {
        guard !offered, availableMethods.contains(.publicKey) else {
            ready.fail(SSHError.authenticationFailed)
            nextChallengePromise.succeed(nil)
            return
        }
        offered = true
        nextChallengePromise.succeed(
            .init(username: username, serviceName: "", offer: .privateKey(.init(privateKey: key))))
    }
}

/// Accepts only the pinned host key. An unpinned server is reported, never trusted.
final class PinnedHostKeyDelegate: NIOSSHClientServerAuthenticationDelegate {
    private let pinned: HostKey?
    private let ready: Completion<Void>

    init(pinned: HostKey?, ready: Completion<Void>) {
        self.pinned = pinned
        self.ready = ready
    }

    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        let presented = HostKey(hostKey)
        let error: SSHError
        if let pinned {
            if pinned == presented { return validationCompletePromise.succeed() }
            error = .hostKeyChanged(pinned: pinned, presented: presented)
        } else {
            error = .hostKeyUnknown(presented)
        }
        ready.fail(error)
        validationCompletePromise.fail(error)
    }
}

/// Watches the parent connection for authentication success or failure.
final class SessionHandler: ChannelInboundHandler {
    typealias InboundIn = Any
    private let ready: Completion<Void>

    init(ready: Completion<Void>) { self.ready = ready }

    func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
        if event is UserAuthSuccessEvent { ready.succeed(()) }
        context.fireUserInboundEventTriggered(event)
    }

    func errorCaught(context: ChannelHandlerContext, error: any Error) {
        ready.fail(Self.map(error))
        context.close(promise: nil)
    }

    func channelInactive(context: ChannelHandlerContext) {
        ready.fail(SSHError.disconnected)
        context.fireChannelInactive()
    }

    static func map(_ error: any Error) -> any Error {
        if let error = error as? SSHError { return error }
        if let ssh = error as? NIOSSHError {
            let name = String(describing: ssh.type)
            if name.contains("keyExchangeNegotiationFailure") { return SSHError.noCompatibleAlgorithm }
            if name.contains("tcpShutdown") { return SSHError.disconnected }
            return SSHError.protocolFailure(name)
        }
        // Everything else here comes from the socket underneath SSH.
        return SSHError.disconnected
    }
}

/// Collects the output of one remote command.
final class ExecHandler: ChannelDuplexHandler {
    typealias InboundIn = SSHChannelData
    typealias OutboundIn = ByteBuffer
    typealias OutboundOut = SSHChannelData

    private let command: String
    private let limit: Int
    private let done: Completion<CommandResult>
    private var stdout = Data()
    private var stderr = Data()
    private var exitStatus: Int?

    init(command: String, limit: Int, done: Completion<CommandResult>) {
        self.command = command
        self.limit = limit
        self.done = done
    }

    func channelActive(context: ChannelHandlerContext) {
        let request = SSHChannelRequestEvent.ExecRequest(command: command, wantReply: true)
        context.triggerUserOutboundEvent(request, promise: nil)
        context.fireChannelActive()
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let message = unwrapInboundIn(data)
        guard case .byteBuffer(let buffer) = message.data else { return }
        if message.type == .stdErr {
            stderr.append(contentsOf: buffer.readableBytesView)
        } else {
            stdout.append(contentsOf: buffer.readableBytesView)
        }
        if stdout.count + stderr.count > limit {
            done.fail(SSHError.outputTooLarge)
            context.close(promise: nil)
        }
    }

    func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
        if let status = event as? SSHChannelRequestEvent.ExitStatus {
            exitStatus = status.exitStatus
        } else if event is ChannelFailureEvent {
            done.fail(SSHError.channelRefused("exec"))
            context.close(promise: nil)
        }
        context.fireUserInboundEventTriggered(event)
    }

    func errorCaught(context: ChannelHandlerContext, error: any Error) {
        done.fail(SessionHandler.map(error))
        context.close(promise: nil)
    }

    func channelInactive(context: ChannelHandlerContext) {
        // Without an exit status the command did not finish: the connection was lost.
        if let exitStatus {
            done.succeed(CommandResult(stdout: stdout, stderr: stderr, exitStatus: exitStatus))
        } else {
            done.fail(SSHError.disconnected)
        }
        context.fireChannelInactive()
    }
}

/// Presents an SSH channel as a plain byte stream so HTTP can run over it.
/// With `command` set, the stream is that command's stdin and stdout.
final class ByteStreamHandler: ChannelDuplexHandler {
    typealias InboundIn = SSHChannelData
    typealias InboundOut = ByteBuffer
    typealias OutboundIn = ByteBuffer
    typealias OutboundOut = SSHChannelData

    private let command: String?

    init(command: String?) { self.command = command }

    func channelActive(context: ChannelHandlerContext) {
        if let command {
            context.triggerUserOutboundEvent(
                SSHChannelRequestEvent.ExecRequest(command: command, wantReply: false), promise: nil)
        }
        context.fireChannelActive()
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let message = unwrapInboundIn(data)
        guard message.type == .channel, case .byteBuffer(let buffer) = message.data else { return }
        context.fireChannelRead(wrapInboundOut(buffer))
    }

    func write(context: ChannelHandlerContext, data: NIOAny, promise: EventLoopPromise<Void>?) {
        let buffer = unwrapOutboundIn(data)
        context.write(wrapOutboundOut(SSHChannelData(type: .channel, data: .byteBuffer(buffer))), promise: promise)
    }
}

final class HTTPResponseHandler: ChannelInboundHandler {
    typealias InboundIn = HTTPClientResponsePart

    private let limit: Int
    private let done: Completion<HTTPResponse>
    private var head: HTTPResponseHead?
    private var body = Data()

    init(limit: Int, done: Completion<HTTPResponse>) {
        self.limit = limit
        self.done = done
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        switch unwrapInboundIn(data) {
        case .head(let head):
            self.head = head
        case .body(let buffer):
            body.append(contentsOf: buffer.readableBytesView)
            if body.count > limit {
                done.fail(SSHError.outputTooLarge)
                context.close(promise: nil)
            }
        case .end:
            guard let head else { return done.fail(SSHError.protocolFailure("http")) }
            let headers = Dictionary(head.headers.map { ($0.name.lowercased(), $0.value) }) { a, _ in a }
            done.succeed(HTTPResponse(status: Int(head.status.code), headers: headers, body: body))
            context.close(promise: nil)
        }
    }

    func errorCaught(context: ChannelHandlerContext, error: any Error) {
        done.fail(SessionHandler.map(error))
        context.close(promise: nil)
    }

    func channelInactive(context: ChannelHandlerContext) {
        done.fail(SSHError.disconnected)
        context.fireChannelInactive()
    }
}
