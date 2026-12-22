import Foundation
import GRDB
@testable import TallyCore
import Testing

private struct Studio {
    let db: TallyDatabase
    let repo: WorkspaceRepository
    var ws: Workspace
    let project: Project
    let task: TaskItem

    init(shared: Bool = false) throws {
        db = try TallyDatabase.inMemory()
        repo = WorkspaceRepository(db: db)
        ws = try repo.createLocalWorkspace(name: "Studio", ownerName: "Mikael", initialClientName: "Northstar", initialProjectName: "App", initialHourlyRateCents: 15000)
        project = try #require(try repo.listProjects(workspaceID: ws.id).first)
        task = try #require(try repo.listTasks(workspaceID: ws.id).first)
        if shared {
            ws.connectionMode = .selfHosted
            try repo.updateWorkspace(ws)
        }
    }

    func entry(_ id: String) throws -> TimeEntryDetail {
        try #require(try repo.entries(workspaceID: ws.id, fromDate: "2000-01-01", toDate: "2100-01-01").first { $0.id == id })
    }

    func outbox() throws -> [String] {
        try db.queue.read { try PendingMutation.order(Column("created_at").asc, Column.rowID.asc).fetchAll($0).map(\.mutationType) }
    }
}

@Test func aTeammatesTimerIsNeitherShownNorStopped() throws {
    let s = try Studio(shared: true)
    let theirs = TimeEntry(id: "theirs", workspaceID: s.ws.id, memberID: "dana", projectID: s.project.id, taskID: s.task.id, entryDate: "2026-12-09")
    try s.db.queue.write { db in
        try theirs.insert(db)
        try TimeSegment(id: "dana-live", workspaceID: s.ws.id, timeEntryID: "theirs", startedAt: "2026-12-09T15:00:00Z").insert(db)
    }
    #expect(try s.repo.activeTimer(workspaceID: s.ws.id, memberID: s.ws.currentMemberID) == nil)

    let mine = try s.repo.createEntry(workspace: s.ws, projectID: s.project.id, taskID: s.task.id, entryDate: "2026-12-09", notes: "", startImmediately: true)
    #expect(try s.repo.activeTimer(workspaceID: s.ws.id, memberID: s.ws.currentMemberID)?.id == mine.id)
    #expect(try s.entry("theirs").runningSegment?.id == "dana-live")
}

@Test func addingPastTimeQueuesAFinishedSpanNotATimer() throws {
    let s = try Studio(shared: true)
    let entry = try s.repo.createEntry(workspace: s.ws, projectID: s.project.id, taskID: s.task.id, entryDate: "2026-12-01", notes: "", initialMinutes: 90)
    #expect(try s.outbox() == ["entry.upsert", "segment.upsert"])
    let detail = try s.entry(entry.id)
    #expect(detail.totalMinutes() == 90)
    let start = try #require(detail.segments.first.flatMap { DateFormatting.parseISO($0.startedAt) })
    #expect(DateFormatting.ymd(start) == "2026-12-01")
}

@Test func editingAnEntryReplacesItsTimeAndReprices() throws {
    let s = try Studio(shared: true)
    let entry = try s.repo.createEntry(workspace: s.ws, projectID: s.project.id, taskID: s.task.id, entryDate: "2026-12-08", notes: "", initialMinutes: 60)
    try s.db.queue.write { _ = try PendingMutation.deleteAll($0) }

    let start = Date(timeIntervalSince1970: 1_796_740_000)
    var edit = try TimeEntryEdit(s.entry(entry.id))
    edit.notes = "Homepage"
    edit.nonBillable = true
    edit.spans = [TimeSpanEdit(start: start, end: start.addingTimeInterval(45 * 60))]
    try s.repo.updateEntry(workspace: s.ws, entryID: entry.id, edit: edit)

    let saved = try s.entry(entry.id)
    #expect(saved.totalMinutes() == 45)
    #expect(saved.segments.count == 1)
    #expect(!saved.entry.billable && saved.entry.billableRateCents == 0)
    #expect(try s.outbox() == ["entry.upsert", "segment.delete", "segment.upsert"])

    edit.spans[0].end = start.addingTimeInterval(-60)
    #expect(throws: TallyUserError.self) { try s.repo.updateEntry(workspace: s.ws, entryID: entry.id, edit: edit) }
}

@Test func localRateChangesSkipInvoicedAndWaivedTime() async throws {
    let s = try Studio()
    let client = try #require(try s.repo.listClients(workspaceID: s.ws.id).first)
    let billed = try s.repo.createEntry(workspace: s.ws, projectID: s.project.id, taskID: s.task.id, entryDate: "2026-11-30", notes: "", initialMinutes: 60)
    _ = try s.repo.createLocalInvoice(workspace: s.ws, options: InvoiceOptions(clientID: client.id, fromDate: "2026-11-01", toDate: "2026-11-30", issueDate: "2026-12-01", dueDate: "2026-12-31"))
    let open = try s.repo.createEntry(workspace: s.ws, projectID: s.project.id, taskID: s.task.id, entryDate: "2026-12-08", notes: "", initialMinutes: 60)
    let waived = try s.repo.createEntry(workspace: s.ws, projectID: s.project.id, taskID: s.task.id, entryDate: "2026-12-08", notes: "", nonBillable: true, initialMinutes: 60)

    var project = s.project
    project.hourlyRateCents = 20000
    try await WorkspaceCatalog(repo: s.repo, workspace: s.ws, api: nil).save(project)
    #expect(try s.entry(billed.id).entry.billableRateCents == 15000)
    #expect(try s.entry(open.id).entry.billableRateCents == 20000)
    #expect(try s.entry(waived.id).entry.billable == false)
}

