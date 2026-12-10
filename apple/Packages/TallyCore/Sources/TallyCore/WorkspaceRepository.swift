import Foundation
import GRDB

public struct TimeEntryDetail: Sendable, Equatable, Identifiable {
    public var id: String { entry.id }
    public var entry: TimeEntry
    public var clientName: String
    public var projectName: String
    public var taskName: String
    public var memberName: String
    public var segments: [TimeSegment]

    public var runningSegment: TimeSegment? {
        segments.first(where: \.isRunning)
    }

    public func totalMinutes(asOf now: Date = Date()) -> Int64 {
        let seconds = segments.reduce(0.0) { acc, seg in
            guard seg.deletedAt == nil, let start = DateFormatting.parseISO(seg.startedAt) else { return acc }
            let end = seg.endedAt.flatMap(DateFormatting.parseISO) ?? now
            return acc + max(0, end.timeIntervalSince(start))
        }
        return Int64((seconds / 60.0).rounded())
    }
}

public struct DayTotal: Sendable, Equatable, Identifiable {
    public var id: String { dateString }
    public var dateString: String
    public var shortLabel: String
    public var dayNumber: String
    public var minutes: Int64
}

public struct ReportSummary: Sendable, Equatable {
    public var totalMinutes: Int64
    public var billableMinutes: Int64
    public var billableCents: Int64
    public var uninvoicedCents: Int64
    public var costCents: Int64
    public var profitCents: Int64
    public var entries: [TimeEntryDetail]
}

public enum DateFormatting {
    public static func ymd(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 2026, c.month ?? 1, c.day ?? 1)
    }

    public static func parseYMD(_ str: String, calendar: Calendar = .current) -> Date? {
        let parts = str.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    public static func iso(_ date: Date) -> String {
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fmt.string(from: date)
    }

    public static func parseISO(_ str: String) -> Date? {
        let f1 = ISO8601DateFormatter()
        f1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f1.date(from: str) { return d }
        let f2 = ISO8601DateFormatter()
        f2.formatOptions = [.withInternetDateTime]
        return f2.date(from: str)
    }

    public static func weekStart(for date: Date, weekStartDay: Int = 1, calendar: Calendar = .current) -> Date {
        let startOfDay = calendar.startOfDay(for: date)
        let weekday = calendar.component(.weekday, from: startOfDay) // 1=Sun, 2=Mon...
        let targetWeekday = weekStartDay == 0 ? 1 : 2
        let diff = (weekday - targetWeekday + 7) % 7
        return calendar.date(byAdding: .day, value: -diff, to: startOfDay) ?? startOfDay
    }

    public static func formatCurrency(cents: Int64, currency: String = "USD") -> String {
        let nf = NumberFormatter()
        nf.numberStyle = .currency
        nf.currencyCode = currency
        return nf.string(from: NSNumber(value: Double(cents) / 100.0)) ?? String(format: "$%.2f", Double(cents) / 100.0)
    }
}

public struct WorkspaceRepository: Sendable {
    public let db: TallyDatabase

    public init(db: TallyDatabase) {
        self.db = db
    }

    public func listWorkspaces() throws -> [Workspace] {
        try db.queue.read { try Workspace.order(Column("name").asc).fetchAll($0) }
    }

