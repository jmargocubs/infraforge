// SPDX-License-Identifier: MPL-2.0
import Crypto
import Foundation
import NIOSSH

public struct SSHEndpoint: Sendable, Hashable, Codable {
    public var host: String
    public var port: Int
    public var username: String

    public init(host: String, port: Int = 22, username: String) {
        self.host = host
        self.port = port
        self.username = username
    }

    /// Identity used to pin a host key. Independent of the user name.
    public var pinID: String { "[\(host.lowercased())]:\(port)" }
}

/// A server's public host key in OpenSSH form.
public struct HostKey: Sendable, Hashable, Codable {
    public let openSSH: String

    public init(openSSH: String) { self.openSSH = openSSH }
    init(_ key: NIOSSHPublicKey) { openSSH = String(openSSHPublicKey: key) }

    public var algorithm: String { String(openSSH.prefix { $0 != " " }) }

    /// Same form as `ssh-keygen -lf`, so the user can compare it on the server.
    public var fingerprint: String {
        let parts = openSSH.split(separator: " ")
        guard parts.count > 1, let blob = Data(base64Encoded: String(parts[1])) else { return "invalid" }
        let digest = Data(SHA256.hash(data: blob)).base64EncodedString()
        return "SHA256:" + digest.replacingOccurrences(of: "=", with: "")
    }
}

public enum SSHError: Error, Sendable, Equatable {
    case rootNotAllowed
    case unreachable(String)
    case timedOut(String)
    case authenticationFailed
    case hostKeyUnknown(HostKey)
    case hostKeyChanged(pinned: HostKey, presented: HostKey)
    case noCompatibleAlgorithm
    case channelRefused(String)
    case outputTooLarge
    case disconnected
    case protocolFailure(String)

    public var summary: String {
        switch self {
        case .rootNotAllowed: "Signing in as root is not allowed."
        case .unreachable: "The server could not be reached."
        case .timedOut(let op): "Timed out: \(op)."
        case .authenticationFailed: "The server rejected this device's key."
        case .hostKeyUnknown(let key): "Unknown server. Fingerprint \(key.fingerprint)."
        case .hostKeyChanged: "The server's identity has changed. Connection blocked."
        case .noCompatibleAlgorithm: "The server offers no supported algorithm (needs ECDSA or Ed25519 host key and AES-GCM)."
        case .channelRefused: "The server refused this request."
        case .outputTooLarge: "The response was larger than allowed."
        case .disconnected: "The connection dropped."
        case .protocolFailure: "Unexpected SSH response."
        }
    }
}

public struct SSHTimeouts: Sendable {
    public var connect: Duration
    public var operation: Duration

    public init(connect: Duration = .seconds(10), operation: Duration = .seconds(15)) {
        self.connect = connect
        self.operation = operation
    }
}

public struct CommandResult: Sendable {
    public let stdout: Data
    public let stderr: Data
    public let exitStatus: Int?
    public var text: String { String(decoding: stdout, as: UTF8.self) }
}

public struct HTTPResponse: Sendable {
    public let status: Int
    public let headers: [String: String]
    public let body: Data
}
