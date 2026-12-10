import Sparkle
import SwiftUI
import TallyCore
import TallyUI

/// Opens to the last pane used. Every pane is the same size, so the window never changes shape.
struct SettingsView: View {
    static let size = CGSize(width: 600, height: 500)

    enum Pane: String, CaseIterable, Identifiable {
        case general, business, workspaces

        var id: Self { self }

        var title: String {
            switch self {
            case .general: String(localized: "General")
            case .business: String(localized: "Business")
            case .workspaces: String(localized: "Workspaces")
            }
        }
    }

    @Environment(AppStore.self) private var store
    let updater: SPUUpdater?
    @AppStorage("settingsPane") private var saved = Pane.general

    private var panes: [Pane] { Pane.allCases.filter { $0 != .business || (store.isAdmin && store.currentWorkspace != nil) } }
    private var pane: Pane { panes.contains(saved) ? saved : .general }

    var body: some View {
        Group {
            switch pane {
            case .general: GeneralSettings(updater: updater)
            case .business: BusinessSettings()
            case .workspaces: WorkspaceSettings()
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Color.tallyBackground.ignoresSafeArea())
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Pane", selection: Binding { pane } set: { saved = $0 }) {
                    ForEach(panes) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }
        }
        .toolbar(removing: .title)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
    }
}

private struct SettingsPane<Content: View>: View {
    let changes: ChangeRunner
    @ViewBuilder let content: Content

    var body: some View {
        Form { content }
            .tallyForm()
            .scrollBounceBehavior(.basedOnSize)
            .foregroundStyle(Color.tallyText)
            .changeErrors(changes)
    }
}

extension ChangeRunner {
    fileprivate func save(_ workspace: Workspace, in store: AppStore, _ edit: (inout Workspace) -> Void) {
        var new = workspace
        edit(&new)
        run(store, { [new] in try await $0.save(settings: new) })
    }
}

struct GeneralSettings: View {
    @Environment(AppStore.self) private var store
    let updater: SPUUpdater?
    @State private var changes = ChangeRunner()

    var body: some View {
        SettingsPane(changes: changes) {
            if let workspace = store.currentWorkspace, store.isAdmin {
                timer(workspace)
            }
            if let updater {
                FormSection("Updates") {
                    Toggle("Update automatically", isOn: Binding { updater.automaticallyDownloadsUpdates } set: { on in
                        updater.automaticallyChecksForUpdates = on || updater.automaticallyChecksForUpdates
                        updater.automaticallyDownloadsUpdates = on
                    })
                }
            }
        }
    }

    private func save(_ workspace: Workspace, _ edit: (inout Workspace) -> Void) {
        changes.save(workspace, in: store, edit)
    }

    @ViewBuilder
    private func timer(_ workspace: Workspace) -> some View {
        FormSection("Timer") {
            Picker("Week starts on", selection: Binding { workspace.weekStartDay } set: { day in save(workspace) { $0.weekStartDay = day } }) {
                Text("Sunday").tag(0)
                Text("Monday").tag(1)
            }
            Picker("Ask if I’m away for", selection: Binding { workspace.idleThresholdMinutes } set: { minutes in save(workspace) { $0.idleThresholdMinutes = minutes } }) {
                ForEach([5, 10, 15, 20, 30, 45, 60].contains(workspace.idleThresholdMinutes) ? [5, 10, 15, 20, 30, 45, 60] : [workspace.idleThresholdMinutes, 5, 10, 15, 20, 30, 45, 60], id: \.self) {
                    Text("\($0) minutes").tag($0)
                }
            }
        }
        if store.isShared {
            FormSection("Team", note: "People submit their week, and an admin approves it. Approved time is locked.") {
                Toggle("Approve weekly timesheets", isOn: Binding { workspace.approvalsEnabled } set: { on in save(workspace) { $0.approvalsEnabled = on } })
            }
        }
    }
}

