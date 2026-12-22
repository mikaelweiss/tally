import AVFoundation
import SwiftUI
import TallyCore
import TallyUI
import UIKit
import VisionKit

struct ConnectView: View {
    private enum Step: Hashable { case email, code, aboutYou, firstProject, scan, join }

    @Environment(MobileStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Binding var invite: InviteLink?

    @State private var path: [Step] = []
    @State private var email = ""
    @State private var code = ""
    @State private var name = ""
    @State private var token = ""
    @State private var businessName = ""
    @State private var clientName = ""
    @State private var projectName = ""
    @State private var hourlyRateCents: Int64?
    @State private var isWorking = false
    @State private var errorMessage: String?
    @FocusState private var isFocused: Bool
    #if DEBUG
        @State private var cloudAddress = TallyCloud.url.absoluteString
    #endif

    private var cloud: URL {
        #if DEBUG
            URL(string: cloudAddress) ?? TallyCloud.url
        #else
            TallyCloud.url
        #endif
    }

    var body: some View {
        NavigationStack(path: $path) {
            welcome
                .navigationDestination(for: Step.self) { step in
                    Group {
                        switch step {
                        case .email: emailPage
                        case .code: codePage
                        case .aboutYou: aboutYouPage
                        case .firstProject: firstProjectPage
                        case .scan: scanPage
                        case .join: joinPage
                        }
                    }
                    .background(Color.tallyGrouped)
                    .navigationBarTitleDisplayMode(.inline)
                }
        }
        .alert("Couldn’t Connect", isPresented: Binding { errorMessage != nil } set: {
            if !$0 {
                errorMessage = nil
            }
        }) {
            Button("OK") {}
        } message: {
            Text(errorMessage ?? "")
        }
        .onChange(of: invite, initial: true) { _, new in
            if new != nil {
                path = [.join]
            }
        }
    }

    private var welcome: some View {
        VStack(spacing: 8) {
            Spacer()
            AppIconDrawing(size: 112)
                .padding(.bottom, 12)
            Text("Tally").font(.largeTitle.bold())
            Text("Track your hours from anywhere.").foregroundStyle(Color.tallySecondary)
            Spacer()
            Spacer()
            WideButton("Sign In or Create Account") { path = [.email] }
            WideButton("Scan Code from Your Mac", isPrimary: false) { path = [.scan] }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background(Color.tallyGrouped)
        .toolbar {
            if !store.needsConnection {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
            }
        }
    }

    private var emailPage: some View {
        page("What’s your email?", "We’ll email you a code to sign in. If you’re new, we’ll create your account.") {
            #if DEBUG
                TextField("Server", text: $cloudAddress)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            #endif
            TextField("Email", text: $email)
                .textContentType(.emailAddress)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($isFocused)
        } action: {
            WideButton("Send Code", action: sendCode).disabled(isWorking || !email.contains("@"))
        }
    }

    private var codePage: some View {
        page("Check your email", "Enter the code we sent to \(email).") {
            TextField("6-digit code", text: $code)
                .textContentType(.oneTimeCode)
                .keyboardType(.numberPad)
                .font(.title2.weight(.semibold).monospacedDigit())
                .focused($isFocused)
                .onChange(of: code) { _, new in
                    let digits = String(new.filter(\.isNumber).prefix(6))
                    if digits != new {
                        code = digits
                    }
                    if digits.count == 6 {
                        signIn()
                    }
                }
            Button("Send a New Code", action: sendCode).disabled(isWorking)
        } action: {
            WideButton("Sign In", action: signIn).disabled(isWorking || code.count != 6)
        }
    }

    private var aboutYouPage: some View {
        page("About you", "Your business name appears on your invoices.") {
            TextField("Your name", text: $name)
                .textContentType(.name)
                .focused($isFocused)
            TextField("Business name", text: $businessName)
                .textContentType(.organizationName)
        } action: {
            WideButton("Continue") { path.append(.firstProject) }.disabled(isBlank(name) || isBlank(businessName))
        }
    }

    private var firstProjectPage: some View {
        page("What are you working on?", "Add your first project, or skip this and do it later.") {
            TextField("Client", text: $clientName)
                .focused($isFocused)
            TextField("Project", text: $projectName)
            MoneyField(title: "Hourly rate", currency: MobileStore.localCurrency, cents: $hourlyRateCents)
        } action: {
            VStack(spacing: 10) {
                WideButton("Start Tracking") { createWorkspace(skippingProject: false) }
                    .disabled(isWorking || isBlank(clientName) || isBlank(projectName))
                WideButton("Skip", isPrimary: false) { createWorkspace(skippingProject: true) }.disabled(isWorking)
            }
        }
        .navigationBarBackButtonHidden(isWorking)
    }

    private var scanPage: some View {
        VStack(alignment: .leading, spacing: 20) {
            heading("Scan the code", "On your Mac, open Tally, choose Team, then Invite.")
            CodeScanner { text in
                guard invite == nil, let found = InviteLink(text) else { return }
                invite = found
            }
            .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
            .frame(maxHeight: 430)
            Spacer(minLength: 0)
            WideButton("Paste Invite Link", isPrimary: false) {
                if let found = UIPasteboard.general.string.flatMap({ InviteLink($0) }) {
                    invite = found
                } else {
                    errorMessage = "Copy the whole invite link, then try again."
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 8)
    }

    private var joinPage: some View {
        page("Join your team", "Your name appears next to your time.") {
            TextField("Your name", text: $name)
                .textContentType(.name)
                .focused($isFocused)
        } action: {
            WideButton("Join", action: join).disabled(isWorking || isBlank(name))
        }
    }

    private func page(_ title: String, _ subtitle: String, @ViewBuilder fields: () -> some View, @ViewBuilder action: () -> some View) -> some View {
        Form {
            Group {
                Section { fields() } header: {
                    heading(title, subtitle)
                        .textCase(nil)
                        .padding(.bottom, 12)
                }
            }
            .listRowBackground(Color.tallySurface)
        }
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .bottom) {
            action()
                .padding(.horizontal, 24)
                .padding(.bottom, 8)
        }
        .onAppear { isFocused = true }
    }

    private func heading(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.title.bold())
                .foregroundStyle(Color.tallyText)
                .accessibilityAddTraits(.isHeader)
            Text(subtitle)
                .font(.body)
                .foregroundStyle(Color.tallySecondary)
        }
    }

    private func sendCode() {
        run {
            try await TallyAPIClient(baseURL: cloud).requestOTP(email: email)
            code = ""
            if path.last != .code {
                path.append(.code)
            }
        }
    }

    private func signIn() {
        run {
            let session = try await TallyAPIClient(baseURL: cloud).verifyOTP(email: email, code: code, displayName: email.components(separatedBy: "@").first ?? email)
            let found = try await TallyAPIClient(baseURL: cloud, token: session.token).listWorkspaces()
            guard !found.isEmpty else {
                token = session.token
                path = [.aboutYou]
                return
            }
            for workspace in found {
                try await store.connectWorkspace(
                    id: workspace.id, name: workspace.name, mode: .cloud, serverURL: cloud.absoluteString,
                    memberID: workspace.memberID, role: workspace.role, token: session.token
                )
            }
            dismiss()
        }
    }

    private func createWorkspace(skippingProject: Bool) {
        run {
            try await store.createWorkspace(
                businessName.trimmingCharacters(in: .whitespaces), ownerName: name.trimmingCharacters(in: .whitespaces),
                client: skippingProject ? "" : clientName.trimmingCharacters(in: .whitespaces),
                project: projectName.trimmingCharacters(in: .whitespaces), hourlyRateCents: hourlyRateCents ?? 0,
                server: cloud, token: token
            )
            dismiss()
        }
    }

    private func isBlank(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private func join() {
        guard let link = invite else { return }
        run {
            let joined = try await store.client(joining: link.server).redeemInvite(
                code: link.code, displayName: name.trimmingCharacters(in: .whitespaces), deviceName: UIDevice.current.model
            )
            try await store.connectWorkspace(
                id: joined.workspaceID, name: "Team", mode: TallyCloud.mode(for: link.server), serverURL: link.server.absoluteString,
                memberID: joined.memberID, role: joined.role, token: joined.token
            )
            invite = nil
            dismiss()
        }
    }

    private func run(_ work: @escaping () async throws -> Void) {
        guard !isWorking else { return }
        isWorking = true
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

struct WideButton: View {
    private let title: LocalizedStringKey
    private let isPrimary: Bool
    private let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    init(_ title: LocalizedStringKey, isPrimary: Bool = true, action: @escaping () -> Void) {
        self.title = title
        self.isPrimary = isPrimary
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .foregroundStyle(!isEnabled ? Color.tallyTertiary : isPrimary ? .tallyOnButton : .tallyText)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(isPrimary && isEnabled ? Color.tallyButton : .tallyFill, in: Capsule())
        }
        .buttonStyle(PressedStyle())
    }

    /// The plain style fades a disabled button until it can't be read.
    private struct PressedStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .contentShape(Capsule())
                .opacity(configuration.isPressed ? 0.7 : 1)
        }
    }
}

/// Reads QR codes with the camera.
private struct CodeScanner: View {
    let onFound: (String) -> Void
    @State private var isAllowed: Bool?

