import SwiftUI
import TallyCore
import TallyUI

struct TimeDashboardView: View {
    enum LayoutMode: String, CaseIterable {
        case day = "Day"
        case week = "Week"
    }

    @Environment(AppStore.self) private var store
    @State private var layoutMode: LayoutMode = .day
    @State private var showingNewEntrySheet = false
    @State private var submitBanner: String?

    private var formattedSelectedDate: String {
        let fmt = DateFormatter()
        fmt.dateFormat = "EEEE, MMM d"
        return fmt.string(from: store.selectedDate)
    }

    var body: some View {
        VStack(spacing: 0) {
            if let notice = store.syncNotice ?? submitBanner {
                HStack {
                    Text(notice).font(.caption)
                    Spacer()
                    Button("Dismiss") {
                        store.syncNotice = nil
                        submitBanner = nil
                    }
                    .controlSize(.mini)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .background(Color.tallyAccent.opacity(0.12))
            }

            VStack(spacing: 14) {
                weekRibbon
                if layoutMode == .day {
                    dayEntriesList
                } else {
                    weekSummaryView
                }
                Spacer(minLength: 0)
            }
            .padding(20)
            .background(Color(nsColor: .underPageBackgroundColor))

            if store.currentWorkspace?.approvalsEnabled == true {
                Divider()
                approvalFooter
            }
        }
        .navigationTitle(formattedSelectedDate)
        .toolbar {
            ToolbarItemGroup(placement: .automatic) {
                ControlGroup {
                    Button { store.shiftSelectedDate(byDays: -1) } label: {
                        Image(systemName: "chevron.left")
                    }
                    Button("Today") { store.selectDate(Date()) }
                    Button { store.shiftSelectedDate(byDays: 1) } label: {
                        Image(systemName: "chevron.right")
                    }
                }
                Picker("View", selection: $layoutMode) {
                    ForEach(LayoutMode.allCases, id: \.self) { m in
                        Text(m.rawValue).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 116)

                Button {
                    showingNewEntrySheet = true
                } label: {
                    Image(systemName: "plus")
                }
                .help("New Time Entry")
            }
        }
        .sheet(isPresented: $showingNewEntrySheet) {
            NewEntrySheetView(isPresented: $showingNewEntrySheet)
                .environment(store)
        }
    }

    private var weekRibbon: some View {
        let selectedYMD = DateFormatting.ymd(store.selectedDate)
        return HStack(spacing: 4) {
            ForEach(store.weekDays) { day in
                let active = day.dateString == selectedYMD
                Button {
                    if let d = DateFormatting.parseYMD(day.dateString) {
                        store.selectDate(d)
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(day.shortLabel) \(day.dayNumber)")
                            .font(.system(size: 11, weight: active ? .semibold : .medium))
                            .foregroundStyle(active ? Color.tallyAccent : .secondary)
                        Text(TimeMath.formatHM(minutes: day.minutes))
                            .font(.system(size: 13, weight: active ? .semibold : .regular))
                            .monospacedDigit()
                            .foregroundStyle(day.minutes > 0 || active ? .primary : .tertiary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(active ? Color(nsColor: .controlBackgroundColor) : .clear, in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
            }
            Divider().frame(height: 30)
            VStack(alignment: .trailing, spacing: 2) {
                Text("Week").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                Text(TimeMath.formatHM(minutes: store.weekTotalMinutes))
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
            }
            .padding(.horizontal, 10)
        }
        .padding(4)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9))
    }

    private var dayEntriesList: some View {
        let dayTotal = store.dayEntries.reduce(Int64(0)) { $0 + $1.totalMinutes(asOf: store.now) }
        return VStack(spacing: 12) {
            if store.dayEntries.isEmpty {
                ContentUnavailableView(
                    "No Time Logged",
                    systemImage: "clock",
                    description: Text("Click + in the toolbar to start a timer or log time.")
                )
                .frame(maxWidth: .infinity, minHeight: 220)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(store.dayEntries.enumerated()), id: \.element.id) { idx, detail in
                        let isRunning = detail.runningSegment != nil
                        HStack(spacing: 14) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text("\(detail.clientName) — \(detail.projectName)")
                                        .font(.system(size: 13.5, weight: isRunning ? .semibold : .medium))
                                    if detail.entry.isLocked {
                                        Image(systemName: "lock.fill")
                                            .font(.system(size: 10))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Text(detail.entry.notes.isEmpty ? detail.taskName : "\(detail.taskName) · \(detail.entry.notes)")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(TimeMath.formatHM(minutes: detail.totalMinutes(asOf: store.now)))
                                .font(.system(size: 15, weight: isRunning ? .semibold : .medium))
                                .monospacedDigit()
                                .foregroundStyle(isRunning ? Color.tallyAccent : .primary)

                            Button {
                                store.toggleTimer(for: detail)
                            } label: {
                                Image(systemName: isRunning ? "stop.fill" : "play.fill")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(isRunning ? .white : .primary)
                                    .frame(width: 28, height: 28)
                                    .background(Circle().fill(isRunning ? Color.tallyAccent : Color.primary.opacity(0.08)))
                            }
                            .buttonStyle(.plain)
                            .disabled(detail.entry.isLocked)

                            if !detail.entry.isLocked {
                                Button(role: .destructive) {
                                    store.deleteEntry(detail.entry.id)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 12))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(isRunning ? Color.tallyAccent.opacity(0.08) : .clear)

                        if idx < store.dayEntries.count - 1 {
                            Divider().padding(.leading, 16)
                        }
                    }
                }
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))

                HStack {
                    Text("Day total").font(.system(size: 12.5, weight: .medium)).foregroundStyle(.secondary)
                    Spacer()
                    Text(TimeMath.formatHM(minutes: dayTotal))
                        .font(.system(size: 14.5, weight: .semibold))
                        .monospacedDigit()
                        .padding(.trailing, 42)
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private var weekSummaryView: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(store.weekDays) { day in
                HStack {
                    Text("\(day.shortLabel) \(day.dayNumber)")
                        .font(.system(size: 13, weight: .medium))
                        .frame(width: 80, alignment: .leading)
                    ProgressView(value: min(1.0, Double(day.minutes) / 480.0))
                        .tint(Color.tallyAccent)
                    Text(TimeMath.formatHM(minutes: day.minutes))
                        .font(.system(size: 13, weight: .medium))
                        .monospacedDigit()
                        .frame(width: 56, alignment: .trailing)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
        }
        .padding(.vertical, 6)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
    }

    private var approvalFooter: some View {
        let weekStart = DateFormatting.weekStart(for: store.selectedDate, weekStartDay: store.currentWorkspace?.weekStartDay ?? 1)
        let weekStartStr = DateFormatting.ymd(weekStart)
        return HStack {
            Text("Week starting \(weekStartStr)")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer()
            Button("Submit Week") {
                Task {
                    guard let ws = store.currentWorkspace, let client = store.apiClientForCurrentWorkspace() else {
                        submitBanner = "Connect to the server to submit your weekly timesheet."
                        return
                    }
                    do {
                        try await client.submitTimesheet(workspaceID: ws.id, weekStart: weekStartStr)
                        submitBanner = "Timesheet submitted for approval."
                        await store.syncNow()
                    } catch {
                        submitBanner = error.localizedDescription
                    }
                }
            }
            .disabled(store.isOffline)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }
}

struct NewEntrySheetView: View {
    @Environment(AppStore.self) private var store
    @Binding var isPresented: Bool

    @State private var projectID: String = ""
    @State private var taskID: String = ""
    @State private var notes: String = ""
    @State private var hoursText: String = ""
    @State private var startNow: Bool = true

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Picker("Project", selection: $projectID) {
                    ForEach(store.projects) { p in Text(p.name).tag(p.id) }
                }
                Picker("Task", selection: $taskID) {
                    ForEach(store.tasks) { t in Text(t.name).tag(t.id) }
                }
                TextField("Notes", text: $notes)
                Toggle("Start timer now", isOn: $startNow)
                if !startNow {
                    TextField("Duration (hours, e.g. 1.5)", text: $hoursText)
                }
            }
            .formStyle(.grouped)

            HStack {
                Button("Cancel") { isPresented = false }
                Spacer()
                Button(startNow ? "Start Timer" : "Save Entry") {
                    let mins: Int64? = startNow ? nil : Int64(((Double(hoursText) ?? 0) * 60.0).rounded())
                    store.createQuickEntry(
                        projectID: projectID,
                        taskID: taskID,
                        notes: notes,
                        durationMinutes: mins,
                        startNow: startNow
                    )
                    isPresented = false
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.tallyAccent)
                .disabled(projectID.isEmpty || taskID.isEmpty)
            }
            .padding(16)
        }
        .frame(width: 420, height: 290)
        .onAppear {
            projectID = store.projects.first?.id ?? ""
            taskID = store.tasks.first?.id ?? ""
        }
    }
}
