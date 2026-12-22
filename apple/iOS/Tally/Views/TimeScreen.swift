import SwiftUI
import TallyCore
import TallyUI

struct TimeScreen: View {
    private enum EntrySheet: Identifiable {
        case new
        case edit(TimeEntryDetail)

        var id: String {
            switch self {
            case .new: "new"
            case let .edit(detail): detail.id
            }
        }
    }

    @Environment(MobileStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var sheet: EntrySheet?
    @State private var isConnecting = false
    @State private var explainedLock: TimeLock?
    @State private var deleting: TimeEntryDetail?
    @State private var noInvite: InviteLink?
    @State private var isSubmitting = false
    @State private var submitError: String?
    @State private var question: TimerQuestion?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var title: String {
        Calendar.current.isDateInToday(store.selectedDate)
            ? String(localized: "Today")
            : store.selectedDate.formatted(.dateTime.weekday(.wide))
    }

    private var dayMinutes: Int64 {
        store.dayEntries.reduce(0) { $0 + $1.totalMinutes(asOf: store.now) }
    }

    var body: some View {
        let isClosed = store.isWeekClosed(store.selectedDate)
        let resting = store.dayEntries.filter { $0.runningSegment == nil }
        NavigationStack {
            List {
                Group {
                    WeekStrip()
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    if let timer = store.activeTimer {
                        Section {
                            RunningTimer(timer: timer) { toggle(timer) }
                                .contentShape(Rectangle())
                                .onTapGesture { sheet = .edit(timer) }
                        }
                    }
                    if resting.isEmpty, store.activeTimer == nil {
                        EmptyMessage("Nothing tracked yet", message: "Each hour you track adds a mark.") {
                            if !isClosed {
                                WideButton("New Entry") { sheet = .new }.frame(width: 180)
                            }
                        }
                        .padding(.top, 40)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    } else {
                        Section {
                            ForEach(resting) { detail in
                                row(detail, isClosed: isClosed)
                            }
                        } footer: {
                            HStack(spacing: 8) {
                                Text("Day")
                                Text(TimeMath.formatHM(minutes: dayMinutes)).fontWeight(.semibold).foregroundStyle(Color.tallyText)
                                Spacer()
                                Text("This week")
                                Text(TimeMath.formatHM(minutes: store.weekTotalMinutes)).fontWeight(.semibold).foregroundStyle(Color.tallyText)
                            }
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(Color.tallySecondary)
                            .padding(.top, 6)
                        }
                    }
                    if store.currentWorkspace?.approvalsEnabled == true, store.weekTotalMinutes > 0 {
                        approval
                    }
                }
                .listRowBackground(Color.tallySurface)
            }
            .listSectionSpacing(16)
            .scrollContentBackground(.hidden)
            .background(Color.tallyGrouped)
            .refreshable { await store.syncNow() }
            .navigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { workspaceMenu }
                ToolbarItem(placement: .primaryAction) {
                    Button("New Entry", systemImage: "plus") { sheet = .new }
                        .disabled(isClosed)
                }
            }
            .sheet(item: $sheet) { sheet in
                switch sheet {
                case .new: NewEntryScreen()
                case let .edit(detail): EditEntryScreen(detail: detail)
                }
            }
            .sheet(isPresented: $isConnecting) { ConnectView(invite: $noInvite) }
            .asks($question)
            .confirmDelete($deleting) { store.deleteEntry($0.id) }
            .alert("Couldn’t Submit", isPresented: Binding { submitError != nil } set: {
                if !$0 {
                    submitError = nil
                }
            }) {
                Button("OK") {}
            } message: {
                Text(submitError ?? "")
            }
            .alert(explainedLock?.title ?? "", isPresented: Binding { explainedLock != nil } set: {
                if !$0 {
                    explainedLock = nil
                }
            }, presenting: explainedLock) { _ in
                Button("OK") {}
            } message: { lock in
                Text(lock.explanation(isAdmin: store.currentWorkspace?.currentRole == .admin))
            }
        }
    }

