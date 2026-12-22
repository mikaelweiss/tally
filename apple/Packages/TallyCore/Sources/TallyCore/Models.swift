import Foundation
import GRDB

public enum TimerMode: String, Codable, Sendable, CaseIterable {
    case duration
    case startEnd = "start_end"
}

public enum MemberRole: String, Codable, Sendable, CaseIterable {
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

    public var displayName: String {
        switch self {
        case .none: "No rounding"
        case .nearest6: "Nearest 6 min"
        case .nearest15: "Nearest 15 min"
        case .nearest30: "Nearest 30 min"
        case .up6: "Up to 6 min"
        case .up15: "Up to 15 min"
        case .up30: "Up to 30 min"
        }
    }
}

public enum GroupingMode: String, Codable, Sendable, CaseIterable {
    case task
    case project
    case person
    case detailed
    case total

    public var displayName: String {
        switch self {
        case .task: "Task"
        case .project: "Project"
        case .person: "Person"
        case .detailed: "Detailed (per entry)"
        case .total: "Single total"
        }
    }
}

public enum TimeLock: Sendable {
    case approved
    case invoiced

    public var label: String {
        switch self {
        case .approved: String(localized: "Approved")
        case .invoiced: String(localized: "Invoiced")
        }
    }

    public var title: String {
        switch self {
        case .approved: String(localized: "This Time Is Approved")
        case .invoiced: String(localized: "This Time Is Invoiced")
        }
    }

    public func explanation(isAdmin: Bool, invoiceNumber: String? = nil) -> String {
        switch (self, isAdmin) {
        case (.approved, true): String(localized: "To change it, withdraw the approval in Team on a Mac.")
        case (.approved, false): String(localized: "To change it, ask an admin to withdraw the approval.")
        case (.invoiced, true):
            if let invoiceNumber {
                String(localized: "It’s on invoice \(invoiceNumber). To change it, void the invoice.")
            } else {
                String(localized: "It’s on an invoice. To change it, void the invoice on a Mac.")
            }
        case (.invoiced, false): String(localized: "It’s on an invoice, so it can’t be changed.")
        }
    }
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

public enum InvoiceStatus: String, Codable, Sendable, CaseIterable {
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

public struct BusinessProfile: Codable, Sendable, Equatable {
    public var companyName: String
    public var email: String
    public var address: String
    public var taxID: String

    public init(companyName: String = "", email: String = "", address: String = "", taxID: String = "") {
        self.companyName = companyName
        self.email = email
        self.address = address
        self.taxID = taxID
    }
}

public struct Workspace: Codable, Sendable, Equatable, Identifiable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "workspaces"

    public var id: String
    public var name: String
    public var connectionMode: WorkspaceConnectionMode
    public var serverURL: String?
    public var currentMemberID: String
    public var currentRole: MemberRole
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

    public var businessProfile: BusinessProfile {
        get {
            guard let data = businessProfileJSON.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode(BusinessProfile.self, from: data)
            else {
                return BusinessProfile(companyName: name)
            }
            return decoded
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                businessProfileJSON = String(decoding: data, as: UTF8.self)
            }
        }
    }

    public init(
        id: String = UUID().uuidString.lowercased(),
        name: String,
        connectionMode: WorkspaceConnectionMode = .local,
        serverURL: String? = nil,
        currentMemberID: String = "local-owner",
        currentRole: MemberRole = .admin,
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
        self.currentMemberID = currentMemberID
        self.currentRole = currentRole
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
        case currentMemberID = "current_member_id"
        case currentRole = "current_role"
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

public struct WorkspaceMember: Codable, Sendable, Equatable, Identifiable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "workspace_members"

    public var id: String
    public var workspaceID: String
    public var userID: String
    public var displayName: String
    public var email: String
    public var role: MemberRole
    public var defaultBillableRateCents: Int64
    public var active: Bool
    public var syncSeq: Int64
    public var deletedAt: String?

    public init(
        id: String = UUID().uuidString.lowercased(),
        workspaceID: String,
        userID: String = UUID().uuidString.lowercased(),
        displayName: String,
        email: String = "",
        role: MemberRole = .member,
        defaultBillableRateCents: Int64 = 0,
        active: Bool = true,
        syncSeq: Int64 = 0,
        deletedAt: String? = nil
    ) {
        self.id = id
        self.workspaceID = workspaceID
        self.userID = userID
        self.displayName = displayName
        self.email = email
        self.role = role
        self.defaultBillableRateCents = defaultBillableRateCents
        self.active = active
        self.syncSeq = syncSeq
        self.deletedAt = deletedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, email, role, active
        case workspaceID = "workspace_id"
        case userID = "user_id"
        case displayName = "display_name"
        case defaultBillableRateCents = "default_billable_rate_cents"
        case syncSeq = "sync_seq"
        case deletedAt = "deleted_at"
    }
}

public struct MemberCostRate: Codable, Sendable, Equatable, Identifiable, FetchableRecord, PersistableRecord {
    /// The start date of a rate that applies to all time.
    public static let always = "2000-01-01"

