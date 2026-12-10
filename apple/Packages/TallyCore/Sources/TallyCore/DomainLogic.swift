import Foundation
import GRDB

public struct RateInput: Sendable {
    public var projectBillable: Bool
    public var projectRateMethod: RateMethod
    public var projectHourlyRateCents: Int64
    public var projectTaskBillable: Bool
    public var projectTaskRateCents: Int64?
    public var taskDefaultRateCents: Int64
    public var projectMemberRateCents: Int64?
    public var memberDefaultRateCents: Int64

    public init(
        projectBillable: Bool,
        projectRateMethod: RateMethod,
        projectHourlyRateCents: Int64 = 0,
        projectTaskBillable: Bool = true,
        projectTaskRateCents: Int64? = nil,
        taskDefaultRateCents: Int64 = 0,
        projectMemberRateCents: Int64? = nil,
        memberDefaultRateCents: Int64 = 0
    ) {
        self.projectBillable = projectBillable
        self.projectRateMethod = projectRateMethod
        self.projectHourlyRateCents = projectHourlyRateCents
        self.projectTaskBillable = projectTaskBillable
        self.projectTaskRateCents = projectTaskRateCents
        self.taskDefaultRateCents = taskDefaultRateCents
        self.projectMemberRateCents = projectMemberRateCents
        self.memberDefaultRateCents = memberDefaultRateCents
    }
}

public struct CostRatePoint: Sendable, Equatable {
    public var effectiveFrom: String
    public var rateCents: Int64

    public init(effectiveFrom: String, rateCents: Int64) {
        self.effectiveFrom = effectiveFrom
        self.rateCents = rateCents
    }
}

public enum RateResolver {
    public static func resolveBillableRate(_ input: RateInput) -> (billable: Bool, rateCents: Int64) {
        guard input.projectBillable && input.projectTaskBillable else {
            return (false, 0)
        }
        switch input.projectRateMethod {
        case .task:
            return (true, input.projectTaskRateCents ?? input.taskDefaultRateCents)
        case .person:
            return (true, input.projectMemberRateCents ?? input.memberDefaultRateCents)
        case .project:
            return (true, input.projectHourlyRateCents)
        }
    }

    public static func resolveCostRate(history: [CostRatePoint], entryDate: String) -> Int64 {
        var bestDate: String?
        var bestRate: Int64 = 0
        for pt in history where pt.effectiveFrom <= entryDate {
            if bestDate == nil || pt.effectiveFrom >= bestDate! {
                bestDate = pt.effectiveFrom
                bestRate = pt.rateCents
            }
        }
        return bestRate
    }
}

public enum TimeMath {
    public static func roundMinutes(_ minutes: Int64, mode: RoundingMode) -> Int64 {
        guard minutes > 0 else { return 0 }
        let inc: Int64
        let roundUp: Bool
        switch mode {
        case .none:
            return minutes
        case .nearest6:
            inc = 6; roundUp = false
        case .nearest15:
            inc = 15; roundUp = false
        case .nearest30:
            inc = 30; roundUp = false
        case .up6:
            inc = 6; roundUp = true
        case .up15:
            inc = 15; roundUp = true
        case .up30:
            inc = 30; roundUp = true
        }
        if roundUp {
            let rem = minutes % inc
            return rem == 0 ? minutes : minutes + (inc - rem)
        }
        return ((minutes + inc / 2) / inc) * inc
    }

    public static func computeLineAmountCents(minutes: Int64, hourlyRateCents: Int64) -> Int64 {
        guard minutes > 0 && hourlyRateCents > 0 else { return 0 }
        return Int64((Double(minutes) * Double(hourlyRateCents) / 60.0).rounded())
    }

    /// Reads what people type for a duration: `1:30`, `1.5`, `1h 30m`, `90m`, or `2`. Plain numbers are hours.
    public static func parseMinutes(_ text: String) -> Int64? {
        let input = text.lowercased().trimmingCharacters(in: .whitespaces)
        guard !input.isEmpty else { return nil }
        if input.contains(":") {
            let parts = input.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 2, let m = Int64(parts[1]), (0..<60).contains(m) else { return nil }
            guard let h = parts[0].isEmpty ? 0 : Int64(parts[0]), h >= 0 else { return nil }
            return h * 60 + m
        }
        if input.contains("h") || input.contains("m") {
            guard let match = input.wholeMatch(of: /(?:(\d+(?:\.\d+)?)\s*h[a-z]*)?\s*(?:(\d+)\s*m[a-z]*)?/) else { return nil }
            let hours = match.1.flatMap { Double($0) } ?? 0
            let minutes = match.2.flatMap { Double($0) } ?? 0
            return Int64((hours * 60 + minutes).rounded())
        }
        guard let hours = Double(input), hours >= 0, hours < 1000 else { return nil }
        return Int64((hours * 60).rounded())
    }

    public static func formatHM(minutes: Int64) -> String {
        let clamped = max(0, minutes)
        let h = clamped / 60
        let m = clamped % 60
        return String(format: "%d:%02d", h, m)
    }
}

public enum IdleAction: Sendable, Equatable {
    case keepAndContinue
    case removeAndContinue
    case removeAndStop
    case moveToNewEntry(newEntryID: String)
}

public struct IdleAdjustmentResult: Sendable, Equatable {
    public var updatedOriginalSegment: TimeSegment
    public var replacementRunningSegment: TimeSegment?
    public var movedIdleSegment: TimeSegment?
}

