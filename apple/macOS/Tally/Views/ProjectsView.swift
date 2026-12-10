import SwiftUI
import TallyCore
import TallyUI

struct ProjectsView: View {
    enum Tab { case projects, tasks, archived }

    enum Selection: Hashable {
        case client(Client.ID)
        case project(Project.ID)
    }

    private enum NewSheet: Identifiable {
        case client, project, task
        var id: Self { self }
    }

    @Environment(AppStore.self) private var store
    @State private var tab = Tab.projects
    @State private var selection: Selection?
    @State private var selectedTask: TaskItem.ID?
    @State private var archivingTask: TaskItem?
    @State private var sheet: NewSheet?
    @State private var changes = ChangeRunner()

    var body: some View {
        Group {
            if tab == .archived {
                ArchivedList(changes: changes)
            } else if tab == .tasks {
                tasks
            } else if store.clients.isEmpty {
                EmptyMessage("Add your first client", message: "Projects belong to a client. Add the client first, then what you’re doing for them.") {
                    PrimaryButton("New Client") { sheet = .client }
                }
            } else {
                HStack(spacing: 0) {
                    list
                    Divider().overlay(Color.tallySeparator)
                    detail
                }
            }
        }
        .navigationTitle("Projects")
        .toolbar {
            ToolbarItem {
                Picker("View", selection: $tab) {
                    Text("Projects").tag(Tab.projects)
                    Text("Tasks").tag(Tab.tasks)
                    Text("Archived").tag(Tab.archived)
                }
                .pickerStyle(.segmented)
            }
            ToolbarItem(placement: .primaryAction) {
                Menu("Add", systemImage: "plus") {
                    Button("New Project…") { sheet = .project }.disabled(store.clients.isEmpty)
                    Button("New Client…") { sheet = .client }
                    Button("New Task…") { sheet = .task }
                }
                .menuIndicator(.hidden)
            }
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .client: NewClientSheet { selection = .client($0) }
            case .project: NewProjectSheet(clientID: selectedClientID) { selection = .project($0) }
            case .task: NewTaskSheet()
            }
        }
        .changeErrors(changes)
        .onAppear {
            if selection == nil { selection = store.projects.first.map { .project($0.id) } ?? store.clients.first.map { .client($0.id) } }
        }
    }

    private var selectedClientID: Client.ID? {
        switch selection {
        case .client(let id): id
        case .project(let id): store.projects.first { $0.id == id }?.clientID
        case nil: nil
        }
    }

    private var list: some View {
        List(selection: $selection) {
            ForEach(store.clients) { client in
                Text(client.name)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.tallySecondary)
                    .tag(Selection.client(client.id))
                    .listRowSeparator(.hidden)
                    .quietSelection(selection == .client(client.id))
                ForEach(store.projects.filter { $0.clientID == client.id }) { project in
                    Text(project.name)
                        .tag(Selection.project(project.id))
                        .listRowSeparator(.hidden)
                        .quietSelection(selection == .project(project.id))
                }
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .quietSelections()
        .frame(width: 236)
    }

    @ViewBuilder
    private var detail: some View {
        switch selection {
        case .project(let id):
            if let project = store.projects.first(where: { $0.id == id }) {
                ProjectDetail(project: project, changes: changes).id(id)
            } else {
                Color.clear
            }
        case .client(let id):
            if let client = store.client(id) {
                ClientDetail(client: client, changes: changes) { selection = .project($0) }.id(id)
            } else {
                Color.clear
            }
        case nil:
            Color.clear
        }
    }

    private var tasks: some View {
        StripedList(items: store.tasks, selection: $selectedTask) {
            Text("Task").frame(maxWidth: .infinity, alignment: .leading)
            Text("Default rate").frame(width: 130, alignment: .trailing)
            Text("Billable").frame(width: 70, alignment: .trailing)
        } row: { task in
            SavingField(title: "Name", value: task.name) { name in if !name.isEmpty { save(task) { $0.name = name } } }
                .textFieldStyle(.plain)
                .fontWeight(.semibold)
                .frame(maxWidth: .infinity, alignment: .leading)
            SavingField(title: "Default rate", value: task.defaultHourlyRateCents > 0 ? DateFormatting.formatCurrency(cents: task.defaultHourlyRateCents, currency: store.currency) : "", prompt: "Project rate") { text in
                save(task) { $0.defaultHourlyRateCents = Money.cents(text) ?? 0 }
            }
            .textFieldStyle(.plain)
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .disabled(!task.defaultBillable)
            .frame(width: 130)
            Toggle("Billable", isOn: Binding { task.defaultBillable } set: { on in save(task) { $0.defaultBillable = on } })
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
                .frame(width: 70, alignment: .trailing)
        }
        .contextMenu(forSelectionType: TaskItem.ID.self) { ids in
            if let task = store.tasks.first(where: { ids.contains($0.id) }) {
                Button("Archive…") { archivingTask = task }
            }
        }
        .confirmArchive(archivingTask?.name ?? "", isPresented: Binding { archivingTask != nil } set: { if !$0 { archivingTask = nil } }) { [archivingTask] in
            if let archivingTask { save(archivingTask) { $0.archived = true } }
        }
    }

    private func save(_ task: TaskItem, _ edit: (inout TaskItem) -> Void) {
        var new = task
        edit(&new)
        changes.run(store, { try await $0.save(new) })
    }
}