    public static let databaseTableName = "member_cost_rates"

    public var id: String
    public var workspaceID: String
    public var memberID: String
    public var rateCents: Int64
    public var effectiveFrom: String
    public var syncSeq: Int64
    public var deletedAt: String?

    public init(
        id: String = UUID().uuidString.lowercased(),
        workspaceID: String,
        memberID: String,
        rateCents: Int64,
        effectiveFrom: String,
        syncSeq: Int64 = 0,
        deletedAt: String? = nil
    ) {
        self.id = id
        self.workspaceID = workspaceID
        self.memberID = memberID
        self.rateCents = rateCents
        self.effectiveFrom = effectiveFrom
        self.syncSeq = syncSeq
        self.deletedAt = deletedAt
    }

    enum CodingKeys: String, CodingKey {
        case id
        case workspaceID = "workspace_id"
        case memberID = "member_id"
        case rateCents = "rate_cents"
        case effectiveFrom = "effective_from"
        case syncSeq = "sync_seq"
        case deletedAt = "deleted_at"
    }
}

public struct Client: Codable, Sendable, Equatable, Identifiable, FetchableRecord, PersistableRecord {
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

public struct Project: Codable, Sendable, Equatable, Identifiable, FetchableRecord, PersistableRecord {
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

public struct TaskItem: Codable, Sendable, Equatable, Identifiable, FetchableRecord, PersistableRecord {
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

public struct ProjectTask: Codable, Sendable, Equatable, Identifiable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "project_tasks"

    public var id: String
    public var workspaceID: String
    public var projectID: String
    public var taskID: String
    public var billable: Bool
    public var hourlyRateCents: Int64?
    public var syncSeq: Int64
    public var deletedAt: String?

    public init(
        id: String = UUID().uuidString.lowercased(),
        workspaceID: String,
        projectID: String,
        taskID: String,
        billable: Bool = true,
        hourlyRateCents: Int64? = nil,
        syncSeq: Int64 = 0,
        deletedAt: String? = nil
    ) {
        self.id = id
        self.workspaceID = workspaceID
        self.projectID = projectID
        self.taskID = taskID
        self.billable = billable
        self.hourlyRateCents = hourlyRateCents
        self.syncSeq = syncSeq
        self.deletedAt = deletedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, billable
        case workspaceID = "workspace_id"
        case projectID = "project_id"
        case taskID = "task_id"
        case hourlyRateCents = "hourly_rate_cents"
        case syncSeq = "sync_seq"
        case deletedAt = "deleted_at"
    }
}

public struct ProjectMember: Codable, Sendable, Equatable, Identifiable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "project_members"

    public var id: String
    public var workspaceID: String
    public var projectID: String
    public var memberID: String
    public var hourlyRateOverrideCents: Int64?
    public var syncSeq: Int64
    public var deletedAt: String?

    public init(
        id: String = UUID().uuidString.lowercased(),
        workspaceID: String,
        projectID: String,
        memberID: String,
        hourlyRateOverrideCents: Int64? = nil,
        syncSeq: Int64 = 0,
        deletedAt: String? = nil
    ) {
        self.id = id
        self.workspaceID = workspaceID
        self.projectID = projectID
        self.memberID = memberID
        self.hourlyRateOverrideCents = hourlyRateOverrideCents
        self.syncSeq = syncSeq
        self.deletedAt = deletedAt
    }

    enum CodingKeys: String, CodingKey {
        case id
        case workspaceID = "workspace_id"
        case projectID = "project_id"
        case memberID = "member_id"
        case hourlyRateOverrideCents = "hourly_rate_override_cents"
        case syncSeq = "sync_seq"
        case deletedAt = "deleted_at"
    }
}

public struct TimeEntry: Codable, Sendable, Equatable, Identifiable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "time_entries"

