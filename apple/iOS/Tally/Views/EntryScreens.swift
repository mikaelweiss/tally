import SwiftUI
import TallyCore
import TallyUI

private struct ProjectAndTaskPickers: View {
    @Environment(MobileStore.self) private var store
    @Binding var projectID: String
    @Binding var taskID: String

    var body: some View {
        Picker("Project", selection: $projectID) {
            ForEach(store.clients) { client in
                let projects = store.projects.filter { $0.clientID == client.id }
                if !projects.isEmpty {
                    Section(client.name) { ForEach(projects) { Text($0.name).tag($0.id) } }
                }
            }
        }
        Picker("Task", selection: $taskID) {
            ForEach(store.tasks) { Text($0.name).tag($0.id) }
        }
    }
}

struct NewEntryScreen: View {
    @Environment(MobileStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var projectID = ""
    @State private var taskID = ""
    @State private var notes = ""
    @State private var isBillable = true
    @State private var isFinished = false
    @State private var date = Date()
    @State private var duration = ""
    @State private var question: TimerQuestion?
    @State private var errorMessage: String?
    @State private var adding: CatalogForm?

    private var isMissingWork: Bool {
        store.projects.isEmpty || store.tasks.isEmpty
    }

    private var minutes: Int64? {
        TimeMath.parseMinutes(duration).flatMap { $0 > 0 ? $0 : nil }
    }

    private var canTrack: Bool {
        !projectID.isEmpty && !taskID.isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    if isMissingWork {
                        if !store.isAdmin {
                            Text("There are no projects yet. Ask an admin to add you to one.")
                        } else if store.projects.isEmpty {
                            Text("Add a project to track time to.")
                            Button("New Project…") { adding = .newProject(clientID: nil) }.foregroundStyle(Color.tallyAccent)
                        } else {
                            Text("Add a task, such as Design, to track time to.")
                            Button("New Task…") { adding = .newTask }.foregroundStyle(Color.tallyAccent)
                        }
                    } else {
                        Section {
                            ProjectAndTaskPickers(projectID: $projectID, taskID: $taskID)
                            Toggle("Billable", isOn: $isBillable).tint(.tallyAccent)
                        }
                        Section {
                            TextField("Notes", text: $notes, prompt: Text("What are you working on?"), axis: .vertical)
                        }
                        if isFinished {
                            Section {
                                DatePicker("Date", selection: $date, displayedComponents: .date)
                                LabeledContent("Duration") {
                                    TextField("Duration", text: $duration, prompt: Text("1:30"))
                                        .keyboardType(.numbersAndPunctuation)
                                        .multilineTextAlignment(.trailing)
                                        .monospacedDigit()
                                }
                            }
                        }
                        if let errorMessage {
                            Text(errorMessage).foregroundStyle(Color.tallyDanger)
                        }
                    }
                }
                .listRowBackground(Color.tallySurface)
            }
            .scrollContentBackground(.hidden)
            .background(Color.tallyGrouped)
            .tint(.tallySecondary)
            .navigationTitle("New Entry")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 10) {
                    if isFinished {
                        WideButton("Add Entry") { save(on: date) }.disabled(!canTrack || minutes == nil)
                    } else {
                        WideButton("Start Timer", action: startTimer).disabled(!canTrack)
                        WideButton("Add Time", isPrimary: false, action: addTime).disabled(!canTrack)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 8)
            }
        }
        .onChange(of: isMissingWork, initial: true) {
            let recent = store.mostRecentEntry
            projectID = recent?.entry.projectID ?? store.projects.first?.id ?? ""
            taskID = recent?.entry.taskID ?? store.tasks.first?.id ?? ""
            date = store.selectedDate
        }
        .sheet(item: $adding) { $0 }
        .asks($question)
    }

    private func addTime() {
        withAnimation { isFinished = true }
    }

    private func startTimer() {
        question = TimerQuestion(store.selectedDate, start: save, addTime: addTime)
        if question == nil {
            save(on: Date())
        }
    }

    private func save(on day: Date) {
        do {
            store.selectDate(day)
            try store.createEntry(projectID: projectID, taskID: taskID, notes: notes, date: day, nonBillable: !isBillable, minutes: isFinished ? minutes : nil)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct EditEntryScreen: View {
    @Environment(MobileStore.self) private var store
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
        NavigationStack {
            Form {
                Group {
                    Section {
                        ProjectAndTaskPickers(projectID: $edit.projectID, taskID: $edit.taskID)
                        LabeledContent("Notes") {
                            TextField("Notes", text: $edit.notes, prompt: Text("Optional")).multilineTextAlignment(.trailing)
                        }
                        Toggle("Billable", isOn: Binding { !edit.nonBillable } set: { edit.nonBillable = !$0 }).tint(.tallyAccent)
                    }
                    ForEach($edit.spans) { $span in
                        Section(span.id == edit.spans.first?.id ? "Time" : "") {
                            DatePicker("Started", selection: $span.start)
                            if let end = span.end {
                                DatePicker("Ended", selection: Binding { end } set: { span.end = $0 })
                            } else {
                                LabeledContent("Ended", value: String(localized: "Running"))
                            }
                            if edit.spans.count > 1 {
                                Button("Remove", role: .destructive) { edit.spans.removeAll { $0.id == span.id } }
                            }
                        }
                    }
                    Section {
                        LabeledContent("Total") {
                            Text(TimeMath.formatHM(minutes: total)).fontWeight(.semibold).monospacedDigit().foregroundStyle(Color.tallyText)
                        }
                    }
                    if let errorMessage {
                        Text(errorMessage).foregroundStyle(Color.tallyDanger)
                    }
                    Section {
                        Button("Delete Entry", role: .destructive) { deleting = detail }
                            .foregroundStyle(Color.tallyDanger)
                    }
                }
                .listRowBackground(Color.tallySurface)
            }
            .listSectionSpacing(16)
            .scrollContentBackground(.hidden)
            .background(Color.tallyGrouped)
            .tint(.tallySecondary)
            .confirmDelete($deleting) {
                store.deleteEntry($0.id)
                dismiss()
            }
            .navigationTitle("Edit Entry")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark", action: save).tint(.tallyAccent)
                }
            }
        }
    }

    private func save() {
        do {
            if let start = edit.spans.map(\.start).min() {
                edit.entryDate = DateFormatting.ymd(start)
            }
            try store.updateEntry(detail.id, edit: edit)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

extension View {
    func confirmDelete(_ entry: Binding<TimeEntryDetail?>, perform: @escaping (TimeEntryDetail) -> Void) -> some View {
        alert("Delete This Entry?", isPresented: Binding { entry.wrappedValue != nil } set: {
            if !$0 {
                entry.wrappedValue = nil
            }
        }, presenting: entry.wrappedValue) { detail in
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { perform(detail) }
        } message: { detail in
            Text("\(TimeMath.formatHM(minutes: detail.totalMinutes())) on \(detail.projectName) will be deleted. You can’t undo this.")
        }
    }
}