private struct ArchivedList: View {
    @Environment(AppStore.self) private var store
    let changes: ChangeRunner

    var body: some View {
        let id = store.currentWorkspace?.id ?? ""
        let allClients = (try? store.repo.listClients(workspaceID: id, includeArchived: true)) ?? []
        let clients = allClients.filter(\.archived)
        let projects = ((try? store.repo.listProjects(workspaceID: id, includeArchived: true)) ?? []).filter(\.archived)
        let tasks = ((try? store.repo.listTasks(workspaceID: id, includeArchived: true)) ?? []).filter(\.archived)
        if clients.isEmpty, projects.isEmpty, tasks.isEmpty {
            EmptyMessage("Nothing archived", message: "Clients, projects, and tasks you archive appear here, so you can restore them.")
        } else {
            List {
                if !projects.isEmpty {
                    Section("Projects") {
                        ForEach(projects) { project in
                            let client = allClients.first { $0.id == project.clientID }
                            row(project.name, detail: client?.name) { catalog in
                                if var client, client.archived {
                                    client.archived = false
                                    try await catalog.save(client)
                                }
                                var restored = project
                                restored.archived = false
                                try await catalog.save(restored)
                            }
                        }
                    }
                }
                if !clients.isEmpty {
                    Section("Clients") {
                        ForEach(clients) { client in
                            row(client.name) { catalog in
                                var restored = client
                                restored.archived = false
                                try await catalog.save(restored)
                            }
                        }
                    }
                }
                if !tasks.isEmpty {
                    Section("Tasks") {
                        ForEach(tasks) { task in
                            row(task.name) { catalog in
                                var restored = task
                                restored.archived = false
                                try await catalog.save(restored)
                            }
                        }
                    }
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
        }
    }

    private func row(_ name: String, detail: String? = nil, restore: @escaping @MainActor (WorkspaceCatalog) async throws -> Void) -> some View {
        HStack {
            Text(name).fontWeight(.semibold)
            if let detail { Text(detail).foregroundStyle(Color.tallySecondary) }
            Spacer()
            Button("Restore") { changes.run(store, restore) }
                .disabled(changes.isWorking || (store.isShared && store.isOffline))
        }
        .padding(.vertical, 6)
    }
}

private struct DetailHeader<Trailing: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 22, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                Text(subtitle).monospacedDigit().foregroundStyle(Color.tallySecondary)
            }
            Spacer()
            trailing
        }
        .padding(.horizontal, 24)
        .padding(.top, 4)
    }
}

private struct ProjectDetail: View {
    @Environment(AppStore.self) private var store
    let project: Project
    let changes: ChangeRunner
    @State private var isArchiving = false

    private func save(_ edit: (inout Project) -> Void) {
        var new = project
        edit(&new)
        changes.run(store, { try await $0.save(new) })
    }

