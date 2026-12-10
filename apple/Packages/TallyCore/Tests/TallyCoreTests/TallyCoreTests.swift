import Foundation
import GRDB
import Testing
@testable import TallyCore

@Test func rateResolutionAndEffectiveCostRates() {
    let taskRate = RateResolver.resolveBillableRate(RateInput(
        projectBillable: true,
        projectRateMethod: .task,
        projectTaskBillable: true,
        projectTaskRateCents: 17500,
        taskDefaultRateCents: 14000
    ))
    #expect(taskRate.billable == true)
    #expect(taskRate.rateCents == 17500)

    let nonBillable = RateResolver.resolveBillableRate(RateInput(
        projectBillable: true,
        projectRateMethod: .project,
        projectHourlyRateCents: 15000,
        projectTaskBillable: false
    ))
    #expect(nonBillable.billable == false)
    #expect(nonBillable.rateCents == 0)

    let history = [
        CostRatePoint(effectiveFrom: "2026-01-01", rateCents: 7500),
        CostRatePoint(effectiveFrom: "2026-07-01", rateCents: 9500),
    ]
    #expect(RateResolver.resolveCostRate(history: history, entryDate: "2026-06-30") == 7500)
    #expect(RateResolver.resolveCostRate(history: history, entryDate: "2026-07-01") == 9500)
}

@Test func timeRoundingAndFormatting() {
    #expect(TimeMath.roundMinutes(16, mode: .up15) == 30)
    #expect(TimeMath.roundMinutes(22, mode: .nearest15) == 15)
    #expect(TimeMath.roundMinutes(23, mode: .nearest15) == 30)
    #expect(TimeMath.computeLineAmountCents(minutes: 105, hourlyRateCents: 15000) == 26250)
    #expect(TimeMath.formatHM(minutes: 102) == "1:42")
}

@Test func idleAdjusterAllFourHarvestActions() throws {
    let fmt = ISO8601DateFormatter()
    fmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let started = try #require(fmt.date(from: "2026-12-09T09:00:00.000Z"))
    let idleAt = try #require(fmt.date(from: "2026-12-09T09:15:00.000Z"))
    let resumedAt = try #require(fmt.date(from: "2026-12-09T10:57:00.000Z"))

    let running = TimeSegment(
        id: "seg-1",
        workspaceID: "ws-1",
        timeEntryID: "entry-1",
        startedAt: fmt.string(from: started),
        endedAt: nil
    )

    let kept = IdleAdjuster.apply(action: .keepAndContinue, runningSegment: running, idleStartedAt: idleAt, resumedAt: resumedAt)
    #expect(kept.updatedOriginalSegment.isRunning)
    #expect(kept.replacementRunningSegment == nil)

    let stopped = IdleAdjuster.apply(action: .removeAndStop, runningSegment: running, idleStartedAt: idleAt, resumedAt: resumedAt)
    #expect(stopped.updatedOriginalSegment.endedAt == fmt.string(from: idleAt))
    #expect(stopped.replacementRunningSegment == nil)

    let trimmed = IdleAdjuster.apply(action: .removeAndContinue, runningSegment: running, idleStartedAt: idleAt, resumedAt: resumedAt)
    #expect(trimmed.updatedOriginalSegment.endedAt == fmt.string(from: idleAt))
    #expect(trimmed.replacementRunningSegment?.startedAt == fmt.string(from: resumedAt))
    #expect(trimmed.replacementRunningSegment?.isRunning == true)

    let moved = IdleAdjuster.apply(action: .moveToNewEntry(newEntryID: "entry-meeting"), runningSegment: running, idleStartedAt: idleAt, resumedAt: resumedAt)
    #expect(moved.updatedOriginalSegment.endedAt == fmt.string(from: idleAt))
    #expect(moved.movedIdleSegment?.timeEntryID == "entry-meeting")
    #expect(moved.movedIdleSegment?.startedAt == fmt.string(from: idleAt))
    #expect(moved.movedIdleSegment?.endedAt == fmt.string(from: resumedAt))
    #expect(moved.replacementRunningSegment?.isRunning == true)
}

@Test func offlineOutboxProtectsPendingEditsDuringServerDeltaApply() throws {
    let db = try TallyDatabase.inMemory()
    let store = LocalSyncStore(db: db)

    let ws = Workspace(id: "ws-1", name: "Weiss Solutions", connectionMode: .selfHosted)
    let client = Client(id: "c-1", workspaceID: "ws-1", name: "Northstar")
    let project = Project(id: "p-1", workspaceID: "ws-1", clientID: "c-1", name: "Brand & Web", hourlyRateCents: 15000)
    let task = TaskItem(id: "t-1", workspaceID: "ws-1", name: "Design")
    let e1 = TimeEntry(id: "e-1", workspaceID: "ws-1", memberID: "m-1", projectID: "p-1", taskID: "t-1", entryDate: "2026-12-09", notes: "Local edit")
    let e2 = TimeEntry(id: "e-2", workspaceID: "ws-1", memberID: "m-1", projectID: "p-1", taskID: "t-1", entryDate: "2026-12-09", notes: "Clean entry")

    try db.queue.write { db in
        try ws.insert(db)
        try client.insert(db)
        try project.insert(db)
        try task.insert(db)
        try e1.insert(db)
        try e2.insert(db)
    }

    let t1 = Date(timeIntervalSince1970: 1_765_274_400)
    let t2 = t1.addingTimeInterval(1800)
    let seg1 = try store.startTimer(workspaceID: "ws-1", entryID: "e-1", startedAt: t1, enqueueOutbox: true)
    let seg2 = try store.startTimer(workspaceID: "ws-1", entryID: "e-2", startedAt: t2, enqueueOutbox: false)

    // Starting seg2 must have closed seg1 automatically.
    let reloadedSeg1 = try db.queue.read { try TimeSegment.fetchOne($0, key: seg1.id) }
    #expect(reloadedSeg1?.endedAt != nil)
    #expect(seg2.isRunning)

    // Now apply a server delta modifying BOTH e-1 (which has a pending outbox row) and e-2 (clean).
    // e-1 must keep its local state while e-2 updates and last_sync_seq advances to 42.
    var serverE1 = e1; serverE1.notes = "Stale server copy"
    var serverE2 = e2; serverE2.notes = "Fresh server update"
    try store.applyServerDelta(workspaceID: "ws-1", delta: SyncDelta(cursor: 42, entries: [serverE1, serverE2]))

    let finalE1 = try db.queue.read { try TimeEntry.fetchOne($0, key: "e-1") }
    let finalE2 = try db.queue.read { try TimeEntry.fetchOne($0, key: "e-2") }
    let finalWS = try db.queue.read { try Workspace.fetchOne($0, key: "ws-1") }
    #expect(finalE1?.notes == "Local edit")
    #expect(finalE2?.notes == "Fresh server update")
    #expect(finalWS?.lastSyncSeq == 42)
}

