import Foundation
import GRDB

public struct TallyUserError: LocalizedError, Sendable {
    public let message: String
    public var errorDescription: String? {
        message
    }

    public init(_ message: String) {
        self.message = message
    }
}

public struct APIErrorPayload: Decodable, Sendable {
    public let code: String?
    public let message: String?
}

public struct BootstrapResponse: Decodable, Sendable {
    public let token: String
    public let userID: String
    public let workspaceID: String
    public let memberID: String
    public let role: MemberRole

    enum CodingKeys: String, CodingKey {
        case token, role
        case userID = "user_id"
        case workspaceID = "workspace_id"
        case memberID = "member_id"
    }
}

public struct OTPVerifyResponse: Decodable, Sendable {
    public let token: String
    public let userID: String
    public let displayName: String
    public let email: String

    enum CodingKeys: String, CodingKey {
        case token, email
        case userID = "user_id"
        case displayName = "display_name"
    }
}

public struct InviteCreateResponse: Decodable, Sendable {
    public let id: String
    public let code: String
    public let role: MemberRole
    public let expiresAt: String

    enum CodingKeys: String, CodingKey {
        case id, code, role
        case expiresAt = "expires_at"
    }
}

public struct HealthResponse: Decodable, Sendable {
    public let ok: Bool
    public let version: String
    public let mode: String
}

public struct SyncPullResponse: Decodable, Sendable {
    public struct Changes: Decodable, Sendable {
        public let members: [WorkspaceMember]
        public let memberCostRates: [MemberCostRate]
        public let clients: [Client]
        public let projects: [Project]
        public let tasks: [TaskItem]
        public let projectTasks: [ProjectTask]
        public let projectMembers: [ProjectMember]
        public let timeEntries: [TimeEntry]
        public let timeSegments: [TimeSegment]
        public let timesheetWeeks: [TimesheetWeek]
        public let invoices: [Invoice]
        public let invoiceLineItems: [InvoiceLineItem]

        enum CodingKeys: String, CodingKey {
            case members, clients, projects, tasks, invoices
            case memberCostRates = "member_cost_rates"
            case projectTasks = "project_tasks"
            case projectMembers = "project_members"
            case timeEntries = "time_entries"
            case timeSegments = "time_segments"
            case timesheetWeeks = "timesheet_weeks"
            case invoiceLineItems = "invoice_line_items"
        }
    }

    public struct Settings: Decodable, Sendable {
        public let name: String
        public let timerMode: TimerMode
        public let weekStartDay: Int
        public let approvalsEnabled: Bool
        public let defaultCurrency: String
        public let idleThresholdMinutes: Int
        public let invoicePrefix: String
        public let nextInvoiceNumber: Int
        public let businessProfileJSON: String

        enum CodingKeys: String, CodingKey {
            case name
            case timerMode = "timer_mode"
            case weekStartDay = "week_start_day"
            case approvalsEnabled = "approvals_enabled"
            case defaultCurrency = "default_currency"
            case idleThresholdMinutes = "idle_threshold_minutes"
            case invoicePrefix = "invoice_prefix"
            case nextInvoiceNumber = "next_invoice_number"
            case businessProfileJSON = "business_profile_json"
        }
    }

    public let cursor: Int64
    public let workspace: Settings
    public let changes: Changes
}

public struct MutationPushResponse: Decodable, Sendable {
    public struct ResultItem: Decodable, Sendable {
        public let mutationID: String
        public let status: String
        public let code: String?
        public let message: String?

        enum CodingKeys: String, CodingKey {
            case status, code, message
            case mutationID = "mutation_id"
        }
    }

    public let results: [ResultItem]
    public let cursor: Int64
}

public struct TallyAPIClient: Sendable {
    public let baseURL: URL
    public let token: String?
    private let session: URLSession

    public init(baseURL: URL, token: String? = nil, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.token = token
        self.session = session
    }

    public func health() async throws -> HealthResponse {
        try await request(method: "GET", path: "/api/v1/health", body: Int?.none)
    }

    public func bootstrap(displayName: String, workspaceName: String, email: String = "") async throws -> BootstrapResponse {
        try await request(method: "POST", path: "/api/v1/auth/bootstrap", body: [
            "display_name": displayName,
            "workspace_name": workspaceName,
            "email": email,
        ])
    }

    public func requestOTP(email: String) async throws {
        struct Ack: Decodable { let sent: Bool }
        let _: Ack = try await request(method: "POST", path: "/api/v1/auth/otp/request", body: ["email": email])
    }

    public func verifyOTP(email: String, code: String, displayName: String) async throws -> OTPVerifyResponse {
        try await request(method: "POST", path: "/api/v1/auth/otp/verify", body: [
            "email": email,
            "code": code,
            "display_name": displayName,
        ])
    }

