import SwiftUI
import TallyCore
import TallyUI

struct SetupView: View {
    @Bindable var model: SetupModel
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            if model.step != .welcome {
                footer
            }
        }
        .padding(.top, 28)
        .frame(width: 600, height: 484)
        .background(Color.tallyBackground)
        .foregroundStyle(Color.tallyText)
        .onChange(of: model.step, initial: true) { focused = true }
    }

    @ViewBuilder
    private var content: some View {
        switch model.step {
        case .welcome: welcome
        case .place: place
        case .cloudEmail: cloudEmail
        case .cloudCode: cloudCode
        case .server: server
        case .installing: installing
        case .aboutYou: aboutYou
        case .firstProject: firstProject
        case .join: join
        }
    }

    private var welcome: some View {
        VStack(spacing: 24) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 132, height: 132)
                .accessibilityHidden(true)
            VStack(spacing: 8) {
                Text("Welcome to Tally")
                    .font(.system(size: 30, weight: .bold))
                Text("Track your hours. Send the invoice.")
                    .font(.system(size: 15))
                    .foregroundStyle(Color.tallySecondary)
            }
            VStack(spacing: 10) {
                Button { model.go(.place) } label: {
                    PrimaryLabel("Get Started").frame(width: 190)
                }
                .primaryButtonStyle()
                .keyboardShortcut(.defaultAction)
                Button { model.go(.join) } label: {
                    Text("Join a Team").frame(width: 190)
                }
            }
            .controlSize(.large)
        }
        .frame(maxHeight: .infinity)
        .padding(.bottom, 28)
    }

    private var place: some View {
        page(model.purpose == .newWorkspace ? "Where should Tally keep your time?" : "Where should this workspace move?",
             model.purpose == .newWorkspace ? "You can move it later." : "All your time, projects, and invoices move with it.") {
            Picker("Place", selection: $model.place) {
                ForEach(model.places, id: \.self) { option in
                    placeRow(option).tag(option)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
    }

    private func placeRow(_ option: SetupModel.Place) -> some View {
        let (symbol, title, detail): (String, LocalizedStringKey, LocalizedStringKey) = switch option {
        case .thisMac: ("laptopcomputer", "On This Mac", "Just for you. No account needed.")
        case .cloud: ("cloud", "Tally Cloud", "Free. Syncs with your iPhone and your team.")
        case .server: ("server.rack", "Your Own Server", "Tally sets it up for you. Syncs with your iPhone and your team.")
        }
        return HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 20))
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(detail).foregroundStyle(Color.tallySecondary)
            }
        }
        .padding(.vertical, 8)
        .padding(.leading, 4)
    }

    private var cloudEmail: some View {
        page("Sign in to Tally Cloud", "We’ll email you a code. There’s no password to remember.") {
            #if DEBUG
            TextField("Server", text: $model.cloudAddress)
            #endif
            TextField("Email", text: $model.email, prompt: Text("name@example.com"))
                .textContentType(.emailAddress)
                .focused($focused)
        }
    }

    private var cloudCode: some View {
        page("Check your email", "Enter the 6-digit code we sent to \(model.email).") {
            TextField("Code", text: $model.code, prompt: Text("6 digits"))
                .textContentType(.oneTimeCode)
                .monospacedDigit()
                .focused($focused)
                .onChange(of: model.code) { _, new in
                    let digits = String(new.filter(\.isNumber).prefix(6))
                    if digits != new {
                        model.code = digits
                    } else if digits.count == 6 {
                        model.signIn()
                    } else if !digits.isEmpty {
                        model.errorMessage = nil
                    }
                }
        } below: {
            HStack(spacing: 4) {
                Text("Didn’t get it?").foregroundStyle(Color.tallySecondary)
                Button("Send a New Code") { model.sendCode() }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.tallyAccent)
                    .disabled(model.isWorking)
            }
        }
    }

    private var server: some View {
        page(model.rejectedHost.map { "Tally can’t sign in to \($0)" } ?? "Choose your server",
             model.rejectedHost != nil
                ? "Check the user name, and make sure your SSH key is allowed on that computer."
                : (model.discovery.hosts.isEmpty ? "Enter the address of a Mac or Linux computer you can sign in to." : "Tally found these computers on your network."),
             isLong: true) {
            if model.rejectedHost == nil {
                if !model.discovery.hosts.isEmpty {
                    Picker("Server", selection: $model.selectedHost) {
                        ForEach(model.discovery.hosts) { host in
                            LabeledContent(host.name) { Text(host.source.rawValue) }.tag(Optional(host.id))
                        }
                        Text("Other").tag(DiscoveredHost.ID?.none)
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                if model.selectedHost == nil {
                    TextField("Address", text: $model.otherAddress, prompt: Text("server.local"))
                        .focused($focused)
                }
            }
            Section(model.hostName.isEmpty ? "Sign in" : "Sign in to \(model.hostName)") {
                TextField("User name", text: $model.userName)
                if !model.discovery.sshKeys.isEmpty {
                    Picker("SSH key", selection: $model.keyPath) {
                        ForEach(model.discovery.sshKeys) { Text($0.name).tag($0.path) }
                    }
                }
            }
        }
    }

    private var installing: some View {
        VStack(alignment: .leading, spacing: 22) {
            heading("Setting up \(model.hostName)", "This usually takes less than a minute.")
            VStack(alignment: .leading, spacing: 14) {
                installRow(.connect, "Connect to \(model.hostName)")
                installRow(.copy, "Copy Tally")
                installRow(.start, "Start Tally")
                installRow(.check, "Check that it’s working")
            }
            .font(.system(size: 14))
        }
        .padding(.horizontal, 56)
        .padding(.top, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func installRow(_ step: SSHDeployStep, _ title: LocalizedStringKey) -> some View {
        let isDone = step.rawValue < model.installStep.rawValue
        let isCurrent = step == model.installStep
        return HStack(spacing: 12) {
            Group {
                if isDone {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.tallySuccess)
                } else if isCurrent {
                    ProgressView().controlSize(.small)
                } else {
                    Circle().fill(Color.tallySeparator).frame(width: 8, height: 8)
                }
            }
            .frame(width: 20, height: 20)
            Text(title)
                .fontWeight(isCurrent ? .semibold : .regular)
                .foregroundStyle(isDone || isCurrent ? Color.tallyText : Color.tallyTertiary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(isDone ? "Done" : isCurrent ? "In progress" : "Waiting")
    }

    private var aboutYou: some View {
        page("About you", "Your business name appears on your invoices. You can change it later in Settings.") {
            TextField("Your name", text: $model.yourName)
            TextField("Business name", text: $model.businessName, prompt: Text("Required"))
                .focused($focused)
        }
    }

    private var firstProject: some View {
        page("What are you working on?", "Add your first project, or skip this and do it later.") {
            TextField("Client", text: $model.clientName)
                .focused($focused)
            TextField("Project", text: $model.projectName)
            TextField("Hourly rate", text: $model.hourlyRate, prompt: Text("$0.00"))
        }
    }

    private var join: some View {
        page("Join a team", "Paste the invite link you were sent.") {
            TextField("Invite link", text: $model.inviteText, prompt: Text("tally://join"))
                .focused($focused)
            TextField("Your name", text: $model.yourName)
        }
    }

    /// - Parameter isLong: Lets the fields scroll when there are more than fit.
    private func page(
        _ title: String, _ subtitle: String, isLong: Bool = false,
        @ViewBuilder fields: () -> some View, @ViewBuilder below: () -> some View = { EmptyView() }
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            heading(title, subtitle)
                .padding(.horizontal, 56)
                .padding(.top, 10)
            Form { fields() }
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
                .fixedSize(horizontal: false, vertical: !isLong)
                .padding(.horizontal, 36)
            VStack(alignment: .leading, spacing: 10) {
                if let error = model.errorMessage {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Color.tallyDanger)
                        .fixedSize(horizontal: false, vertical: true)
                }
                below()
            }
            .padding(.horizontal, 66)
            .padding(.bottom, isLong ? 10 : 0)
        }
    }

    private func heading(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 24, weight: .bold))
                .accessibilityAddTraits(.isHeader)
            Text(subtitle)
                .font(.system(size: 14))
                .foregroundStyle(Color.tallySecondary)
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if model.step == .installing {
                Button("Cancel") { model.cancelInstall() }
            } else if model.canGoBack {
                Button("Back") { model.back() }
            }
            if model.step == .firstProject {
                Button("Skip") { model.finish(skippingProject: true) }
            }
            Spacer()
            if model.isWorking {
                ProgressView().controlSize(.small)
            }
            if let action = primaryAction {
                PrimaryButton(action.title, action: action.perform)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!action.isReady || model.isWorking)
            }
        }
        .controlSize(.large)
        .disabled(model.isWorking)
        .padding(.horizontal, 24)
        .padding(.bottom, 22)
    }

    private struct PrimaryAction {
        let title: LocalizedStringKey
        let isReady: Bool
        let perform: () -> Void
    }

    private var primaryAction: PrimaryAction? {
        let filled = { (text: String) in !text.trimmingCharacters(in: .whitespaces).isEmpty }
        return switch model.step {
        case .welcome, .installing: nil
        case .place: PrimaryAction(title: "Continue", isReady: true, perform: model.choosePlace)
        case .cloudEmail: PrimaryAction(title: "Send Code", isReady: model.email.contains("@"), perform: model.sendCode)
        case .cloudCode: PrimaryAction(title: "Sign In", isReady: model.code.count == 6, perform: model.signIn)
        case .server: PrimaryAction(title: model.rejectedHost == nil ? "Install" : "Try Again", isReady: filled(model.host) && filled(model.userName), perform: model.install)
        case .aboutYou: PrimaryAction(title: "Continue", isReady: filled(model.yourName) && filled(model.businessName), perform: { model.go(.firstProject) })
        case .firstProject: PrimaryAction(title: "Start Tracking", isReady: filled(model.clientName) && filled(model.projectName), perform: { model.finish(skippingProject: false) })
        case .join: PrimaryAction(title: "Join", isReady: filled(model.inviteText) && filled(model.yourName), perform: model.join)
        }
    }
}