    var body: some View {
        let overrides = (try? store.repo.listProjectTasks(projectID: project.id)) ?? []
        VStack(spacing: 0) {
            DetailHeader(title: project.name, subtitle: "\(store.clientName(project.clientID)) · \(store.monthHours { $0.entry.projectID == project.id }) this month") {
                Button("Archive…") { isArchiving = true }
            }
            .confirmArchive(project.name, isPresented: $isArchiving) { save { $0.archived = true } }
            Form {
                Section {
                    SavingField(title: "Name", value: project.name) { name in if !name.isEmpty { save { $0.name = name } } }
                    Toggle("Billable", isOn: Binding { project.billable } set: { on in save { $0.billable = on } })
                    if project.billable {
                        Picker("Bill by", selection: Binding { project.rateMethod } set: { method in save { $0.rateMethod = method } }) {
                            Text("Project rate").tag(RateMethod.project)
                            Text("Task rate").tag(RateMethod.task)
                            Text("Person’s rate").tag(RateMethod.person)
                        }
                        if project.rateMethod == .project {
                            SavingMoneyField(title: "Hourly rate", cents: project.hourlyRateCents, currency: store.currency) { cents in save { $0.hourlyRateCents = cents } }
                        }
                    }
                } footer: {
                    Text("Rate changes apply to time you haven’t invoiced or approved.").foregroundStyle(Color.tallySecondary)
                }
                if project.billable {
                    Section("Tasks") {
                        ForEach(store.tasks) { task in
                            let override = overrides.first { $0.taskID == task.id }
                            let isBillable = override?.billable ?? task.defaultBillable
                            let rate = override?.hourlyRateCents
                            if project.rateMethod == .task, isBillable {
                                SavingMoneyField(title: task.name, cents: rate ?? task.defaultHourlyRateCents, currency: store.currency) { cents in
                                    changes.run(store, { try await $0.setTask(task.id, on: project.id, billable: true, hourlyRateCents: cents) })
                                }
                            }
                            Toggle(project.rateMethod == .task && isBillable ? "Billable" : task.name, isOn: Binding { isBillable } set: { on in
                                changes.run(store, { try await $0.setTask(task.id, on: project.id, billable: on, hourlyRateCents: rate) })
                            })
                        }
                    }
                }
                if store.isShared {
                    Section {
                        ForEach(store.members.filter(\.active)) { member in
                            if member.role == .admin {
                                LabeledContent(member.displayName, value: String(localized: "Admin"))
                            } else {
                                Toggle(member.displayName, isOn: Binding {
                                    store.projectMembers.contains { $0.projectID == project.id && $0.memberID == member.id }
                                } set: { on in
                                    changes.run(store, { try await $0.setMember(member.id, on: project.id, assigned: on) })
                                })
                            }
                        }
                    } header: {
                        Text("People")
                    } footer: {
                        Text("Admins can track time on every project.").foregroundStyle(Color.tallySecondary)
                    }
                }
            }
            .tallyForm()
        }
    }
}

private struct ClientDetail: View {
    @Environment(AppStore.self) private var store
    let client: Client
    let changes: ChangeRunner
    let onOpen: (Project.ID) -> Void
    @State private var isArchiving = false

    private func save(_ edit: (inout Client) -> Void) {
        var new = client
        edit(&new)
        changes.run(store, { try await $0.save(new) })
    }

