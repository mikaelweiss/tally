import Sparkle
import SwiftUI
import TallyCore
import TallyUI

struct SettingsView: View {
    enum Tab { case general, business, workspaces, about }

    @Environment(AppStore.self) private var store
    let updater: SPUUpdater?
    @State private var tab = Tab.general
    @State private var changes = ChangeRunner()

    var body: some View {
        Form {
            if let workspace = store.currentWorkspace {
                switch tab {
                case .general: general(workspace)
                case .business: business(workspace)
                case .workspaces: workspaces
                case .about: about
                }
            }
        }
        .tallyForm()
        .frame(maxWidth: 660)
        .frame(maxWidth: .infinity)
        .navigationTitle("Settings")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Picker("Section", selection: $tab) {
                    if store.isAdmin {
                        Text("General").tag(Tab.general)
                        Text("Business").tag(Tab.business)
                    }
                    Text("Workspaces").tag(Tab.workspaces)
                    Text("About").tag(Tab.about)
                }
                .pickerStyle(.segmented)
            }
        }
        .changeErrors(changes)
        .onAppear { if !store.isAdmin { tab = .workspaces } }
    }

    private func save(_ workspace: Workspace, _ edit: (inout Workspace) -> Void) {
        var new = workspace
        edit(&new)
        changes.run(store, { try await $0.save(settings: new) })
    }

    @ViewBuilder
    private func general(_ workspace: Workspace) -> some View {
        Section("Timer") {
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
            Section {
                Toggle("Approve weekly timesheets", isOn: Binding { workspace.approvalsEnabled } set: { on in save(workspace) { $0.approvalsEnabled = on } })
            } header: {
                Text("Team")
            } footer: {
                Text("People submit their week, and an admin approves it. Approved time is locked.").foregroundStyle(Color.tallySecondary)
            }
        }
    }

    @ViewBuilder
    private func business(_ workspace: Workspace) -> some View {
        let profile = workspace.businessProfile
        Section("On your invoices") {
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
        Section("Invoice defaults") {
            CurrencyPicker(selection: Binding { workspace.defaultCurrency } set: { code in save(workspace) { $0.defaultCurrency = code } })
            SavingField(title: "Number prefix", value: workspace.invoicePrefix) { text in save(workspace) { $0.invoicePrefix = text } }
            SavingField(title: "Next number", value: String(format: "%04d", workspace.nextInvoiceNumber)) { text in
                if let number = Int(text), number > 0 { save(workspace) { $0.nextInvoiceNumber = number } }
            }
        }
    }

    private var workspaces: some View {
        Section {
            ForEach(store.workspaces) { workspace in
                LabeledContent {
                    if workspace.connectionMode == .local {
                        Button("Move…") { SetupWindowController.shared.show(purpose: .move(workspace)) }
                    } else if workspace.id == store.currentWorkspace?.id {
                        Text(store.isOffline ? "Offline" : store.isSyncing ? "Syncing" : "Synced")
                    }
                } label: {
                    Text(workspace.name)
                    Text(place(workspace))
                }
            }
        } header: {
            HStack {
                Text("Workspaces")
                Spacer()
                Button("Add Workspace", systemImage: "plus") { SetupWindowController.shared.show() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Add Workspace")
            }
        }
    }

    private func place(_ workspace: Workspace) -> String {
        switch workspace.connectionMode {
        case .local: String(localized: "On this Mac")
        case .cloud: String(localized: "Tally Cloud")
        case .selfHosted: workspace.serverURL.flatMap { URL(string: $0)?.host() } ?? String(localized: "Your server")
        }
    }

    @ViewBuilder
    private var about: some View {
        Section {
            VStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 104, height: 104)
                    .accessibilityHidden(true)
                VStack(spacing: 3) {
                    Text("Tally").font(.system(size: 22, weight: .bold))
                    Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                        .foregroundStyle(Color.tallySecondary)
                }
                Button("Check for Updates…") { updater?.checkForUpdates() }
                    .disabled(updater == nil)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .listRowBackground(Color.clear)
        }
        Section {
            if let updater {
                Toggle("Update automatically", isOn: Binding { updater.automaticallyDownloadsUpdates } set: { on in
                    updater.automaticallyChecksForUpdates = on || updater.automaticallyChecksForUpdates
                    updater.automaticallyDownloadsUpdates = on
                })
            }
            ExternalLink(title: "Website", url: TallyCloud.url)
            ExternalLink(title: "Source code", url: URL(string: "https://github.com/mikaelweiss/tally")!)
        }
    }
}

/// A row that opens a web page.
private struct ExternalLink: View {
    let title: LocalizedStringKey
    let url: URL

    var body: some View {
        Link(destination: url) {
            HStack {
                Text(title).foregroundStyle(Color.tallyText)
                Spacer()
                Image(systemName: "arrow.up.right")
                    .fontWeight(.medium)
                    .foregroundStyle(Color.tallySecondary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
    }
}