struct BusinessSettings: View {
    @Environment(AppStore.self) private var store
    @State private var changes = ChangeRunner()

    var body: some View {
        SettingsPane(changes: changes) {
            if let workspace = store.currentWorkspace, store.isAdmin {
                fields(workspace)
            } else {
                Text("Only admins can change these.")
            }
        }
    }

    private func save(_ workspace: Workspace, _ edit: (inout Workspace) -> Void) {
        changes.save(workspace, in: store, edit)
    }

    @ViewBuilder
    private func fields(_ workspace: Workspace) -> some View {
        let profile = workspace.businessProfile
        FormSection("On your invoices") {
            SavingField(title: "Business name", value: profile.companyName) { text in
                guard !text.isEmpty else { return }
                save(workspace) {
                    if $0.name == profile.companyName { $0.name = text }
                    $0.businessProfile.companyName = text
                }
            }
            SavingField(title: "Billing email", value: profile.email, prompt: "Optional") { text in save(workspace) { $0.businessProfile.email = text } }
            SavingField(title: "Address", value: profile.address, prompt: "Optional") { text in save(workspace) { $0.businessProfile.address = text } }
            SavingField(title: "Tax ID", value: profile.taxID, prompt: "Optional") { text in save(workspace) { $0.businessProfile.taxID = text } }
        }
        FormSection("Invoice defaults") {
            CurrencyPicker(selection: Binding { workspace.defaultCurrency } set: { code in save(workspace) { $0.defaultCurrency = code } })
            SavingField(title: "Number prefix", value: workspace.invoicePrefix) { text in save(workspace) { $0.invoicePrefix = text } }
            SavingField(title: "Next number", value: String(format: "%04d", workspace.nextInvoiceNumber)) { text in
                if let number = Int(text), number > 0 { save(workspace) { $0.nextInvoiceNumber = number } }
            }
        }
    }
}

struct WorkspaceSettings: View {
    @Environment(AppStore.self) private var store
    @State private var changes = ChangeRunner()
    @State private var deletion = AccountDeletion()

    var body: some View {
        SettingsPane(changes: changes) {
            FormSection {
                ForEach(store.workspaces) { workspace in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(workspace.name)
                            Text(place(workspace)).font(.subheadline).foregroundStyle(Color.tallySecondary)
                        }
                        Spacer()
                        if workspace.connectionMode != .local, workspace.id == store.currentWorkspace?.id {
                            Text(store.isOffline ? "Offline" : store.isSyncing ? "Syncing" : "Synced")
                                .foregroundStyle(Color.tallySecondary)
                        }
                        Menu("More", systemImage: "ellipsis") { actions(workspace) }
                            .labelStyle(.iconOnly)
                            .menuIndicator(.hidden)
                            .buttonStyle(.borderless)
                            .fixedSize()
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                    .contextMenu { actions(workspace) }
                }
            }
            Section {} footer: {
                Button("Add Workspace…") { SetupWindowController.shared.show() }
                    .tallyButtons()
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .deletesAccount(deletion)
    }

    @ViewBuilder
    private func actions(_ workspace: Workspace) -> some View {
        if workspace.connectionMode == .local {
            Button("Move…") { SetupWindowController.shared.show(purpose: .move(workspace)) }
        } else {
            Button("Delete Account…", role: .destructive) {
                deletion.ask(store.apiClient(for: workspace)) { account in
                    store.forget(account)
                    if store.needsOnboarding { SetupWindowController.shared.show() }
                }
            }
            .disabled(deletion.isWorking)
        }
    }

    private func place(_ workspace: Workspace) -> String {
        switch workspace.connectionMode {
        case .local: String(localized: "On this Mac")
        case .cloud: String(localized: "Tally Cloud")
        case .selfHosted: workspace.serverURL.flatMap { URL(string: $0)?.host() } ?? String(localized: "Your server")
        }
    }
}