@Test func invoiceBuilderGroupingRoundingAndTotalsParity() {
    let entries = [
        BillableEntryProjection(
            id: "e1", entryDate: "2026-11-02", projectID: "p1", projectName: "Brand & Web",
            taskID: "t1", taskName: "Design", memberID: "m1", memberName: "Mikael",
            notes: "Checkout flow", durationMinutes: 50, billableRateCents: 15000
        ),
        BillableEntryProjection(
            id: "e2", entryDate: "2026-11-03", projectID: "p1", projectName: "Brand & Web",
            taskID: "t1", taskName: "Design", memberID: "m1", memberName: "Mikael",
            notes: "Mobile pass", durationMinutes: 35, billableRateCents: 15000
        ),
    ]
    let totals = InvoiceBuilder.build(
        entries: entries,
        grouping: .task,
        rounding: .up15,
        discountBps: 1000,
        taxBps: 800,
        includeNotes: true
    )
    #expect(totals.lines.count == 1)
    #expect(totals.lines[0].quantityMinutes == 105)
    #expect(totals.subtotalCents == 26250)
    #expect(totals.discountCents == 2625)
    #expect(totals.taxCents == 1890)
    #expect(totals.totalCents == 25515)
}

@Test func localWorkspaceInvoicingVoidingAndReports() throws {
    let db = try TallyDatabase.inMemory()
    let repo = WorkspaceRepository(db: db)

    let ws = try repo.createLocalWorkspace(
        name: "Weiss Solutions",
        ownerName: "Mikael",
        initialClientName: "Northstar Labs",
        initialProjectName: "Brand & Web",
        initialHourlyRateCents: 15000
    )
    let client = try #require(try repo.listClients(workspaceID: ws.id).first)
    let project = try #require(try repo.listProjects(workspaceID: ws.id).first)
    let task = try #require(try repo.listTasks(workspaceID: ws.id).first)

    try repo.saveCostRate(MemberCostRate(
        workspaceID: ws.id,
        memberID: ws.currentMemberID,
        rateCents: 8000,
        effectiveFrom: "2026-01-01"
    ))

    _ = try repo.createEntry(
        workspace: ws,
        projectID: project.id,
        taskID: task.id,
        entryDate: "2026-12-09",
        notes: "Checkout, mobile pass",
        initialMinutes: 120
    )

    let report = try repo.computeReport(workspaceID: ws.id, fromDate: "2026-12-01", toDate: "2026-12-31")
    #expect(report.totalMinutes == 120)
    #expect(report.billableCents == 30000)
    #expect(report.costCents == 16000)
    #expect(report.profitCents == 14000)

    let (inv1, lines1) = try repo.createLocalInvoice(
        workspace: ws,
        clientID: client.id,
        fromDate: "2026-12-01",
        toDate: "2026-12-31",
        issueDate: "2026-12-09",
        dueDate: "2027-01-08",
        grouping: .task,
        rounding: .none,
        includeNotes: true
    )
    #expect(inv1.invoiceNumber == "INV-0001")
    #expect(lines1.count == 1)
    #expect(inv1.totalCents == 30000)

    // Attempting to invoice the same entries again must throw.
    #expect(throws: TallyUserError.self) {
        _ = try repo.createLocalInvoice(
            workspace: ws,
            clientID: client.id,
            fromDate: "2026-12-01",
            toDate: "2026-12-31",
            issueDate: "2026-12-09",
            dueDate: "2027-01-08",
            grouping: .task,
            rounding: .none,
            includeNotes: true
        )
    }

    // Voiding releases entries and next invoice gets INV-0002.
    try repo.voidLocalInvoice(workspaceID: ws.id, invoiceID: inv1.id)
    let (inv2, _) = try repo.createLocalInvoice(
        workspace: ws,
        clientID: client.id,
        fromDate: "2026-12-01",
        toDate: "2026-12-31",
        issueDate: "2026-12-09",
        dueDate: "2027-01-08",
        grouping: .task,
        rounding: .none,
        includeNotes: true
    )
    #expect(inv2.invoiceNumber == "INV-0002")

    // CSV properly quotes notes containing commas.
    let csv = ExportRenderer.renderTimesheetCSV(entries: report.entries)
    #expect(csv.contains("\"Checkout, mobile pass\""))
}