@Test func runningTimersWaitForTheNextInvoice() throws {
    let s = try Studio()
    let client = try #require(try s.repo.listClients(workspaceID: s.ws.id).first)
    let hourAgo = Date().addingTimeInterval(-3600)
    let today = DateFormatting.ymd(hourAgo)
    try s.repo.createEntry(workspace: s.ws, projectID: s.project.id, taskID: s.task.id, entryDate: today, notes: "", startImmediately: true, now: hourAgo)
    let options = InvoiceOptions(clientID: client.id, fromDate: today, toDate: today, issueDate: today, dueDate: today)
    #expect(try s.repo.previewInvoice(workspace: s.ws, options: options).entryIDs.isEmpty)
    #expect(throws: TallyUserError.self) { try s.repo.createLocalInvoice(workspace: s.ws, options: options) }
}

@Test func membersOnlyListProjectsTheyAreOn() throws {
    let s = try Studio(shared: true)
    #expect(try s.repo.listProjects(workspaceID: s.ws.id, assignedTo: "dana").isEmpty)
    try s.db.queue.write { try ProjectMember(workspaceID: s.ws.id, projectID: s.project.id, memberID: "dana").insert($0) }
    #expect(try s.repo.listProjects(workspaceID: s.ws.id, assignedTo: "dana").map(\.id) == [s.project.id])
}

@Test(arguments: [
    ("1:30", 90), ("0:05", 5), (":45", 45), ("1.5", 90), ("2", 120), ("1h 30m", 90), ("90m", 90), ("1.5h", 90), ("2 hours", 120),
] as [(String, Int64)])
func durationsReadTheWayPeopleTypeThem(text: String, minutes: Int64) {
    #expect(TimeMath.parseMinutes(text) == minutes)
}

@Test(arguments: ["", "abc", "1:75", "-2", "1:30:00"])
func nonsenseDurationsAreRefused(text: String) {
    #expect(TimeMath.parseMinutes(text) == nil)
}

