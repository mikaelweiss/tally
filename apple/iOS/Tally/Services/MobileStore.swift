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
    var selectedDate: Date = Date()
    var now: Date = Date()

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
    var forgottenTimerMinutes: Int = 240

    var needsConnection: Bool { workspaces.isEmpty }

    private init() {
        let db: TallyDatabase
        if let url = try? TallyDatabase.defaultAppSupportURL(appGroupID: Self.appGroupID),
           let diskDB = try? TallyDatabase(path: url.path) {
            db = diskDB
        } else {
            db = try! TallyDatabase.inMemory()
        }
        self.database = db
        self.repo = WorkspaceRepository(db: db)
        reloadAll()
    }

    func reloadAll() {
        workspaces = (try? repo.listWorkspaces()) ?? []
        if let current = currentWorkspace, let updated = workspaces.first(where: { $0.id == current.id }) {
            currentWorkspace = updated
        } else {
            currentWorkspace = workspaces.first
        }
        refreshCurrentWorkspaceData()
    }

    func selectWorkspace(_ ws: Workspace) {
        currentWorkspace = ws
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
            return
        }
        clients = (try? repo.listClients(workspaceID: ws.id)) ?? []
        projects = (try? repo.listProjects(workspaceID: ws.id)) ?? []
        tasks = (try? repo.listTasks(workspaceID: ws.id)) ?? []
        refreshDayAndWeek()
    }

    func refreshDayAndWeek() {
        guard let ws = currentWorkspace else { return }
        let ymd = DateFormatting.ymd(selectedDate)
        dayEntries = (try? repo.entries(workspaceID: ws.id, fromDate: ymd, toDate: ymd)) ?? []
        if let wk = try? repo.weekTotals(workspaceID: ws.id, anchorDate: selectedDate, weekStartDay: ws.weekStartDay, asOf: now) {
            weekDays = wk.days
            weekTotalMinutes = wk.totalMinutes
        }
        activeTimer = try? repo.activeTimer(workspaceID: ws.id)
        WidgetCenter.shared.reloadAllTimelines()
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
        now = Date()
        refreshCurrentWorkspaceData()
        Task { await syncNow() }
    }

    func createQuickEntry(projectID: String, taskID: String, notes: String, startNow: Bool) {
        guard let ws = currentWorkspace else { return }
        _ = try? repo.createEntry(
            workspace: ws,
            projectID: projectID,
            taskID: taskID,
            entryDate: DateFormatting.ymd(selectedDate),
            notes: notes,
            initialMinutes: nil,
            startImmediately: startNow,
            source: "ios",
            now: Date()
        )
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

    func apiClientForCurrentWorkspace() -> TallyAPIClient? {
        guard let ws = currentWorkspace,
              let urlStr = ws.serverURL,
              let url = URL(string: urlStr),
              let token = MobileKeychain.loadToken(forWorkspace: ws.id) else {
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
            if let first = notices.first { syncNotice = first }
            refreshCurrentWorkspaceData()
        } catch {
            isOffline = true
        }
    }

    func registerPushToken(_ tokenData: Data) {
        let hexToken = tokenData.map { String(format: "%02x", $0) }.joined()
        Task {
            guard let client = apiClientForCurrentWorkspace() else { return }
            try? await client.registerPushDevice(deviceToken: hexToken, forgottenTimerMinutes: forgottenTimerMinutes)
        }
    }

    func handleStopTimerNotificationAction(workspaceID: String) async {
        guard let ws = workspaces.first(where: { $0.id == workspaceID }) ?? currentWorkspace,
              let urlStr = ws.serverURL,
              let url = URL(string: urlStr),
              let token = MobileKeychain.loadToken(forWorkspace: ws.id) else { return }
        let client = TallyAPIClient(baseURL: url, token: token)
        try? await client.stopActiveTimer(workspaceID: ws.id)
        await syncNow()
    }
}

final class MobileAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate, @unchecked Sendable {
    nonisolated static let stopActionID = "STOP_TIMER"
    nonisolated static let keepActionID = "KEEP_RUNNING"
    nonisolated static let categoryID = "FORGOTTEN_TIMER"

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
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
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task { @MainActor in
            MobileStore.shared.registerPushToken(deviceToken)
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let actionID = response.actionIdentifier
        let wsID = response.notification.request.content.userInfo["workspace_id"] as? String ?? ""
        if actionID == Self.stopActionID {
            await MobileStore.shared.handleStopTimerNotificationAction(workspaceID: wsID)
        }
    }
}
