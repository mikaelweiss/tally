import SwiftUI
import TallyCore
import TallyUI

@main
struct TallyMobileApp: App {
    @UIApplicationDelegateAdaptor(MobileAppDelegate.self) private var delegate
    @Environment(\.scenePhase) private var scenePhase
    @State private var store = MobileStore.shared
    @State private var invite: InviteLink?

    var body: some Scene {
        WindowGroup {
            Group {
                if store.needsConnection {
                    ConnectView(invite: $invite)
                } else {
                    MainView()
                        .sheet(item: $invite) { _ in ConnectView(invite: $invite) }
                }
            }
            .environment(store)
            .foregroundStyle(Color.tallyText)
            .onOpenURL { invite = InviteLink($0.absoluteString) }
            .task(id: scenePhase == .active ? store.currentWorkspace?.id : nil) {
                if scenePhase == .active {
                    await store.followChanges()
                }
            }
        }
    }
}

extension InviteLink: @retroactive Identifiable {
    public var id: String {
        code
    }
}

struct MainView: View {
    private enum Screen { case time, projects, settings }

    @Environment(MobileStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    @State private var screen = Screen.time

    var body: some View {
        TabView(selection: $screen) {
            Tab(value: .time) { TimeScreen() } label: { label("Time", .time, isSelected: screen == .time) }
            Tab(value: .projects) { ProjectsScreen { screen = .time } } label: { label("Projects", .projects, isSelected: screen == .projects) }
            Tab(value: .settings) { SettingsScreen() } label: { label("Settings", .settings, isSelected: screen == .settings) }
        }
        .tint(.tallyText)
        .alert("Not Saved", isPresented: Binding { store.syncNotice != nil } set: {
            if !$0 {
                store.syncNotice = nil
            }
        }) {
            Button("OK") {}
        } message: {
            Text(store.syncNotice ?? "")
        }
    }

    private func label(_ title: LocalizedStringKey, _ drawing: ChalkIcon.Drawing, isSelected: Bool) -> some View {
        Label {
            Text(title)
        } icon: {
            ChalkIcon.tabImage(drawing, isSelected: isSelected, scheme: scheme)
        }
    }
}
