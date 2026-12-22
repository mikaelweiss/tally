import SwiftUI
import TallyCore
import TallyUI

struct ProjectsScreen: View {
    @Environment(MobileStore.self) private var store
    let onStart: () -> Void
    @State private var form: CatalogForm?

    var body: some View {
        NavigationStack {
            Group {
                if store.isAdmin, store.clients.isEmpty {
                    EmptyMessage("No projects yet", message: "Add a project to track time to.") {
                        WideButton("New Project") { form = .newProject(clientID: nil) }.frame(width: 180)
                    }
                } else if !store.isAdmin, store.projects.isEmpty {
                    EmptyMessage("No projects yet", message: "Ask an admin to add you to one.")
                } else {
                    list
                }
            }
            .background(Color.tallyGrouped)
            .refreshable { await store.syncNow() }
            .navigationTitle("Projects")
            .toolbar {
                if store.isAdmin {
                    ToolbarItem { NavigationLink { ArchivedScreen() } label: { Label("Archived", systemImage: "archivebox") } }
                    ToolbarItem {
                        Menu("Add", systemImage: "plus") {
                            Button("New Project…") { form = .newProject(clientID: nil) }
                            Button("New Client…") { form = .newClient }
                            Button("New Task…") { form = .newTask }
                        }
                    }
                }
            }
            .sheet(item: $form) { $0 }
        }
    }

    private var list: some View {
        let minutes = store.monthMinutesByProject
        return List {
            Group {
                ForEach(store.clients) { client in
                    let projects = store.projects.filter { $0.clientID == client.id }
                    if store.isAdmin || !projects.isEmpty {
                        Section {
                            ForEach(projects) { row($0, minutes: minutes[$0.id] ?? 0) }
                            if projects.isEmpty {
                                Button("New Project…") { form = .newProject(clientID: client.id) }.foregroundStyle(Color.tallyAccent)
                            }
                        } header: {
                            if store.isAdmin {
                                HStack {
                                    Text(client.name)
                                    Spacer()
                                    Button("Edit") { form = .client(client) }
                                        .font(.subheadline)
                                        .foregroundStyle(Color.tallyAccent)
                                        .accessibilityLabel("Edit \(client.name)")
                                }
                            } else {
                                Text(client.name)
                            }
                        }
                    }
                }
                if store.isAdmin, !store.tasks.isEmpty {
                    Section("Tasks") {
                        ForEach(store.tasks) { task in
                            Button { form = .task(task) } label: { rowLabel(task.name) }.buttonStyle(.plain)
                        }
                    }
                }
            }
            .listRowBackground(Color.tallySurface)
        }
        .scrollContentBackground(.hidden)
    }

    private func row(_ project: Project, minutes: Int64) -> some View {
        let isClosed = store.isWeekClosed(store.now)
        return HStack {
            if store.isAdmin {
                Button { form = .project(project) } label: { rowLabel(project.name) }
                    .buttonStyle(.plain)
                    .accessibilityHint("Edits the project")
            } else {
                rowLabel(project.name)
            }
            Text(TimeMath.formatHM(minutes: minutes))
                .monospacedDigit()
                .foregroundStyle(Color.tallySecondary)
                .accessibilityLabel("\(TimeMath.formatHM(minutes: minutes)) this month")
            if let timer = store.activeTimer, timer.entry.projectID == project.id {
                TimerButton(isRunning: true, size: 32) { store.toggleTimer(for: timer) }
            } else {
                TimerButton(isRunning: false, size: 32) { start(project) }
                    .disabled(isClosed)
                    .opacity(isClosed ? 0.4 : 1)
            }
        }
    }

    private func rowLabel(_ name: String) -> some View {
        Text(name)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
    }

    private func start(_ project: Project) {
        guard let task = store.mostRecentEntry?.entry.taskID ?? store.tasks.first?.id else {
            if store.isAdmin {
                form = .newTask
            }
            return
        }
        store.selectDate(Date())
        try? store.createEntry(projectID: project.id, taskID: task, notes: "", date: Date())
        onStart()
    }
}

private struct ArchivedScreen: View {
    @Environment(MobileStore.self) private var store
    @State private var isWorking = false
    @State private var errorMessage: String?

    var body: some View {
        let id = store.currentWorkspace?.id ?? ""
        let allClients = (try? store.repo.listClients(workspaceID: id, includeArchived: true)) ?? []
        let clients = allClients.filter(\.archived)
        let projects = ((try? store.repo.listProjects(workspaceID: id, includeArchived: true)) ?? []).filter(\.archived)
        let tasks = ((try? store.repo.listTasks(workspaceID: id, includeArchived: true)) ?? []).filter(\.archived)
        Group {
            if clients.isEmpty, projects.isEmpty, tasks.isEmpty {
                EmptyMessage("Nothing archived", message: "Clients, projects, and tasks you archive appear here, so you can restore them.")
            } else {
                List {
                    Group {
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
                    .listRowBackground(Color.tallySurface)
                }
                .scrollContentBackground(.hidden)
            }
        }
        .background(Color.tallyGrouped)
        .navigationTitle("Archived")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Couldn’t Restore", isPresented: Binding { errorMessage != nil } set: {
            if !$0 {
                errorMessage = nil
            }
        }) {
            Button("OK") {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func row(_ name: String, detail: String? = nil, restore: @escaping @MainActor (WorkspaceCatalog) async throws -> Void) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(name)
                if let detail {
                    Text(detail).font(.subheadline).foregroundStyle(Color.tallySecondary)
                }
            }
            Spacer()
            Button("Restore") {
                isWorking = true
                Task {
                    defer { isWorking = false }
                    do { try await store.change(restore) } catch { errorMessage = error.localizedDescription }
                }
            }
            .buttonStyle(.borderless)
            .foregroundStyle(Color.tallyAccent)
            .disabled(isWorking)
            .accessibilityLabel("Restore \(name)")
        }
    }
}
