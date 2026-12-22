import SwiftUI
import TallyCore
import TallyUI

struct MenuBarView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var isAdding = false
    @State private var question: TimerQuestion?

    var body: some View {
        VStack(spacing: 0) {
            if store.needsOnboarding {
                notSetUp
            } else {
                header
                if store.isOffline {
                    Text("You’re offline. Your time is saved on this Mac and will sync when you reconnect.")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.tallySecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 10)
                }
                if let question {
                    QuestionView(question: question) { self.question = nil }
                } else if isAdding {
                    QuickEntryForm { isAdding = false }
                } else {
                    days
                    entries
                }
                footer
            }
        }
        .frame(width: 348)
        .background(Color.tallyBackground)
        .foregroundStyle(Color.tallyText)
        .onReceive(NotificationCenter.default.publisher(for: DockPresence.willShowWindow)) { _ in dismiss() }
    }

    private var notSetUp: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 64, height: 64)
                .accessibilityHidden(true)
            Text("Set up Tally to start tracking")
                .font(.system(size: 14, weight: .semibold))
            PrimaryButton("Set Up Tally") { SetupWindowController.shared.show() }
                .tallyButtons()
        }
        .padding(.vertical, 28)
    }

    private var header: some View {
        HStack(spacing: 4) {
            Menu {
                WorkspaceMenuItems()
                Divider()
                Button("Settings…") { SettingsWindowController.shared.show() }
                Button("Quit Tally") { NSApp.terminate(nil) }
            } label: {
                HStack(spacing: 5) {
                    Text(store.currentWorkspace?.name ?? "Tally")
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(Color.tallySecondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()

            Spacer()

            if store.isOffline {
                Image(systemName: "wifi.slash")
                    .foregroundStyle(Color.tallySecondary)
                    .accessibilityLabel("Offline")
            } else if store.isSyncing {
                ProgressView().controlSize(.mini)
            }
            headerButton("Open Tally", symbol: "macwindow") { MainWindowController.shared.show(.time) }
            headerButton("New Entry", symbol: "plus") { isAdding.toggle() }
        }
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .frame(height: 44)
    }

    private func headerButton(_ title: LocalizedStringKey, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
    }

    private var days: some View {
        HStack(spacing: 2) {
            ForEach(store.weekDays) { day in
                let isSelected = day.dateString == DateFormatting.ymd(store.selectedDate)
                Button {
                    if let date = DateFormatting.parseYMD(day.dateString) {
                        store.selectDate(date)
                    }
                } label: {
                    VStack(spacing: 2) {
                        Text(day.shortLabel.prefix(1))
                            .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? Color.tallyText : .tallySecondary)
                        Text(TimeMath.formatHM(minutes: day.minutes))
                            .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular).monospacedDigit())
                            .foregroundStyle(day.minutes > 0 ? Color.tallyText : isSelected ? .tallySecondary : .tallyTertiary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(isSelected ? Color.tallySelected : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(day.shortLabel) \(day.dayNumber)")
                .accessibilityValue(TimeMath.formatHM(minutes: day.minutes))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private var entries: some View {
        if store.dayEntries.isEmpty {
            VStack(spacing: 4) {
                Text("Nothing tracked yet")
                    .font(.system(size: 14, weight: .semibold))
                Text("Start a timer to add your first mark.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.tallySecondary)
                PrimaryButton("New Entry") { isAdding = true }
                    .tallyButtons()
                    .padding(.top, 8)
            }
            .padding(.top, 20)
            .padding(.bottom, 26)
        } else {
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(store.dayEntries) { row($0) }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
            .scrollBounceBehavior(.basedOnSize)
            .fadeBottom(20)
            .frame(maxHeight: 330)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func row(_ detail: TimeEntryDetail) -> some View {
        let isRunning = detail.runningSegment != nil
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(detail.projectName)
                    .font(.system(size: 13, weight: .semibold))
                Text([detail.clientName, detail.taskName, detail.entry.lock?.label].compactMap(\.self).joined(separator: " · "))
                    .font(.system(size: 12))
                    .foregroundStyle(Color.tallySecondary)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            Text(TimeMath.formatHM(minutes: detail.totalMinutes(asOf: store.now)))
                .font(.system(size: 15, weight: .semibold).monospacedDigit())
                .foregroundStyle(isRunning ? Color.tallyAccent : .tallyText)
            if detail.entry.isLocked {
                LockSymbol()
            } else {
                TimerButton(isRunning: isRunning) { toggle(detail) }
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 8)
        .frame(height: 52)
        .background(isRunning ? Color.tallyRunning : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func toggle(_ detail: TimeEntryDetail) {
        if detail.runningSegment != nil || TimerDay(store.selectedDate).canHoldTimer {
            store.toggleTimer(for: detail)
        } else {
            question = TimerQuestion(store.selectedDate, start: { _ in try? store.startToday(detail) })
        }
    }

    private var footer: some View {
        let today = store.dayEntries.reduce(Int64(0)) { $0 + $1.totalMinutes(asOf: store.now) }
        let isToday = Calendar.current.isDateInToday(store.selectedDate)
        return HStack(spacing: 8) {
            HourMarks(minutes: today, height: 17).foregroundStyle(Color.tallyText)
            Text(isToday ? "\(TimeMath.formatHM(minutes: today)) today" : "\(TimeMath.formatHM(minutes: today)) that day")
            Spacer()
            Text("\(TimeMath.formatHM(minutes: store.weekTotalMinutes)) this week")
        }
        .font(.system(size: 12, weight: .medium).monospacedDigit())
        .foregroundStyle(Color.tallySecondary)
        .padding(.horizontal, 18)
        .padding(.bottom, 6)
        .frame(height: 38)
    }
}

/// An alert would take focus and close the menu bar window, so it asks inside the window.
private struct QuestionView: View {
    let question: TimerQuestion
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(question.title).font(.system(size: 14, weight: .semibold))
            Text(question.message).foregroundStyle(Color.tallySecondary)
            VStack(spacing: 8) {
                if let main = question.choices.first {
                    Button { choose(main) } label: {
                        PrimaryLabel("\(main.title)").frame(maxWidth: .infinity)
                    }
                    .primaryButtonStyle()
                }
                ForEach(question.choices.dropFirst()) { choice in
                    Button { choose(choice) } label: {
                        Text(choice.title).frame(maxWidth: .infinity)
                    }
                }
                Button(action: onClose) { Text("Cancel").frame(maxWidth: .infinity) }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.top, 8)
        }
        .fixedSize(horizontal: false, vertical: true)
        .tallyButtons()
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
    }

    private func choose(_ choice: TimerQuestion.Choice) {
        onClose()
        choice.action()
    }
}

private struct QuickEntryForm: View {
    @Environment(AppStore.self) private var store
    let onClose: () -> Void

    @State private var projectID = ""
    @State private var taskID = ""
    @State private var notes = ""
    @State private var question: TimerQuestion?
    @State private var errorMessage: String?
    @FocusState private var isNotesFocused: Bool

    var body: some View {
        if let question {
            QuestionView(question: question) { self.question = nil }
        } else {
            form
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 8) {
            if store.projects.isEmpty || store.tasks.isEmpty {
                Text(store.isAdmin ? "Add a client and project first." : "Ask an admin to add you to a project.")
                    .foregroundStyle(Color.tallySecondary)
                HStack {
                    Spacer()
                    Button("Cancel", action: onClose)
                    if store.isAdmin {
                        PrimaryButton("Open Projects") {
                            onClose()
                            MainWindowController.shared.show(.projects)
                        }
                    }
                }
            } else {
                ProjectPicker(selection: $projectID).labelsHidden()
                TaskPicker(selection: $taskID).labelsHidden()
                TextField("Notes", text: $notes, prompt: Text("What are you working on?"))
                    .focused($isNotesFocused)
                    .onSubmit(start)
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(Color.tallyDanger)
                }
                HStack {
                    Spacer()
                    Button("Cancel", action: onClose)
                        .keyboardShortcut(.cancelAction)
                    PrimaryButton("Start", action: start)
                        .keyboardShortcut(.defaultAction)
                }
                .padding(.top, 4)
            }
        }
        .tallyButtons()
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
        .onAppear {
            isNotesFocused = true
            guard projectID.isEmpty else { return }
            let recent = store.mostRecentEntry
            projectID = recent?.entry.projectID ?? store.projects.first?.id ?? ""
            taskID = recent?.entry.taskID ?? store.tasks.first?.id ?? ""
        }
    }

    private func start() {
        question = TimerQuestion(store.selectedDate, start: start) {
            onClose()
            MainWindowController.shared.showNewEntry()
        }
        if question == nil {
            start(on: Date())
        }
    }

    private func start(on day: Date) {
        do {
            store.selectDate(day)
            try store.createEntry(projectID: projectID, taskID: taskID, notes: notes, date: day)
            onClose()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct IdlePromptView: View {
    @Environment(AppStore.self) private var store
    let monitor: IdleMonitor

    var body: some View {
        if let prompt = monitor.activePrompt {
            let away = Duration.seconds(prompt.idleMinutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .wide))
            VStack(spacing: 16) {
                HStack(spacing: 12) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 48, height: 48)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Still working?").font(.system(size: 15, weight: .bold))
                        Text("You’ve been away for \(away).").foregroundStyle(Color.tallySecondary)
                    }
                    Spacer(minLength: 0)
                }
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(prompt.entry.projectName).fontWeight(.semibold)
                        Text("\(prompt.entry.clientName) · \(prompt.entry.taskName)")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.tallySecondary)
                    }
                    .lineLimit(1)
                    Spacer()
                    Text(TimeMath.formatHM(minutes: prompt.entry.totalMinutes(asOf: prompt.detectedAt)))
                        .font(.system(size: 18, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Color.tallyAccent)
                }
                .padding(12)
                .background(Color.tallyRunning, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(spacing: 8) {
                    Button { monitor.resolve(.removeAndContinue) } label: {
                        PrimaryLabel("Remove \(away)").frame(maxWidth: .infinity)
                    }
                    .primaryButtonStyle()
                    Button { monitor.resolve(.removeAndStop) } label: {
                        Text("Remove \(away) and Stop").frame(maxWidth: .infinity)
                    }
                    Button { monitor.resolve(.keepAndContinue) } label: {
                        Text("Keep All Time").frame(maxWidth: .infinity)
                    }
                }
                .tallyButtons()
            }
            .padding(20)
            .frame(width: 348)
            .background(Color.tallyBackground)
            .foregroundStyle(Color.tallyText)
        }
    }
}