    public func createLocalWorkspace(
        name: String,
        ownerName: String,
        businessProfile: BusinessProfile = BusinessProfile(),
        initialClientName: String? = nil,
        initialProjectName: String? = nil,
        initialHourlyRateCents: Int64 = 15000
    ) throws -> Workspace {
        let nowStr = DateFormatting.iso(Date())
        let ownerMemberID = UUID().uuidString.lowercased()
        var profile = businessProfile
        if profile.companyName.isEmpty { profile.companyName = name }
        var ws = Workspace(
            name: name,
            connectionMode: .local,
            currentMemberID: ownerMemberID,
            currentRole: .admin,
            updatedAt: nowStr
        )
        ws.businessProfile = profile

        let owner = WorkspaceMember(
            id: ownerMemberID,
            workspaceID: ws.id,
            displayName: ownerName,
            role: .admin,
            defaultBillableRateCents: initialHourlyRateCents
        )

        try db.queue.write { db in
            try ws.insert(db)
            try owner.insert(db)

            let defaultTasks = [
                TaskItem(workspaceID: ws.id, name: "Design", defaultBillable: true, defaultHourlyRateCents: initialHourlyRateCents),
                TaskItem(workspaceID: ws.id, name: "Development", defaultBillable: true, defaultHourlyRateCents: initialHourlyRateCents),
                TaskItem(workspaceID: ws.id, name: "Consulting", defaultBillable: true, defaultHourlyRateCents: initialHourlyRateCents),
            ]
            for task in defaultTasks { try task.insert(db) }

            if let cName = initialClientName?.trimmingCharacters(in: .whitespacesAndNewlines), !cName.isEmpty {
                let client = Client(workspaceID: ws.id, name: cName)
                try client.insert(db)
                let pName = initialProjectName?.trimmingCharacters(in: .whitespacesAndNewlines)
                let project = Project(
                    workspaceID: ws.id,
                    clientID: client.id,
                    name: (pName?.isEmpty == false ? pName! : "General"),
                    billable: true,
                    rateMethod: .project,
                    hourlyRateCents: initialHourlyRateCents
                )
                try project.insert(db)
            }
        }
        return ws
    }

    public func updateWorkspace(_ workspace: Workspace) throws {
        try db.queue.write { try workspace.update($0) }
    }

    public func listClients(workspaceID: String, includeArchived: Bool = false) throws -> [Client] {
        try db.queue.read { db in
            var req = Client.filter(Column("workspace_id") == workspaceID && Column("deleted_at") == nil)
            if !includeArchived {
                req = req.filter(Column("archived") == false)
            }
            return try req.order(Column("name").asc).fetchAll(db)
        }
    }

    public func listProjects(workspaceID: String, includeArchived: Bool = false) throws -> [Project] {
        try db.queue.read { db in
            var req = Project.filter(Column("workspace_id") == workspaceID && Column("deleted_at") == nil)
            if !includeArchived {
                req = req.filter(Column("archived") == false)
            }
            return try req.order(Column("name").asc).fetchAll(db)
        }
    }

    public func listTasks(workspaceID: String, includeArchived: Bool = false) throws -> [TaskItem] {
        try db.queue.read { db in
            var req = TaskItem.filter(Column("workspace_id") == workspaceID && Column("deleted_at") == nil)
            if !includeArchived {
                req = req.filter(Column("archived") == false)
            }
            return try req.order(Column("name").asc).fetchAll(db)
        }
    }

    public func listMembers(workspaceID: String) throws -> [WorkspaceMember] {
        try db.queue.read { db in
            try WorkspaceMember
                .filter(Column("workspace_id") == workspaceID && Column("deleted_at") == nil)
                .order(Column("display_name").asc)
                .fetchAll(db)
        }
    }

    public func listInvoices(workspaceID: String) throws -> [Invoice] {
        try db.queue.read { db in
            try Invoice
                .filter(Column("workspace_id") == workspaceID && Column("deleted_at") == nil)
                .order(Column("issue_date").desc, Column("invoice_number").desc)
                .fetchAll(db)
        }
    }

    public func invoiceLineItems(invoiceID: String) throws -> [InvoiceLineItem] {
        try db.queue.read { db in
            try InvoiceLineItem
                .filter(Column("invoice_id") == invoiceID)
                .order(Column("sort_order").asc)
                .fetchAll(db)
        }
    }

    public func saveClient(_ client: Client) throws {
        try db.queue.write { try client.save($0) }
    }

    public func saveProject(_ project: Project) throws {
        try db.queue.write { try project.save($0) }
    }

    public func saveTask(_ task: TaskItem) throws {
        try db.queue.write { try task.save($0) }
    }

    public func saveCostRate(_ rate: MemberCostRate) throws {
        try db.queue.write { try rate.save($0) }
    }

    public func listCostRates(workspaceID: String, memberID: String) throws -> [MemberCostRate] {
        try db.queue.read { db in
            try MemberCostRate
                .filter(Column("workspace_id") == workspaceID && Column("member_id") == memberID && Column("deleted_at") == nil)
                .order(Column("effective_from").desc)
                .fetchAll(db)
        }
    }