public enum IdleAdjuster {
    /// Applies one of classic Harvest's four idle-detection choices to a running segment.
    public static func apply(
        action: IdleAction,
        runningSegment: TimeSegment,
        idleStartedAt: Date,
        resumedAt: Date,
        newSegmentID: () -> String = { UUID().uuidString.lowercased() }
    ) -> IdleAdjustmentResult {
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let idleStartStr = fmt.string(from: idleStartedAt)
        let resumedStr = fmt.string(from: resumedAt)

        switch action {
        case .keepAndContinue:
            return IdleAdjustmentResult(
                updatedOriginalSegment: runningSegment,
                replacementRunningSegment: nil,
                movedIdleSegment: nil
            )

        case .removeAndStop:
            var stopped = runningSegment
            stopped.endedAt = idleStartStr
            return IdleAdjustmentResult(
                updatedOriginalSegment: stopped,
                replacementRunningSegment: nil,
                movedIdleSegment: nil
            )

        case .removeAndContinue:
            var trimmed = runningSegment
            trimmed.endedAt = idleStartStr
            let continued = TimeSegment(
                id: newSegmentID(),
                workspaceID: runningSegment.workspaceID,
                timeEntryID: runningSegment.timeEntryID,
                startedAt: resumedStr,
                endedAt: nil,
                source: runningSegment.source
            )
            return IdleAdjustmentResult(
                updatedOriginalSegment: trimmed,
                replacementRunningSegment: continued,
                movedIdleSegment: nil
            )

        case .moveToNewEntry(let newEntryID):
            var trimmed = runningSegment
            trimmed.endedAt = idleStartStr
            let moved = TimeSegment(
                id: newSegmentID(),
                workspaceID: runningSegment.workspaceID,
                timeEntryID: newEntryID,
                startedAt: idleStartStr,
                endedAt: resumedStr,
                source: runningSegment.source
            )
            let continued = TimeSegment(
                id: newSegmentID(),
                workspaceID: runningSegment.workspaceID,
                timeEntryID: runningSegment.timeEntryID,
                startedAt: resumedStr,
                endedAt: nil,
                source: runningSegment.source
            )
            return IdleAdjustmentResult(
                updatedOriginalSegment: trimmed,
                replacementRunningSegment: continued,
                movedIdleSegment: moved
            )
        }
    }
}

public struct SyncDelta: Sendable {
    public var cursor: Int64
    public var entries: [TimeEntry]
    public var segments: [TimeSegment]

    public init(cursor: Int64, entries: [TimeEntry] = [], segments: [TimeSegment] = []) {
        self.cursor = cursor
        self.entries = entries
        self.segments = segments
    }
}

/// Manages local-first writes, offline outbox enqueueing, and safe server sync reconciliation.
public struct LocalSyncStore: Sendable {
    public let db: TallyDatabase

    public init(db: TallyDatabase) {
        self.db = db
    }

    /// Starts a timer on `entryID`, atomically closing the same person's active segment in the workspace
    /// and queueing idempotent outbox mutations when connected to a remote server.
    public func startTimer(
        workspaceID: String,
        entryID: String,
        startedAt: Date,
        source: String = "macos",
        enqueueOutbox: Bool
    ) throws -> TimeSegment {
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let nowStr = fmt.string(from: startedAt)
        let newSeg = TimeSegment(
            id: UUID().uuidString.lowercased(),
            workspaceID: workspaceID,
            timeEntryID: entryID,
            startedAt: nowStr,
            endedAt: nil,
            source: source
        )

        try db.queue.write { db in
            let running = try TimeSegment.fetchAll(db, sql: """
                SELECT time_segments.* FROM time_segments
                JOIN time_entries ON time_entries.id = time_segments.time_entry_id
                WHERE time_segments.workspace_id = ? AND time_segments.ended_at IS NULL AND time_segments.deleted_at IS NULL
                  AND time_entries.member_id = (SELECT member_id FROM time_entries WHERE id = ?)
                """, arguments: [workspaceID, entryID])
            for var seg in running {
                seg.endedAt = nowStr
                try seg.update(db)
            }
            try newSeg.insert(db)

            if enqueueOutbox {
                let payload: [String: String] = [
                    "segment_id": newSeg.id,
                    "time_entry_id": entryID,
                    "started_at": nowStr,
                    "source": source,
                ]
                let data = try JSONEncoder().encode(payload)
                let mut = PendingMutation(
                    workspaceID: workspaceID,
                    mutationType: "timer.start",
                    entityID: entryID,
                    payloadJSON: String(decoding: data, as: UTF8.self),
                    createdAt: nowStr
                )
                try mut.insert(db)
            }
        }
        return newSeg
    }

    /// Applies a server pull delta in one transaction, never overwriting entities that still have
    /// un-acked local mutations in `pending_mutations`.
    public func applyServerDelta(workspaceID: String, delta: SyncDelta) throws {
        try db.queue.write { db in
            let pendingEntityIDs = Set(
                try PendingMutation
                    .filter(Column("workspace_id") == workspaceID)
                    .fetchAll(db)
                    .map(\.entityID)
            )

            for entry in delta.entries where !pendingEntityIDs.contains(entry.id) {
                try entry.save(db)
            }
            for seg in delta.segments where !pendingEntityIDs.contains(seg.timeEntryID) && !pendingEntityIDs.contains(seg.id) {
                try seg.save(db)
            }
            try db.execute(
                sql: "UPDATE workspaces SET last_sync_seq = ? WHERE id = ?",
                arguments: [delta.cursor, workspaceID]
            )
        }
    }
}
