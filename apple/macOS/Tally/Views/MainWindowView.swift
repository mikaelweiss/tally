import SwiftUI
import TallyCore
import TallyUI

enum MainTab: String, Hashable, CaseIterable, Identifiable {
    case time, reports, invoices, projects, team

    var id: Self {
        self
    }

    var title: LocalizedStringKey {
        switch self {
        case .time: "Time"
        case .reports: "Reports"
        case .invoices: "Invoices"
        case .projects: "Projects"
        case .team: "Team"
        }
    }

    var drawing: ChalkIcon.Drawing {
        switch self {
        case .time: .time
        case .reports: .reports
        case .invoices: .invoices
        case .projects: .projects
        case .team: .team
        }
    }

    var isAdminOnly: Bool {
        switch self {
        case .invoices, .projects, .team: true
        case .time, .reports: false
        }
    }
}

struct MainWindowView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var navigation: MainNavigation

    private var tabs: [MainTab] {
        MainTab.allCases.filter { !$0.isAdminOnly || store.isAdmin }
    }

    private var selection: Binding<MainTab?> {
        Binding {
            tabs.contains(navigation.tab) ? navigation.tab : .time
        } set: { tab in
            if let tab {
                navigation.tab = tab
            }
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
            .rowHeight(32)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 8) {
                    if let timer = store.activeTimer, selection.wrappedValue != .time {
                        RunningTimerCard(timer: timer) { stop(timer) }
                            .transition(.opacity)
                    }
                    HStack(spacing: 4) {
                        workspaceMenu
                        settingsButton
                    }
                }
                .padding(10)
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
        .onChange(of: store.currentWorkspace?.id) { navigation.leaveWorkspace() }
    }

    private func stop(_ timer: TimeEntryDetail) {
        withAnimation(reduceMotion ? nil : .default) {
            store.toggleTimer(for: timer)
            navigation.show(timer, in: store)
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch selection.wrappedValue ?? .time {
        case .time: TimeView(navigation: navigation)
        case .reports: ReportsView(options: $navigation.reports)
        case .invoices: InvoicesView(path: path(\.invoicePath, in: .invoices), clientID: $navigation.invoiceClientID)
        case .projects: ProjectsView(tab: $navigation.projectsTab, selection: $navigation.projectSelection)
        case .team: TeamView(tab: $navigation.teamTab, selection: $navigation.selectedMember, path: path(\.teamPath, in: .team))
        }
    }

    /// A stack empties its path as it leaves the window, so only changes made while its section is open count.
    private func path(_ key: ReferenceWritableKeyPath<MainNavigation, [DetailRoute]>, in tab: MainTab) -> Binding<[DetailRoute]> {
        Binding { navigation[keyPath: key] } set: {
            if navigation.tab == tab {
                navigation[keyPath: key] = $0
            }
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
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.tallySecondary)
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .accessibilityLabel("Workspace")
        .accessibilityValue(store.currentWorkspace?.name ?? "")
    }

    private var settingsButton: some View {
        Button { SettingsWindowController.shared.show() } label: {
            ChalkIcon(.settings)
                .foregroundStyle(Color.tallySecondary)
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Settings")
        .accessibilityLabel("Settings")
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
            if let workspace = store.workspaces.first(where: { $0.id == id }) {
                store.selectWorkspace(workspace)
            }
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
    let onStop: () -> Void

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
                TimerButton(isRunning: true, action: onStop)
            }
        }
        .lineLimit(1)
        .padding(.init(top: 11, leading: 12, bottom: 10, trailing: 10))
        .background(Color.tallyRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .shadow(color: .black.opacity(0.1), radius: 3, y: 1)
    }
}
