// SPDX-License-Identifier: MPL-2.0
import Foundation
import InfraTransport

/// Only these fields are ever decoded. Command lines, environment, labels beyond the two
/// Compose names, and mounts can hold secrets and are dropped at the parsing step.
public struct ContainerSummary: Sendable, Equatable, Codable, Identifiable {
    public let id: String
    public let name: String
    public let image: String
    public let state: String
    public let status: String
    public let project: String?
    public let service: String?
}

public enum DockerError: Error, Sendable, Equatable {
    case httpStatus(Int)
    case unsupportedAPI(String)
}

/// "Quick" access: the Docker Engine API over `docker system dial-stdio`.
/// The account behind it can do anything Docker can; read-only is enforced by this app only,
/// which is why this type exposes no method that changes anything.
public struct DockerQuickClient: Sendable {
    public static let newestTestedAPI = (1, 56)
    public static let oldestAPI = (1, 40)

    private let ssh: SSHConnection
    private let command: String

    public init(ssh: SSHConnection, command: String = "docker system dial-stdio") {
        self.ssh = ssh
        self.command = command
    }

    private func get(_ path: String) async throws -> HTTPResponse {
        let response = try await ssh.httpGet(viaCommand: command, path: path)
        guard response.status == 200 else { throw DockerError.httpStatus(response.status) }
        return response
    }

    public func apiVersion() async throws -> String {
        let server = try await get("/_ping").headers["api-version"] ?? ""
        return try Self.negotiate(server: server)
    }

    static func negotiate(server: String) throws -> String {
        let parts = server.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 2, (parts[0], parts[1]) >= oldestAPI else { throw DockerError.unsupportedAPI(server) }
        let chosen = (parts[0], parts[1]) < newestTestedAPI ? (parts[0], parts[1]) : newestTestedAPI
        return "\(chosen.0).\(chosen.1)"
    }

    public func containers() async throws -> [ContainerSummary] {
        let version = try await apiVersion()
        return try Self.decode(try await get("/v\(version)/containers/json?all=1").body)
    }

    static func decode(_ data: Data) throws -> [ContainerSummary] {
        struct Wire: Decodable {
            struct Labels: Decodable {
                let project: String?
                let service: String?
                enum CodingKeys: String, CodingKey {
                    case project = "com.docker.compose.project"
                    case service = "com.docker.compose.service"
                }
            }
            let Id: String
            let Names: [String]
            let Image: String
            let State: String
            let Status: String
            let Labels: Labels?
        }
        return try JSONDecoder().decode([Wire].self, from: data).map {
            ContainerSummary(
                id: String($0.Id.prefix(12)),
                name: String(($0.Names.first ?? "").drop { $0 == "/" }),
                image: $0.Image, state: $0.State, status: $0.Status,
                project: $0.Labels?.project, service: $0.Labels?.service)
        }
    }
}
