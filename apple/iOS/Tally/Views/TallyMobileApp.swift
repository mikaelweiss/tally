import SwiftUI
import TallyCore
import TallyUI

@main
struct TallyMobileApp: App {
    @UIApplicationDelegateAdaptor(MobileAppDelegate.self) private var delegate
    @State private var store = MobileStore.shared

    var body: some Scene {
        WindowGroup {
            if store.needsConnection {
                ConnectWorkspaceSheet(allowDismiss: false)
                    .environment(store)
            } else {
                TabView {
                    TodayView()
                        .tabItem { Label("Time", systemImage: "clock") }
                    ProjectsListView()
                        .tabItem { Label("Projects", systemImage: "folder") }
                    MobileSettingsView()
                        .tabItem { Label("Settings", systemImage: "gearshape") }
                }
                .tint(Color.tallyAccent)
                .environment(store)
                .task {
                    await store.syncNow()
                }
            }
        }
    }
}

