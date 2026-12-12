// SPDX-License-Identifier: MPL-2.0
import Foundation
import InfraTransport

/// "Restricted" access: the server runs one fixed script whatever the app asks for, and the
/// script chooses which fields leave the machine. See `server-setup/`.
public struct RestrictedReport: Sendable, Decodable {
    public struct Container: Sendable, Decodable {
        public let id: String
        public let name: String
        public let image: String
        public let state: String
        public let status: String
        public let project: String
        public let service: String
    }

    public let schema: Int
    public let kernel: String
    public let uptimeSeconds: Int?
    public let load1: Double?
    public let memoryTotalKB: Int?
    public let memoryAvailableKB: Int?
    public let diskTotalKB: Int?
    public let diskAvailableKB: Int?
    /// nil means Docker could not be read, which is different from "no containers".
    public let containers: [Container]?

    public static func fetch(over ssh: SSHConnection) async throws -> RestrictedReport {
        let result = try await ssh.run("report")
        guard result.exitStatus == 0 else { throw SSHError.channelRefused("report") }
        return try parse(result.stdout)
    }

    public static func parse(_ data: Data) throws -> RestrictedReport {
        let report = try JSONDecoder().decode(RestrictedReport.self, from: data)
        guard report.schema == 1 else { throw SSHError.protocolFailure("report schema \(report.schema)") }
        return report
    }
}
