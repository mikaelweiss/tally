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
        if let url = try? TallyDatabase.defaultAppSupportURL(),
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
        workspaces = (try? repo.listWorkspaces()) ?? []
        if let current = currentWorkspace, let updated = workspaces.first(where: { $0.id == current.id }) {
            currentWorkspace = updated
        } else {
            currentWorkspace = workspaces.first
        }
        refreshCurrentWorkspaceData()
        restartSSEIfNeeded()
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
            dayEntries = []; weekDays = []; weekTotalMinutes = 0; activeTimer = nil
            pendingMutationCount = 0
            return
        }
        clients = (try? repo.listClients(workspaceID: ws.id)) ?? []
        projects = (try? repo.listProjects(workspaceID: ws.id)) ?? []
        tasks = (try? repo.listTasks(workspaceID: ws.id)) ?? []
        members = (try? repo.listMembers(workspaceID: ws.id)) ?? []
        invoices = (try? repo.listInvoices(workspaceID: ws.id)) ?? []
        pendingMutationCount = (try? repo.pendingMutationCount(workspaceID: ws.id)) ?? 0
        refreshWeekAndDay()
    }

    func refreshWeekAndDay() {
        guard let ws = currentWorkspace else { return }
        let ymd = DateFormatting.ymd(selectedDate)
        dayEntries = (try? repo.entries(workspaceID: ws.id, fromDate: ymd, toDate: ymd)) ?? []
        if let wk = try? repo.weekTotals(workspaceID: ws.id, anchorDate: selectedDate, weekStartDay: ws.weekStartDay, asOf: now) {
            weekDays = wk.days
            weekTotalMinutes = wk.totalMinutes
        }
        activeTimer = try? repo.activeTimer(workspaceID: ws.id)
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
        now = Date()
        refreshCurrentWorkspaceData()
        Task { await syncNow() }
    }

    func createQuickEntry(projectID: String, taskID: String, notes: String, durationMinutes: Int64?, startNow: Bool) {
        guard let ws = currentWorkspace else { return }
        _ = try? repo.createEntry(
            workspace: ws,
            projectID: projectID,
            taskID: taskID,
            entryDate: DateFormatting.ymd(selectedDate),
            notes: notes,
            initialMinutes: durationMinutes,
            startImmediately: startNow,
            source: "macos",
            now: Date()
        )
        now = Date()
        refreshCurrentWorkspaceData()
        Task { await syncNow() }
    }

    func deleteEntry(_ entryID: String) {
        guard let ws = currentWorkspace else { return }
        try? repo.deleteEntry(workspace: ws, entryID: entryID)
        refreshCurrentWorkspaceData()
        Task { await syncNow() }
    }

    func applyIdleResolution(action: IdleAction, prompt: IdleMonitor.PendingIdlePrompt) {
        guard let ws = currentWorkspace else { return }
        let adjusted = IdleAdjuster.apply(
            action: action,
            runningSegment: prompt.runningSegment,
            idleStartedAt: prompt.idleStartedAt,
            resumedAt: Date()
        )
        try? database.queue.write { db in
            try adjusted.updatedOriginalSegment.update(db)
            if let moved = adjusted.movedIdleSegment {
                try moved.insert(db)
            }
            if let continued = adjusted.replacementRunningSegment {
                try continued.insert(db)
            }
        }
        now = Date()
        refreshCurrentWorkspaceData()
        Task { await syncNow() }
    }

    func completeLocalOnboarding(ownerName: String, workspaceName: String, clientName: String, projectName: String, hourlyRateDollars: Double) throws {
        let rateCents = Int64((hourlyRateDollars * 100.0).rounded())
        let ws = try repo.createLocalWorkspace(
            name: workspaceName.isEmpty ? ownerName : workspaceName,
            ownerName: ownerName,
            businessProfile: BusinessProfile(companyName: workspaceName.isEmpty ? ownerName : workspaceName),
            initialClientName: clientName,
            initialProjectName: projectName,
            initialHourlyRateCents: rateCents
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
            refreshCurrentWorkspaceData()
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