    public struct RemoteWorkspaceSummary: Decodable, Sendable, Identifiable {
        public let id: String
        public let name: String
        public let memberID: String
        public let role: MemberRole

        enum CodingKeys: String, CodingKey {
            case id, name, role
            case memberID = "member_id"
        }
    }

    public struct CreateWorkspaceResponse: Decodable, Sendable {
        public let id: String
        public let memberID: String
        public let role: MemberRole

        enum CodingKeys: String, CodingKey {
            case id, role
            case memberID = "member_id"
        }
    }

    public func listWorkspaces() async throws -> [RemoteWorkspaceSummary] {
        struct Wrapper: Decodable { let workspaces: [RemoteWorkspaceSummary] }
        let res: Wrapper = try await request(method: "GET", path: "/api/v1/workspaces", body: Int?.none)
        return res.workspaces
    }

    public func createWorkspace(name: String, ownerName: String, defaultCurrency: String = "USD") async throws -> CreateWorkspaceResponse {
        try await request(method: "POST", path: "/api/v1/workspaces", body: [
            "name": name,
            "owner_name": ownerName,
            "default_currency": defaultCurrency,
        ])
    }

    public func createInvite(workspaceID: String, role: MemberRole) async throws -> InviteCreateResponse {
        try await request(method: "POST", path: "/api/v1/workspaces/\(workspaceID)/invites", body: [
            "role": role.rawValue,
        ])
    }

    public func redeemInvite(code: String, displayName: String, deviceName: String) async throws -> BootstrapResponse {
        try await request(method: "POST", path: "/api/v1/auth/invite/redeem", body: [
            "code": code,
            "display_name": displayName,
            "device_name": deviceName,
        ])
    }

