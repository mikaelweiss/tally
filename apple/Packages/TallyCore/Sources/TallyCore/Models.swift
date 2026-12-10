import Foundation
import GRDB

public enum TimerMode: String, Codable, Sendable, CaseIterable {
    case duration
    case startEnd = "start_end"
}

public enum MemberRole: String, Codable, Sendable {
    case admin
    case member
}

public enum RateMethod: String, Codable, Sendable, CaseIterable {
    case project
    case task
    case person
}

public enum RoundingMode: String, Codable, Sendable, CaseIterable {
    case none
    case nearest6 = "nearest_6"
    case nearest15 = "nearest_15"
    case nearest30 = "nearest_30"
    case up6 = "up_6"
    case up15 = "up_15"
    case up30 = "up_30"
}

public enum GroupingMode: String, Codable, Sendable, CaseIterable {
    case task
    case project
    case person
    case detailed
    case total
}

public enum LockedReason: String, Codable, Sendable {
    case none
    case approved
    case invoiced
    case manual
}

public enum TimesheetStatus: String, Codable, Sendable {
    case open
    case submitted
    case approved
}

public enum InvoiceStatus: String, Codable, Sendable {
    case draft
    case sent
    case paid
    case void
}

public enum WorkspaceConnectionMode: String, Codable, Sendable {
    case local
    case selfHosted = "self_hosted"
    case cloud
}

public struct Workspace: Codable, Sendable, Equatable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "workspaces"

    public var id: String
    public var name: String
    public var connectionMode: WorkspaceConnectionMode
    public var serverURL: String?
    public var timerMode: TimerMode
    public var weekStartDay: Int
    public var approvalsEnabled: Bool
    public var defaultCurrency: String
    public var idleThresholdMinutes: Int
    public var invoicePrefix: String
    public var nextInvoiceNumber: Int
    public var businessProfileJSON: String
    public var lastSyncSeq: Int64
    public var updatedAt: String

    public init(
        id: String = UUID().uuidString.lowercased(),
        name: String,
        connectionMode: WorkspaceConnectionMode = .local,
        serverURL: String? = nil,
        timerMode: TimerMode = .duration,
        weekStartDay: Int = 1,
        approvalsEnabled: Bool = false,
        defaultCurrency: String = "USD",
        idleThresholdMinutes: Int = 15,
        invoicePrefix: String = "INV-",
        nextInvoiceNumber: Int = 1,
        businessProfileJSON: String = "{}",
        lastSyncSeq: Int64 = 0,
        updatedAt: String = ISO8601DateFormatter().string(from: Date())
    ) {
        self.id = id
        self.name = name
        self.connectionMode = connectionMode
        self.serverURL = serverURL
        self.timerMode = timerMode
        self.weekStartDay = weekStartDay
        self.approvalsEnabled = approvalsEnabled
        self.defaultCurrency = defaultCurrency
        self.idleThresholdMinutes = idleThresholdMinutes
        self.invoicePrefix = invoicePrefix
        self.nextInvoiceNumber = nextInvoiceNumber
        self.businessProfileJSON = businessProfileJSON
        self.lastSyncSeq = lastSyncSeq
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, name
        case connectionMode = "connection_mode"
        case serverURL = "server_url"
        case timerMode = "timer_mode"
        case weekStartDay = "week_start_day"
        case approvalsEnabled = "approvals_enabled"
        case defaultCurrency = "default_currency"
        case idleThresholdMinutes = "idle_threshold_minutes"
        case invoicePrefix = "invoice_prefix"
        case nextInvoiceNumber = "next_invoice_number"
        case businessProfileJSON = "business_profile_json"
        case lastSyncSeq = "last_sync_seq"
        case updatedAt = "updated_at"
    }
}

public struct Client: Codable, Sendable, Equatable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "clients"

    public var id: String
    public var workspaceID: String
    public var name: String
    public var address: String
    public var email: String
    public var currency: String
    public var defaultRounding: RoundingMode
    public var archived: Bool
    public var syncSeq: Int64
    public var deletedAt: String?

    public init(
        id: String = UUID().uuidString.lowercased(),
        workspaceID: String,
        name: String,
        address: String = "",
        email: String = "",
        currency: String = "USD",
        defaultRounding: RoundingMode = .none,
        archived: Bool = false,
        syncSeq: Int64 = 0,
        deletedAt: String? = nil
    ) {
        self.id = id
        self.workspaceID = workspaceID
        self.name = name
        self.address = address
        self.email = email
        self.currency = currency
        self.defaultRounding = defaultRounding
        self.archived = archived
        self.syncSeq = syncSeq
        self.deletedAt = deletedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, name, address, email, currency, archived
        case workspaceID = "workspace_id"
        case defaultRounding = "default_rounding"
        case syncSeq = "sync_seq"
        case deletedAt = "deleted_at"
    }
}

public struct Project: Codable, Sendable, Equatable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "projects"

    public var id: String
    public var workspaceID: String
    public var clientID: String
    public var name: String
    public var code: String
    public var billable: Bool
    public var rateMethod: RateMethod
    public var hourlyRateCents: Int64
    public var archived: Bool
    public var syncSeq: Int64
    public var deletedAt: String?

    public init(
        id: String = UUID().uuidString.lowercased(),
        workspaceID: String,
        clientID: String,
        name: String,
        code: String = "",
        billable: Bool = true,
        rateMethod: RateMethod = .project,
        hourlyRateCents: Int64 = 0,
        archived: Bool = false,
        syncSeq: Int64 = 0,
        deletedAt: String? = nil
    ) {
        self.id = id
        self.workspaceID = workspaceID
        self.clientID = clientID
        self.name = name
        self.code = code
        self.billable = billable
        self.rateMethod = rateMethod
        self.hourlyRateCents = hourlyRateCents
        self.archived = archived
        self.syncSeq = syncSeq
        self.deletedAt = deletedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, name, code, billable, archived
        case workspaceID = "workspace_id"
        case clientID = "client_id"
        case rateMethod = "rate_method"
        case hourlyRateCents = "hourly_rate_cents"
        case syncSeq = "sync_seq"
        case deletedAt = "deleted_at"
    }
}

