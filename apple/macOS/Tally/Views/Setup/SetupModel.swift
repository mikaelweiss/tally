import Foundation
import Observation
import TallyCore

/// Walks someone from opening Tally to tracking time, or from this Mac to a server.
@MainActor
@Observable
final class SetupModel {
    enum Purpose: Equatable {
        case newWorkspace
        case move(Workspace)
    }

    enum Step: Equatable {
        case welcome, place, cloudEmail, cloudCode, server, installing, aboutYou, firstProject, join
    }

    enum Place: CaseIterable {
        case thisMac, cloud, server
    }

    /// Where the workspace goes once its details are filled in.
    private enum Destination {
        case thisMac
        case cloud(server: URL, token: String)
        case server(URL)
    }

    let purpose: Purpose
    private let store: AppStore
    private let onFinish: () -> Void

    private(set) var path: [Step]
    private(set) var isWorking = false
    private(set) var installStep = SSHDeployStep.connect
    private(set) var rejectedHost: String?
    var errorMessage: String?

    var place = Place.thisMac
    var email = ""
    var code = ""
    var yourName = NSFullUserName()
    var businessName = ""
    var clientName = ""
    var projectName = ""
    var hourlyRateCents: Int64?
    var inviteText = ""

    let discovery = HostDiscovery()
    var selectedHost: DiscoveredHost.ID?
    var otherAddress = ""
    var userName = NSUserName()
    var keyPath = ""

    #if DEBUG
    var cloudAddress = TallyCloud.url.absoluteString
    #endif

    private var hasChosenHost = false
    private var destination = Destination.thisMac
    private var installTask: Task<Void, Never>?

    init(store: AppStore, purpose: Purpose, invite: InviteLink? = nil, onFinish: @escaping () -> Void) {
        self.store = store
        self.purpose = purpose
        self.onFinish = onFinish
        if case .move = purpose {
            path = [.place]
            place = .cloud
        } else {
            path = [.welcome]
        }
        if let invite { open(invite) }
    }

    var step: Step { path.last ?? .welcome }
    var canGoBack: Bool { path.count > 1 && !isWorking }

    var places: [Place] {
        purpose == .newWorkspace ? Place.allCases : [.cloud, .server]
    }

    var host: String {
        discovery.hosts.first { $0.id == selectedHost }?.address ?? otherAddress.trimmingCharacters(in: .whitespaces)
    }

    var hostName: String {
        discovery.hosts.first { $0.id == selectedHost }?.name ?? host
    }

    private var cloudServer: URL? {
        #if DEBUG
        URL(string: cloudAddress.trimmingCharacters(in: .whitespaces))
        #else
        TallyCloud.url
        #endif
    }

    func go(_ step: Step) {
        errorMessage = nil
        path.append(step)
    }

    func back() {
        errorMessage = nil
        rejectedHost = nil
        path.removeLast()
    }

    func open(_ invite: InviteLink) {
        inviteText = invite.url.absoluteString
        path = [.welcome, .join]
    }

    func choosePlace() {
        switch place {
        case .thisMac:
            destination = .thisMac
            go(.aboutYou)
        case .cloud:
            go(.cloudEmail)
        case .server:
            discovery.startDiscovery()
            keyPath = discovery.sshKeys.first?.path ?? ""
            go(.server)
        }
    }

    func chooseHost(_ id: DiscoveredHost.ID?) {
        selectedHost = id
        hasChosenHost = true
    }

    /// Starts on the first computer found, until someone picks one.
    func suggestHost() {
        if !hasChosenHost { selectedHost = discovery.hosts.first?.id }
    }

    func sendCode() {
        guard let server = cloudServer else { return }
        run {
            try await TallyAPIClient(baseURL: server).requestOTP(email: self.email)
            self.code = ""
            if self.step != .cloudCode { self.go(.cloudCode) }
        }
    }

    func signIn() {
        guard let server = cloudServer else { return }
        run {
            let session = try await TallyAPIClient(baseURL: server).verifyOTP(email: self.email, code: self.code, displayName: self.yourName)
            if case .move(let workspace) = self.purpose {
                try await self.store.move(workspace, to: server, mode: .cloud, token: session.token)
                self.onFinish()
                return
            }
            let workspaces = try await TallyAPIClient(baseURL: server, token: session.token).listWorkspaces()
            for found in workspaces {
                try await self.store.connectRemoteWorkspace(
                    id: found.id, name: found.name, mode: .cloud, serverURL: server.absoluteString,
                    memberID: found.memberID, role: found.role, token: session.token
                )
            }
            if workspaces.isEmpty {
                self.destination = .cloud(server: server, token: session.token)
                self.go(.aboutYou)
            } else {
                self.onFinish()
            }
        }
    }

