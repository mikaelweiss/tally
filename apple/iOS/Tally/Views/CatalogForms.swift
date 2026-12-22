import SwiftUI
import TallyCore
import TallyUI

/// Adds or changes a client, project, or task. Each one is its own sheet.
enum CatalogForm: Identifiable, View {
    case newClient, client(Client)
    case newProject(clientID: Client.ID?), project(Project)
    case newTask, task(TaskItem)

    nonisolated var id: String {
        switch self {
        case .newClient: "client"
        case .newProject: "project"
        case .newTask: "task"
        case let .client(client): client.id
        case let .project(project): project.id
        case let .task(task): task.id
        }
    }

    var body: some View {
        switch self {
        case .newClient: ClientForm(client: nil)
        case let .client(client): ClientForm(client: client)
        case let .newProject(clientID): ProjectForm(project: nil, clientID: clientID)
        case let .project(project): ProjectForm(project: project, clientID: project.clientID)
        case .newTask: TaskForm(task: nil)
        case let .task(task): TaskForm(task: task)
        }
    }
}

private struct ClientForm: View {
    @Environment(MobileStore.self) private var store
    let client: Client?
    @State private var draft: Client

    init(client: Client?) {
        self.client = client
        _draft = State(initialValue: client ?? Client(workspaceID: "", name: "", currency: ""))
    }

    var body: some View {
        let hasProjects = store.projects.contains { $0.clientID == draft.id }
        FormScreen(
            title: client == nil ? "New Client" : "Edit Client", isReady: !draft.name.isBlank, archiving: client?.name,
            archiveNote: hasProjects ? "Archive this client’s projects first." : nil
        ) { catalog, archived in
            var saved = draft
            saved.workspaceID = store.currentWorkspace?.id ?? ""
            saved.name = saved.name.trimmed
            saved.archived = archived
            try await catalog.save(saved)
        } fields: {
            Section {
                TextField("Name", text: $draft.name)
                TextField("Billing email", text: $draft.email)
                    .textContentType(.emailAddress)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("Address", text: $draft.address, axis: .vertical)
                CurrencyPicker(selection: $draft.currency)
            }
        }
        .onAppear {
            if draft.currency.isEmpty {
                draft.currency = store.currency
            }
        }
    }
}

private struct ProjectForm: View {
    @Environment(MobileStore.self) private var store
    let project: Project?
    @State private var draft: Project
    @State private var rate: Int64?
    @State private var firstClient = ""

    init(project: Project?, clientID: Client.ID?) {
        self.project = project
        _draft = State(initialValue: project ?? Project(workspaceID: "", clientID: clientID ?? "", name: ""))
        _rate = State(initialValue: project?.hourlyRateCents)
    }

    private var needsClient: Bool {
        project == nil && store.clients.isEmpty
    }

    var body: some View {
        FormScreen(
            title: project == nil ? "New Project" : "Edit Project",
            isReady: !draft.name.isBlank && (needsClient ? !firstClient.isBlank : !draft.clientID.isEmpty), archiving: project?.name
        ) { catalog, archived in
            var saved = draft
            saved.workspaceID = store.currentWorkspace?.id ?? ""
            saved.name = saved.name.trimmed
            saved.hourlyRateCents = rate ?? 0
            saved.archived = archived
            if needsClient {
                let client = Client(workspaceID: saved.workspaceID, name: firstClient.trimmed, currency: store.currency)
                try await catalog.save(client)
                saved.clientID = client.id
                // If the project fails to save, trying again uses this client.
                draft.clientID = client.id
            }
            try await catalog.save(saved)
        } fields: {
            Section {
                if needsClient {
                    TextField("Client", text: $firstClient)
                } else if project == nil {
                    Picker("Client", selection: $draft.clientID) {
                        ForEach(store.clients) { Text($0.name).tag($0.id) }
                    }
                }
                TextField(needsClient ? "Project" : "Name", text: $draft.name)
            }
            Section {
                Toggle("Billable", isOn: $draft.billable).tint(.tallyAccent)
                if draft.billable {
                    Picker("Bill by", selection: $draft.rateMethod) {
                        Text("Project rate").tag(RateMethod.project)
                        Text("Task rate").tag(RateMethod.task)
                        Text("Person’s rate").tag(RateMethod.person)
                    }
                    if draft.rateMethod == .project {
                        MoneyField(title: "Hourly rate", currency: store.currency, cents: $rate)
                    }
                }
            } footer: {
                if project != nil {
                    Text("Rate changes apply to time you haven’t invoiced or approved.").foregroundStyle(Color.tallySecondary)
                }
            }
        }
        .onAppear {
            if draft.clientID.isEmpty {
                draft.clientID = store.clients.first?.id ?? ""
            }
        }
    }
}