    public func entries(workspaceID: String, fromDate: String, toDate: String, memberID: String? = nil) throws -> [TimeEntryDetail] {
        try db.queue.read { db in
            var req = TimeEntry.filter(
                Column("workspace_id") == workspaceID
                    && Column("deleted_at") == nil
                    && Column("entry_date") >= fromDate
                    && Column("entry_date") <= toDate
            )
            if let memberID {
                req = req.filter(Column("member_id") == memberID)
            }
            let entries = try req.order(Column("entry_date").desc, Column("id").desc).fetchAll(db)
            let clientsByID = Dictionary(uniqueKeysWithValues: try Client.filter(Column("workspace_id") == workspaceID).fetchAll(db).map { ($0.id, $0) })
            let projectsByID = Dictionary(uniqueKeysWithValues: try Project.filter(Column("workspace_id") == workspaceID).fetchAll(db).map { ($0.id, $0) })
            let tasksByID = Dictionary(uniqueKeysWithValues: try TaskItem.filter(Column("workspace_id") == workspaceID).fetchAll(db).map { ($0.id, $0) })
            let membersByID = Dictionary(uniqueKeysWithValues: try WorkspaceMember.filter(Column("workspace_id") == workspaceID).fetchAll(db).map { ($0.id, $0) })
            let allSegs = try TimeSegment
                .filter(Column("workspace_id") == workspaceID && Column("deleted_at") == nil)
                .order(Column("started_at").asc)
                .fetchAll(db)
            let segsByEntry = Dictionary(grouping: allSegs, by: \.timeEntryID)

            return entries.map { entry in
                let proj = projectsByID[entry.projectID]
                let client = proj.flatMap { clientsByID[$0.clientID] }
                let task = tasksByID[entry.taskID]
                let member = membersByID[entry.memberID]
                return TimeEntryDetail(
                    entry: entry,
                    clientName: client?.name ?? "Client",
                    projectName: proj?.name ?? "Project",
                    taskName: task?.name ?? "Task",
                    memberName: member?.displayName ?? "You",
                    segments: segsByEntry[entry.id] ?? []
                )
            }
        }
    }

    public func activeTimer(workspaceID: String) throws -> TimeEntryDetail? {
        try db.queue.read { db in
            guard let runningSeg = try TimeSegment
                .filter(Column("workspace_id") == workspaceID && Column("ended_at") == nil && Column("deleted_at") == nil)
                .fetchOne(db),
                  let entry = try TimeEntry.fetchOne(db, key: runningSeg.timeEntryID),
                  entry.deletedAt == nil else {
                return nil
            }
            let proj = try Project.fetchOne(db, key: entry.projectID)
            let client = try proj.flatMap { try Client.fetchOne(db, key: $0.clientID) }
            let task = try TaskItem.fetchOne(db, key: entry.taskID)
            let member = try WorkspaceMember.fetchOne(db, key: entry.memberID)
            let segs = try TimeSegment
                .filter(Column("time_entry_id") == entry.id && Column("deleted_at") == nil)
                .order(Column("started_at").asc)
                .fetchAll(db)
            return TimeEntryDetail(
                entry: entry,
                clientName: client?.name ?? "Client",
                projectName: proj?.name ?? "Project",
                taskName: task?.name ?? "Task",
                memberName: member?.displayName ?? "You",
                segments: segs
            )
        }
    }

    public func weekTotals(workspaceID: String, anchorDate: Date, weekStartDay: Int, asOf now: Date = Date()) throws -> (days: [DayTotal], totalMinutes: Int64) {
        let cal = Calendar.current
        let start = DateFormatting.weekStart(for: anchorDate, weekStartDay: weekStartDay, calendar: cal)
        let end = cal.date(byAdding: .day, value: 6, to: start) ?? start
        let all = try entries(workspaceID: workspaceID, fromDate: DateFormatting.ymd(start), toDate: DateFormatting.ymd(end))
        let byDate = Dictionary(grouping: all, by: \.entry.entryDate)

        let dayFmt = DateFormatter()
        dayFmt.dateFormat = "EEE"
        let numFmt = DateFormatter()
        numFmt.dateFormat = "d"

        var days: [DayTotal] = []
        var total: Int64 = 0
        for offset in 0..<7 {
            let d = cal.date(byAdding: .day, value: offset, to: start) ?? start
            let key = DateFormatting.ymd(d)
            let mins = (byDate[key] ?? []).reduce(Int64(0)) { $0 + $1.totalMinutes(asOf: now) }
            total += mins
            days.append(DayTotal(dateString: key, shortLabel: dayFmt.string(from: d), dayNumber: numFmt.string(from: d), minutes: mins))
        }
        return (days, total)
    }