    @ViewBuilder
    private var approval: some View {
        let week = store.timesheet(for: store.selectedDate)
        switch week?.status ?? .open {
        case .open:
            Section {
                if let note = week?.returnNote, !note.isEmpty {
                    LabeledContent("Returned", value: note)
                }
                Button(action: submit) {
                    HStack {
                        Text("Submit Week").fontWeight(.semibold)
                        Spacer()
                        if isSubmitting {
                            ProgressView()
                        }
                    }
                    .contentShape(Rectangle())
                }
                .foregroundStyle(canSubmit ? Color.tallyText : .tallyTertiary)
                .disabled(!canSubmit)
            } footer: {
                Text(store.activeTimer != nil ? "Stop your timer to submit the week."
                    : store.isOffline ? "Connect to the internet to submit the week."
                    : "An admin reviews it. You can make changes until it’s approved.")
                    .foregroundStyle(Color.tallySecondary)
            }
        case .submitted:
            Section { Text("You submitted this week. You can change it until it’s approved.").foregroundStyle(Color.tallySecondary) }
        case .approved:
            Section {
                Label {
                    Text("This week was approved.").foregroundStyle(Color.tallySecondary)
                } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.tallySuccess)
                }
            }
        }
    }

    private var canSubmit: Bool {
        !isSubmitting && !store.isOffline && store.activeTimer == nil
    }

    private func submit() {
        isSubmitting = true
        Task {
            defer { isSubmitting = false }
            do {
                try await store.submitWeek()
            } catch {
                submitError = error.localizedDescription
            }
        }
    }

    private func start(_ detail: TimeEntryDetail) {
        if TimerDay(store.selectedDate).canHoldTimer {
            toggle(detail)
        } else {
            question = TimerQuestion(store.selectedDate, start: { _ in try? store.startToday(detail) })
        }
    }

    private func toggle(_ detail: TimeEntryDetail) {
        withAnimation(reduceMotion ? nil : .default) { store.toggleTimer(for: detail) }
    }

    @ViewBuilder
    private func row(_ detail: TimeEntryDetail, isClosed: Bool) -> some View {
        if let lock = detail.entry.lock ?? (isClosed ? .approved : nil) {
            Button { explainedLock = lock } label: {
                rowContent(detail, lock: lock) { LockSymbol(size: 40) }
            }
            .buttonStyle(.plain)
        } else {
            rowContent(detail) {
                TimerButton(isRunning: false, size: 40) { start(detail) }
            }
            .onTapGesture { sheet = .edit(detail) }
            .swipeActions {
                Button("Delete", systemImage: "trash") { deleting = detail }.tint(.red)
            }
        }
    }

    private func rowContent(_ detail: TimeEntryDetail, lock: TimeLock? = nil, @ViewBuilder control: () -> some View) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(detail.projectName).font(.headline)
                Text([detail.clientName, detail.taskName, lock?.label].compactMap(\.self).joined(separator: " · "))
                    .font(.subheadline)
                    .foregroundStyle(Color.tallySecondary)
            }
            .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
            Spacer(minLength: 0)
            Text(TimeMath.formatHM(minutes: detail.totalMinutes(asOf: store.now)))
                .font(.body.weight(.medium).monospacedDigit())
                .foregroundStyle(lock == nil ? Color.tallyText : .tallySecondary)
            control()
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    private var workspaceMenu: some View {
        Menu {
            Picker("Workspace", selection: Binding { store.currentWorkspace?.id } set: { id in
                if let workspace = store.workspaces.first(where: { $0.id == id }) {
                    store.selectWorkspace(workspace)
                }
            }) {
                ForEach(store.workspaces) { Text($0.name).tag(Optional($0.id)) }
            }
            Button("Add Workspace…") { isConnecting = true }
        } label: {
            HStack(spacing: 5) {
                Text(store.currentWorkspace?.name ?? "").font(.subheadline.weight(.medium)).lineLimit(1)
                Image(systemName: store.isOffline ? "wifi.slash" : "chevron.up.chevron.down").font(.caption2)
            }
            .foregroundStyle(Color.tallySecondary)
        }
        .accessibilityLabel("Workspace")
        .accessibilityValue(store.isOffline ? "\(store.currentWorkspace?.name ?? ""), offline" : store.currentWorkspace?.name ?? "")
    }
}

private struct RunningTimer: View {
    @Environment(MobileStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize
    let timer: TimeEntryDetail
    let onStop: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(timer.projectName).font(.title3.bold())
            Text("\(timer.clientName) · \(timer.taskName)")
                .font(.subheadline)
                .foregroundStyle(Color.tallySecondary)
            HStack {
                Text(TimeMath.formatHM(minutes: timer.totalMinutes(asOf: store.now)))
                    .font(.system(size: 52, weight: .bold).monospacedDigit())
                    .foregroundStyle(Color.tallyAccent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Spacer()
                TimerButton(isRunning: true, size: 60, action: onStop)
            }
        }
        .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
        .padding(.vertical, 6)
    }
}

private struct WeekStrip: View {
    @Environment(MobileStore.self) private var store

    var body: some View {
        HStack(spacing: 0) {
            ForEach(store.weekDays) { day in
                let isSelected = day.dateString == DateFormatting.ymd(store.selectedDate)
                Button {
                    if let date = DateFormatting.parseYMD(day.dateString) {
                        store.selectDate(date)
                    }
                } label: {
                    VStack(spacing: 7) {
                        HStack(spacing: 3) {
                            Text(day.shortLabel.prefix(1)).font(.caption.weight(.semibold))
                            if day.isLocked {
                                Image(systemName: "lock.fill").font(.system(size: 8))
                            }
                        }
                        .foregroundStyle(isSelected ? Color.tallyText : .tallySecondary)
                        ViewThatFits(in: .horizontal) {
                            HourMarks(minutes: day.minutes, height: 17)
                            HourMarks(minutes: day.minutes, height: 12)
                        }
                        .foregroundStyle(Color.tallyText)
                        .frame(height: 17)
                        Text(TimeMath.formatHM(minutes: day.minutes))
                            .font(.footnote.weight(isSelected ? .semibold : .regular).monospacedDigit())
                            .foregroundStyle(day.minutes > 0 ? Color.tallyText : isSelected ? .tallySecondary : .tallyTertiary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(isSelected ? Color.tallySurface : .clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(day.shortLabel) \(day.dayNumber)")
                .accessibilityValue(day.isLocked ? "\(TimeMath.formatHM(minutes: day.minutes)), locked" : TimeMath.formatHM(minutes: day.minutes))
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .gesture(DragGesture(minimumDistance: 30).onEnded { drag in
            guard abs(drag.translation.width) > abs(drag.translation.height) else { return }
            let days = drag.translation.width < 0 ? 7 : -7
            if let date = Calendar.current.date(byAdding: .day, value: days, to: store.selectedDate) {
                store.selectDate(date)
            }
        })
    }
}
