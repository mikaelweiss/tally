import SwiftUI
import TallyCore
import TallyUI

struct ProjectPicker: View {
    @Environment(AppStore.self) private var store
    @Binding var selection: String

    var body: some View {
        Picker("Project", selection: $selection) {
            ForEach(store.clients) { client in
                let projects = store.projects.filter { $0.clientID == client.id }
                if !projects.isEmpty {
                    Section(client.name) {
                        ForEach(projects) { Text($0.name).tag($0.id) }
                    }
                }
            }
        }
    }
}

struct TaskPicker: View {
    @Environment(AppStore.self) private var store
    @Binding var selection: String

    var body: some View {
        Picker("Task", selection: $selection) {
            ForEach(store.tasks) { Text($0.name).tag($0.id) }
        }
    }
}

/// A sheet with a title, a form, and its buttons.
struct FormSheet<Fields: View, Leading: View>: View {
    @Environment(\.dismiss) private var dismiss
    let title: LocalizedStringKey
    let action: LocalizedStringKey
    var isReady = true
    var isWorking = false
    var errorMessage: String?
    let perform: () -> Void
    var above: AnyView?
    @ViewBuilder let fields: Fields
    @ViewBuilder let leading: Leading

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.system(size: 17, weight: .bold))
                .padding(.horizontal, 24)
                .padding(.top, 22)
                .accessibilityAddTraits(.isHeader)
            if let above {
                above
                    .padding(.horizontal, 20)
                    .padding(.top, 16)
                    .padding(.bottom, -4)
            }
            Form { fields }
                .tallyForm()
                .fixedSize(horizontal: false, vertical: true)
            if let errorMessage {
                Text(errorMessage)
                    .foregroundStyle(Color.tallyDanger)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 12)
            }
            HStack(spacing: 8) {
                leading
                Spacer()
                if isWorking {
                    ProgressView().controlSize(.small)
                }
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                PrimaryButton(action, action: perform)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!isReady || isWorking)
            }
            .tallyButtons()
            .padding(.horizontal, 24)
            .padding(.bottom, 20)
        }
        .frame(width: 460)
        .background(Color.tallyBackground)
        .foregroundStyle(Color.tallyText)
    }
}

extension FormSheet where Leading == EmptyView {
    init(
        title: LocalizedStringKey, action: LocalizedStringKey, isReady: Bool = true, isWorking: Bool = false,
        errorMessage: String? = nil, perform: @escaping () -> Void, above: AnyView? = nil, @ViewBuilder fields: () -> Fields
    ) {
        self.init(title: title, action: action, isReady: isReady, isWorking: isWorking, errorMessage: errorMessage, perform: perform, above: above, fields: fields) { EmptyView() }
    }
}

struct NewEntrySheet: View {
    enum Mode { case timer, finished }

    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var mode = Mode.timer
    @State private var projectID = ""
    @State private var taskID = ""
    @State private var notes = ""
    @State private var isBillable = true
    @State private var date = Date()
    @State private var duration = ""
    @State private var question: TimerQuestion?
    @State private var errorMessage: String?

    private var minutes: Int64? {
        TimeMath.parseMinutes(duration).flatMap { $0 > 0 ? $0 : nil }
    }

    var body: some View {
        FormSheet(
            title: "New Entry", action: mode == .timer ? "Start Timer" : "Add Entry",
            isReady: !projectID.isEmpty && !taskID.isEmpty && (mode == .timer || minutes != nil),
            errorMessage: errorMessage, perform: mode == .timer ? startTimer : { save(on: date) },
            above: store.projects.isEmpty || store.tasks.isEmpty ? nil : AnyView(
                ChoiceBar(title: "Type", selection: $mode, choices: [(.timer, "Start Timer"), (.finished, "Add Time")])
            )
        ) {
            FormSection {
                if store.projects.isEmpty || store.tasks.isEmpty {
                    Text(store.isAdmin ? "Add a client and project first, in Projects." : "Ask an admin to add you to a project.")
                } else {
                    ProjectPicker(selection: $projectID)
                    TaskPicker(selection: $taskID)
                    TextField("Notes", text: $notes, prompt: Text("Optional"))
                    Toggle("Billable", isOn: $isBillable)
                    if mode == .finished {
                        DateField(title: "Date", date: $date)
                        TextField("Duration", text: $duration, prompt: Text(verbatim: "1:30"))
                            .monospacedDigit()
                    }
                }
            }
        }
        .onAppear {
            let recent = store.mostRecentEntry
            projectID = recent?.entry.projectID ?? store.projects.first?.id ?? ""
            taskID = recent?.entry.taskID ?? store.tasks.first?.id ?? ""
            if !Calendar.current.isDateInToday(store.selectedDate) {
                mode = .finished
                date = store.selectedDate
            }
        }
        .asks($question)
    }

