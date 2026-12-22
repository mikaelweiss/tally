import Foundation
import Observation
import Security
import TallyCore
import UIKit
import UserNotifications
import WidgetKit

enum MobileKeychain {
    private static let service = "org.weisssolutions.tally"

    static func saveToken(_ token: String, forWorkspace workspaceID: String) {
        let data = Data(token.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: workspaceID,
        ]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = data
        SecItemAdd(add as CFDictionary, nil)
    }

    static func loadToken(forWorkspace workspaceID: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: workspaceID,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func deleteToken(forWorkspace workspaceID: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: workspaceID,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

@MainActor
@Observable
final class MobileStore {
    static let shared = MobileStore()
    static let appGroupID = "group.org.weisssolutions.tally"

    let database: TallyDatabase
    let repo: WorkspaceRepository

    var workspaces: [Workspace] = []
    var currentWorkspace: Workspace?
    var selectedDate: Date = .init()
    var now: Date = .init()

    var clients: [Client] = []
    var projects: [Project] = []
    var tasks: [TaskItem] = []
    var dayEntries: [TimeEntryDetail] = []
    var weekDays: [DayTotal] = []
    var weekTotalMinutes: Int64 = 0
    var activeTimer: TimeEntryDetail?
    var isSyncing = false
    var isOffline = false
    var syncNotice: String?

    /// Nothing is sent while this is off.
    var remindsAboutLongTimers = defaults.bool(forKey: "remindsAboutLongTimers") {
        didSet {
            Self.defaults.set(remindsAboutLongTimers, forKey: "remindsAboutLongTimers")
            updateReminders()
        }
    }

    var reminderMinutes = defaults.object(forKey: "reminderMinutes") as? Int ?? 240 {
        didSet {
            Self.defaults.set(reminderMinutes, forKey: "reminderMinutes")
            updateReminders()
        }
    }

    /// Shared with the widget.
    static let defaults = UserDefaults(suiteName: appGroupID) ?? .standard

    private var pushToken: String?
    private var serverSendsReminders = false
    private var clock: Timer?

    var needsConnection: Bool {
        workspaces.isEmpty
    }

    private init() {
        let db: TallyDatabase = if let url = try? TallyDatabase.defaultAppSupportURL(appGroupID: Self.appGroupID),
                                   let diskDB = try? TallyDatabase(path: url.path)
        {
            diskDB
        } else {
            try! TallyDatabase.inMemory()
        }
        database = db
        repo = WorkspaceRepository(db: db)
        reloadAll()
        clock = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.now = Date()
                self?.loadDayAndWeek()
            }
        }
    }

    func reloadAll() {
        workspaces = (try? repo.listWorkspaces()) ?? []
        if let current = currentWorkspace, let updated = workspaces.first(where: { $0.id == current.id }) {
            currentWorkspace = updated
        } else {
            let saved = Self.defaults.string(forKey: "workspace")
            currentWorkspace = workspaces.first { $0.id == saved } ?? workspaces.first
        }
        refreshCurrentWorkspaceData()
    }

    func selectWorkspace(_ ws: Workspace) {
        currentWorkspace = ws
        Self.defaults.set(ws.id, forKey: "workspace")
        refreshCurrentWorkspaceData()
        Task { await syncNow() }
    }

    func selectDate(_ date: Date) {
        selectedDate = date
        refreshDayAndWeek()
    }

    func refreshCurrentWorkspaceData() {
        guard let ws = currentWorkspace else {
            clients = []; projects = []; tasks = []; dayEntries = []; weekDays = []; weekTotalMinutes = 0; activeTimer = nil
            WidgetCenter.shared.reloadAllTimelines()
            scheduleLocalReminder()
            return
        }
        clients = (try? repo.listClients(workspaceID: ws.id)) ?? []
        projects = (try? repo.listProjects(workspaceID: ws.id, assignedTo: ws.currentRole == .member ? ws.currentMemberID : nil)) ?? []
        tasks = (try? repo.listTasks(workspaceID: ws.id)) ?? []
        refreshDayAndWeek()
    }

    func refreshDayAndWeek() {
        loadDayAndWeek()
        WidgetCenter.shared.reloadAllTimelines()
        scheduleLocalReminder()
    }

    private func loadDayAndWeek() {
        guard let ws = currentWorkspace else { return }
        let ymd = DateFormatting.ymd(selectedDate)
        dayEntries = ((try? repo.entries(workspaceID: ws.id, fromDate: ymd, toDate: ymd, memberID: ws.currentMemberID)) ?? []).inOrderMade
        if let wk = try? repo.weekTotals(workspaceID: ws.id, memberID: ws.currentMemberID, anchorDate: selectedDate, weekStartDay: ws.weekStartDay, asOf: now) {
            weekDays = wk.days
            weekTotalMinutes = wk.totalMinutes
        }
        activeTimer = try? repo.activeTimer(workspaceID: ws.id, memberID: ws.currentMemberID)
    }

    /// Approving a week locks it.
    func isWeekClosed(_ date: Date) -> Bool {
        timesheet(for: date)?.status == .approved
    }

    /// Where the week with this date is in the approval process. Nothing until it's first submitted.
    func timesheet(for date: Date) -> TimesheetWeek? {
        guard let ws = currentWorkspace else { return nil }
        let start = weekStart(of: date)
        return (try? repo.listTimesheetWeeks(workspaceID: ws.id))?.first { $0.memberID == ws.currentMemberID && $0.weekStartDate == start }
    }

    private func weekStart(of date: Date) -> String {
        DateFormatting.ymd(DateFormatting.weekStart(for: date, weekStartDay: currentWorkspace?.weekStartDay ?? 1))
    }

    /// Sends the selected week to an admin to approve.
    func submitWeek() async throws {
        guard let ws = currentWorkspace else { return }
        await syncNow()
        try await WorkspaceCatalog(repo: repo, workspace: ws, api: apiClientForCurrentWorkspace()).submitWeek(weekStart(of: selectedDate))
        reloadAll()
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

    /// Your hours so far this month, by project.
    var monthMinutesByProject: [String: Int64] {
        guard let ws = currentWorkspace, let month = Calendar.current.dateInterval(of: .month, for: now) else { return [:] }
        let entries = (try? repo.entries(workspaceID: ws.id, fromDate: DateFormatting.ymd(month.start), toDate: DateFormatting.ymd(now), memberID: ws.currentMemberID)) ?? []
        return entries.reduce(into: [:]) { $0[$1.entry.projectID, default: 0] += $1.totalMinutes(asOf: now) }
    }

    func toggleTimer(for detail: TimeEntryDetail) {
        guard let ws = currentWorkspace else { return }
        if let running = detail.runningSegment {
            try? repo.stopRunningTimer(workspace: ws, segmentID: running.id, stoppedAt: Date())
        } else {
            let syncStore = LocalSyncStore(db: database)
            _ = try? syncStore.startTimer(
                workspaceID: ws.id,
                entryID: detail.entry.id,
                startedAt: Date(),
                source: "ios",
                enqueueOutbox: true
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
            source: "ios",
            now: Date()
        )
        refreshAfterTimeChange()
    }

    /// Starts a new entry today with the same details.
    func startToday(_ detail: TimeEntryDetail) throws {
        selectDate(Date())
        try createEntry(projectID: detail.entry.projectID, taskID: detail.entry.taskID, notes: detail.entry.notes, date: Date(), nonBillable: detail.entry.nonBillable)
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

    private func refreshAfterTimeChange() {
        now = Date()
        refreshCurrentWorkspaceData()
        Task { await syncNow() }
    }

    func connectWorkspace(
        id: String,
        name: String,
        mode: WorkspaceConnectionMode,
        serverURL: String,
        memberID: String,
        role: MemberRole,
        token: String
    ) async throws {
        MobileKeychain.saveToken(token, forWorkspace: id)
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

    /// Makes a workspace on a server and opens it once its first project is ready.
    func createWorkspace(_ business: String, ownerName: String, client: String, project: String, hourlyRateCents: Int64, server: URL, token: String) async throws {
        let api = TallyAPIClient(baseURL: server, token: token)
        let currency = Self.localCurrency
        let created = try await api.createWorkspace(name: business, ownerName: ownerName, defaultCurrency: currency)
        MobileKeychain.saveToken(token, forWorkspace: created.id)
        let ws = Workspace(
            id: created.id, name: business, connectionMode: TallyCloud.mode(for: server), serverURL: server.absoluteString,
            currentMemberID: created.memberID, currentRole: created.role, defaultCurrency: currency
        )
        try await database.queue.write { try ws.save($0) }
        do {
            try await WorkspaceCatalog(repo: repo, workspace: ws, api: api).addStarterWork(client: client, project: project, hourlyRateCents: hourlyRateCents)
        } catch {
            // The workspace exists by now, so trying again would make a second one.
            syncNotice = String(localized: "Your workspace is ready, but some of it wasn’t added. Check Projects, and add what’s missing.")
        }
        reloadAll()
        selectWorkspace(ws)
    }

    static var localCurrency: String {
        Locale.current.currency?.identifier ?? "USD"
    }

    var currency: String {
        currentWorkspace?.defaultCurrency ?? "USD"
    }

    var isAdmin: Bool {
        currentWorkspace?.currentRole == .admin
    }

    /// Changes clients, projects, or tasks for everyone in the workspace.
    func change(_ operation: (WorkspaceCatalog) async throws -> Void) async throws {
        guard let ws = currentWorkspace else { return }
        defer { reloadAll() }
        try await operation(WorkspaceCatalog(repo: repo, workspace: ws, api: apiClientForCurrentWorkspace()))
    }

    /// Removes a deleted account's workspaces and sign-ins from this iPhone.
    func forget(_ account: Account) {
        let ids = account.workspaces.map(\.id)
        try? repo.forgetWorkspaces(ids)
        ids.forEach(MobileKeychain.deleteToken)
        reloadAll()
    }

    func apiClientForCurrentWorkspace() -> TallyAPIClient? {
        guard let ws = currentWorkspace,
              let urlStr = ws.serverURL,
              let url = URL(string: urlStr),
              let token = MobileKeychain.loadToken(forWorkspace: ws.id)
        else {
            return nil
        }
        return TallyAPIClient(baseURL: url, token: token)
    }

    /// Someone who already uses this server joins with the same account.
    func client(joining server: URL) -> TallyAPIClient {
        let known = workspaces.first { $0.serverURL == server.absoluteString }
        return TallyAPIClient(baseURL: server, token: known.flatMap { MobileKeychain.loadToken(forWorkspace: $0.id) })
    }

    /// Keeps the open app current. Runs until its task is cancelled.
    func followChanges() async {
        await syncNow()
        guard let ws = currentWorkspace, let client = apiClientForCurrentWorkspace() else { return }
        for await _ in client.changes(workspaceID: ws.id) {
            await syncNow()
        }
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
            now = Date()
            reloadAll()
        } catch {
            isOffline = true
        }
    }

    /// The relay only reaches TestFlight and App Store copies. Debug builds schedule their own reminders.
    static func registerForPush() {
        #if !DEBUG
            UIApplication.shared.registerForRemoteNotifications()
        #endif
    }

    func registerPushToken(_ tokenData: Data) {
        pushToken = tokenData.map { String(format: "%02x", $0) }.joined()
        updateReminders()
    }

    private func updateReminders() {
        scheduleLocalReminder()
        guard let pushToken, let client = apiClientForCurrentWorkspace() else { return }
        let minutes = remindsAboutLongTimers ? reminderMinutes : -1
        Task {
            serverSendsReminders = await (try? client.registerPushDevice(deviceToken: pushToken, forgottenTimerMinutes: minutes)) ?? false
            scheduleLocalReminder()
        }
    }

    /// Reminds someone about the timer this iPhone knows about. When the server can send push notifications, it does this instead.
    private func scheduleLocalReminder() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ["long-timer"])
        guard remindsAboutLongTimers, !serverSendsReminders, let timer = activeTimer,
              let started = timer.runningSegment.flatMap({ DateFormatting.parseISO($0.startedAt) }) else { return }
        let wait = started.addingTimeInterval(Double(reminderMinutes) * 60).timeIntervalSinceNow
        guard wait > 0 else { return }
        let content = UNMutableNotificationContent()
        content.title = "Still working on \(timer.projectName)?"
        content.body = "Your timer has been running for \(Duration.seconds(reminderMinutes * 60).formatted(.units(allowed: [.hours], width: .wide)))."
        content.sound = .default
        content.categoryIdentifier = MobileAppDelegate.categoryID
        content.userInfo = ["workspace_id": timer.entry.workspaceID]
        center.add(UNNotificationRequest(identifier: "long-timer", content: content, trigger: UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false)))
    }

    /// Asks for permission the first time reminders are turned on.
    func turnOnReminders() async -> Bool {
        let granted = await (try? UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
        remindsAboutLongTimers = granted
        if granted {
            Self.registerForPush()
        }
        return granted
    }

    func handleStopTimerNotificationAction(workspaceID: String) async {
        guard let ws = workspaces.first(where: { $0.id == workspaceID }) ?? currentWorkspace else { return }
        if let segment = (try? repo.activeTimer(workspaceID: ws.id, memberID: ws.currentMemberID))?.runningSegment {
            try? repo.stopRunningTimer(workspace: ws, segmentID: segment.id, stoppedAt: Date())
            refreshCurrentWorkspaceData()
        } else if let address = ws.serverURL, let url = URL(string: address), let token = MobileKeychain.loadToken(forWorkspace: ws.id) {
            // The timer was started on another device and hasn't reached this iPhone yet.
            try? await TallyAPIClient(baseURL: url, token: token).stopActiveTimer(workspaceID: ws.id)
        }
        await syncNow()
    }
}

final class MobileAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate, @unchecked Sendable {
    nonisolated static let stopActionID = "STOP_TIMER"
    nonisolated static let keepActionID = "KEEP_RUNNING"
    nonisolated static let categoryID = "FORGOTTEN_TIMER"

    func application(_: UIApplication, didFinishLaunchingWithOptions _: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let stopAction = UNNotificationAction(identifier: Self.stopActionID, title: "Stop Timer", options: [.destructive])
        let keepAction = UNNotificationAction(identifier: Self.keepActionID, title: "Keep Running", options: [])
        let category = UNNotificationCategory(
            identifier: Self.categoryID,
            actions: [stopAction, keepAction],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([category])
        if MobileStore.shared.remindsAboutLongTimers {
            MobileStore.registerForPush()
        }
        return true
    }

    func application(_: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task { @MainActor in
            MobileStore.shared.registerPushToken(deviceToken)
        }
    }

    nonisolated func userNotificationCenter(
        _: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let actionID = response.actionIdentifier
        let wsID = response.notification.request.content.userInfo["workspace_id"] as? String ?? ""
        if actionID == Self.stopActionID {
            await MobileStore.shared.handleStopTimerNotificationAction(workspaceID: wsID)
        }
    }
}
