import Foundation
import GRDB

/// A span of time as someone edits it.
public struct TimeSpanEdit: Sendable, Equatable, Identifiable {
    public var id: String
    public var start: Date
    /// `nil` while the timer is running.
    public var end: Date?

    public init(id: String = UUID().uuidString.lowercased(), start: Date, end: Date?) {
        self.id = id
        self.start = start
        self.end = end
    }
}

public struct TimeEntryEdit: Sendable, Equatable {
    public var projectID: String
    public var taskID: String
    public var entryDate: String
    public var notes: String
    public var nonBillable: Bool
    public var spans: [TimeSpanEdit]

    public init(projectID: String, taskID: String, entryDate: String, notes: String, nonBillable: Bool, spans: [TimeSpanEdit]) {
        self.projectID = projectID
        self.taskID = taskID
        self.entryDate = entryDate
        self.notes = notes
        self.nonBillable = nonBillable
        self.spans = spans
    }

    public init(_ detail: TimeEntryDetail) {
        self.init(
            projectID: detail.entry.projectID,
            taskID: detail.entry.taskID,
            entryDate: detail.entry.entryDate,
            notes: detail.entry.notes,
            nonBillable: detail.entry.nonBillable,
            spans: detail.segments.compactMap { seg in
                guard let start = DateFormatting.parseISO(seg.startedAt) else { return nil }
                return TimeSpanEdit(id: seg.id, start: start, end: seg.endedAt.flatMap(DateFormatting.parseISO))
            }
        )
    }
}

struct ResolvedRates {
    var billable: Bool
    var billableCents: Int64
    var costCents: Int64
}

extension WorkspaceRepository {
    /// Approving a week locks all seven days, including the empty ones.
    static func requireOpenWeek(_ db: Database, workspaceID: String, memberID: String, date: String) throws {
        let isApproved = try Bool.fetchOne(db, sql: """
        SELECT EXISTS (
            SELECT 1 FROM timesheet_weeks
            WHERE workspace_id = ? AND member_id = ? AND status = 'approved'
              AND ? BETWEEN week_start_date AND date(week_start_date, '+6 days')
        )
        """, arguments: [workspaceID, memberID, date]) ?? false
        if isApproved {
            throw TallyUserError("That week was already approved. An admin can withdraw the approval.")
        }
    }

    /// Saves an edited entry and its time. Spans missing from the edit are removed.
    public func updateEntry(workspace: Workspace, entryID: String, edit: TimeEntryEdit, now: Date = Date()) throws {
        if edit.spans.contains(where: { ($0.end ?? now) < $0.start }) {
            throw TallyUserError("The end time must be after the start time.")
        }
        let enqueue = workspace.connectionMode != .local
        let nowStr = DateFormatting.iso(now)
        try db.queue.write { db in
            guard var entry = try TimeEntry.fetchOne(db, key: entryID), entry.deletedAt == nil else { return }
            guard !entry.isLocked else {
                throw TallyUserError("This entry is locked because it was already approved or invoiced.")
            }
            if edit.entryDate != entry.entryDate {
                try Self.requireOpenWeek(db, workspaceID: workspace.id, memberID: entry.memberID, date: edit.entryDate)
            }
            let rates = try Self.resolveRates(
                db, workspaceID: workspace.id, memberID: entry.memberID, projectID: edit.projectID,
                taskID: edit.taskID, entryDate: edit.entryDate, nonBillable: edit.nonBillable
            )
            entry.projectID = edit.projectID
            entry.taskID = edit.taskID
            entry.entryDate = edit.entryDate
            entry.notes = edit.notes
            entry.nonBillable = edit.nonBillable
            entry.billable = rates.billable
            entry.billableRateCents = rates.billableCents
            entry.costRateCents = rates.costCents
            try entry.update(db)
            if enqueue {
                try Self.enqueueEntry(db, entry, at: nowStr)
            }

            let existing = try TimeSegment
                .filter(Column("time_entry_id") == entryID && Column("deleted_at") == nil)
                .fetchAll(db)
            let kept = Set(edit.spans.map(\.id))
            for var seg in existing where !kept.contains(seg.id) {
                seg.deletedAt = nowStr
                try seg.update(db)
                if enqueue {
                    try Self.enqueue(db, workspaceID: workspace.id, type: "segment.delete", entityID: entryID, payload: ["segment_id": seg.id], at: nowStr)
                }
            }
            for span in edit.spans {
                let start = DateFormatting.iso(span.start)
                let end = span.end.map(DateFormatting.iso)
                var seg = existing.first { $0.id == span.id }
                    ?? TimeSegment(id: span.id, workspaceID: workspace.id, timeEntryID: entryID, startedAt: start, endedAt: end, source: "manual")
                let isNew = !existing.contains { $0.id == span.id }
                guard isNew || seg.startedAt != start || seg.endedAt != end else { continue }
                seg.startedAt = start
                seg.endedAt = end
                try seg.save(db)
                guard enqueue else { continue }
                if end == nil {
                    try Self.enqueueStart(db, seg, at: nowStr)
                } else {
                    try Self.enqueueSegment(db, seg, at: nowStr)
                }
            }
        }
    }

