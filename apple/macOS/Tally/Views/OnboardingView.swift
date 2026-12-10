import SwiftUI
import TallyCore
import TallyUI

struct OnboardingView: View {
    enum Step {
        case chooseMode
        case localSetup
        case selfHostSetup
        case cloudSetup
        case joinInvite
    }

    enum ModeChoice {
        case local, selfHost, cloud
    }

    @Environment(AppStore.self) private var store
    let onComplete: () -> Void

    @State private var step: Step = .chooseMode
    @State private var choice: ModeChoice = .local
    @State private var errorMessage: String?
    @State private var isWorking = false
    @State private var progressMessage = ""

    // Local fields
    @State private var ownerName = NSFullUserName()
    @State private var workspaceName = ""
    @State private var firstClient = ""
    @State private var firstProject = ""
    @State private var hourlyRate = "150"

    // Self-host fields
    @State private var discovery = HostDiscovery()
    @State private var sshHost = ""
    @State private var sshUser = NSUserName()
    @State private var sshKeyPath = ""
    @State private var serverPort = "8080"

    // Cloud OTP fields
    #if DEBUG
    @State private var cloudServerURL = "https://tally.weisssolutions.org"
    #endif
    @State private var cloudEmail = ""
    @State private var cloudCode = ""
    @State private var otpSent = false

