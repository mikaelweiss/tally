import AppKit
import CoreImage.CIFilterBuiltins
import Sparkle
import SwiftUI
import TallyCore
import TallyUI

struct ReportsView: View {
    @Environment(AppStore.self) private var store
    @State private var fromDate: Date = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date()
    @State private var toDate: Date = Date()
    @State private var selectedClientID: String = ""

    private var summary: ReportSummary? {
        guard let ws = store.currentWorkspace else { return nil }
        return try? store.repo.computeReport(
            workspaceID: ws.id,
            fromDate: DateFormatting.ymd(fromDate),
            toDate: DateFormatting.ymd(toDate),
            clientID: selectedClientID.isEmpty ? nil : selectedClientID,
            asOf: store.now
        )
    }

    var body: some View {
        let currency = store.currentWorkspace?.defaultCurrency ?? "USD"
        let isAdmin = (store.currentWorkspace?.currentRole ?? .admin) == .admin

        Form {
            Section("Range") {
                DatePicker("From", selection: $fromDate, displayedComponents: .date)
                DatePicker("To", selection: $toDate, displayedComponents: .date)
                Picker("Client", selection: $selectedClientID) {
                    Text("All Clients").tag("")
                    ForEach(store.clients) { c in Text(c.name).tag(c.id) }
                }
            }

            if let rep = summary {
                Section("Summary") {
                    LabeledContent("Total Hours", value: TimeMath.formatHM(minutes: rep.totalMinutes))
                    LabeledContent("Billable Hours", value: TimeMath.formatHM(minutes: rep.billableMinutes))
                    if isAdmin {
                        LabeledContent("Billable Amount", value: DateFormatting.formatCurrency(cents: rep.billableCents, currency: currency))
                        LabeledContent("Uninvoiced Amount", value: DateFormatting.formatCurrency(cents: rep.uninvoicedCents, currency: currency))
                        LabeledContent("Internal Cost", value: DateFormatting.formatCurrency(cents: rep.costCents, currency: currency))
                        LabeledContent("Profit", value: DateFormatting.formatCurrency(cents: rep.profitCents, currency: currency))
                    }
                }

                Section("Entries (\(rep.entries.count))") {
                    ForEach(rep.entries) { d in
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("\(d.clientName) — \(d.projectName)").font(.system(size: 13, weight: .medium))
                                Text("\(d.entry.entryDate) · \(d.taskName) · \(d.memberName)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(TimeMath.formatHM(minutes: d.totalMinutes(asOf: store.now)))
                                .monospacedDigit()
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Reports")
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button("Export CSV") {
                    guard let rep = summary else { return }
                    let csv = ExportRenderer.renderTimesheetCSV(entries: rep.entries, asOf: store.now)
                    let panel = NSSavePanel()
                    panel.allowedContentTypes = [.commaSeparatedText]
                    panel.nameFieldStringValue = "tally-report.csv"
                    if panel.runModal() == .OK, let url = panel.url {
                        try? csv.write(to: url, atomically: true, encoding: .utf8)
                    }
                }
            }
        }
    }
}

struct ProjectsView: View {
    @Environment(AppStore.self) private var store
    @State private var newClientName = ""
    @State private var newClientEmail = ""
    @State private var newProjectClientID = ""
    @State private var newProjectName = ""
    @State private var newProjectRateMethod: RateMethod = .project
    @State private var newProjectHourlyRate = "150"
    @State private var newTaskName = ""

    var body: some View {
        Form {
            Section("Clients") {
                ForEach(store.clients) { c in
                    LabeledContent(c.name, value: c.email.isEmpty ? c.currency : c.email)
                }
                HStack {
                    TextField("New client name", text: $newClientName)
                    TextField("Billing email", text: $newClientEmail)
                    Button("Add") {
                        guard let ws = store.currentWorkspace, !newClientName.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                        let c = Client(workspaceID: ws.id, name: newClientName.trimmingCharacters(in: .whitespaces), email: newClientEmail.trimmingCharacters(in: .whitespaces))
                        try? store.repo.saveClient(c)
                        newClientName = ""; newClientEmail = ""
                        store.refreshCurrentWorkspaceData()
                        if newProjectClientID.isEmpty { newProjectClientID = c.id }
                    }
                }
            }

            Section("Projects") {
                ForEach(store.projects) { p in
                    let clientName = store.clients.first(where: { $0.id == p.clientID })?.name ?? ""
                    LabeledContent("\(clientName) — \(p.name)") {
                        Text("\(p.rateMethod.rawValue.capitalized) · \(DateFormatting.formatCurrency(cents: p.hourlyRateCents))")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                if !store.clients.isEmpty {
                    Picker("Client", selection: $newProjectClientID) {
                        ForEach(store.clients) { c in Text(c.name).tag(c.id) }
                    }
                    TextField("New project name", text: $newProjectName)
                    Picker("Billable rate method", selection: $newProjectRateMethod) {
                        Text("Project hourly rate").tag(RateMethod.project)
                        Text("Task hourly rate").tag(RateMethod.task)
                        Text("Person hourly rate").tag(RateMethod.person)
                    }
                    TextField("Hourly rate (USD)", text: $newProjectHourlyRate)
                    Button("Add Project") {
                        guard let ws = store.currentWorkspace,
                              !newProjectClientID.isEmpty,
                              !newProjectName.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                        let cents = Int64(((Double(newProjectHourlyRate) ?? 0) * 100.0).rounded())
                        let p = Project(
                            workspaceID: ws.id,
                            clientID: newProjectClientID,
                            name: newProjectName.trimmingCharacters(in: .whitespaces),
                            rateMethod: newProjectRateMethod,
                            hourlyRateCents: cents
                        )
                        try? store.repo.saveProject(p)
                        newProjectName = ""
                        store.refreshCurrentWorkspaceData()
                    }
                }
            }

            Section("Tasks") {
                ForEach(store.tasks) { t in
                    LabeledContent(t.name, value: t.defaultBillable ? "Billable" : "Non-billable")
                }
                HStack {
                    TextField("New task name", text: $newTaskName)
                    Button("Add") {
                        guard let ws = store.currentWorkspace, !newTaskName.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                        try? store.repo.saveTask(TaskItem(workspaceID: ws.id, name: newTaskName.trimmingCharacters(in: .whitespaces)))
                        newTaskName = ""
                        store.refreshCurrentWorkspaceData()
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Projects")
        .onAppear {
            if newProjectClientID.isEmpty {
                newProjectClientID = store.clients.first?.id ?? ""
            }
        }
    }
}

struct TeamView: View {
    @Environment(AppStore.self) private var store
    @State private var inviteRole: MemberRole = .member
    @State private var generatedCode: String?
    @State private var inviteError: String?
    @State private var costRateInput: String = ""

    var body: some View {
        Form {
            Section("Team Members") {
                ForEach(store.members) { m in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(m.displayName).font(.system(size: 13.5, weight: .medium))
                            Text(m.role.rawValue.capitalized)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(DateFormatting.formatCurrency(cents: m.defaultBillableRateCents) + "/hr")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if let ws = store.currentWorkspace, ws.connectionMode != .local {
                Section("Invite Teammate or Pair iOS") {
                    Picker("Role", selection: $inviteRole) {
                        Text("Member").tag(MemberRole.member)
                        Text("Admin").tag(MemberRole.admin)
                    }
                    Button("Generate One-Time Invite Link & QR Code") {
                        generateInvite()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.tallyAccent)
                    .disabled(store.isOffline)

                    if let code = generatedCode, let server = ws.serverURL {
                        let deepLink = "tally://join?server=\(server)&code=\(code)"
                        VStack(alignment: .leading, spacing: 8) {
                            if let qr = makeQRCode(from: deepLink) {
                                Image(nsImage: qr)
                                    .interpolation(.none)
                                    .resizable()
                                    .frame(width: 140, height: 140)
                            }
                            Text(code)
                                .font(.system(.caption, design: .monospaced))
                                .textSelection(.enabled)
                        }
                        .padding(.vertical, 6)
                    }
                    if let err = inviteError {
                        Text(err).font(.caption).foregroundStyle(.red)
                    }
                }
            } else {
                Section("Teams") {
                    Text("This workspace is stored locally on this Mac. Migrate to a self-hosted server or Hosted Cloud in Settings to invite teammates and pair iOS devices.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Team")
    }

    private func generateInvite() {
        inviteError = nil
        Task {
            guard let ws = store.currentWorkspace, let client = store.apiClientForCurrentWorkspace() else { return }
            do {
                let res = try await client.createInvite(workspaceID: ws.id, role: inviteRole)
                generatedCode = res.code
            } catch {
                inviteError = error.localizedDescription
            }
        }
    }

    private func makeQRCode(from string: String) -> NSImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 6, y: 6))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: 140, height: 140))
    }
}

struct SettingsView: View {
    @Environment(AppStore.self) private var store
    let updater: SPUUpdater?

    @State private var companyName = ""
    @State private var companyEmail = ""
    @State private var companyAddress = ""
    @State private var idleMinutes = 15
    @State private var timerMode: TimerMode = .duration
    @State private var approvalsEnabled = false
    @State private var migrateServerURL = ""
    @State private var migrateToken = ""
    @State private var isMigrating = false
    @State private var migrationStatus: String?

    var body: some View {
        Form {
            Section("Timer & Timesheets") {
                Picker("Timer mode", selection: $timerMode) {
                    Text("Duration").tag(TimerMode.duration)
                    Text("Start & End Time").tag(TimerMode.startEnd)
                }
                Stepper("Idle alert after \(idleMinutes) minutes", value: $idleMinutes, in: 5...60, step: 5)
                Toggle("Require weekly timesheet approval", isOn: $approvalsEnabled)
            }

            Section("Business Profile (Invoices)") {
                TextField("Company Name", text: $companyName)
                TextField("Billing Email", text: $companyEmail)
                TextField("Address", text: $companyAddress)
                Button("Save Workspace Settings") {
                    saveSettings()
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.tallyAccent)
            }

            Section("Workspaces & Migration") {
                Button("Add or Connect Another Workspace…") {
                    OnboardingWindowController.shared.show()
                }
                if let ws = store.currentWorkspace, ws.connectionMode == .local {
                    TextField("Target server URL (e.g. https://tally.weisssolutions.org)", text: $migrateServerURL)
                    TextField("Session token", text: $migrateToken)
                    Button("Migrate This Local Workspace to Server") {
                        migrateLocalWorkspace(ws)
                    }
                    .disabled(migrateServerURL.isEmpty || migrateToken.isEmpty || isMigrating)
                }
                if let msg = migrationStatus {
                    Text(msg).font(.caption).foregroundStyle(.secondary)
                }
            }

            Section("App Updates") {
                Button("Check for Updates…") {
                    updater?.checkForUpdates()
                }
                .disabled(updater == nil)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Settings")
        .onAppear { loadFromWorkspace() }
        .onChange(of: store.currentWorkspace?.id) { _, _ in loadFromWorkspace() }
    }

    private func loadFromWorkspace() {
        guard let ws = store.currentWorkspace else { return }
        let p = ws.businessProfile
        companyName = p.companyName
        companyEmail = p.email
        companyAddress = p.address
        idleMinutes = ws.idleThresholdMinutes
        timerMode = ws.timerMode
        approvalsEnabled = ws.approvalsEnabled
    }

    private func saveSettings() {
        guard var ws = store.currentWorkspace else { return }
        ws.businessProfile = BusinessProfile(companyName: companyName, email: companyEmail, address: companyAddress)
        ws.idleThresholdMinutes = idleMinutes
        ws.timerMode = timerMode
        ws.approvalsEnabled = approvalsEnabled
        try? store.repo.updateWorkspace(ws)
        store.reloadAll()
    }

    private func migrateLocalWorkspace(_ ws: Workspace) {
        guard let url = URL(string: migrateServerURL.trimmingCharacters(in: .whitespaces)) else {
            migrationStatus = "Enter a valid server URL."
            return
        }
        isMigrating = true
        migrationStatus = nil
        Task {
            defer { isMigrating = false }
            do {
                let api = TallyAPIClient(baseURL: url, token: migrateToken.trimmingCharacters(in: .whitespaces))
                let res = try await api.importLocalWorkspace(from: store.repo, workspace: ws)
                var updated = ws
                updated.connectionMode = url.host == "tally.weisssolutions.org" ? .cloud : .selfHosted
                updated.serverURL = url.absoluteString
                updated.currentMemberID = res.memberID
                updated.lastSyncSeq = res.syncSeq
                KeychainStore.saveToken(migrateToken.trimmingCharacters(in: .whitespaces), forWorkspace: ws.id)
                try store.repo.updateWorkspace(updated)
                store.reloadAll()
                migrationStatus = "Workspace migrated and connected to \(url.host ?? url.absoluteString)."
            } catch {
                migrationStatus = error.localizedDescription
            }
        }
    }
}