    /// Records what someone chose to do with time they were away.
    public func applyIdleAdjustment(workspace: Workspace, result: IdleAdjustmentResult, now: Date = Date()) throws {
        let enqueue = workspace.connectionMode != .local
        let nowStr = DateFormatting.iso(now)
        try db.queue.write { db in
            let trimmed = result.updatedOriginalSegment
            try trimmed.update(db)
            if enqueue, let endedAt = trimmed.endedAt {
                try Self.enqueue(
                    db, workspaceID: workspace.id, type: "timer.stop", entityID: trimmed.timeEntryID,
                    payload: ["segment_id": trimmed.id, "ended_at": endedAt], at: nowStr
                )
            }
            if let moved = result.movedIdleSegment {
                try moved.insert(db)
                if enqueue {
                    try Self.enqueueSegment(db, moved, at: nowStr)
                }
            }
            if let continued = result.replacementRunningSegment {
                try continued.insert(db)
                if enqueue {
                    try Self.enqueueStart(db, continued, at: nowStr)
                }
            }
        }
    }

    /// Places a typed duration on the clock: ending now for today, or from 9 AM on any other day.
    static func finishedSegment(minutes: Int64, on entryDate: String, entry: TimeEntry, now: Date) -> TimeSegment {
        let length = Double(minutes * 60)
        let start: Date = if entryDate != DateFormatting.ymd(now),
                             let day = DateFormatting.parseYMD(entryDate),
                             let morning = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: day)
        {
            morning
        } else {
            now.addingTimeInterval(-length)
        }
        return TimeSegment(
            workspaceID: entry.workspaceID,
            timeEntryID: entry.id,
            startedAt: DateFormatting.iso(start),
            endedAt: DateFormatting.iso(start.addingTimeInterval(length)),
            source: "manual"
        )
    }

    static func resolveRates(
        _ db: Database, workspaceID: String, memberID: String, projectID: String,
        taskID: String, entryDate: String, nonBillable: Bool
    ) throws -> ResolvedRates {
        let project = try Project.fetchOne(db, key: projectID)
        let task = try TaskItem.fetchOne(db, key: taskID)
        let member = try WorkspaceMember.fetchOne(db, key: memberID)
        let projectTask = try ProjectTask
            .filter(Column("project_id") == projectID && Column("task_id") == taskID && Column("deleted_at") == nil)
            .fetchOne(db)
        let projectMember = try ProjectMember
            .filter(Column("project_id") == projectID && Column("member_id") == memberID && Column("deleted_at") == nil)
            .fetchOne(db)
        let rate = RateResolver.resolveBillableRate(RateInput(
            projectBillable: project?.billable ?? true,
            projectRateMethod: project?.rateMethod ?? .project,
            projectHourlyRateCents: project?.hourlyRateCents ?? 0,
            projectTaskBillable: projectTask?.billable ?? (task?.defaultBillable ?? true),
            projectTaskRateCents: projectTask?.hourlyRateCents,
            taskDefaultRateCents: task?.defaultHourlyRateCents ?? 0,
            projectMemberRateCents: projectMember?.hourlyRateOverrideCents,
            memberDefaultRateCents: member?.defaultBillableRateCents ?? 0
        ))
        let costs = try MemberCostRate
            .filter(Column("workspace_id") == workspaceID && Column("member_id") == memberID && Column("deleted_at") == nil)
            .fetchAll(db)
            .map { CostRatePoint(effectiveFrom: $0.effectiveFrom, rateCents: $0.rateCents) }
        return ResolvedRates(
            billable: rate.billable && !nonBillable,
            billableCents: nonBillable ? 0 : rate.rateCents,
            costCents: RateResolver.resolveCostRate(history: costs, entryDate: entryDate)
        )
    }

    static func enqueue(_ db: Database, workspaceID: String, type: String, entityID: String, payload: some Encodable, at createdAt: String) throws {
        let data = try JSONEncoder().encode(payload)
        try PendingMutation(
            workspaceID: workspaceID,
            mutationType: type,
            entityID: entityID,
            payloadJSON: String(decoding: data, as: UTF8.self),
            createdAt: createdAt
        ).insert(db)
    }

    static func enqueueEntry(_ db: Database, _ entry: TimeEntry, at createdAt: String) throws {
        struct Payload: Encodable {
            let id, project_id, task_id, entry_date, notes, created_at: String
            let non_billable: Bool
        }
        try enqueue(
            db, workspaceID: entry.workspaceID, type: "entry.upsert", entityID: entry.id,
            payload: Payload(
                id: entry.id, project_id: entry.projectID, task_id: entry.taskID,
                entry_date: entry.entryDate, notes: entry.notes, created_at: entry.createdAt, non_billable: entry.nonBillable
            ),
            at: createdAt
        )
    }

    static func enqueueSegment(_ db: Database, _ seg: TimeSegment, at createdAt: String) throws {
        try enqueue(
            db, workspaceID: seg.workspaceID, type: "segment.upsert", entityID: seg.timeEntryID,
            payload: [
                "segment_id": seg.id, "time_entry_id": seg.timeEntryID,
                "started_at": seg.startedAt, "ended_at": seg.endedAt ?? createdAt, "source": seg.source,
            ],
            at: createdAt
        )
    }

    static func enqueueStart(_ db: Database, _ seg: TimeSegment, at createdAt: String) throws {
        try enqueue(
            db, workspaceID: seg.workspaceID, type: "timer.start", entityID: seg.timeEntryID,
            payload: ["segment_id": seg.id, "time_entry_id": seg.timeEntryID, "started_at": seg.startedAt, "source": seg.source],
            at: createdAt
        )
    }
}