    public var id: String
    public var workspaceID: String
    public var memberID: String
    public var projectID: String
    public var taskID: String
    public var entryDate: String
    public var notes: String
    public var billable: Bool
    /// The person who tracked this marked it as not billable, whatever the project says.
    public var nonBillable: Bool
    public var billableRateCents: Int64
    public var costRateCents: Int64
    public var invoiceID: String?
    public var lockedReason: LockedReason
    public var createdAt: String
    public var syncSeq: Int64
    public var deletedAt: String?

    public var isLocked: Bool {
        lock != nil
    }

    /// Why this time can't change.
    public var lock: TimeLock? {
        if invoiceID != nil || lockedReason == .invoiced {
            return .invoiced
        }
        return lockedReason == .none ? nil : .approved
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
        nonBillable: Bool = false,
        billableRateCents: Int64 = 0,
        costRateCents: Int64 = 0,
        invoiceID: String? = nil,
        lockedReason: LockedReason = .none,
        createdAt: String = "",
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
        self.nonBillable = nonBillable
        self.billableRateCents = billableRateCents
        self.costRateCents = costRateCents
        self.invoiceID = invoiceID
        self.lockedReason = lockedReason
        self.createdAt = createdAt
        self.syncSeq = syncSeq
        self.deletedAt = deletedAt
    }

    /// Servers that predate `non_billable` and `created_at` leave them out.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        workspaceID = try c.decode(String.self, forKey: .workspaceID)
        memberID = try c.decode(String.self, forKey: .memberID)
        projectID = try c.decode(String.self, forKey: .projectID)
        taskID = try c.decode(String.self, forKey: .taskID)
        entryDate = try c.decode(String.self, forKey: .entryDate)
        notes = try c.decode(String.self, forKey: .notes)
        billable = try c.decode(Bool.self, forKey: .billable)
        nonBillable = try c.decodeIfPresent(Bool.self, forKey: .nonBillable) ?? false
        billableRateCents = try c.decode(Int64.self, forKey: .billableRateCents)
        costRateCents = try c.decode(Int64.self, forKey: .costRateCents)
        invoiceID = try c.decodeIfPresent(String.self, forKey: .invoiceID)
        lockedReason = try c.decode(LockedReason.self, forKey: .lockedReason)
        createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
        syncSeq = try c.decode(Int64.self, forKey: .syncSeq)
        deletedAt = try c.decodeIfPresent(String.self, forKey: .deletedAt)
    }

    enum CodingKeys: String, CodingKey {
        case id, notes, billable
        case nonBillable = "non_billable"
        case workspaceID = "workspace_id"
        case memberID = "member_id"
        case projectID = "project_id"
        case taskID = "task_id"
        case entryDate = "entry_date"
        case billableRateCents = "billable_rate_cents"
        case costRateCents = "cost_rate_cents"
        case invoiceID = "invoice_id"
        case lockedReason = "locked_reason"
        case createdAt = "created_at"
        case syncSeq = "sync_seq"
        case deletedAt = "deleted_at"
    }
}

public struct TimeSegment: Codable, Sendable, Equatable, Identifiable, FetchableRecord, PersistableRecord {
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

public struct TimesheetWeek: Codable, Sendable, Equatable, Identifiable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "timesheet_weeks"

    public var id: String
    public var workspaceID: String
    public var memberID: String
    public var weekStartDate: String
    public var status: TimesheetStatus
    public var submittedAt: String?
    public var reviewedBy: String?
    public var reviewedAt: String?
    public var returnNote: String
    public var syncSeq: Int64

    public init(
        id: String = UUID().uuidString.lowercased(),
        workspaceID: String,
        memberID: String,
        weekStartDate: String,
        status: TimesheetStatus = .open,
        submittedAt: String? = nil,
        reviewedBy: String? = nil,
        reviewedAt: String? = nil,
        returnNote: String = "",
        syncSeq: Int64 = 0
    ) {
        self.id = id
        self.workspaceID = workspaceID
        self.memberID = memberID
        self.weekStartDate = weekStartDate
        self.status = status
        self.submittedAt = submittedAt
        self.reviewedBy = reviewedBy
        self.reviewedAt = reviewedAt
        self.returnNote = returnNote
        self.syncSeq = syncSeq
    }

    enum CodingKeys: String, CodingKey {
        case id, status
        case workspaceID = "workspace_id"
        case memberID = "member_id"
        case weekStartDate = "week_start_date"
        case submittedAt = "submitted_at"
        case reviewedBy = "reviewed_by"
        case reviewedAt = "reviewed_at"
        case returnNote = "return_note"
        case syncSeq = "sync_seq"
    }
}