private struct TaskForm: View {
    @Environment(MobileStore.self) private var store
    let task: TaskItem?
    @State private var draft: TaskItem
    @State private var rate: Int64?

    init(task: TaskItem?) {
        self.task = task
        _draft = State(initialValue: task ?? TaskItem(workspaceID: "", name: ""))
        _rate = State(initialValue: task?.defaultHourlyRateCents)
    }

    var body: some View {
        FormScreen(title: task == nil ? "New Task" : "Edit Task", isReady: !draft.name.isBlank, archiving: task?.name) { catalog, archived in
            var saved = draft
            saved.workspaceID = store.currentWorkspace?.id ?? ""
            saved.name = saved.name.trimmed
            saved.defaultHourlyRateCents = rate ?? 0
            saved.archived = archived
            try await catalog.save(saved)
        } fields: {
            Section {
                TextField("Name", text: $draft.name)
            }
            Section {
                Toggle("Billable", isOn: $draft.defaultBillable).tint(.tallyAccent)
                if draft.defaultBillable {
                    MoneyField(title: "Default rate", currency: store.currency, cents: $rate)
                }
            } footer: {
                if draft.defaultBillable {
                    Text("Used by projects that bill by task rate.").foregroundStyle(Color.tallySecondary)
                }
            }
        }
    }
}

/// A sheet that stays open until the server has the change.
private struct FormScreen<Fields: View>: View {
    @Environment(MobileStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let title: LocalizedStringKey
    let isReady: Bool
    /// The name of something that can be archived.
    let archiving: String?
    /// Why it can't be archived yet.
    var archiveNote: LocalizedStringKey?
    let save: (_ catalog: WorkspaceCatalog, _ archived: Bool) async throws -> Void
    @ViewBuilder let fields: Fields

    @State private var isWorking = false
    @State private var isArchiving = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    fields
                    if let archiving {
                        Section {
                            Button("Archive…") { isArchiving = true }
                                .foregroundStyle(archiveNote == nil ? Color.tallyAccent : .tallyTertiary)
                                .disabled(archiveNote != nil)
                                .alert("Archive \(archiving)?", isPresented: $isArchiving) {
                                    Button("Cancel", role: .cancel) {}
                                    Button("Archive") { submit(archived: true) }
                                } message: {
                                    Text("You won’t be able to track time to it. Time you already tracked stays, and you can restore it from Archived.")
                                }
                        } footer: {
                            if let archiveNote {
                                Text(archiveNote).foregroundStyle(Color.tallySecondary)
                            }
                        }
                    }
                }
                .listRowBackground(Color.tallySurface)
                .disabled(isWorking)
            }
            .scrollContentBackground(.hidden)
            .background(Color.tallyGrouped)
            .tint(.tallySecondary)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }.disabled(isWorking)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark") { submit(archived: false) }
                        .tint(.tallyAccent)
                        .disabled(!isReady || isWorking)
                }
            }
            .alert("Couldn’t Save", isPresented: Binding { errorMessage != nil } set: {
                if !$0 {
                    errorMessage = nil
                }
            }) {
                Button("OK") {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .interactiveDismissDisabled(isWorking)
    }

    private func submit(archived: Bool) {
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                try await store.change { try await save($0, archived) }
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

struct MoneyField: View {
    private let title: LocalizedStringKey
    private let currency: String
    @Binding private var cents: Int64?
    @State private var draft: String

    init(title: LocalizedStringKey, currency: String, cents: Binding<Int64?>) {
        self.title = title
        self.currency = currency
        _cents = cents
        _draft = State(initialValue: cents.wrappedValue.flatMap { $0 == 0 ? nil : DateFormatting.formatCurrency(cents: $0, currency: currency) } ?? "")
    }

    var body: some View {
        LabeledContent(title) {
            TextField(title, text: $draft, prompt: Text(verbatim: DateFormatting.formatCurrency(cents: 0, currency: currency)))
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .onChange(of: draft) { old, new in
                    let amount = Money.cents(new)
                    if amount == nil, new.contains(where: \.isNumber) {
                        draft = old
                    } else {
                        cents = amount
                    }
                }
        }
    }
}

private extension String {
    var trimmed: String {
        trimmingCharacters(in: .whitespaces)
    }

    var isBlank: Bool {
        trimmed.isEmpty
    }
}