    // Invite fields
    @State private var inviteServerURL = "https://tally.weisssolutions.org"
    @State private var inviteCode = ""

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch step {
                case .chooseMode: chooseModeView
                case .localSetup: localSetupView
                case .selfHostSetup: selfHostSetupView
                case .cloudSetup: cloudSetupView
                case .joinInvite: joinInviteView
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let err = errorMessage {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 28)
                    .padding(.bottom, 8)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var chooseModeView: some View {
        VStack(spacing: 16) {
            VStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.tallyAccent)
                    .frame(width: 44, height: 44)
                    .overlay {
                        Image(systemName: "clock")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                Text("Set Up Tally")
                    .font(.system(size: 20, weight: .bold))
                Text("Choose where to store your workspace. You can migrate later.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 24)

            Form {
                Section {
                    modeRow(.local, icon: "laptopcomputer", title: "This Mac", subtitle: "Local SQLite database. Solo use, no account.")
                    modeRow(.selfHost, icon: "server.rack", title: "Self-Host on Your Server", subtitle: "One-click SSH install. Teams and iOS, zero email setup.")
                    modeRow(.cloud, icon: "cloud", title: "Hosted Cloud (Free)", subtitle: "Sign in at tally.weisssolutions.org. Free team sync & iOS.")
                }
            }
            .formStyle(.grouped)

            HStack {
                Button("Join with Invite Link…") {
                    errorMessage = nil
                    step = .joinInvite
                }
                .buttonStyle(.link)
                .foregroundStyle(Color.tallyAccent)

                Spacer()

                Button("Continue") {
                    errorMessage = nil
                    switch choice {
                    case .local: step = .localSetup
                    case .selfHost:
                        discovery.startDiscovery()
                        sshKeyPath = discovery.sshKeys.first?.path ?? ""
                        step = .selfHostSetup
                    case .cloud: step = .cloudSetup
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.tallyAccent)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 20)
        }
    }

    private func modeRow(_ mode: ModeChoice, icon: String, title: String, subtitle: String) -> some View {
        Button {
            choice = mode
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 16))
                    .foregroundStyle(choice == mode ? Color.tallyAccent : .secondary)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13.5, weight: .semibold))
                    Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
                if choice == mode {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.tallyAccent)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var localSetupView: some View {
        VStack(spacing: 0) {
            Form {
                Section("Workspace") {
                    TextField("Your Name", text: $ownerName)
                    TextField("Business / Workspace Name", text: $workspaceName, prompt: Text("e.g. Weiss Solutions"))
                }
                Section("First Project (Optional)") {
                    TextField("Client Name", text: $firstClient, prompt: Text("e.g. Northstar Labs"))
                    TextField("Project Name", text: $firstProject, prompt: Text("e.g. Brand & Web"))
                    TextField("Hourly Rate (USD)", text: $hourlyRate)
                }
            }
            .formStyle(.grouped)

            HStack {
                Button("Back") { step = .chooseMode }
                Spacer()
                Button("Finish Setup") {
                    do {
                        try store.completeLocalOnboarding(
                            ownerName: ownerName.isEmpty ? "You" : ownerName,
                            workspaceName: workspaceName,
                            clientName: firstClient,
                            projectName: firstProject,
                            hourlyRateDollars: Double(hourlyRate) ?? 150
                        )
                        onComplete()
                    } catch {
                        errorMessage = "Could not create local workspace. Please try again."
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.tallyAccent)
            }
            .padding(20)
        }
    }

    private var selfHostSetupView: some View {
        VStack(spacing: 0) {
            Form {
                if !discovery.hosts.isEmpty {
                    Section("Discovered Machines") {
                        ForEach(discovery.hosts) { host in
                            Button {
                                sshHost = host.address
                            } label: {
                                HStack {
                                    Text(host.name)
                                    Spacer()
                                    Text("\(host.source.rawValue) · \(host.address)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    if sshHost == host.address {
                                        Image(systemName: "checkmark").foregroundStyle(Color.tallyAccent)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Section("SSH Details") {
                    TextField("Host or IP", text: $sshHost, prompt: Text("e.g. 100.x.y.z or server.local"))
                    TextField("Username", text: $sshUser)
                    TextField("Server Port", text: $serverPort)
                    TextField("Workspace Name", text: $workspaceName, prompt: Text("e.g. Weiss Solutions"))
                    TextField("Your Name", text: $ownerName)
                }
            }
            .formStyle(.grouped)

            if isWorking {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(progressMessage).font(.caption).foregroundStyle(.secondary)
                }
                .padding(.bottom, 8)
            }

            HStack {
                Button("Back") { step = .chooseMode }
                Spacer()
                Button("Install & Connect") {
                    deploySelfHosted()
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.tallyAccent)
                .disabled(isWorking || sshHost.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(20)
        }
    }

    private var cloudSetupView: some View {
        VStack(spacing: 0) {
            Form {
                Section("Hosted Cloud (tally.weisssolutions.org)") {
                    #if DEBUG
                    TextField("Server URL", text: $cloudServerURL, prompt: Text("http://localhost:8080"))
                    #endif
                    TextField("Email", text: $cloudEmail, prompt: Text("you@company.com"))
                    if otpSent {
                        TextField("6-Digit Code", text: $cloudCode)
                        TextField("Your Name", text: $ownerName)
                        TextField("Workspace Name", text: $workspaceName, prompt: Text("e.g. Weiss Solutions"))
                    }
                }
            }
            .formStyle(.grouped)

            HStack {
                Button("Back") { step = .chooseMode }
                Spacer()
                if !otpSent {
                    Button("Send Code") { sendCloudOTP() }
                        .buttonStyle(.borderedProminent)
                        .tint(Color.tallyAccent)
                        .disabled(isWorking || !cloudEmail.contains("@"))
                } else {
                    Button("Sign In") { verifyCloudOTP() }
                        .buttonStyle(.borderedProminent)
                        .tint(Color.tallyAccent)
                        .disabled(isWorking || cloudCode.count < 6)
                }
            }
            .padding(20)
        }
    }

    private var joinInviteView: some View {
        VStack(spacing: 0) {
            Form {
                Section("Join Team Workspace") {
                    TextField("Server URL", text: $inviteServerURL)
                    TextField("Invite Code", text: $inviteCode)
                    TextField("Your Name", text: $ownerName)
                }
            }
            .formStyle(.grouped)

            HStack {
                Button("Back") { step = .chooseMode }
                Spacer()
                Button("Join Workspace") { redeemInvite() }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.tallyAccent)
                    .disabled(isWorking || inviteCode.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(20)
        }
    }

    private func deploySelfHosted() {
        isWorking = true
        errorMessage = nil
        let cfg = SSHDeployConfig(
            host: sshHost.trimmingCharacters(in: .whitespaces),
            username: sshUser.trimmingCharacters(in: .whitespaces),
            keyPath: sshKeyPath.isEmpty ? nil : sshKeyPath,
            port: 22,
            serverPort: Int(serverPort) ?? 8080
        )
        Task {
            defer { isWorking = false }
            do {
                let url = try await SSHDeployer.deploy(config: cfg) { msg in
                    Task { @MainActor in progressMessage = msg }
                }
                let api = TallyAPIClient(baseURL: url)
                let wsTitle = workspaceName.isEmpty ? "Tally Workspace" : workspaceName
                let boot = try await api.bootstrap(displayName: ownerName.isEmpty ? "Admin" : ownerName, workspaceName: wsTitle)
                try await store.connectRemoteWorkspace(
                    id: boot.workspaceID,
                    name: wsTitle,
                    mode: .selfHosted,
                    serverURL: url.absoluteString,
                    memberID: boot.memberID,
                    role: boot.role,
                    token: boot.token
                )
                onComplete()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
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

    private func sendCloudOTP() {
        guard let baseURL = resolvedCloudBaseURL else {
            errorMessage = "Enter a valid server URL."
            return
        }
        isWorking = true
        errorMessage = nil
        Task {
            defer { isWorking = false }
            do {
                let api = TallyAPIClient(baseURL: baseURL)
                try await api.requestOTP(email: cloudEmail)
                otpSent = true
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func verifyCloudOTP() {
        guard let baseURL = resolvedCloudBaseURL else {
            errorMessage = "Enter a valid server URL."
            return
        }
        isWorking = true
        errorMessage = nil
        Task {
            defer { isWorking = false }
            do {
                let api = TallyAPIClient(baseURL: baseURL)
                let res = try await api.verifyOTP(email: cloudEmail, code: cloudCode, displayName: ownerName)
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
                    wsTitle = workspaceName.isEmpty ? res.displayName : workspaceName
                    let created = try await authed.createWorkspace(name: wsTitle)
                    wsID = created.id
                    memberID = created.memberID
                    role = created.role
                }
                try await store.connectRemoteWorkspace(
                    id: wsID,
                    name: wsTitle,
                    mode: .cloud,
                    serverURL: baseURL.absoluteString,
                    memberID: memberID,
                    role: role,
                    token: res.token
                )
                onComplete()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func redeemInvite() {
        isWorking = true
        errorMessage = nil
        Task {
            defer { isWorking = false }
            guard let url = URL(string: inviteServerURL.trimmingCharacters(in: .whitespaces)) else {
                errorMessage = "Enter a valid server URL."
                return
            }
            do {
                let api = TallyAPIClient(baseURL: url)
                let res = try await api.redeemInvite(
                    code: inviteCode.trimmingCharacters(in: .whitespaces),
                    displayName: ownerName.isEmpty ? "Member" : ownerName,
                    deviceName: Host.current().localizedName ?? "Mac"
                )
                try await store.connectRemoteWorkspace(
                    id: res.workspaceID,
                    name: "Team Workspace",
                    mode: url.host == "tally.weisssolutions.org" ? .cloud : .selfHosted,
                    serverURL: url.absoluteString,
                    memberID: res.memberID,
                    role: res.role,
                    token: res.token
                )
                onComplete()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