public struct Invoice: Codable, Sendable, Equatable, Identifiable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "invoices"

    public var id: String
    public var workspaceID: String
    public var clientID: String
    public var invoiceNumber: String
    public var status: InvoiceStatus
    public var issueDate: String
    public var dueDate: String
    public var currency: String
    public var groupingMode: GroupingMode
    public var roundingMode: RoundingMode
    public var taxPercentBps: Int64
    public var discountPercentBps: Int64
    public var subtotalCents: Int64
    public var taxCents: Int64
    public var totalCents: Int64
    public var notes: String
    public var sentAt: String?
    public var paidAt: String?
    public var syncSeq: Int64
    public var deletedAt: String?

    public init(
        id: String = UUID().uuidString.lowercased(),
        workspaceID: String,
        clientID: String,
        invoiceNumber: String,
        status: InvoiceStatus = .draft,
        issueDate: String,
        dueDate: String,
        currency: String = "USD",
        groupingMode: GroupingMode = .task,
        roundingMode: RoundingMode = .none,
        taxPercentBps: Int64 = 0,
        discountPercentBps: Int64 = 0,
        subtotalCents: Int64 = 0,
        taxCents: Int64 = 0,
        totalCents: Int64 = 0,
        notes: String = "",
        sentAt: String? = nil,
        paidAt: String? = nil,
        syncSeq: Int64 = 0,
        deletedAt: String? = nil
    ) {
        self.id = id
        self.workspaceID = workspaceID
        self.clientID = clientID
        self.invoiceNumber = invoiceNumber
        self.status = status
        self.issueDate = issueDate
        self.dueDate = dueDate
        self.currency = currency
        self.groupingMode = groupingMode
        self.roundingMode = roundingMode
        self.taxPercentBps = taxPercentBps
        self.discountPercentBps = discountPercentBps
        self.subtotalCents = subtotalCents
        self.taxCents = taxCents
        self.totalCents = totalCents
        self.notes = notes
        self.sentAt = sentAt
        self.paidAt = paidAt
        self.syncSeq = syncSeq
        self.deletedAt = deletedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, status, currency, notes
        case workspaceID = "workspace_id"
        case clientID = "client_id"
        case invoiceNumber = "invoice_number"
        case issueDate = "issue_date"
        case dueDate = "due_date"
        case groupingMode = "grouping_mode"
        case roundingMode = "rounding_mode"
        case taxPercentBps = "tax_percent_bps"
        case discountPercentBps = "discount_percent_bps"
        case subtotalCents = "subtotal_cents"
        case taxCents = "tax_cents"
        case totalCents = "total_cents"
        case sentAt = "sent_at"
        case paidAt = "paid_at"
        case syncSeq = "sync_seq"
        case deletedAt = "deleted_at"
    }
}

public struct InvoiceLineItem: Codable, Sendable, Equatable, Identifiable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "invoice_line_items"

    public var id: String
    public var workspaceID: String
    public var invoiceID: String
    public var sortOrder: Int
    public var description: String
    public var quantityMinutes: Int64
    public var unitRateCents: Int64
    public var amountCents: Int64
    public var syncSeq: Int64

    public init(
        id: String = UUID().uuidString.lowercased(),
        workspaceID: String,
        invoiceID: String,
        sortOrder: Int,
        description: String,
        quantityMinutes: Int64,
        unitRateCents: Int64,
        amountCents: Int64,
        syncSeq: Int64 = 0
    ) {
        self.id = id
        self.workspaceID = workspaceID
        self.invoiceID = invoiceID
        self.sortOrder = sortOrder
        self.description = description
        self.quantityMinutes = quantityMinutes
        self.unitRateCents = unitRateCents
        self.amountCents = amountCents
        self.syncSeq = syncSeq
    }

    enum CodingKeys: String, CodingKey {
        case id, description
        case workspaceID = "workspace_id"
        case invoiceID = "invoice_id"
        case sortOrder = "sort_order"
        case quantityMinutes = "quantity_minutes"
        case unitRateCents = "unit_rate_cents"
        case amountCents = "amount_cents"
        case syncSeq = "sync_seq"
    }
}

public struct PendingMutation: Codable, Sendable, Equatable, Identifiable, FetchableRecord, PersistableRecord {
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