    private func startTimer() {
        question = TimerQuestion(store.selectedDate, start: save) {
            date = store.selectedDate
            mode = .finished
        }
        if question == nil {
            save(on: Date())
        }
    }

    private func save(on day: Date) {
        do {
            store.selectDate(day)
            try store.createEntry(
                projectID: projectID, taskID: taskID, notes: notes, date: day,
                nonBillable: !isBillable, minutes: mode == .timer ? nil : minutes
            )
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct EditEntrySheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let detail: TimeEntryDetail
    @State private var edit: TimeEntryEdit
    @State private var deleting: TimeEntryDetail?
    @State private var errorMessage: String?

    init(detail: TimeEntryDetail) {
        self.detail = detail
        _edit = State(initialValue: TimeEntryEdit(detail))
    }

    private var total: Int64 {
        Int64((edit.spans.reduce(0) { $0 + max(0, ($1.end ?? store.now).timeIntervalSince($1.start)) } / 60).rounded())
    }

    var body: some View {
        FormSheet(title: "Edit Entry", action: "Save", errorMessage: errorMessage, perform: save) {
            FormSection {
                ProjectPicker(selection: $edit.projectID)
                TaskPicker(selection: $edit.taskID)
                TextField("Notes", text: $edit.notes, prompt: Text("Optional"))
                Toggle("Billable", isOn: Binding { !edit.nonBillable } set: { edit.nonBillable = !$0 })
                DateField(title: "Date", date: day)
            }
            FormSection("Time") {
                ForEach($edit.spans) { $span in
                    SpanRow(span: $span, now: store.now) {
                        edit.spans.removeAll { $0.id == span.id }
                    }
                }
                LabeledContent("Total") {
                    Text(TimeMath.formatHM(minutes: total)).fontWeight(.semibold).monospacedDigit().foregroundStyle(Color.tallyText)
                }
            } accessory: {
                Button("Add Time", systemImage: "plus", action: addSpan)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Add Time")
            }
        } leading: {
            Button("Delete…", role: .destructive) { deleting = detail }
                .confirmDelete($deleting) {
                    store.deleteEntry($0.id)
                    dismiss()
                }
        }
    }

    /// Moving an entry to another day moves its time with it.
    private var day: Binding<Date> {
        Binding {
            DateFormatting.parseYMD(edit.entryDate) ?? Date()
        } set: { new in
            let calendar = Calendar.current
            guard let old = DateFormatting.parseYMD(edit.entryDate),
                  let days = calendar.dateComponents([.day], from: old, to: calendar.startOfDay(for: new)).day else { return }
            edit.entryDate = DateFormatting.ymd(new)
            for index in edit.spans.indices where edit.spans[index].end != nil {
                edit.spans[index].start = calendar.date(byAdding: .day, value: days, to: edit.spans[index].start) ?? edit.spans[index].start
                edit.spans[index].end = edit.spans[index].end.flatMap { calendar.date(byAdding: .day, value: days, to: $0) }
            }
        }
    }

    private func addSpan() {
        let day = DateFormatting.parseYMD(edit.entryDate) ?? Date()
        let start = edit.spans.compactMap(\.end).max()
            ?? Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? day
        edit.spans.append(TimeSpanEdit(start: start, end: start.addingTimeInterval(1800)))
    }

    private func save() {
        do {
            try store.updateEntry(detail.id, edit: edit)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct SpanRow: View {
    @Binding var span: TimeSpanEdit
    let now: Date
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            TimeField(title: "Start", time: $span.start)
            Text("to").foregroundStyle(Color.tallySecondary)
            if let end = span.end {
                TimeField(title: "End", time: Binding { end } set: { span.end = $0 })
            } else {
                Text("now")
            }
            Spacer()
            Text(TimeMath.formatHM(minutes: Int64((max(0, (span.end ?? now).timeIntervalSince(span.start)) / 60).rounded())))
                .monospacedDigit()
            Button("Remove", systemImage: "minus.circle", action: onRemove)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .foregroundStyle(Color.tallySecondary)
                .help("Remove")
        }
        .labelsHidden()
    }
}