    var body: some View {
        let projects = store.projects.filter { $0.clientID == client.id }
        let ids = Set(projects.map(\.id))
        VStack(spacing: 0) {
            DetailHeader(title: client.name, subtitle: "\(projects.count == 1 ? "1 project" : "\(projects.count) projects") · \(store.monthHours { ids.contains($0.entry.projectID) }) this month") {
                Button("Archive…") { isArchiving = true }
                    .disabled(!projects.isEmpty)
                    .help(projects.isEmpty ? "" : "Archive this client’s projects first.")
            }
            .confirmArchive(client.name, isPresented: $isArchiving) { save { $0.archived = true } }
            Form {
                Section("Billing") {
                    SavingField(title: "Name", value: client.name) { name in if !name.isEmpty { save { $0.name = name } } }
                    SavingField(title: "Billing email", value: client.email, prompt: "Optional") { email in save { $0.email = email } }
                    SavingField(title: "Address", value: client.address, prompt: "Optional") { address in save { $0.address = address } }
                    CurrencyPicker(selection: Binding { client.currency } set: { code in save { $0.currency = code } })
                    Picker("Rounding", selection: Binding { client.defaultRounding } set: { mode in save { $0.defaultRounding = mode } }) {
                        ForEach(RoundingMode.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                }
                if !projects.isEmpty {
                    Section("Projects") {
                        ForEach(projects) { project in
                            Button { onOpen(project.id) } label: {
                                LabeledContent(project.name) {
                                    HStack {
                                        Text(rate(project)).monospacedDigit()
                                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Color.tallyTertiary)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .tallyForm()
        }
    }

    private func rate(_ project: Project) -> String {
        guard project.billable else { return String(localized: "Not billable") }
        return switch project.rateMethod {
        case .project: "\(DateFormatting.formatCurrency(cents: project.hourlyRateCents, currency: store.currency)) an hour"
        case .task: String(localized: "By task")
        case .person: String(localized: "By person")
        }
    }
}

private struct NewClientSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let onCreate: (Client.ID) -> Void
    @State private var name = ""
    @State private var email = ""
    @State private var address = ""
    @State private var currency = ""
    @State private var changes = ChangeRunner()

    var body: some View {
        FormSheet(title: "New Client", action: "Add Client", isReady: !name.trimmingCharacters(in: .whitespaces).isEmpty, isWorking: changes.isWorking, errorMessage: changes.errorMessage) {
            guard let ws = store.currentWorkspace else { return }
            let client = Client(workspaceID: ws.id, name: name.trimmingCharacters(in: .whitespaces), address: address, email: email, currency: currency)
            changes.run(store, { try await $0.save(client) }) {
                onCreate(client.id)
                dismiss()
            }
        } fields: {
            TextField("Name", text: $name)
            TextField("Billing email", text: $email, prompt: Text("Optional"))
            TextField("Address", text: $address, prompt: Text("Optional"))
            CurrencyPicker(selection: $currency)
        }
        .onAppear { currency = store.currency }
    }
}

private struct NewProjectSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var clientID: Client.ID?
    let onCreate: (Project.ID) -> Void
    @State private var name = ""
    @State private var isBillable = true
    @State private var method = RateMethod.project
    @State private var rate = ""
    @State private var changes = ChangeRunner()

    var body: some View {
        FormSheet(title: "New Project", action: "Add Project", isReady: clientID != nil && !name.trimmingCharacters(in: .whitespaces).isEmpty, isWorking: changes.isWorking, errorMessage: changes.errorMessage) {
            guard let ws = store.currentWorkspace, let clientID else { return }
            let project = Project(
                workspaceID: ws.id, clientID: clientID, name: name.trimmingCharacters(in: .whitespaces),
                billable: isBillable, rateMethod: method, hourlyRateCents: Money.cents(rate) ?? 0
            )
            changes.run(store, { try await $0.save(project) }) {
                onCreate(project.id)
                dismiss()
            }
        } fields: {
            Picker("Client", selection: $clientID) {
                ForEach(store.clients) { Text($0.name).tag(Optional($0.id)) }
            }
            TextField("Name", text: $name)
            Toggle("Billable", isOn: $isBillable)
            if isBillable {
                Picker("Bill by", selection: $method) {
                    Text("Project rate").tag(RateMethod.project)
                    Text("Task rate").tag(RateMethod.task)
                    Text("Person’s rate").tag(RateMethod.person)
                }
                if method == .project {
                    TextField("Hourly rate", text: $rate, prompt: Text("$0.00")).monospacedDigit()
                }
            }
        }
        .onAppear { clientID = clientID ?? store.clients.first?.id }
    }
}

private struct NewTaskSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var isBillable = true
    @State private var changes = ChangeRunner()

    var body: some View {
        FormSheet(title: "New Task", action: "Add Task", isReady: !name.trimmingCharacters(in: .whitespaces).isEmpty, isWorking: changes.isWorking, errorMessage: changes.errorMessage) {
            guard let ws = store.currentWorkspace else { return }
            let task = TaskItem(workspaceID: ws.id, name: name.trimmingCharacters(in: .whitespaces), defaultBillable: isBillable)
            changes.run(store, { try await $0.save(task) }) { dismiss() }
        } fields: {
            TextField("Name", text: $name)
            Toggle("Billable", isOn: $isBillable)
        }
    }
}