@Test func inviteLinksSurviveSharingAndRefuseOtherURLs() throws {
    let link = try InviteLink(server: #require(URL(string: "http://100.84.12.7:8080")), code: "K7QM-2F9X")
    #expect(InviteLink(" \(link.url.absoluteString)\n") == link)
    #expect(InviteLink("https://example.com/join?server=https://a.b&code=1") == nil)
    #expect(InviteLink("tally://join?server=file:///etc/passwd&code=1") == nil)
    #expect(InviteLink("tally://join?server=https://a.b") == nil)
}

@Test func printedInvoicesShowTheirLinesAndEscapeWhatPeopleType() {
    let invoice = Invoice(workspaceID: "w", clientID: "c", invoiceNumber: "INV-0042", issueDate: "2026-12-01", dueDate: "2026-12-31", subtotalCents: 506_000, totalCents: 506_000, notes: "Thanks!")
    let line = InvoiceLineItem(workspaceID: "w", invoiceID: invoice.id, sortOrder: 0, description: "App: Design\nHomepage", quantityMinutes: 1815, unitRateCents: 14000, amountCents: 423_500)
    let html = ExportRenderer.renderInvoiceHTML(
        invoice: invoice, lines: [line], client: Client(workspaceID: "w", name: "<b>Smith & Co</b>"),
        business: BusinessProfile(companyName: "Weiss Solutions", email: "billing@example.com")
    )
    for text in ["App: Design", "Homepage", "30:15", "$140.00", "$4,235.00", "$5,060.00", "INV-0042", "&lt;b&gt;Smith &amp; Co&lt;/b&gt;", "billing@example.com", "Thanks!"] {
        #expect(html.contains(text), "missing \(text)")
    }
    #expect(!html.contains("SQL") && !html.contains("<b>Smith"))
}

@Test func invoicesShowTheTaxRateEvenWhenItRoundsToNothing() {
    let invoice = Invoice(workspaceID: "w", clientID: "c", invoiceNumber: "INV-1", issueDate: "2026-12-01", dueDate: "2026-12-31", taxPercentBps: 850, subtotalCents: 5, taxCents: 0, totalCents: 5)
    let html = ExportRenderer.renderInvoiceHTML(invoice: invoice, lines: [], client: Client(workspaceID: "w", name: "Smith"), business: BusinessProfile(companyName: "Weiss"))
    #expect(html.contains("8.5%"))
}

@Test(arguments: [("8.5", 850), ("8.5%", 850), ("10", 1000), ("0.125", 13)])
func percentagesReadWhatPeopleType(text: String, bps: Int64) {
    #expect(Percent.bps(text) == bps)
}

@Test(arguments: ["", "%", "abc", "1.2.3", "140"])
func percentagesRefuseAnythingElse(text: String) {
    #expect(Percent.bps(text) == nil)
}

@Test func startingATimerAgainLeavesTheEntryWhereItWas() throws {
    let s = try Studio(shared: true)
    let noon = try #require(DateFormatting.parseISO("2026-12-09T19:00:00Z"))
    func add(_ notes: String, minutes: Int64?, after offset: TimeInterval) throws -> TimeEntry {
        try s.repo.createEntry(workspace: s.ws, projectID: s.project.id, taskID: s.task.id, entryDate: "2026-12-09", notes: notes, initialMinutes: minutes, startImmediately: minutes == nil, now: noon + offset)
    }
    let first = try add("first", minutes: nil, after: 0)
    _ = try add("second", minutes: nil, after: 60)
    _ = try add("earlier today, added last", minutes: 240, after: 120)
    _ = try LocalSyncStore(db: s.db).startTimer(workspaceID: s.ws.id, entryID: first.id, startedAt: noon + 180, enqueueOutbox: true)

    let day = try s.repo.entries(workspaceID: s.ws.id, fromDate: "2026-12-09", toDate: "2026-12-09").inOrderMade
    #expect(day.map(\.entry.notes) == ["first", "second", "earlier today, added last"])
}

@Test func onlyApprovedWeeksRefuseNewTime() throws {
    let s = try Studio(shared: true)
    func add(_ date: String) throws -> TimeEntry {
        try s.repo.createEntry(workspace: s.ws, projectID: s.project.id, taskID: s.task.id, entryDate: date, notes: "", initialMinutes: 60)
    }
    var week = TimesheetWeek(id: "week", workspaceID: s.ws.id, memberID: s.ws.currentMemberID, weekStartDate: "2026-12-07", status: .submitted)
    try s.db.queue.write { try week.insert($0) }
    _ = try add("2026-12-13")

    week.status = .approved
    try s.db.queue.write { try week.update($0) }
    #expect(throws: TallyUserError.self) { try add("2026-12-13") }
    let later = try add("2026-12-14")
    var edit = try TimeEntryEdit(s.entry(later.id))
    edit.entryDate = "2026-12-07"
    #expect(throws: TallyUserError.self) { try s.repo.updateEntry(workspace: s.ws, entryID: later.id, edit: edit) }
}

@Test func timeAddedToTomorrowStaysThere() throws {
    let s = try Studio()
    let now = try #require(DateFormatting.parseISO("2026-12-09T18:00:00Z"))
    let entry = try s.repo.createEntry(workspace: s.ws, projectID: s.project.id, taskID: s.task.id, entryDate: "2026-12-10", notes: "", initialMinutes: 90, now: now)
    let saved = try s.entry(entry.id)
    #expect(saved.entry.entryDate == "2026-12-10")
    #expect(saved.totalMinutes(asOf: now) == 90)
    #expect(saved.runningSegment == nil)
    let start = try #require(saved.segments.first.flatMap { DateFormatting.parseISO($0.startedAt) })
    #expect(DateFormatting.ymd(start) == "2026-12-10")
}

@Test func forgettingAWorkspaceRemovesItsDataAndNothingElse() throws {
    let s = try Studio(shared: true)
    let entry = TimeEntry(id: "mine", workspaceID: s.ws.id, memberID: s.ws.currentMemberID, projectID: s.project.id, taskID: s.task.id, entryDate: "2026-12-09")
    try s.db.queue.write { db in
        try entry.insert(db)
        try TimeSegment(id: "live", workspaceID: s.ws.id, timeEntryID: "mine", startedAt: "2026-12-09T15:00:00Z").insert(db)
    }
    let other = try s.repo.createLocalWorkspace(name: "Other", ownerName: "Mikael", initialClientName: "Harbor", initialProjectName: "Site", initialHourlyRateCents: 9000)

    try s.repo.forgetWorkspaces([s.ws.id])

    #expect(try s.repo.listWorkspaces().map(\.id) == [other.id])
    let left = try s.db.queue.read { try TimeEntry.fetchCount($0) + TimeSegment.fetchCount($0) }
    #expect(left == 0)
    #expect(try s.repo.listProjects(workspaceID: other.id).count == 1)
}

@Test(arguments: [
    ("$1,250.50", "en_US", 125_050), ("1.250,50 €", "de_DE", 125_050), ("12,50", "fr_FR", 1250), ("150", "de_DE", 15000),
] as [(String, String, Int64)])
func readsAmountsTheWayEachCountryWritesThem(text: String, locale: String, cents: Int64) {
    #expect(Money.cents(text, locale: Locale(identifier: locale)) == cents)
}

@Test func refusesAmountsTooLargeToStore() {
    #expect(Money.cents("99999999999999999999") == nil)
}
