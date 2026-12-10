import SwiftUI
import TallyCore
import TallyUI
import UIKit
import UserNotifications

struct ConnectWorkspaceSheet: View {
    enum Mode { case choose, cloud, selfHosted }

    @Environment(MobileStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let allowDismiss: Bool

    @State private var mode: Mode = .choose
    #if DEBUG
    @State private var cloudServerURL = "https://tally.weisssolutions.org"
    #endif
    @State private var email = ""
    @State private var otpCode = ""
    @State private var otpSent = false
    @State private var displayName = UIDevice.current.name
    @State private var serverURL = ""
    @State private var inviteCode = ""
    @State private var isWorking = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                switch mode {
                case .choose:
                    Section {
                        Button {
                            mode = .cloud
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "cloud")
                                    .foregroundStyle(Color.tallyAccent)
                                    .frame(width: 28, height: 28)
                                    .background(Color.tallyAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Hosted Cloud (Free)").foregroundStyle(.primary)
                                    Text("tally.weisssolutions.org").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                            }
                        }
                    }

                    Section("Self-Hosted Server") {
                        Button {
                            if let pasted = UIPasteboard.general.string {
                                parseInviteLink(pasted)
                            }
                            mode = .selfHosted
                        } label: {
                            Label("Paste Invite Link from Mac", systemImage: "link")
                        }
                    }

                case .cloud:
                    Section("Hosted Cloud") {
                        #if DEBUG
                        TextField("Server URL", text: $cloudServerURL, prompt: Text("http://192.168.x.x:8080"))
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        #endif
                        TextField("Email", text: $email)
                            .keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never)
                        if otpSent {
                            TextField("6-Digit Code", text: $otpCode)
                                .keyboardType(.numberPad)
                            TextField("Your Name", text: $displayName)
                        }
                    }
                    Section {
                        if !otpSent {
                            Button("Send Sign-In Code") { requestOTP() }
                                .disabled(isWorking || !email.contains("@"))
                        } else {
                            Button("Sign In") { verifyOTP() }
                                .disabled(isWorking || otpCode.count < 6)
                        }
                    }

                case .selfHosted:
                    Section("Self-Hosted Server") {
                        TextField("Server URL", text: $serverURL, prompt: Text("https://time.example.com"))
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                        TextField("Invite Code", text: $inviteCode)
                            .textInputAutocapitalization(.never)
                        TextField("Your Name", text: $displayName)
                    }
                    Section {
                        Button("Connect") { redeemInvite() }
                            .disabled(isWorking || serverURL.isEmpty || inviteCode.isEmpty)
                    }
                }

                if let err = errorMessage {
                    Section {
                        Text(err).font(.caption).foregroundStyle(.red)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Connect Workspace")
            .toolbar {
                if mode != .choose {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Back") { mode = .choose; errorMessage = nil }
                    }
                } else if allowDismiss {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") { dismiss() }
                    }
                }
            }
        }
    }

    private func parseInviteLink(_ raw: String) {
        guard let comps = URLComponents(string: raw),
              let items = comps.queryItems else { return }
        if let s = items.first(where: { $0.name == "server" })?.value { serverURL = s }
        if let c = items.first(where: { $0.name == "code" })?.value { inviteCode = c }
    }

    private var resolvedCloudBaseURL: URL? {
        #if DEBUG
        let trimmed = cloudServerURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host != nil else {
            return nil
        }
        return url
        #else
        return URL(string: "https://tally.weisssolutions.org")
        #endif
    }

    private func requestOTP() {
        guard let baseURL = resolvedCloudBaseURL else {
            errorMessage = "Enter a valid server URL."
            return
        }
        isWorking = true; errorMessage = nil
        Task {
            defer { isWorking = false }
            do {
                let api = TallyAPIClient(baseURL: baseURL)
                try await api.requestOTP(email: email)
                otpSent = true
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func verifyOTP() {
        guard let baseURL = resolvedCloudBaseURL else {
            errorMessage = "Enter a valid server URL."
            return
        }
        isWorking = true; errorMessage = nil
        Task {
            defer { isWorking = false }
            do {
                let api = TallyAPIClient(baseURL: baseURL)
                let res = try await api.verifyOTP(email: email, code: otpCode, displayName: displayName)
                let authed = TallyAPIClient(baseURL: baseURL, token: res.token)
                let existing = try await authed.listWorkspaces()
                let wsID: String
                let wsTitle: String
                let memberID: String
                let role: MemberRole
                if let first = existing.first {
                    wsID = first.id
                    wsTitle = first.name
                    memberID = first.memberID
                    role = first.role
                } else {
                    wsTitle = res.displayName
                    let created = try await authed.createWorkspace(name: wsTitle)
                    wsID = created.id
                    memberID = created.memberID
                    role = created.role
                }
                try await store.connectWorkspace(
                    id: wsID,
                    name: wsTitle,
                    mode: .cloud,
                    serverURL: baseURL.absoluteString,
                    memberID: memberID,
                    role: role,
                    token: res.token
                )
                if allowDismiss { dismiss() }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func redeemInvite() {
        isWorking = true; errorMessage = nil
        Task {
            defer { isWorking = false }
            guard let url = URL(string: serverURL.trimmingCharacters(in: .whitespaces)) else {
                errorMessage = "Enter a valid server URL."
                return
            }
            do {
                let api = TallyAPIClient(baseURL: url)
                let res = try await api.redeemInvite(
                    code: inviteCode.trimmingCharacters(in: .whitespaces),
                    displayName: displayName.isEmpty ? "iPhone" : displayName,
                    deviceName: UIDevice.current.name
                )
                try await store.connectWorkspace(
                    id: res.workspaceID,
                    name: url.host ?? "Self-Hosted",
                    mode: .selfHosted,
                    serverURL: url.absoluteString,
                    memberID: res.memberID,
                    role: res.role,
                    token: res.token
                )
                if allowDismiss { dismiss() }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

struct ProjectsListView: View {
    @Environment(MobileStore.self) private var store

    var body: some View {
        NavigationStack {
            List {
                ForEach(store.clients) { client in
                    let clientProjects = store.projects.filter { $0.clientID == client.id }
                    Section(client.name) {
                        ForEach(clientProjects) { p in
                            Text(p.name)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Projects")
        }
    }
}

struct MobileSettingsView: View {
    @Environment(MobileStore.self) private var store
    @State private var showingConnect = false

    var body: some View {
        @Bindable var bindable = store
        NavigationStack {
            List {
                Section("Workspaces") {
                    ForEach(store.workspaces) { ws in
                        Button {
                            store.selectWorkspace(ws)
                        } label: {
                            HStack {
                                Text(ws.name).foregroundStyle(.primary)
                                Spacer()
                                if store.currentWorkspace?.id == ws.id {
                                    Image(systemName: "checkmark").foregroundStyle(Color.tallyAccent)
                                }
                            }
                        }
                    }
                    Button("Connect Another Workspace…") { showingConnect = true }
                }

                Section("Forgotten-Timer Alerts") {
                    Picker("Alert after", selection: $bindable.forgottenTimerMinutes) {
                        Text("2 hours").tag(120)
                        Text("4 hours").tag(240)
                        Text("8 hours").tag(480)
                    }
                    Button("Enable Push Notifications") {
                        Task {
                            let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
                            if granted {
                                UIApplication.shared.registerForRemoteNotifications()
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Settings")
            .sheet(isPresented: $showingConnect) {
                ConnectWorkspaceSheet(allowDismiss: true)
                    .environment(store)
            }
        }
    }
}
