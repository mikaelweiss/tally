import Foundation
import GRDB
import Observation
import TallyCore

@MainActor
@Observable
final class AppStore {
    static let shared = AppStore()

    let database: TallyDatabase
    let repo: WorkspaceRepository
    let idleMonitor = IdleMonitor()

    var workspaces: [Workspace] = []
    var currentWorkspace: Workspace?
    var selectedDate: Date = Date()
    var now: Date = Date()

    var clients: [Client] = []
    var projects: [Project] = []
    var tasks: [TaskItem] = []
    var members: [WorkspaceMember] = []
    var invoices: [Invoice] = []
    var projectMembers: [ProjectMember] = []
    var timesheetWeeks: [TimesheetWeek] = []
    var dayEntries: [TimeEntryDetail] = []
    var weekDays: [DayTotal] = []
    var weekTotalMinutes: Int64 = 0
    var activeTimer: TimeEntryDetail?
    var pendingMutationCount: Int = 0
    var isSyncing = false
    var isOffline = false
    var syncNotice: String?

    private var tickTimer: Timer?
    private var sseTask: Task<Void, Never>?

    var needsOnboarding: Bool {
        workspaces.isEmpty
    }

    var menuBarLabel: String? {
        guard let active = activeTimer else { return nil }
        return TimeMath.formatHM(minutes: active.totalMinutes(asOf: now))
    }

    private init() {
        let db: TallyDatabase
        if let url = try? Self.databaseURL(),
           let diskDB = try? TallyDatabase(path: url.path) {
            db = diskDB
        } else {
            db = try! TallyDatabase.inMemory()
        }
        self.database = db
        self.repo = WorkspaceRepository(db: db)
        reloadAll()
        startClock()
        idleMonitor.start(appStore: self)
    }

    private static func databaseURL() throws -> URL {
        #if DEBUG
        if let folder = ProcessInfo.processInfo.environment["TALLY_DATA_DIR"] {
            return URL(fileURLWithPath: folder).appendingPathComponent("tally.sqlite")
        }
        #endif
        return try TallyDatabase.defaultAppSupportURL()
    }

    var isAdmin: Bool { currentWorkspace?.currentRole != .member }
    var isShared: Bool { currentWorkspace.map { $0.connectionMode != .local } ?? false }
    var currency: String { currentWorkspace?.defaultCurrency ?? "USD" }

    var weekStart: Date {
        DateFormatting.weekStart(for: selectedDate, weekStartDay: currentWorkspace?.weekStartDay ?? 1)
    }

    /// Where the selected week is in the approval process, for the person using this Mac.
    var selectedTimesheet: TimesheetWeek? {
        let start = DateFormatting.ymd(weekStart)
        return timesheetWeeks.first { $0.memberID == currentWorkspace?.currentMemberID && $0.weekStartDate == start }
    }

    var weeksToApprove: [TimesheetWeek] {
        timesheetWeeks.filter { $0.status == .submitted }
    }

    var approvedWeeks: [TimesheetWeek] {
        timesheetWeeks.filter { $0.status == .approved }.sorted { $0.weekStartDate > $1.weekStartDate }
    }

    /// What to suggest for a new entry.
    var mostRecentEntry: TimeEntryDetail? {
        guard let ws = currentWorkspace else { return nil }
        let monthAgo = Calendar.current.date(byAdding: .day, value: -30, to: now) ?? now
        let recent = (try? repo.entries(workspaceID: ws.id, fromDate: DateFormatting.ymd(monthAgo), toDate: DateFormatting.ymd(now), memberID: ws.currentMemberID)) ?? []
        return recent
            .filter { detail in projects.contains { $0.id == detail.entry.projectID } && tasks.contains { $0.id == detail.entry.taskID } }
            .max { ($0.segments.last?.startedAt ?? "") < ($1.segments.last?.startedAt ?? "") }
    }

    /// A client by ID, archived or not.
    func anyClient(_ id: String) -> Client? {
        client(id) ?? currentWorkspace.flatMap { ws in
            (try? repo.listClients(workspaceID: ws.id, includeArchived: true))?.first { $0.id == id }
        }
    }

    func clientName(_ id: String) -> String { anyClient(id)?.name ?? "" }

    /// Everyone's hours so far this month for the entries that match.
    func monthHours(where matches: (TimeEntryDetail) -> Bool) -> String {
        guard let ws = currentWorkspace, let month = Calendar.current.dateInterval(of: .month, for: now) else { return "0:00" }
        let entries = (try? repo.entries(workspaceID: ws.id, fromDate: DateFormatting.ymd(month.start), toDate: DateFormatting.ymd(now))) ?? []
        return TimeMath.formatHM(minutes: entries.filter(matches).reduce(0) { $0 + $1.totalMinutes(asOf: now) })
    }

    func minutes(in week: TimesheetWeek) -> Int64 {
        guard let start = DateFormatting.parseYMD(week.weekStartDate) else { return 0 }
        let rows = (try? repo.weekByProject(workspaceID: week.workspaceID, memberID: week.memberID, weekStart: start, asOf: now)) ?? []
        return rows.reduce(0) { $0 + $1.total }
    }

