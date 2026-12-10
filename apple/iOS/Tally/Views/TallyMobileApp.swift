import SwiftUI
import TallyCore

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

extension Color {
    static let tallyAccent = Color(red: 0.878, green: 0.353, blue: 0.106)
}