    @discardableResult
    public func createEntry(
        workspace: Workspace,
        projectID: String,
        taskID: String,
        entryDate: String,
        notes: String,
        initialMinutes: Int64? = nil,
        startImmediately: Bool = false,
        source: String = "macos",
        now: Date = Date()
    ) throws -> TimeEntry {
        let enqueue = workspace.connectionMode != .local
        let nowStr = DateFormatting.iso(now)
        var createdEntry: TimeEntry?

        try db.queue.write { db in
            let proj = try Project.fetchOne(db, key: projectID)
            let task = try TaskItem.fetchOne(db, key: taskID)
            let member = try WorkspaceMember.fetchOne(db, key: workspace.currentMemberID)
            let pt = try ProjectTask.filter(Column("project_id") == projectID && Column("task_id") == taskID && Column("deleted_at") == nil).fetchOne(db)
            let pm = try ProjectMember.filter(Column("project_id") == projectID && Column("member_id") == workspace.currentMemberID && Column("deleted_at") == nil).fetchOne(db)

            let resolved = RateResolver.resolveBillableRate(RateInput(
                projectBillable: proj?.billable ?? true,
                projectRateMethod: proj?.rateMethod ?? .project,
                projectHourlyRateCents: proj?.hourlyRateCents ?? 0,
                projectTaskBillable: pt?.billable ?? (task?.defaultBillable ?? true),
                projectTaskRateCents: pt?.hourlyRateCents,
                taskDefaultRateCents: task?.defaultHourlyRateCents ?? 0,
                projectMemberRateCents: pm?.hourlyRateOverrideCents,
                memberDefaultRateCents: member?.defaultBillableRateCents ?? 0
            ))
            let costHistory = try MemberCostRate
                .filter(Column("workspace_id") == workspace.id && Column("member_id") == workspace.currentMemberID && Column("deleted_at") == nil)
                .fetchAll(db)
                .map { CostRatePoint(effectiveFrom: $0.effectiveFrom, rateCents: $0.rateCents) }
            let costRate = RateResolver.resolveCostRate(history: costHistory, entryDate: entryDate)

            let entry = TimeEntry(
                workspaceID: workspace.id,
                memberID: workspace.currentMemberID,
                projectID: projectID,
                taskID: taskID,
                entryDate: entryDate,
                notes: notes,
                billable: resolved.billable,
                billableRateCents: resolved.rateCents,
                costRateCents: costRate
            )
            try entry.insert(db)
            createdEntry = entry

            if enqueue {
                let payload: [String: String] = [
                    "id": entry.id,
                    "project_id": entry.projectID,
                    "task_id": entry.taskID,
                    "entry_date": entry.entryDate,
                    "notes": entry.notes,
                ]
                let data = try JSONEncoder().encode(payload)
                try PendingMutation(
                    workspaceID: workspace.id,
                    mutationType: "entry.upsert",
                    entityID: entry.id,
                    payloadJSON: String(decoding: data, as: UTF8.self),
                    createdAt: nowStr
                ).insert(db)
            }

            if let mins = initialMinutes, mins > 0 {
                let start = now.addingTimeInterval(-Double(mins * 60))
                let seg = TimeSegment(
                    workspaceID: workspace.id,
                    timeEntryID: entry.id,
                    startedAt: DateFormatting.iso(start),
                    endedAt: nowStr,
                    source: "manual"
                )
                try seg.insert(db)
                if enqueue {
                    let startPayload = try JSONEncoder().encode([
                        "segment_id": seg.id,
                        "time_entry_id": entry.id,
                        "started_at": seg.startedAt,
                        "source": "manual",
                    ])
                    try PendingMutation(
                        workspaceID: workspace.id,
                        mutationType: "timer.start",
                        entityID: entry.id,
                        payloadJSON: String(decoding: startPayload, as: UTF8.self),
                        createdAt: nowStr
                    ).insert(db)
                    let stopPayload = try JSONEncoder().encode([
                        "segment_id": seg.id,
                        "ended_at": nowStr,
                    ])
                    try PendingMutation(
                        workspaceID: workspace.id,
                        mutationType: "timer.stop",
                        entityID: entry.id,
                        payloadJSON: String(decoding: stopPayload, as: UTF8.self),
                        createdAt: nowStr
                    ).insert(db)
                }
            }
        }

        if startImmediately, let entry = createdEntry {
            let syncStore = LocalSyncStore(db: db)
            _ = try syncStore.startTimer(
                workspaceID: workspace.id,
                entryID: entry.id,
                startedAt: now,
                source: source,
                enqueueOutbox: enqueue
            )
        }
        return createdEntry!
    }