    func member(_ id: String) -> WorkspaceMember? { members.first { $0.id == id } }
    func client(_ id: String) -> Client? { clients.first { $0.id == id } }

    private func startClock() {
        tickTimer?.invalidate()
        tickTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.now = Date()
                self?.refreshWeekAndDay()
            }
        }
    }

    func reloadAll() {
        reloadFromDisk()
        restartSSEIfNeeded()
    }

    private func reloadFromDisk() {
        workspaces = (try? repo.listWorkspaces()) ?? []
        if let current = currentWorkspace, let updated = workspaces.first(where: { $0.id == current.id }) {
            currentWorkspace = updated
        } else {
            currentWorkspace = workspaces.first
        }
        refreshCurrentWorkspaceData()
    }

    func selectWorkspace(_ workspace: Workspace) {
        currentWorkspace = workspace
        refreshCurrentWorkspaceData()
        restartSSEIfNeeded()
        Task { await syncNow() }
    }

    func selectDate(_ date: Date) {
        selectedDate = date
        refreshWeekAndDay()
    }

    func shiftSelectedDate(byDays days: Int) {
        if let next = Calendar.current.date(byAdding: .day, value: days, to: selectedDate) {
            selectDate(next)
        }
    }

    func refreshCurrentWorkspaceData() {
        guard let ws = currentWorkspace else {
            clients = []; projects = []; tasks = []; members = []; invoices = []
            projectMembers = []; timesheetWeeks = []
            dayEntries = []; weekDays = []; weekTotalMinutes = 0; activeTimer = nil
            pendingMutationCount = 0
            return
        }
        clients = (try? repo.listClients(workspaceID: ws.id)) ?? []
        projects = (try? repo.listProjects(workspaceID: ws.id, assignedTo: ws.currentRole == .member ? ws.currentMemberID : nil)) ?? []
        tasks = (try? repo.listTasks(workspaceID: ws.id)) ?? []
        members = (try? repo.listMembers(workspaceID: ws.id)) ?? []
        invoices = (try? repo.listInvoices(workspaceID: ws.id)) ?? []
        projectMembers = (try? repo.listProjectMembers(workspaceID: ws.id)) ?? []
        timesheetWeeks = (try? repo.listTimesheetWeeks(workspaceID: ws.id)) ?? []
        pendingMutationCount = (try? repo.pendingMutationCount(workspaceID: ws.id)) ?? 0
        refreshWeekAndDay()
    }

    func refreshWeekAndDay() {
        guard let ws = currentWorkspace else { return }
        let ymd = DateFormatting.ymd(selectedDate)
        dayEntries = ((try? repo.entries(workspaceID: ws.id, fromDate: ymd, toDate: ymd, memberID: ws.currentMemberID)) ?? []).newestFirst
        if let wk = try? repo.weekTotals(workspaceID: ws.id, memberID: ws.currentMemberID, anchorDate: selectedDate, weekStartDay: ws.weekStartDay, asOf: now) {
            weekDays = wk.days
            weekTotalMinutes = wk.totalMinutes
        }
        activeTimer = try? repo.activeTimer(workspaceID: ws.id, memberID: ws.currentMemberID)
    }

    func toggleTimer(for detail: TimeEntryDetail) {
        guard let ws = currentWorkspace else { return }
        if let running = detail.runningSegment {
            try? repo.stopRunningTimer(workspace: ws, segmentID: running.id, stoppedAt: Date())
        } else {
            let store = LocalSyncStore(db: database)
            _ = try? store.startTimer(
                workspaceID: ws.id,
                entryID: detail.entry.id,
                startedAt: Date(),
                source: "macos",
                enqueueOutbox: ws.connectionMode != .local
            )
        }
        refreshAfterTimeChange()
    }

    func createEntry(projectID: String, taskID: String, notes: String, date: Date, nonBillable: Bool = false, minutes: Int64? = nil) throws {
        guard let ws = currentWorkspace else { return }
        try repo.createEntry(
            workspace: ws,
            projectID: projectID,
            taskID: taskID,
            entryDate: DateFormatting.ymd(date),
            notes: notes,
            nonBillable: nonBillable,
            initialMinutes: minutes,
            startImmediately: minutes == nil,
            source: "macos",
            now: Date()
        )
        refreshAfterTimeChange()
    }

    func updateEntry(_ entryID: String, edit: TimeEntryEdit) throws {
        guard let ws = currentWorkspace else { return }
        try repo.updateEntry(workspace: ws, entryID: entryID, edit: edit)
        refreshAfterTimeChange()
    }

    func deleteEntry(_ entryID: String) {
        guard let ws = currentWorkspace else { return }
        try? repo.deleteEntry(workspace: ws, entryID: entryID)
        refreshAfterTimeChange()
    }

    func applyIdleResolution(action: IdleAction, prompt: IdleMonitor.PendingIdlePrompt) {
        guard let ws = currentWorkspace else { return }
        let result = IdleAdjuster.apply(
            action: action,
            runningSegment: prompt.runningSegment,
            idleStartedAt: prompt.idleStartedAt,
            resumedAt: Date()
        )
        try? repo.applyIdleAdjustment(workspace: ws, result: result)
        refreshAfterTimeChange()
    }

    private func refreshAfterTimeChange() {
        now = Date()
        refreshCurrentWorkspaceData()
        Task { await syncNow() }
    }

    /// Makes a change that affects the whole workspace.
    func change(_ operation: (WorkspaceCatalog) async throws -> Void) async throws {
        guard let ws = currentWorkspace else { return }
        try await operation(WorkspaceCatalog(repo: repo, workspace: ws, api: apiClientForCurrentWorkspace()))
        reloadFromDisk()
    }

    /// Moves a workspace from this Mac to a server, keeping its history.
    func move(_ workspace: Workspace, to server: URL, mode: WorkspaceConnectionMode, token: String) async throws {
        let result = try await TallyAPIClient(baseURL: server, token: token).importLocalWorkspace(from: repo, workspace: workspace)
        KeychainStore.saveToken(token, forWorkspace: workspace.id)
        currentWorkspace = try repo.finishMove(workspace: workspace, mode: mode, serverURL: server.absoluteString, memberID: result.memberID)
        reloadAll()
        await syncNow()
    }

    func completeLocalOnboarding(ownerName: String, workspaceName: String, clientName: String, projectName: String, hourlyRateCents: Int64) throws {
        let ws = try repo.createLocalWorkspace(
            name: workspaceName.isEmpty ? ownerName : workspaceName,
            ownerName: ownerName,
            businessProfile: BusinessProfile(companyName: workspaceName.isEmpty ? ownerName : workspaceName),
            initialClientName: clientName,
            initialProjectName: projectName,
            initialHourlyRateCents: hourlyRateCents
        )
        reloadAll()
        selectWorkspace(ws)
    }

    func connectRemoteWorkspace(
        id: String,
        name: String,
        mode: WorkspaceConnectionMode,
        serverURL: String,
        memberID: String,
        role: MemberRole,
        token: String
    ) async throws {
        KeychainStore.saveToken(token, forWorkspace: id)
        let ws = Workspace(
            id: id,
            name: name,
            connectionMode: mode,
            serverURL: serverURL,
            currentMemberID: memberID,
            currentRole: role
        )
        try await database.queue.write { db in
            try ws.save(db)
        }
        reloadAll()
        selectWorkspace(ws)
        await syncNow()
    }

    func apiClientForCurrentWorkspace() -> TallyAPIClient? {
        guard let ws = currentWorkspace,
              ws.connectionMode != .local,
              let urlStr = ws.serverURL,
              let url = URL(string: urlStr),
              let token = KeychainStore.loadToken(forWorkspace: ws.id) else {
            return nil
        }
        return TallyAPIClient(baseURL: url, token: token)
    }

    func syncNow() async {
        guard let ws = currentWorkspace, let client = apiClientForCurrentWorkspace() else { return }
        isSyncing = true
        defer { isSyncing = false }

        let coord = SyncCoordinator(db: database, client: client, workspaceID: ws.id)
        do {
            let notices = try await coord.syncNow()
            isOffline = false
            if let first = notices.first {
                syncNotice = first
            }
            reloadFromDisk()
        } catch {
            isOffline = true
        }
    }

    private func restartSSEIfNeeded() {
        sseTask?.cancel()
        sseTask = nil
        guard let ws = currentWorkspace,
              ws.connectionMode != .local,
              let urlStr = ws.serverURL,
              let base = URL(string: urlStr),
              let token = KeychainStore.loadToken(forWorkspace: ws.id),
              let eventsURL = URL(string: "/api/v1/workspaces/\(ws.id)/events", relativeTo: base) else {
            return
        }

        let wsID = ws.id
        sseTask = Task { [weak self] in
            var backoffSeconds: UInt64 = 2
            while !Task.isCancelled {
                var req = URLRequest(url: eventsURL)
                req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                req.timeoutInterval = 3600
                do {
                    let (bytes, response) = try await URLSession.shared.bytes(for: req)
                    guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                        try? await Task.sleep(for: .seconds(backoffSeconds))
                        backoffSeconds = min(30, backoffSeconds * 2)
                        continue
                    }
                    backoffSeconds = 2
                    for try await line in bytes.lines {
                        if Task.isCancelled { break }
                        if line.hasPrefix("data: ") {
                            await MainActor.run { [weak self] in
                                guard let self, self.currentWorkspace?.id == wsID else { return }
                                Task { await self.syncNow() }
                            }
                        }
                    }
                } catch {
                    if Task.isCancelled { break }
                    try? await Task.sleep(for: .seconds(backoffSeconds))
                    backoffSeconds = min(30, backoffSeconds * 2)
                }
            }
        }
    }
}
