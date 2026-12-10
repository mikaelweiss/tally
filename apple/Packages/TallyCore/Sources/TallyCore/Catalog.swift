import Foundation
import GRDB

/// Changes that affect the whole workspace: clients, projects, people, invoices, and settings.
/// A workspace on this Mac changes immediately. A shared one changes on the server first, then syncs back.
public struct WorkspaceCatalog: Sendable {
    private let repo: WorkspaceRepository
    private let workspace: Workspace
    private let api: TallyAPIClient?

    public init(repo: WorkspaceRepository, workspace: Workspace, api: TallyAPIClient?) {
        self.repo = repo
        self.workspace = workspace
        self.api = api
    }

    private var root: String { "/api/v1/workspaces/\(workspace.id)" }

    private func change(local: () throws -> Void, remote: (TallyAPIClient) async throws -> Void) async throws {
        if workspace.connectionMode == .local {
            try local()
            return
        }
        guard let api else {
            throw TallyUserError("Sign in to this workspace again to make changes.")
        }
        try await remote(api)
        _ = try await SyncCoordinator(db: repo.db, client: api, workspaceID: workspace.id).syncNow()
    }

    public func save(_ client: Client) async throws {
        guard !client.name.trimmingCharacters(in: .whitespaces).isEmpty else { throw TallyUserError("Enter a client name.") }
        let exists = try repo.exists(client)
        try await change(
            local: { try repo.saveClient(client) },
            remote: { api in
                try await api.send(exists ? "PATCH" : "POST", exists ? "\(root)/clients/\(client.id)" : "\(root)/clients", body: client)
            }
        )
    }

    public func save(_ project: Project) async throws {
        guard !project.name.trimmingCharacters(in: .whitespaces).isEmpty else { throw TallyUserError("Enter a project name.") }
        let exists = try repo.exists(project)
        try await change(
            local: {
                try repo.saveProject(project)
                try repo.refreshUnlockedRates(workspaceID: workspace.id)
            },
            remote: { api in
                try await api.send(exists ? "PATCH" : "POST", exists ? "\(root)/projects/\(project.id)" : "\(root)/projects", body: project)
            }
        )
    }

    public func save(_ task: TaskItem) async throws {
        guard !task.name.trimmingCharacters(in: .whitespaces).isEmpty else { throw TallyUserError("Enter a task name.") }
        let exists = try repo.exists(task)
        try await change(
            local: {
                try repo.saveTask(task)
                try repo.refreshUnlockedRates(workspaceID: workspace.id)
            },
            remote: { api in
                try await api.send(exists ? "PATCH" : "POST", exists ? "\(root)/tasks/\(task.id)" : "\(root)/tasks", body: task)
            }
        )
    }

    /// Gives a workspace tasks to choose from, and its first project if there's a client for it.
    public func addStarterWork(client: String, project: String, hourlyRateCents: Int64) async throws {
        for name in ["Consulting", "Design", "Development"] {
            try await save(TaskItem(workspaceID: workspace.id, name: name))
        }
        guard !client.isEmpty else { return }
        let first = Client(workspaceID: workspace.id, name: client, currency: workspace.defaultCurrency)
        try await save(first)
        try await save(Project(workspaceID: workspace.id, clientID: first.id, name: project.isEmpty ? "General" : project, hourlyRateCents: hourlyRateCents))
    }

    public func setTask(_ taskID: String, on projectID: String, billable: Bool, hourlyRateCents: Int64?) async throws {
        struct Body: Encodable {
            let billable: Bool
            let hourly_rate_cents: Int64?
        }
        try await change(
            local: {
                try repo.saveProjectTask(workspaceID: workspace.id, projectID: projectID, taskID: taskID, billable: billable, hourlyRateCents: hourlyRateCents)
                try repo.refreshUnlockedRates(workspaceID: workspace.id)
            },
            remote: { try await $0.send("PUT", "\(root)/projects/\(projectID)/tasks/\(taskID)", body: Body(billable: billable, hourly_rate_cents: hourlyRateCents)) }
        )
    }

    public func setMember(_ memberID: String, on projectID: String, assigned: Bool) async throws {
        try await change(
            local: {},
            remote: { try await $0.send(assigned ? "PUT" : "DELETE", "\(root)/projects/\(projectID)/members/\(memberID)", body: [String: String]()) }
        )
    }