public struct TaskItem: Codable, Sendable, Equatable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "tasks"

    public var id: String
    public var workspaceID: String
    public var name: String
    public var defaultBillable: Bool
    public var defaultHourlyRateCents: Int64
    public var archived: Bool
    public var syncSeq: Int64
    public var deletedAt: String?

    public init(
        id: String = UUID().uuidString.lowercased(),
        workspaceID: String,
        name: String,
        defaultBillable: Bool = true,
        defaultHourlyRateCents: Int64 = 0,
        archived: Bool = false,
        syncSeq: Int64 = 0,
        deletedAt: String? = nil
    ) {
        self.id = id
        self.workspaceID = workspaceID
        self.name = name
        self.defaultBillable = defaultBillable
        self.defaultHourlyRateCents = defaultHourlyRateCents
        self.archived = archived
        self.syncSeq = syncSeq
        self.deletedAt = deletedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, name, archived
        case workspaceID = "workspace_id"
        case defaultBillable = "default_billable"
        case defaultHourlyRateCents = "default_hourly_rate_cents"
        case syncSeq = "sync_seq"
        case deletedAt = "deleted_at"
    }
}

public struct TimeEntry: Codable, Sendable, Equatable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "time_entries"

    public var id: String
    public var workspaceID: String
    public var memberID: String
    public var projectID: String
    public var taskID: String
    public var entryDate: String
    public var notes: String
    public var billable: Bool
    public var billableRateCents: Int64
    public var costRateCents: Int64
    public var invoiceID: String?
    public var lockedReason: LockedReason
    public var syncSeq: Int64
    public var deletedAt: String?

    public var isLocked: Bool {
        lockedReason != .none || invoiceID != nil
    }

    public init(
        id: String = UUID().uuidString.lowercased(),
        workspaceID: String,
        memberID: String,
        projectID: String,
        taskID: String,
        entryDate: String,
        notes: String = "",
        billable: Bool = true,
        billableRateCents: Int64 = 0,
        costRateCents: Int64 = 0,
        invoiceID: String? = nil,
        lockedReason: LockedReason = .none,
        syncSeq: Int64 = 0,
        deletedAt: String? = nil
    ) {
        self.id = id
        self.workspaceID = workspaceID
        self.memberID = memberID
        self.projectID = projectID
        self.taskID = taskID
        self.entryDate = entryDate
        self.notes = notes
        self.billable = billable
        self.billableRateCents = billableRateCents
        self.costRateCents = costRateCents
        self.invoiceID = invoiceID
        self.lockedReason = lockedReason
        self.syncSeq = syncSeq
        self.deletedAt = deletedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, notes, billable
        case workspaceID = "workspace_id"
        case memberID = "member_id"
        case projectID = "project_id"
        case taskID = "task_id"
        case entryDate = "entry_date"
        case billableRateCents = "billable_rate_cents"
        case costRateCents = "cost_rate_cents"
        case invoiceID = "invoice_id"
        case lockedReason = "locked_reason"
        case syncSeq = "sync_seq"
        case deletedAt = "deleted_at"
    }
}

public struct TimeSegment: Codable, Sendable, Equatable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "time_segments"

    public var id: String
    public var workspaceID: String
    public var timeEntryID: String
    public var startedAt: String
    public var endedAt: String?
    public var source: String
    public var syncSeq: Int64
    public var deletedAt: String?

    public var isRunning: Bool {
        endedAt == nil && deletedAt == nil
    }

    public init(
        id: String = UUID().uuidString.lowercased(),
        workspaceID: String,
        timeEntryID: String,
        startedAt: String,
        endedAt: String? = nil,
        source: String = "macos",
        syncSeq: Int64 = 0,
        deletedAt: String? = nil
    ) {
        self.id = id
        self.workspaceID = workspaceID
        self.timeEntryID = timeEntryID
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.source = source
        self.syncSeq = syncSeq
        self.deletedAt = deletedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, source
        case workspaceID = "workspace_id"
        case timeEntryID = "time_entry_id"
        case startedAt = "started_at"
        case endedAt = "ended_at"
        case syncSeq = "sync_seq"
        case deletedAt = "deleted_at"
    }
}

public struct PendingMutation: Codable, Sendable, Equatable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "pending_mutations"

    public var id: String
    public var workspaceID: String
    public var mutationType: String
    public var entityID: String
    public var payloadJSON: String
    public var createdAt: String
    public var attempts: Int
    public var lastError: String?

    public init(
        id: String = UUID().uuidString.lowercased(),
        workspaceID: String,
        mutationType: String,
        entityID: String,
        payloadJSON: String,
        createdAt: String,
        attempts: Int = 0,
        lastError: String? = nil
    ) {
        self.id = id
        self.workspaceID = workspaceID
        self.mutationType = mutationType
        self.entityID = entityID
        self.payloadJSON = payloadJSON
        self.createdAt = createdAt
        self.attempts = attempts
        self.lastError = lastError
    }

    enum CodingKeys: String, CodingKey {
        case id, attempts
        case workspaceID = "workspace_id"
        case mutationType = "mutation_type"
        case entityID = "entity_id"
        case payloadJSON = "payload_json"
        case createdAt = "created_at"
        case lastError = "last_error"
    }
}
