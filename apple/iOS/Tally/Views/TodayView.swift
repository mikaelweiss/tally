import SwiftUI
import TallyCore
import TallyUI

struct TodayView: View {
    @Environment(MobileStore.self) private var store
    @State private var showingNewEntry = false
    @State private var showingConnectSheet = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    weekStrip
                        .listRowInsets(EdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 6))
                }

                if let active = store.activeTimer {
                    Section {
                        MobileEntryRow(detail: active, now: store.now) {
                            store.toggleTimer(for: active)
                        }
                    }
                }

                let stopped = store.dayEntries.filter { $0.runningSegment == nil }
                Section {
                    if stopped.isEmpty && store.activeTimer == nil {
                        ContentUnavailableView(
                            "No Time Logged",
                            systemImage: "clock",
                            description: Text("Tap + to start a timer.")
                        )
                    } else {
                        ForEach(stopped) { detail in
                            MobileEntryRow(detail: detail, now: store.now) {
                                store.toggleTimer(for: detail)
                            }
                        }
                    }
                } footer: {
                    HStack {
                        Text("Week total")
                        Spacer()
                        Text(TimeMath.formatHM(minutes: store.weekTotalMinutes))
                            .fontWeight(.semibold)
                            .monospacedDigit()
                    }
                }
            }
            .listStyle(.insetGrouped)
            .refreshable {
                await store.syncNow()
            }
            .navigationTitle("Today")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        ForEach(store.workspaces) { ws in
                            Button(ws.name) { store.selectWorkspace(ws) }
                        }
                        Divider()
                        Button("Connect Workspace…") {
                            showingConnectSheet = true
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(store.currentWorkspace?.name ?? "Tally")
                                .font(.subheadline.weight(.medium))
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.caption2)
                        }
                        .foregroundStyle(.primary)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingNewEntry = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .sheet(isPresented: $showingNewEntry) {
                MobileNewEntrySheet(isPresented: $showingNewEntry)
                    .environment(store)
            }
            .sheet(isPresented: $showingConnectSheet) {
                ConnectWorkspaceSheet(allowDismiss: true)
                    .environment(store)
            }
        }
    }

    private var weekStrip: some View {
        let selectedYMD = DateFormatting.ymd(store.selectedDate)
        return HStack(spacing: 2) {
            ForEach(store.weekDays) { day in
                let active = day.dateString == selectedYMD
                Button {
                    if let d = DateFormatting.parseYMD(day.dateString) {
                        store.selectDate(d)
                    }
                } label: {
                    VStack(spacing: 2) {
                        Text(String(day.shortLabel.prefix(1)))
                            .font(.system(size: 11, weight: active ? .bold : .medium))
                            .foregroundStyle(active ? .white : .secondary)
                        Text(TimeMath.formatHM(minutes: day.minutes))
                            .font(.system(size: 12, weight: active ? .semibold : .regular))
                            .monospacedDigit()
                            .foregroundStyle(active ? Color.white : (day.minutes > 0 ? Color.primary : Color(uiColor: .tertiaryLabel)))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(active ? Color.tallyAccent : .clear, in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct MobileEntryRow: View {
    let detail: TimeEntryDetail
    let now: Date
    let onToggle: () -> Void

    private var isRunning: Bool { detail.runningSegment != nil }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(detail.clientName) — \(detail.projectName)")
                    .font(.system(size: 15, weight: isRunning ? .semibold : .medium))
                    .lineLimit(1)
                Text(detail.entry.notes.isEmpty ? detail.taskName : "\(detail.taskName) · \(detail.entry.notes)")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Text(TimeMath.formatHM(minutes: detail.totalMinutes(asOf: now)))
                .font(.system(size: isRunning ? 17 : 15, weight: isRunning ? .semibold : .medium))
                .monospacedDigit()
                .foregroundStyle(isRunning ? Color.tallyAccent : .primary)

            Button(action: onToggle) {
                Image(systemName: isRunning ? "stop.fill" : "play.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isRunning ? .white : .primary)
                    .frame(width: 34, height: 34)
                    .background(
                        Circle().fill(isRunning ? Color.tallyAccent : Color(uiColor: .secondarySystemFill))
                    )
            }
            .buttonStyle(.plain)
            .disabled(detail.entry.isLocked)
        }
        .padding(.vertical, 2)
    }
}

struct MobileNewEntrySheet: View {
    @Environment(MobileStore.self) private var store
    @Binding var isPresented: Bool
    @State private var projectID: String = ""
    @State private var taskID: String = ""
    @State private var notes: String = ""

    var body: some View {
        NavigationStack {
            Form {
                Picker("Project", selection: $projectID) {
                    ForEach(store.projects) { p in Text(p.name).tag(p.id) }
                }
                Picker("Task", selection: $taskID) {
                    ForEach(store.tasks) { t in Text(t.name).tag(t.id) }
                }
                TextField("Notes", text: $notes)
            }
            .navigationTitle("New Entry")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { isPresented = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Start") {
                        store.createQuickEntry(projectID: projectID, taskID: taskID, notes: notes, startNow: true)
                        isPresented = false
                    }
                    .disabled(projectID.isEmpty || taskID.isEmpty)
                }
            }
            .onAppear {
                projectID = store.projects.first?.id ?? ""
                taskID = store.tasks.first?.id ?? ""
            }
        }
    }
}
