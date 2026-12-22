import SwiftUI
import TallyCore
import TallyUI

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
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                        openURL(url)
                    }
                }
            } message: {
                Text("Allow notifications for Tally in Settings to get reminders.")
            }
        }
    }
}
