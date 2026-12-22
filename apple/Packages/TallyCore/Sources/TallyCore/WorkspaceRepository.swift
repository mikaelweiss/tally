import Foundation
import GRDB

public struct TimeEntryDetail: Sendable, Equatable, Identifiable {
    public var id: String {
        entry.id
    }

    public var entry: TimeEntry
    public var clientName: String
    public var projectName: String
    public var taskName: String
    public var memberName: String
    public var segments: [TimeSegment]

    public var runningSegment: TimeSegment? {
        segments.first(where: \.isRunning)
    }

    fileprivate var madeAt: String {
        entry.createdAt.isEmpty ? segments.first?.startedAt ?? "" : entry.createdAt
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

public extension [TimeEntryDetail] {
    /// The order entries were made in. Starting, stopping, and editing never move an entry.
    var inOrderMade: [TimeEntryDetail] {
        sorted { a, b in (a.madeAt, a.id) < (b.madeAt, b.id) }
    }
}

public struct DayTotal: Sendable, Equatable, Identifiable {
    public var id: String {
        dateString
    }

    public var dateString: String
    public var shortLabel: String
    public var dayNumber: String
    public var minutes: Int64
    /// Whether everything tracked this day is approved or invoiced.
    public var isLocked = false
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
        if let d = f1.date(from: str) {
            return d
        }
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
        if profile.companyName.isEmpty {
            profile.companyName = name
        }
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
            for task in defaultTasks {
                try task.insert(db)
            }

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

    /// - Parameter assignedTo: Limits the list to projects this person is on.
    public func listProjects(workspaceID: String, includeArchived: Bool = false, assignedTo memberID: String? = nil) throws -> [Project] {
        try db.queue.read { db in
            var req = Project.filter(Column("workspace_id") == workspaceID && Column("deleted_at") == nil)
            if !includeArchived {
                req = req.filter(Column("archived") == false)
            }
            if let memberID {
                let assigned = try ProjectMember
                    .filter(Column("workspace_id") == workspaceID && Column("member_id") == memberID && Column("deleted_at") == nil)
                    .fetchAll(db)
                    .map(\.projectID)
                req = req.filter(assigned.contains(Column("id")))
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

    /// Saves a cost rate, replacing one that starts on the same day.
    public func saveCostRate(_ rate: MemberCostRate) throws {
        try db.queue.write { db in
            try MemberCostRate
                .filter(Column("member_id") == rate.memberID && Column("effective_from") == rate.effectiveFrom && Column("id") != rate.id)
                .deleteAll(db)
            try rate.save(db)
        }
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
            let clientsByID = try Dictionary(uniqueKeysWithValues: Client.filter(Column("workspace_id") == workspaceID).fetchAll(db).map { ($0.id, $0) })
            let projectsByID = try Dictionary(uniqueKeysWithValues: Project.filter(Column("workspace_id") == workspaceID).fetchAll(db).map { ($0.id, $0) })
            let tasksByID = try Dictionary(uniqueKeysWithValues: TaskItem.filter(Column("workspace_id") == workspaceID).fetchAll(db).map { ($0.id, $0) })
            let membersByID = try Dictionary(uniqueKeysWithValues: WorkspaceMember.filter(Column("workspace_id") == workspaceID).fetchAll(db).map { ($0.id, $0) })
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

    /// The timer this person has running. Admins also receive their team's running timers, so this never looks at anyone else.
    public func activeTimer(workspaceID: String, memberID: String) throws -> TimeEntryDetail? {
        try db.queue.read { db in
            guard let runningSeg = try TimeSegment.fetchOne(db, sql: """
            SELECT time_segments.* FROM time_segments
            JOIN time_entries ON time_entries.id = time_segments.time_entry_id
            WHERE time_segments.workspace_id = ? AND time_segments.ended_at IS NULL AND time_segments.deleted_at IS NULL
              AND time_entries.member_id = ? AND time_entries.deleted_at IS NULL
            """, arguments: [workspaceID, memberID]),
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

    public func weekTotals(workspaceID: String, memberID: String, anchorDate: Date, weekStartDay: Int, asOf now: Date = Date()) throws -> (days: [DayTotal], totalMinutes: Int64) {
        let cal = Calendar.current
        let start = DateFormatting.weekStart(for: anchorDate, weekStartDay: weekStartDay, calendar: cal)
        let end = cal.date(byAdding: .day, value: 6, to: start) ?? start
        let all = try entries(workspaceID: workspaceID, fromDate: DateFormatting.ymd(start), toDate: DateFormatting.ymd(end), memberID: memberID)
        let byDate = Dictionary(grouping: all, by: \.entry.entryDate)

        let dayFmt = DateFormatter()
        dayFmt.dateFormat = "EEE"
        let numFmt = DateFormatter()
        numFmt.dateFormat = "d"

        var days: [DayTotal] = []
        var total: Int64 = 0
        for offset in 0 ..< 7 {
            let d = cal.date(byAdding: .day, value: offset, to: start) ?? start
            let key = DateFormatting.ymd(d)
            let tracked = byDate[key] ?? []
            let mins = tracked.reduce(Int64(0)) { $0 + $1.totalMinutes(asOf: now) }
            total += mins
            days.append(DayTotal(dateString: key, shortLabel: dayFmt.string(from: d), dayNumber: numFmt.string(from: d), minutes: mins, isLocked: !tracked.isEmpty && tracked.allSatisfy(\.entry.isLocked)))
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
        nonBillable: Bool = false,
        initialMinutes: Int64? = nil,
        startImmediately: Bool = false,
        source: String = "macos",
        now: Date = Date()
    ) throws -> TimeEntry {
        let enqueue = workspace.connectionMode != .local
        let nowStr = DateFormatting.iso(now)
        var createdEntry: TimeEntry?

        try db.queue.write { db in
            try Self.requireOpenWeek(db, workspaceID: workspace.id, memberID: workspace.currentMemberID, date: entryDate)
            let rates = try Self.resolveRates(db, workspaceID: workspace.id, memberID: workspace.currentMemberID, projectID: projectID, taskID: taskID, entryDate: entryDate, nonBillable: nonBillable)
            let entry = TimeEntry(
                workspaceID: workspace.id,
                memberID: workspace.currentMemberID,
                projectID: projectID,
                taskID: taskID,
                entryDate: entryDate,
                notes: notes,
                billable: rates.billable,
                nonBillable: nonBillable,
                billableRateCents: rates.billableCents,
                costRateCents: rates.costCents,
                createdAt: nowStr
            )
            try entry.insert(db)
            createdEntry = entry

            if enqueue {
                try Self.enqueueEntry(db, entry, at: nowStr)
            }
            if let mins = initialMinutes, mins > 0 {
                let seg = Self.finishedSegment(minutes: mins, on: entryDate, entry: entry, now: now)
                try seg.insert(db)
                if enqueue {
                    try Self.enqueueSegment(db, seg, at: nowStr)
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
        let projectsByID = try Dictionary(uniqueKeysWithValues: listProjects(workspaceID: workspaceID, includeArchived: true).map { ($0.id, $0) })

        let filtered = all.filter { d in
            if let projectID, d.entry.projectID != projectID {
                return false
            }
            if let clientID, projectsByID[d.entry.projectID]?.clientID != clientID {
                return false
            }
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