    public func save(_ member: WorkspaceMember) async throws {
        struct Body: Encodable {
            let display_name: String
            let role: MemberRole
            let default_billable_rate_cents: Int64
            let active: Bool
        }
        try await change(
            local: {
                try repo.saveMember(member)
                try repo.refreshUnlockedRates(workspaceID: workspace.id)
            },
            remote: {
                try await $0.send("PATCH", "\(root)/members/\(member.id)", body: Body(
                    display_name: member.displayName, role: member.role, default_billable_rate_cents: member.defaultBillableRateCents, active: member.active
                ))
            }
        )
    }

    public func addCostRate(memberID: String, cents: Int64, from date: String) async throws {
        struct Body: Encodable {
            let rate_cents: Int64
            let effective_from: String
        }
        try await change(
            local: {
                try repo.saveCostRate(MemberCostRate(workspaceID: workspace.id, memberID: memberID, rateCents: cents, effectiveFrom: date))
                try repo.refreshUnlockedRates(workspaceID: workspace.id)
            },
            remote: { try await $0.send("POST", "\(root)/members/\(memberID)/cost-rates", body: Body(rate_cents: cents, effective_from: date)) }
        )
    }

    public func save(settings: Workspace) async throws {
        guard !settings.name.trimmingCharacters(in: .whitespaces).isEmpty else { throw TallyUserError("Enter a business name.") }
        struct Body: Encodable {
            var name: String?
            var timer_mode: TimerMode?
            var week_start_day: Int?
            var approvals_enabled: Bool?
            var default_currency: String?
            var idle_threshold_minutes: Int?
            var invoice_prefix: String?
            var next_invoice_number: Int?
            var business_profile_json: String?
        }
        func changed<T: Equatable>(_ field: KeyPath<Workspace, T>) -> T? {
            settings[keyPath: field] == workspace[keyPath: field] ? nil : settings[keyPath: field]
        }
        // Sending only what changed keeps an out-of-date copy from rewinding the team's invoice number.
        let body = Body(
            name: changed(\.name), timer_mode: changed(\.timerMode), week_start_day: changed(\.weekStartDay),
            approvals_enabled: changed(\.approvalsEnabled), default_currency: changed(\.defaultCurrency),
            idle_threshold_minutes: changed(\.idleThresholdMinutes), invoice_prefix: changed(\.invoicePrefix),
            next_invoice_number: changed(\.nextInvoiceNumber), business_profile_json: changed(\.businessProfileJSON)
        )
        try await change(
            local: { try repo.updateWorkspace(settings) },
            remote: { try await $0.send("PATCH", root, body: body) }
        )
    }

    public func createInvoice(_ options: InvoiceOptions) async throws {
        struct Body: Encodable {
            let client_id, from_date, to_date, issue_date, due_date, grouping_mode, rounding_mode, notes: String
            let include_notes: Bool
            let tax_percent_bps: Int64
        }
        try await change(
            local: { _ = try repo.createLocalInvoice(workspace: workspace, options: options) },
            remote: {
                try await $0.send("POST", "\(root)/invoices", body: Body(
                    client_id: options.clientID, from_date: options.fromDate, to_date: options.toDate,
                    issue_date: options.issueDate, due_date: options.dueDate, grouping_mode: options.grouping.rawValue,
                    rounding_mode: options.rounding.rawValue, notes: options.notes, include_notes: options.includeNotes,
                    tax_percent_bps: options.taxPercentBps
                ))
            }
        )
    }

    public func setInvoice(_ invoiceID: String, status: InvoiceStatus) async throws {
        try await change(
            local: { try repo.setLocalInvoiceStatus(invoiceID: invoiceID, status: status) },
            remote: { try await $0.send("PATCH", "\(root)/invoices/\(invoiceID)", body: ["status": status.rawValue]) }
        )
    }

    public func voidInvoice(_ invoiceID: String) async throws {
        try await change(
            local: { try repo.voidLocalInvoice(workspaceID: workspace.id, invoiceID: invoiceID) },
            remote: { try await $0.send("POST", "\(root)/invoices/\(invoiceID)/void", body: [String: String]()) }
        )
    }

