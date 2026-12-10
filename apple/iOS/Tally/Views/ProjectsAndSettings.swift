import SwiftUI
import TallyCore
import TallyUI

struct ProjectsScreen: View {
    @Environment(MobileStore.self) private var store
    let onStart: () -> Void

    var body: some View {
        let minutes = store.monthMinutesByProject
        let isClosed = store.isWeekClosed(store.now)
        NavigationStack {
            Group {
                if store.projects.isEmpty {
                    EmptyMessage("No projects yet", message: "Add one in Tally on a Mac, or ask an admin to add you to one.")
                } else {
                    List {
                        Group {
                            ForEach(store.clients) { client in
                                let projects = store.projects.filter { $0.clientID == client.id }
                                if !projects.isEmpty {
                                    Section(client.name) {
                                        ForEach(projects) { project in
                                            HStack {
                                                Text(project.name)
                                                Spacer()
                                                Text(TimeMath.formatHM(minutes: minutes[project.id] ?? 0))
                                                    .monospacedDigit()
                                                    .foregroundStyle(Color.tallySecondary)
                                                    .accessibilityLabel("\(TimeMath.formatHM(minutes: minutes[project.id] ?? 0)) this month")
                                                if let timer = store.activeTimer, timer.entry.projectID == project.id {
                                                    TimerButton(isRunning: true, size: 32) { store.toggleTimer(for: timer) }
                                                } else {
                                                    TimerButton(isRunning: false, size: 32) { start(project) }
                                                        .disabled(isClosed)
                                                        .opacity(isClosed ? 0.4 : 1)
                                                }
                                            }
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
            .refreshable { await store.syncNow() }
            .navigationTitle("Projects")
        }
    }

    private func start(_ project: Project) {
        guard let task = store.mostRecentEntry?.entry.taskID ?? store.tasks.first?.id else { return }
        store.selectDate(Date())
        try? store.createEntry(projectID: project.id, taskID: task, notes: "", date: Date())
        onStart()
    }
}

struct SettingsScreen: View {
    @Environment(MobileStore.self) private var store
    @Environment(\.openURL) private var openURL
    @State private var isConnecting = false
    @State private var isBlocked = false
    @State private var invite: InviteLink?
    @State private var deletion = AccountDeletion()

    var body: some View {
        @Bindable var store = store
        NavigationStack {
            List {
                Group {
                    Section("Workspaces") {
                        ForEach(store.workspaces) { workspace in
                            Button { store.selectWorkspace(workspace) } label: {
                                HStack {
                                    Text(workspace.name).foregroundStyle(Color.tallyText)
                                    Spacer()
                                    if workspace.id == store.currentWorkspace?.id {
                                        Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Color.tallyText)
                                    }
                                }
                            }
                            .accessibilityAddTraits(workspace.id == store.currentWorkspace?.id ? .isSelected : [])
                        }
                        Button("Add Workspace…") { isConnecting = true }
                            .foregroundStyle(Color.tallyAccent)
                    }
                    Section {
                        Toggle("Remind me", isOn: Binding { store.remindsAboutLongTimers } set: { on in
                            if on {
                                Task { isBlocked = await !store.turnOnReminders() }
                            } else {
                                store.remindsAboutLongTimers = false
                            }
                        })
                        .tint(.tallyAccent)
                        if store.remindsAboutLongTimers {
                            Picker("After", selection: $store.reminderMinutes) {
                                ForEach([1, 2, 4, 6, 8], id: \.self) { hours in
                                    Text(hours == 1 ? "1 hour" : "\(hours) hours").tag(hours * 60)
                                }
                            }
                            .tint(.tallySecondary)
                        }
                    } header: {
                        Text("Long timers")
                    } footer: {
                        Text("Get a notification when a timer has been running for a while.")
                            .foregroundStyle(Color.tallySecondary)
                    }
                    Section {
                        Link("Privacy Policy", destination: TallyCloud.privacy)
                        Link("Terms of Service", destination: TallyCloud.terms)
                    }
                    .foregroundStyle(Color.tallyAccent)
                    Section {
                        LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                    }
                    Section {
                        Button("Delete Account…", role: .destructive) {
                            deletion.ask(store.apiClientForCurrentWorkspace(), finish: store.forget)
                        }
                        .foregroundStyle(Color.tallyDanger)
                        .disabled(deletion.isWorking)
                    }
                }
                .listRowBackground(Color.tallySurface)
            }
            .scrollContentBackground(.hidden)
            .background(Color.tallyGrouped)
            .navigationTitle("Settings")
            .sheet(isPresented: $isConnecting) { ConnectView(invite: $invite) }
            .deletesAccount(deletion)
            .alert("Notifications Are Off", isPresented: $isBlocked) {
                Button("Cancel", role: .cancel) {}
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                }
            } message: {
                Text("Allow notifications for Tally in Settings to get reminders.")
            }
        }
    }
}