    public func stopRunningTimer(workspace: Workspace, segmentID: String, stoppedAt: Date = Date()) throws {
        let nowStr = DateFormatting.iso(stoppedAt)
        let enqueue = workspace.connectionMode != .local
        try db.queue.write { db in
            guard var seg = try TimeSegment.fetchOne(db, key: segmentID) else { return }
            seg.endedAt = nowStr
            try seg.update(db)
            if enqueue {
                let payload = try JSONEncoder().encode([
                    "segment_id": seg.id,
                    "ended_at": nowStr,
                ])
                try PendingMutation(
                    workspaceID: workspace.id,
                    mutationType: "timer.stop",
                    entityID: seg.timeEntryID,
                    payloadJSON: String(decoding: payload, as: UTF8.self),
                    createdAt: nowStr
                ).insert(db)
            }
        }
    }

    public func deleteEntry(workspace: Workspace, entryID: String, now: Date = Date()) throws {
        let nowStr = DateFormatting.iso(now)
        let enqueue = workspace.connectionMode != .local
        try db.queue.write { db in
            guard var entry = try TimeEntry.fetchOne(db, key: entryID), !entry.isLocked else { return }
            entry.deletedAt = nowStr
            try entry.update(db)
            try db.execute(
                sql: "UPDATE time_segments SET deleted_at = ? WHERE time_entry_id = ? AND deleted_at IS NULL",
                arguments: [nowStr, entryID]
            )
            if enqueue {
                let payload = try JSONEncoder().encode(["id": entryID])
                try PendingMutation(
                    workspaceID: workspace.id,
                    mutationType: "entry.delete",
                    entityID: entryID,
                    payloadJSON: String(decoding: payload, as: UTF8.self),
                    createdAt: nowStr
                ).insert(db)
            }
        }
    }

    public func createLocalInvoice(
        workspace: Workspace,
        clientID: String,
        fromDate: String,
        toDate: String,
        issueDate: String,
        dueDate: String,
        grouping: GroupingMode,
        rounding: RoundingMode,
        includeNotes: Bool,
        taxPercentBps: Int64 = 0,
        discountPercentBps: Int64 = 0,
        notes: String = ""
    ) throws -> (Invoice, [InvoiceLineItem]) {
        let allEntries = try entries(workspaceID: workspace.id, fromDate: fromDate, toDate: toDate)
        let clients = try listClients(workspaceID: workspace.id, includeArchived: true)
        guard let client = clients.first(where: { $0.id == clientID }) else {
            throw TallyUserError("Select a client before creating an invoice.")
        }
        let projectsByID = Dictionary(uniqueKeysWithValues: try listProjects(workspaceID: workspace.id, includeArchived: true).map { ($0.id, $0) })

        let eligible = allEntries.filter { detail in
            guard detail.entry.billable,
                  detail.entry.invoiceID == nil,
                  projectsByID[detail.entry.projectID]?.clientID == clientID else {
                return false
            }
            return detail.totalMinutes() > 0
        }
        guard !eligible.isEmpty else {
            throw TallyUserError("There are no uninvoiced billable entries in that date range.")
        }

        let projections = eligible.map { d in
            BillableEntryProjection(
                id: d.entry.id,
                entryDate: d.entry.entryDate,
                projectID: d.entry.projectID,
                projectName: d.projectName,
                taskID: d.entry.taskID,
                taskName: d.taskName,
                memberID: d.entry.memberID,
                memberName: d.memberName,
                notes: d.entry.notes,
                durationMinutes: d.totalMinutes(),
                billableRateCents: d.entry.billableRateCents
            )
        }
        let computed = InvoiceBuilder.build(
            entries: projections,
            grouping: grouping,
            rounding: rounding,
            discountBps: discountPercentBps,
            taxBps: taxPercentBps,
            includeNotes: includeNotes
        )

        var createdInvoice: Invoice?
        var createdLines: [InvoiceLineItem] = []

        try db.queue.write { db in
            guard var ws = try Workspace.fetchOne(db, key: workspace.id) else { return }
            let numStr = String(format: "%@%04d", ws.invoicePrefix, ws.nextInvoiceNumber)
            ws.nextInvoiceNumber += 1
            try ws.update(db)

            let invoice = Invoice(
                workspaceID: ws.id,
                clientID: client.id,
                invoiceNumber: numStr,
                status: .draft,
                issueDate: issueDate,
                dueDate: dueDate,
                currency: client.currency,
                groupingMode: grouping,
                roundingMode: rounding,
                taxPercentBps: taxPercentBps,
                discountPercentBps: discountPercentBps,
                subtotalCents: computed.subtotalCents,
                taxCents: computed.taxCents,
                totalCents: computed.totalCents,
                notes: notes
            )
            try invoice.insert(db)
            createdInvoice = invoice

            for (idx, line) in computed.lines.enumerated() {
                let item = InvoiceLineItem(
                    workspaceID: ws.id,
                    invoiceID: invoice.id,
                    sortOrder: idx,
                    description: line.description,
                    quantityMinutes: line.quantityMinutes,
                    unitRateCents: line.unitRateCents,
                    amountCents: line.amountCents
                )
                try item.insert(db)
                createdLines.append(item)
            }

            for detail in eligible {
                try db.execute(
                    sql: "UPDATE time_entries SET invoice_id = ?, locked_reason = 'invoiced' WHERE id = ?",
                    arguments: [invoice.id, detail.entry.id]
                )
            }
        }
        return (createdInvoice!, createdLines)
    }