    func install() {
        let config = SSHDeployConfig(host: host, name: hostName, username: userName, keyPath: keyPath.isEmpty ? nil : keyPath, port: 22, serverPort: 8080)
        installStep = .connect
        rejectedHost = nil
        go(.installing)
        installTask = Task {
            do {
                let url = try await SSHDeployer.deploy(config: config) { step in
                    Task { @MainActor in self.installStep = step }
                }
                guard !Task.isCancelled else { return }
                if case .move(let workspace) = purpose {
                    let account = try await TallyAPIClient(baseURL: url).bootstrap(displayName: yourName, workspaceName: workspace.name)
                    try await store.move(workspace, to: url, mode: .selfHosted, token: account.token)
                    onFinish()
                } else {
                    destination = .server(url)
                    path.removeLast()
                    go(.aboutYou)
                }
            } catch {
                guard !Task.isCancelled else { return }
                back()
                if error is SSHSignInError {
                    rejectedHost = hostName
                } else {
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    func cancelInstall() {
        installTask?.cancel()
        back()
    }

    func finish(skippingProject: Bool) {
        let name = yourName.trimmingCharacters(in: .whitespaces)
        let business = businessName.trimmingCharacters(in: .whitespaces)
        let client = skippingProject ? "" : clientName.trimmingCharacters(in: .whitespaces)
        let project = projectName.trimmingCharacters(in: .whitespaces)
        let rate = hourlyRateCents ?? 0
        run {
            switch self.destination {
            case .thisMac:
                try self.store.completeLocalOnboarding(ownerName: name, workspaceName: business, clientName: client, projectName: project, hourlyRateCents: rate)
            case .cloud(let server, let token):
                let created = try await TallyAPIClient(baseURL: server, token: token).createWorkspace(name: business, ownerName: name)
                try await self.store.connectRemoteWorkspace(
                    id: created.id, name: business, mode: .cloud, serverURL: server.absoluteString,
                    memberID: created.memberID, role: created.role, token: token
                )
                try await self.addStarterWork(client: client, project: project, rate: rate)
            case .server(let server):
                let account = try await TallyAPIClient(baseURL: server).bootstrap(displayName: name, workspaceName: business)
                try await self.store.connectRemoteWorkspace(
                    id: account.workspaceID, name: business, mode: .selfHosted, serverURL: server.absoluteString,
                    memberID: account.memberID, role: account.role, token: account.token
                )
                try await self.addStarterWork(client: client, project: project, rate: rate)
            }
            self.onFinish()
        }
    }

    func join() {
        guard let invite = InviteLink(inviteText) else {
            errorMessage = "That isn’t a Tally invite link. Copy the whole link and paste it again."
            return
        }
        run {
            let joined = try await self.store.client(joining: invite.server).redeemInvite(
                code: invite.code, displayName: self.yourName, deviceName: Host.current().localizedName ?? "Mac"
            )
            try await self.store.connectRemoteWorkspace(
                id: joined.workspaceID, name: "Team", mode: TallyCloud.mode(for: invite.server), serverURL: invite.server.absoluteString,
                memberID: joined.memberID, role: joined.role, token: joined.token
            )
            self.onFinish()
        }
    }

    private func addStarterWork(client: String, project: String, rate: Int64) async throws {
        guard let workspace = store.currentWorkspace else { return }
        try await store.change { catalog in
            for name in ["Consulting", "Design", "Development"] {
                try await catalog.save(TaskItem(workspaceID: workspace.id, name: name))
            }
            if !client.isEmpty {
                let first = Client(workspaceID: workspace.id, name: client)
                try await catalog.save(first)
                try await catalog.save(Project(workspaceID: workspace.id, clientID: first.id, name: project.isEmpty ? "General" : project, hourlyRateCents: rate))
            }
        }
    }

    private func run(_ work: @escaping () async throws -> Void) {
        guard !isWorking else { return }
        isWorking = true
        errorMessage = nil
        Task {
            defer { isWorking = false }
            do {
                try await work()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
