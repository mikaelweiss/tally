import Sparkle
import SwiftUI
import TallyCore
import TallyUI

enum MainTab: String, Hashable, CaseIterable, Identifiable {
    case time = "Time"
    case reports = "Reports"
    case invoices = "Invoices"
    case projects = "Projects"
    case team = "Team"
    case settings = "Settings"

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .time: "clock"
        case .reports: "chart.bar"
        case .invoices: "doc.text"
        case .projects: "folder"
        case .team: "person.2"
        case .settings: "gearshape"
        }
    }

    var adminOnly: Bool {
        switch self {
        case .invoices, .projects, .team: true
        case .time, .reports, .settings: false
        }
    }
}

struct MainWindowView: View {
    @Environment(AppStore.self) private var store
    @State private var selectedTab: MainTab
    let updater: SPUUpdater?

    init(initialTab: MainTab = .time, updater: SPUUpdater?) {
        _selectedTab = State(initialValue: initialTab)
        self.updater = updater
    }

    private var isAdmin: Bool {
        (store.currentWorkspace?.currentRole ?? .admin) == .admin
    }

    private var visibleTabs: [MainTab] {
        MainTab.allCases.filter { $0 != .settings && (!($0.adminOnly) || isAdmin) }
    }

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                workspacePicker
                List(visibleTabs, selection: $selectedTab) { tab in
                    Label(tab.rawValue, systemImage: tab.symbolName)
                        .tag(tab)
                }
                .listStyle(.sidebar)

                Divider()
                Button {
                    selectedTab = .settings
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "gearshape")
                            .foregroundStyle(selectedTab == .settings ? Color.tallyAccent : .secondary)
                        Text("Settings")
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .navigationSplitViewColumnWidth(min: 185, ideal: 205, max: 240)
        } detail: {
            Group {
                switch selectedTab {
                case .time: TimeDashboardView()
                case .reports: ReportsView()
                case .invoices: InvoicesView()
                case .projects: ProjectsView()
                case .team: TeamView()
                case .settings: SettingsView(updater: updater)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .tint(Color.tallyAccent)
    }

    private var workspacePicker: some View {
        Menu {
            ForEach(store.workspaces) { ws in
                Button(ws.name) { store.selectWorkspace(ws) }
            }
            Divider()
            Button("Add Workspace…") {
                OnboardingWindowController.shared.show()
            }
        } label: {
            HStack {
                Text(store.currentWorkspace?.name ?? "Tally")
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Spacer()
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
        }
        .menuStyle(.borderlessButton)
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 6)
    }
}