    /// Yields each time someone changes the workspace, and once on every connection. Reconnects until the task is cancelled.
    public func changes(workspaceID: String) -> AsyncStream<Void> {
        AsyncStream { continuation in
            let task = Task {
                var wait = 2
                while !Task.isCancelled {
                    var request = URLRequest(url: baseURL.appending(path: "api/v1/workspaces/\(workspaceID)/events"))
                    request.setValue("Bearer \(token ?? "")", forHTTPHeaderField: "Authorization")
                    request.timeoutInterval = 3600
                    if let (bytes, response) = try? await session.bytes(for: request), (response as? HTTPURLResponse)?.statusCode == 200 {
                        wait = 2
                        do {
                            for try await line in bytes.lines where line.hasPrefix("data: ") {
                                continuation.yield()
                            }
                        } catch {}
                    }
                    try? await Task.sleep(for: .seconds(wait))
                    wait = min(30, wait * 2)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func syncPull(workspaceID: String, since: Int64) async throws -> SyncPullResponse {
        try await request(method: "GET", path: "/api/v1/workspaces/\(workspaceID)/sync?since=\(since)", body: Int?.none)
    }

    public func pushMutations(workspaceID: String, mutations: [PendingMutation]) async throws -> MutationPushResponse {
        struct WireMut: Encodable {
            let mutation_id: String
            let type: String
            let payload: AnyRawJSON
        }
        struct Body: Encodable {
            let mutations: [WireMut]
        }
        let items = mutations.map {
            WireMut(mutation_id: $0.id, type: $0.mutationType, payload: AnyRawJSON(raw: $0.payloadJSON))
        }
        return try await request(method: "POST", path: "/api/v1/workspaces/\(workspaceID)/mutations", body: Body(mutations: items))
    }

    public func stopActiveTimer(workspaceID: String) async throws {
        struct Ack: Decodable { let stopped: Bool }
        let _: Ack = try await request(method: "POST", path: "/api/v1/workspaces/\(workspaceID)/timers/stop-active", body: Int?.none)
    }

    public func submitTimesheet(workspaceID: String, weekStart: String) async throws {
        struct Ack: Decodable { let status: String }
        let _: Ack = try await request(method: "POST", path: "/api/v1/workspaces/\(workspaceID)/timesheets/\(weekStart)/submit", body: Int?.none)
    }

    public func approveTimesheet(workspaceID: String, weekStart: String, memberID: String) async throws {
        try await send("POST", "/api/v1/workspaces/\(workspaceID)/timesheets/\(weekStart)/approve", body: ["member_id": memberID])
    }

    public func returnTimesheet(workspaceID: String, weekStart: String, memberID: String, note: String) async throws {
        try await send("POST", "/api/v1/workspaces/\(workspaceID)/timesheets/\(weekStart)/return", body: ["member_id": memberID, "note": note])
    }

    /// Returns whether the server will send the reminders.
    public func registerPushDevice(deviceToken: String, forgottenTimerMinutes: Int) async throws -> Bool {
        struct Req: Encodable {
            let device_token: String
            let platform: String
            let forgotten_timer_minutes: Int
        }
        struct Ack: Decodable { let registered: Bool }
        let ack: Ack = try await request(method: "POST", path: "/api/v1/devices/push", body: Req(
            device_token: deviceToken,
            platform: "ios",
            forgotten_timer_minutes: forgottenTimerMinutes
        ))
        return ack.registered
    }

    public struct ImportWorkspaceResponse: Decodable, Sendable {
        public let workspaceID: String
        public let memberID: String
        public let syncSeq: Int64

        enum CodingKeys: String, CodingKey {
            case workspaceID = "workspace_id"
            case memberID = "member_id"
            case syncSeq = "sync_seq"
        }
    }

    /// Uploads a Local SQLite workspace snapshot to a Self-Hosted or Cloud server atomically.
    public func importLocalWorkspace(from repo: WorkspaceRepository, workspace: Workspace) async throws -> ImportWorkspaceResponse {
        struct Snapshot: Encodable {
            let workspace: Workspace
            let clients: [Client]
            let projects: [Project]
            let tasks: [TaskItem]
            let project_tasks: [ProjectTask]
            let member: WorkspaceMember?
            let member_cost_rates: [MemberCostRate]
            let invoices: [Invoice]
            let invoice_line_items: [InvoiceLineItem]
            let time_entries: [TimeEntry]
            let time_segments: [TimeSegment]
        }
        let clients = try repo.listClients(workspaceID: workspace.id, includeArchived: true)
        let projects = try repo.listProjects(workspaceID: workspace.id, includeArchived: true)
        let tasks = try repo.listTasks(workspaceID: workspace.id, includeArchived: true)
        let invoices = try repo.listInvoices(workspaceID: workspace.id)
        let details = try repo.entries(workspaceID: workspace.id, fromDate: "1970-01-01", toDate: "2999-12-31")
        let entries = details.map(\.entry)
        let segments = details.flatMap(\.segments)

        return try await request(
            method: "POST",
            path: "/api/v1/workspaces/import",
            body: Snapshot(
                workspace: workspace,
                clients: clients,
                projects: projects,
                tasks: tasks,
                project_tasks: projects.flatMap { (try? repo.listProjectTasks(projectID: $0.id)) ?? [] },
                member: repo.listMembers(workspaceID: workspace.id).first { $0.id == workspace.currentMemberID },
                member_cost_rates: repo.listCostRates(workspaceID: workspace.id, memberID: workspace.currentMemberID),
                invoices: invoices,
                invoice_line_items: invoices.flatMap { (try? repo.invoiceLineItems(invoiceID: $0.id)) ?? [] },
                time_entries: entries,
                time_segments: segments
            )
        )
    }

    func send(_ method: String, _ path: String, body: (some Encodable)?) async throws {
        let _: IgnoredResponse = try await request(method: method, path: path, body: body)
    }

    func request<Res: Decodable>(method: String, path: String, body: (some Encodable)?) async throws -> Res {
        guard let url = URL(string: path, relativeTo: baseURL) else {
            throw TallyUserError("The server address is invalid. Check your workspace settings.")
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        if let token, !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONEncoder().encode(body)
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            throw TallyUserError("Could not reach the server. Check your internet connection and try again.")
        }

        guard let http = response as? HTTPURLResponse else {
            throw TallyUserError("Could not reach the server. Please try again.")
        }
        guard (200 ..< 300).contains(http.statusCode) else {
            if let apiErr = try? JSONDecoder().decode(APIErrorPayload.self, from: data),
               let msg = apiErr.message, !msg.isEmpty
            {
                throw TallyUserError(msg)
            }
            throw TallyUserError("That request could not be completed right now. Please try again.")
        }
        return try JSONDecoder().decode(Res.self, from: data)
    }
}

private struct IgnoredResponse: Decodable {}

private struct AnyRawJSON: Encodable {
    let raw: String
    func encode(to encoder: Encoder) throws {
        guard let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data)
        else {
            var container = encoder.singleValueContainer()
            try container.encode([String: String]())
            return
        }
        try encodeAny(obj, to: encoder)
    }

    private func encodeAny(_ value: Any, to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch value {
        case let dict as [String: Any]:
            var keyed = encoder.container(keyedBy: DynamicCodingKey.self)
            for (k, v) in dict {
                try keyed.encode(AnyCodableBox(v), forKey: DynamicCodingKey(stringValue: k)!)
            }
        case let str as String:
            try container.encode(str)
        case let num as NSNumber:
            if CFGetTypeID(num) == CFBooleanGetTypeID() {
                try container.encode(num.boolValue)
            } else {
                try container.encode(num.doubleValue)
            }
        default:
            try container.encodeNil()
        }
    }
}

private struct AnyCodableBox: Encodable {
    let value: Any
    init(_ value: Any) {
        self.value = value
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch value {
        case let s as String: try container.encode(s)
        case let b as Bool: try container.encode(b)
        case let i as Int: try container.encode(i)
        case let d as Double: try container.encode(d)
        default: try container.encodeNil()
        }
    }
}

private struct DynamicCodingKey: CodingKey {
    var stringValue: String
    var intValue: Int? {
        nil
    }

    init?(stringValue: String) {
        self.stringValue = stringValue
    }

    init?(intValue _: Int) {
        nil
    }
}

/// Coordinates the single pull path and FIFO outbox draining.
public actor SyncCoordinator {
    private let db: TallyDatabase
    private let client: TallyAPIClient
    private let workspaceID: String

    public init(db: TallyDatabase, client: TallyAPIClient, workspaceID: String) {
        self.db = db
        self.client = client
        self.workspaceID = workspaceID
    }

    /// Drains pending offline outbox mutations then pulls the latest delta from the server.
    /// Returns any user-facing conflict notices (e.g. an entry locked while offline).
    public func syncNow() async throws -> [String] {
        var notices: [String] = []
        let pending = try await db.queue.read { db in
            try PendingMutation
                .filter(Column("workspace_id") == self.workspaceID)
                .order(Column("created_at").asc, Column.rowID.asc)
                .fetchAll(db)
        }

        if !pending.isEmpty {
            let pushResp = try await client.pushMutations(workspaceID: workspaceID, mutations: pending)
            let batchNotices: [String] = try await db.queue.write { db in
                var found: [String] = []
                for res in pushResp.results where res.code != "server_error" {
                    try PendingMutation.deleteOne(db, key: res.mutationID)
                    if res.status == "rejected", let msg = res.message {
                        found.append(msg)
                    }
                }
                if !found.isEmpty {
                    // The local copy kept a change the server refused, so fetch everything again to undo it.
                    try db.execute(sql: "UPDATE workspaces SET last_sync_seq = 0 WHERE id = ?", arguments: [self.workspaceID])
                }
                return found
            }
            notices.append(contentsOf: batchNotices)
        }

        let lastSeq = try await db.queue.read { db in
            try Workspace.fetchOne(db, key: self.workspaceID)?.lastSyncSeq ?? 0
        }
        let pull = try await client.syncPull(workspaceID: workspaceID, since: lastSeq)
        try await applyFullPull(pull)
        return notices
    }

    private func applyFullPull(_ pull: SyncPullResponse) async throws {
        try await db.queue.write { db in
            let pendingIDs = try Set(
                PendingMutation
                    .filter(Column("workspace_id") == self.workspaceID)
                    .fetchAll(db)
                    .map(\.entityID)
            )
            for m in pull.changes.members {
                try m.save(db)
            }
            for cr in pull.changes.memberCostRates {
                try cr.save(db)
            }
            for c in pull.changes.clients {
                try c.save(db)
            }
            for p in pull.changes.projects {
                try p.save(db)
            }
            for t in pull.changes.tasks {
                try t.save(db)
            }
            for pt in pull.changes.projectTasks {
                try pt.save(db)
            }
            for pm in pull.changes.projectMembers {
                try pm.save(db)
            }
            for inv in pull.changes.invoices {
                try inv.save(db)
            }
            for li in pull.changes.invoiceLineItems {
                try li.save(db)
            }
            for wk in pull.changes.timesheetWeeks {
                try wk.save(db)
            }
            for e in pull.changes.timeEntries where !pendingIDs.contains(e.id) {
                try e.save(db)
            }
            for s in pull.changes.timeSegments where !pendingIDs.contains(s.timeEntryID) && !pendingIDs.contains(s.id) {
                try s.save(db)
            }
            guard var ws = try Workspace.fetchOne(db, key: self.workspaceID) else { return }
            ws.name = pull.workspace.name
            ws.timerMode = pull.workspace.timerMode
            ws.weekStartDay = pull.workspace.weekStartDay
            ws.approvalsEnabled = pull.workspace.approvalsEnabled
            ws.defaultCurrency = pull.workspace.defaultCurrency
            ws.idleThresholdMinutes = pull.workspace.idleThresholdMinutes
            ws.invoicePrefix = pull.workspace.invoicePrefix
            ws.nextInvoiceNumber = pull.workspace.nextInvoiceNumber
            ws.businessProfileJSON = pull.workspace.businessProfileJSON
            if let me = pull.changes.members.first(where: { $0.id == ws.currentMemberID }) {
                ws.currentRole = me.role
            }
            ws.lastSyncSeq = pull.cursor
            try ws.update(db)
        }
    }
}
