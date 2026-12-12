// SPDX-License-Identifier: MPL-2.0
import CryptoKit
import Foundation
import NIOSSH

/// This device's SSH identity. In the Secure Enclave the private key cannot be read out;
/// what is stored is an opaque handle that only this device can use.
public struct DeviceKey: Sendable {
    public enum Backing: String, Sendable, Codable { case secureEnclave, software }

    public let backing: Backing
    public let nioKey: NIOSSHPrivateKey

    /// OpenSSH form, ready to paste into `authorized_keys`.
    public var publicKey: String { String(openSSHPublicKey: nioKey.publicKey) + " infraforge" }

    private struct Stored: Codable {
        let backing: Backing
        let data: Data
    }

    public static func loadOrCreate(in store: any SecretStore, account: String = "ssh.device-key") throws -> DeviceKey {
        if let data = try store.read(account) {
            // A key that no longer loads (for example after re-signing) must surface as an
            // error, never be silently replaced.
            return try DeviceKey(JSONDecoder().decode(Stored.self, from: data))
        }
        let stored: Stored
        if SecureEnclave.isAvailable {
            stored = Stored(backing: .secureEnclave, data: try SecureEnclave.P256.Signing.PrivateKey().dataRepresentation)
        } else {
            stored = Stored(backing: .software, data: P256.Signing.PrivateKey().rawRepresentation)
        }
        try store.write(JSONEncoder().encode(stored), for: account)
        return try DeviceKey(stored)
    }

    private init(_ stored: Stored) throws {
        backing = stored.backing
        switch stored.backing {
        case .secureEnclave:
            nioKey = NIOSSHPrivateKey(
                secureEnclaveP256Key: try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: stored.data))
        case .software:
            nioKey = NIOSSHPrivateKey(p256Key: try P256.Signing.PrivateKey(rawRepresentation: stored.data))
        }
    }
}