    public func voidLocalInvoice(workspaceID: String, invoiceID: String) throws {
        try db.queue.write { db in
            try db.execute(
                sql: "UPDATE invoices SET status = 'void' WHERE id = ? AND workspace_id = ?",
                arguments: [invoiceID, workspaceID]
            )
            try db.execute(
                sql: "UPDATE time_entries SET invoice_id = NULL, locked_reason = 'none' WHERE workspace_id = ? AND invoice_id = ?",
                arguments: [workspaceID, invoiceID]
            )
        }
    }

    public func computeReport(
        workspaceID: String,
        fromDate: String,
        toDate: String,
        clientID: String? = nil,
        projectID: String? = nil,
        memberID: String? = nil,
        asOf now: Date = Date()
    ) throws -> ReportSummary {
        let all = try entries(workspaceID: workspaceID, fromDate: fromDate, toDate: toDate, memberID: memberID)
        let projectsByID = Dictionary(uniqueKeysWithValues: try listProjects(workspaceID: workspaceID, includeArchived: true).map { ($0.id, $0) })

        let filtered = all.filter { d in
            if let projectID, d.entry.projectID != projectID { return false }
            if let clientID, projectsByID[d.entry.projectID]?.clientID != clientID { return false }
            return true
        }

        var totalMins: Int64 = 0
        var billMins: Int64 = 0
        var billCents: Int64 = 0
        var uninvCents: Int64 = 0
        var costCents: Int64 = 0

        for d in filtered {
            let mins = d.totalMinutes(asOf: now)
            totalMins += mins
            costCents += TimeMath.computeLineAmountCents(minutes: mins, hourlyRateCents: d.entry.costRateCents)
            if d.entry.billable {
                billMins += mins
                let amt = TimeMath.computeLineAmountCents(minutes: mins, hourlyRateCents: d.entry.billableRateCents)
                billCents += amt
                if d.entry.invoiceID == nil {
                    uninvCents += amt
                }
            }
        }
        return ReportSummary(
            totalMinutes: totalMins,
            billableMinutes: billMins,
            billableCents: billCents,
            uninvoicedCents: uninvCents,
            costCents: costCents,
            profitCents: billCents - costCents,
            entries: filtered
        )
    }

    public func pendingMutationCount(workspaceID: String) throws -> Int {
        try db.queue.read { db in
            try PendingMutation.filter(Column("workspace_id") == workspaceID).fetchCount(db)
        }
    }
}
