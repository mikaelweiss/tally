import Sparkle
import SwiftUI
import TallyCore
import TallyUI

enum MainTab: String, Hashable, CaseIterable, Identifiable {
    case time, reports, invoices, projects, team, settings

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .time: "Time"
        case .reports: "Reports"
        case .invoices: "Invoices"
        case .projects: "Projects"
        case .team: "Team"
        case .settings: "Settings"
        }
    }

    var drawing: ChalkIcon.Drawing {
        switch self {
        case .time: .time
        case .reports: .reports
        case .invoices: .invoices
        case .projects: .projects
        case .team: .team
        case .settings: .settings
        }
    }

    var isAdminOnly: Bool {
        switch self {
        case .invoices, .projects, .team: true
        case .time, .reports, .settings: false
        }
    }
}

@MainActor
@Observable
final class MainNavigation {
    var tab = MainTab.time
}

struct MainWindowView: View {
    @Environment(AppStore.self) private var store
    @Bindable var navigation: MainNavigation
    let updater: SPUUpdater?

    private var tabs: [MainTab] {
        MainTab.allCases.filter { !$0.isAdminOnly || store.isAdmin }
    }

    private var selection: Binding<MainTab?> {
        Binding {
            tabs.contains(navigation.tab) ? navigation.tab : .time
        } set: { tab in
            if let tab { navigation.tab = tab }
        }
    }

    var body: some View {
        NavigationSplitView {
            List(tabs, selection: selection) { tab in
                let isSelected = tab == selection.wrappedValue
                Label {
                    Text(tab.title)
                        .fontWeight(isSelected ? .semibold : .regular)
                        .foregroundStyle(Color.tallyText)
                } icon: {
                    ChalkIcon(tab.drawing)
                        .foregroundStyle(isSelected ? Color.tallyText : .tallySecondary)
                }
                .badge(badge(for: tab))
                .quietSelection(isSelected)
            }
            .scrollContentBackground(.hidden)
            .quietSelections()
            .background(Color.tallySidebar)
            .safeAreaInset(edge: .top, spacing: 4) { workspaceMenu }
            .safeAreaInset(edge: .bottom) {
                if let timer = store.activeTimer, selection.wrappedValue != .time {
                    RunningTimerCard(timer: timer)
                }
            }
            .navigationSplitViewColumnWidth(min: 196, ideal: 212, max: 260)
        } detail: {
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.tallyBackground)
        }
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .foregroundStyle(Color.tallyText)
        .frame(minWidth: 860, minHeight: 500)
    }

    @ViewBuilder
    private var detail: some View {
        switch selection.wrappedValue ?? .time {
        case .time: TimeView()
        case .reports: ReportsView()
        case .invoices: InvoicesView()
        case .projects: ProjectsView()
        case .team: TeamView()
        case .settings: SettingsView(updater: updater)
        }
    }

    private func badge(for tab: MainTab) -> Int {
        switch tab {
        case .invoices: store.invoices.count { $0.status == .sent }
        case .team: store.weeksToApprove.count
        default: 0
        }
    }

    private var workspaceMenu: some View {
        Menu {
            WorkspaceMenuItems()
        } label: {
            HStack {
                Text(store.currentWorkspace?.name ?? "Tally")
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Spacer()
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.tallySecondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .padding(.horizontal, 18)
        .padding(.vertical, 6)
        .accessibilityLabel("Workspace")
        .accessibilityValue(store.currentWorkspace?.name ?? "")
    }
}

/// Everything a section can open. Every stack uses this one type, because macOS crashes when someone moves between sections whose paths hold different types.
enum DetailRoute: Hashable {
    case newInvoice
    case invoice(Invoice.ID)
    case week(TimesheetWeek.ID)
}

struct WorkspaceMenuItems: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        Picker("Workspace", selection: Binding {
            store.currentWorkspace?.id
        } set: { id in
            if let workspace = store.workspaces.first(where: { $0.id == id }) { store.selectWorkspace(workspace) }
        }) {
            ForEach(store.workspaces) { Text($0.name).tag(Optional($0.id)) }
        }
        .pickerStyle(.inline)
        .labelsHidden()
        Divider()
        Button("Add Workspace…") { SetupWindowController.shared.show() }
    }
}

private struct RunningTimerCard: View {
    @Environment(AppStore.self) private var store
    let timer: TimeEntryDetail

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(timer.projectName)
                .font(.system(size: 13, weight: .semibold))
            Text("\(timer.clientName) · \(timer.taskName)")
                .font(.system(size: 11.5))
                .foregroundStyle(Color.tallySecondary)
            HStack {
                Text(TimeMath.formatHM(minutes: timer.totalMinutes(asOf: store.now)))
                    .font(.system(size: 22, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Color.tallyAccent)
                Spacer()
                TimerButton(isRunning: true) { store.toggleTimer(for: timer) }
            }
        }
        .lineLimit(1)
        .padding(.init(top: 11, leading: 12, bottom: 10, trailing: 10))
        .background(Color.tallyRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .shadow(color: .black.opacity(0.1), radius: 3, y: 1)
        .padding(10)
    }
}