    public func submitWeek(_ weekStart: String) async throws {
        try await change(local: {}, remote: { try await $0.submitTimesheet(workspaceID: workspace.id, weekStart: weekStart) })
    }

    public func approveWeek(_ weekStart: String, memberID: String) async throws {
        try await change(local: {}, remote: { try await $0.approveTimesheet(workspaceID: workspace.id, weekStart: weekStart, memberID: memberID) })
    }

    public func returnWeek(_ weekStart: String, memberID: String, note: String) async throws {
        try await change(local: {}, remote: { try await $0.returnTimesheet(workspaceID: workspace.id, weekStart: weekStart, memberID: memberID, note: note) })
    }
}

extension WorkspaceRepository {
    func exists(_ record: some PersistableRecord & Identifiable<String> & TableRecord & FetchableRecord) throws -> Bool {
        try db.queue.read { try type(of: record).filter(key: record.id).fetchCount($0) > 0 }
    }

    public func saveMember(_ member: WorkspaceMember) throws {
        try db.queue.write { try member.save($0) }
    }

    public func listProjectTasks(projectID: String) throws -> [ProjectTask] {
        try db.queue.read { db in
            try ProjectTask.filter(Column("project_id") == projectID && Column("deleted_at") == nil).fetchAll(db)
        }
    }

    public func listProjectMembers(workspaceID: String) throws -> [ProjectMember] {
        try db.queue.read { db in
            try ProjectMember.filter(Column("workspace_id") == workspaceID && Column("deleted_at") == nil).fetchAll(db)
        }
    }

    public func listTimesheetWeeks(workspaceID: String) throws -> [TimesheetWeek] {
        try db.queue.read { db in
            try TimesheetWeek.filter(Column("workspace_id") == workspaceID).order(Column("week_start_date").desc).fetchAll(db)
        }
    }

    func saveProjectTask(workspaceID: String, projectID: String, taskID: String, billable: Bool, hourlyRateCents: Int64?) throws {
        try db.queue.write { db in
            var row = try ProjectTask.filter(Column("project_id") == projectID && Column("task_id") == taskID).fetchOne(db)
                ?? ProjectTask(workspaceID: workspaceID, projectID: projectID, taskID: taskID)
            row.billable = billable
            row.hourlyRateCents = hourlyRateCents
            row.deletedAt = nil
            try row.save(db)
        }
    }

    /// Reapplies the current rate rules to time that is not approved or invoiced.
    public func refreshUnlockedRates(workspaceID: String) throws {
        try db.queue.write { db in
            let open = try TimeEntry.filter(
                Column("workspace_id") == workspaceID && Column("deleted_at") == nil
                    && Column("invoice_id") == nil && Column("locked_reason") == LockedReason.none.rawValue
            ).fetchAll(db)
            for var entry in open {
                let rates = try Self.resolveRates(
                    db, workspaceID: workspaceID, memberID: entry.memberID, projectID: entry.projectID,
                    taskID: entry.taskID, entryDate: entry.entryDate, nonBillable: entry.nonBillable
                )
                entry.billable = rates.billable
                entry.billableRateCents = rates.billableCents
                entry.costRateCents = rates.costCents
                try entry.update(db)
            }
        }
    }

    /// Points a workspace that just moved to a server at its new home. The next sync replaces this Mac's copy of who tracked what.
    public func finishMove(workspace: Workspace, mode: WorkspaceConnectionMode, serverURL: String, memberID: String) throws -> Workspace {
        var moved = workspace
        moved.connectionMode = mode
        moved.serverURL = serverURL
        moved.currentMemberID = memberID
        moved.lastSyncSeq = 0
        try db.queue.write { db in
            try moved.update(db)
            try db.execute(sql: "UPDATE time_entries SET member_id = ? WHERE workspace_id = ?", arguments: [memberID, moved.id])
            // The server gave these new IDs, so this Mac's copies would be duplicates.
            for table in ["member_cost_rates", "project_tasks", "workspace_members"] {
                try db.execute(sql: "DELETE FROM \(table) WHERE workspace_id = ?", arguments: [moved.id])
            }
        }
        return moved
    }
}
