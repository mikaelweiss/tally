import Foundation
import GRDB

/// Who someone is on a server, and what deleting that account does to each of its workspaces.
public struct Account: Decodable, Sendable {
    public enum Outcome: String, Decodable, Sendable {
        case deleted
        case kept
        case needsAdmin = "needs_admin"
    }

    public struct Place: Decodable, Sendable, Identifiable {
        public let id: String
        public let name: String
        public let outcome: Outcome
    }

    public let email: String
    public let workspaces: [Place]

    public func names(_ outcome: Outcome) -> [String] {
        workspaces.filter { $0.outcome == outcome }.map(\.name)
    }
}

extension TallyAPIClient {
    public func account() async throws -> Account {
        try await request(method: "GET", path: "/api/v1/account", body: Optional<Int>.none)
    }

    public func deleteAccount() async throws {
        try await send("DELETE", "/api/v1/account", body: Optional<Int>.none)
    }
}

extension WorkspaceRepository {
    /// Removes workspaces and everything in them from this device only.
    public func forgetWorkspaces(_ ids: [String]) throws {
        try db.queue.write { _ = try Workspace.deleteAll($0, keys: ids) }
    }
}
