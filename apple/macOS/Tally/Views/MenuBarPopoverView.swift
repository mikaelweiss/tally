import SwiftUI
import TallyCore

struct MenuBarPopoverView: View {
    @Environment(AppStore.self) private var store
    @State private var showingQuickAdd = false

    var body: some View {
        VStack(spacing: 0) {
            if store.needsOnboarding {
                VStack(spacing: 12) {
                    Image(systemName: "clock")
                        .font(.system(size: 28))
                        .foregroundStyle(Color.tallyAccent)
                    Text("Set up a workspace to start tracking time.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("Set Up Tally") {
                        OnboardingWindowController.shared.show()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.tallyAccent)
                }
                .padding(24)
            } else {
                headerBar
                dayStrip
                Divider()
                entriesList
                if showingQuickAdd {
                    Divider()
                    QuickAddEntryInlineView(onClose: { showingQuickAdd = false })
                }
                Divider()
                footerBar
            }
        }
        .frame(width: 324)
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            if store.workspaces.count > 1 {
                Menu {
                    ForEach(store.workspaces) { ws in
                        Button(ws.name) { store.selectWorkspace(ws) }
                    }
                    Divider()
                    Button("Add Workspace…") {
                        OnboardingWindowController.shared.show()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(store.currentWorkspace?.name ?? "Tally")
                            .font(.system(size: 13, weight: .semibold))
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            } else {
                Text(store.currentWorkspace?.name ?? "Tally")
                    .font(.system(size: 13, weight: .semibold))
            }

            Spacer()

            if store.isOffline {
                Image(systemName: "wifi.slash")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .help("Offline — changes will sync when reconnected.")
            } else if store.isSyncing {
                ProgressView()
                    .controlSize(.mini)
            }

            Button {
                showingQuickAdd.toggle()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("New Time Entry")

            Button {
                MainWindowController.shared.show(initialTab: .time)
            } label: {
                Image(systemName: "macwindow")
                    .font(.system(size: 12))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.borderless)
            .help("Open Window")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var dayStrip: some View {
        let selectedYMD = DateFormatting.ymd(store.selectedDate)
        return HStack(spacing: 2) {
            ForEach(store.weekDays) { day in
                let active = day.dateString == selectedYMD
                Button {
                    if let d = DateFormatting.parseYMD(day.dateString) {
                        store.selectDate(d)
                    }
                } label: {
                    VStack(spacing: 1) {
                        Text(String(day.shortLabel.prefix(1)))
                            .font(.system(size: 10, weight: active ? .bold : .medium))
                            .foregroundStyle(active ? Color.tallyAccent : .secondary)
                        Text(TimeMath.formatHM(minutes: day.minutes))
                            .font(.system(size: 10.5, weight: active ? .semibold : .regular))
                            .monospacedDigit()
                            .foregroundStyle(day.minutes > 0 || active ? .primary : .tertiary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                    .background(active ? Color(nsColor: .controlBackgroundColor) : .clear, in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
    }

    private var entriesList: some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                if store.dayEntries.isEmpty {
                    Text("No entries logged for this day.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 24)
                } else {
                    ForEach(store.dayEntries) { detail in
                        PopoverEntryRow(detail: detail, now: store.now) {
                            store.toggleTimer(for: detail)
                        }
                    }
                }
            }
            .padding(8)
        }
        .frame(maxHeight: 240)
    }

    private var footerBar: some View {
        let todayTotal = store.dayEntries.reduce(Int64(0)) { $0 + $1.totalMinutes(asOf: store.now) }
        return HStack {
            Text("Today \(TimeMath.formatHM(minutes: todayTotal))")
                .font(.system(size: 11.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Spacer()
            Text("Week \(TimeMath.formatHM(minutes: store.weekTotalMinutes))")
                .font(.system(size: 11.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.03))
    }
}

struct PopoverEntryRow: View {
    let detail: TimeEntryDetail
    let now: Date
    let onToggle: () -> Void

    private var isRunning: Bool { detail.runningSegment != nil }

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(detail.clientName) — \(detail.projectName)")
                    .font(.system(size: 12.5, weight: isRunning ? .semibold : .medium))
                    .lineLimit(1)
                Text(detail.entry.notes.isEmpty ? detail.taskName : "\(detail.taskName) · \(detail.entry.notes)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Text(TimeMath.formatHM(minutes: detail.totalMinutes(asOf: now)))
                .font(.system(size: 13.5, weight: isRunning ? .semibold : .medium))
                .monospacedDigit()
                .foregroundStyle(isRunning ? Color.tallyAccent : .primary)

            Button(action: onToggle) {
                Image(systemName: isRunning ? "stop.fill" : "play.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(isRunning ? .white : .primary)
                    .frame(width: 26, height: 26)
                    .background(
                        Circle().fill(isRunning ? Color.tallyAccent : Color.primary.opacity(0.08))
                    )
            }
            .buttonStyle(.plain)
            .disabled(detail.entry.isLocked)
            .help(isRunning ? "Stop Timer" : "Start Timer")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isRunning ? Color.tallyAccent.opacity(0.10) : .clear)
        )
    }
}

struct QuickAddEntryInlineView: View {
    @Environment(AppStore.self) private var store
    let onClose: () -> Void

    @State private var selectedProjectID: String = ""
    @State private var selectedTaskID: String = ""
    @State private var notes: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if store.projects.isEmpty || store.tasks.isEmpty {
                Text("Add a client and project in the main window first.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Open Projects") {
                    onClose()
                    MainWindowController.shared.show(initialTab: .projects)
                }
                .controlSize(.small)
            } else {
                Picker("Project", selection: $selectedProjectID) {
                    ForEach(store.projects) { p in
                        Text(p.name).tag(p.id)
                    }
                }
                .labelsHidden()
                Picker("Task", selection: $selectedTaskID) {
                    ForEach(store.tasks) { t in
                        Text(t.name).tag(t.id)
                    }
                }
                .labelsHidden()
                TextField("Notes (optional)", text: $notes)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Button("Cancel") { onClose() }
                        .controlSize(.small)
                    Spacer()
                    Button {
                        store.createQuickEntry(
                            projectID: selectedProjectID,
                            taskID: selectedTaskID,
                            notes: notes,
                            durationMinutes: nil,
                            startNow: true
                        )
                        onClose()
                    } label: {
                        Label("Start", systemImage: "play.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.tallyAccent)
                    .controlSize(.small)
                }
            }
        }
        .padding(12)
        .onAppear {
            selectedProjectID = store.projects.first?.id ?? ""
            selectedTaskID = store.tasks.first?.id ?? ""
        }
    }
}

struct IdlePromptView: View {
    let monitor: IdleMonitor

    var body: some View {
        if let prompt = monitor.activePrompt {
            let formatted = TimeMath.formatHM(minutes: prompt.idleMinutes)
            VStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 11)
                    .fill(Color.tallyAccent)
                    .frame(width: 48, height: 48)
                    .overlay {
                        Image(systemName: "clock")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                Text("You've been idle for \(formatted)")
                    .font(.system(size: 13.5, weight: .bold))
                Text("\(prompt.entry.clientName) · \(prompt.entry.taskName)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                VStack(spacing: 7) {
                    Button("Remove \(formatted) and Keep Running") {
                        monitor.resolve(.removeAndContinue)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.tallyAccent)
                    .frame(maxWidth: .infinity)

                    Button("Remove \(formatted) and Stop Timer") {
                        monitor.resolve(.removeAndStop)
                    }
                    .frame(maxWidth: .infinity)

                    Button("Keep \(formatted) and Keep Running") {
                        monitor.resolve(.keepAndContinue)
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding(.top, 4)
            }
            .padding(20)
            .frame(width: 296)
        }
    }
}

extension Color {
    static let tallyAccent = Color(red: 0.878, green: 0.353, blue: 0.106)
}