    var body: some View {
        ZStack {
            Color.black
            if isAllowed == true, DataScannerViewController.isSupported, DataScannerViewController.isAvailable {
                Scanner(onFound: onFound)
            } else if isAllowed != nil {
                Text(isAllowed == true
                    ? "This device can’t scan codes. Paste the link instead."
                    : "Allow camera access in Settings to scan the code, or paste the link instead.")
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(32)
            }
        }
        .task { isAllowed = await AVCaptureDevice.requestAccess(for: .video) }
    }

    private struct Scanner: UIViewControllerRepresentable {
        let onFound: (String) -> Void

        final class Coordinator: DataScannerViewControllerDelegate {
            let onFound: (String) -> Void
            init(onFound: @escaping (String) -> Void) {
                self.onFound = onFound
            }

            func dataScanner(_: DataScannerViewController, didAdd added: [RecognizedItem], allItems _: [RecognizedItem]) {
                for case let .barcode(code) in added {
                    if let text = code.payloadStringValue {
                        onFound(text)
                    }
                }
            }
        }

        func makeCoordinator() -> Coordinator {
            Coordinator(onFound: onFound)
        }

        func makeUIViewController(context: Context) -> DataScannerViewController {
            let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
            scanner.delegate = context.coordinator
            try? scanner.startScanning()
            return scanner
        }

        func updateUIViewController(_: DataScannerViewController, context _: Context) {}

        static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator _: Coordinator) {
            scanner.stopScanning()
        }
    }
}
