import SwiftUI
import TallyCore
import TallyUI

struct TimeView: View {
    enum Layout { case day, week }

    private enum EntrySheet: Identifiable {
        case new
        case edit(TimeEntryDetail)

        var id: String {
            switch self {
            case .new: "new"
            case .edit(let detail): detail.id
            }
        }
    }

    @Environment(AppStore.self) private var store
    @State private var layout = Layout.day
    @State private var sheet: EntrySheet?
    @State private var selection: TimeEntryDetail.ID?
    @State private var errorMessage: String?
    @State private var isSubmitting = false
    @State private var lockedEntry: TimeEntryDetail?
    @State private var deleting: TimeEntryDetail?

    private var isWeekClosed: Bool { store.selectedTimesheet?.status == .approved }

    var body: some View {
        VStack(spacing: 0) {
            if let notice = errorMessage ?? store.syncNotice {
                NoticeBar(text: notice) {
                    errorMessage = nil
                    store.syncNotice = nil
                }
            }
            if layout == .day {
                WeekStrip()
                if store.dayEntries.isEmpty {
                    EmptyMessage("Nothing tracked yet", message: "Each hour you track adds a mark.") {
                        if !isWeekClosed { PrimaryButton("New Entry") { sheet = .new } }
                    }
                } else {
                    dayList
                }
            } else {
                WeekGrid()
            }
            if store.isShared, store.currentWorkspace?.approvalsEnabled == true {
                approvalBar
            }
        }
        .navigationTitle(title)
        .navigationSubtitle(subtitle)
        .toolbar {
            ToolbarItem {
                ControlGroup {
                    Button("Previous", systemImage: "chevron.left") { move(-1) }
                    Button(layout == .day ? "Today" : "This Week") { store.selectDate(Date()) }
                    Button("Next", systemImage: "chevron.right") { move(1) }
                }
                .controlGroupStyle(.navigation)
            }
            ToolbarItem {
                Picker("View", selection: $layout) {
                    Text("Day").tag(Layout.day)
                    Text("Week").tag(Layout.week)
                }
                .pickerStyle(.segmented)
            }
            ToolbarItem(placement: .primaryAction) {
                PrimaryButton("New Entry") { sheet = .new }
                    .keyboardShortcut("n")
                    .disabled(isWeekClosed)
            }
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .new: NewEntrySheet()
            case .edit(let detail): EditEntrySheet(detail: detail)
            }
        }
    }

    private var title: String {
        layout == .day
            ? store.selectedDate.formatted(.dateTime.weekday(.wide).month(.wide).day())
            : WeekRange.title(from: store.weekStart)
    }

    private var subtitle: String {
        "\(TimeMath.formatHM(minutes: store.weekTotalMinutes)) this week"
    }

    private func move(_ step: Int) {
        store.shiftSelectedDate(byDays: layout == .day ? step : step * 7)
    }

    private var dayList: some View {
        let total = store.dayEntries.reduce(Int64(0)) { $0 + $1.totalMinutes(asOf: store.now) }
        return VStack(spacing: 0) {
            ListHeading(store.dayEntries.count == 1 ? "1 entry" : "\(store.dayEntries.count) entries") {
                Text("Day").fontWeight(.regular)
                Text(TimeMath.formatHM(minutes: total)).foregroundStyle(Color.tallyText)
            }
            .padding(.trailing, 44)
            entryList
        }
        .padding(.top, 10)
    }

    private var entryList: some View {
        List(store.dayEntries, selection: $selection) { detail in
            let isRunning = detail.runningSegment != nil
            EntryRow(detail: detail, lock: detail.entry.lock ?? (isWeekClosed ? .approved : nil))
                .listRowSeparator(isRunning ? .hidden : .automatic)
                .quietSelection(detail.id == selection, otherwise: isRunning ? .tallyRunning : .clear, radius: 12)
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .quietSelections()
        .rowHeight(59)
        .fadeBottom()
        .contextMenu(forSelectionType: TimeEntryDetail.ID.self) { ids in
            if let detail = editable(ids) {
                Button("Edit…") { sheet = .edit(detail) }
                Button("Delete…", role: .destructive) { deleting = detail }
            }
        } primaryAction: { ids in
            if let detail = editable(ids) {
                sheet = .edit(detail)
            } else {
                lockedEntry = store.dayEntries.first { ids.contains($0.id) }
            }
        }
        .alert(lockedEntry.map(lock)?.title ?? "", isPresented: Binding { lockedEntry != nil } set: { if !$0 { lockedEntry = nil } }, presenting: lockedEntry) { _ in
            Button("OK") {}
        } message: { detail in
            Text(lock(detail).explanation(isAdmin: store.isAdmin, invoiceNumber: store.invoices.first { $0.id == detail.entry.invoiceID }?.invoiceNumber))
        }
        .onDeleteCommand {
            if let selection, let detail = editable([selection]) { deleting = detail }
        }
        .confirmDelete($deleting) { store.deleteEntry($0.id) }
    }

    private func lock(_ detail: TimeEntryDetail) -> TimeLock { detail.entry.lock ?? .approved }

    private func editable(_ ids: Set<TimeEntryDetail.ID>) -> TimeEntryDetail? {
        guard !isWeekClosed, let id = ids.first else { return nil }
        return store.dayEntries.first { $0.id == id && !$0.entry.isLocked }
    }

    private var approvalBar: some View {
        HStack(spacing: 10) {
            switch store.selectedTimesheet?.status ?? .open {
            case .submitted:
                Text("You submitted this week. You can change it until it’s approved.")
                Spacer()
            case .approved:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.tallySuccess)
                Text("This week was approved.")
                Spacer()
            case .open:
                if let note = store.selectedTimesheet?.returnNote, !note.isEmpty {
                    Text("Returned: \(note)")
                }
                Spacer()
                PrimaryButton("Submit Week", action: submit)
                    .disabled(isSubmitting || store.isOffline || store.weekTotalMinutes == 0 || store.activeTimer != nil)
                    .help(store.activeTimer != nil ? "Stop your timer to submit the week." : store.isOffline ? "Connect to the internet to submit." : "")
            }
        }
        .foregroundStyle(Color.tallySecondary)
        .padding(.horizontal, 16)
        .frame(height: 56)
    }

    private func submit() {
        isSubmitting = true
        Task {
            defer { isSubmitting = false }
            do {
                let week = DateFormatting.ymd(store.weekStart)
                try await store.change { try await $0.submitWeek(week) }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

enum WeekRange {
    static func title(from start: Date) -> String {
        let end = Calendar.current.date(byAdding: .day, value: 6, to: start) ?? start
        let sameMonth = Calendar.current.isDate(start, equalTo: end, toGranularity: .month)
        let first = start.formatted(.dateTime.month(.wide).day())
        return "\(first) to \(sameMonth ? end.formatted(.dateTime.day()) : end.formatted(.dateTime.month(.wide).day()))"
    }
}

/// A quiet heading above a list.
struct ListHeading<Trailing: View>: View {
    private let title: String
    private let trailing: Trailing

    init(_ title: String, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 6) {
            Text(title).accessibilityAddTraits(.isHeader)
            Spacer()
            trailing
        }
        .font(.system(size: 12, weight: .semibold).monospacedDigit())
        .foregroundStyle(Color.tallySecondary)
        .padding(.horizontal, 16)
        .frame(height: 30)
    }
}

struct NoticeBar: View {
    let text: String
    let onDismiss: () -> Void

    var body: some View {
        HStack {
            Text(text)
            Spacer()
            Button("Dismiss", systemImage: "xmark", action: onDismiss)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.tallyRunning, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }
}

private struct WeekStrip: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        HStack(spacing: 2) {
            ForEach(store.weekDays) { day in
                DayCell(day: day, isSelected: day.dateString == DateFormatting.ymd(store.selectedDate)) {
                    if let date = DateFormatting.parseYMD(day.dateString) { store.selectDate(date) }
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 2)
    }
}

private struct DayCell: View {
    let day: DayTotal
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    Text(day.shortLabel)
                        .fontWeight(isSelected ? .semibold : .medium)
                        .foregroundStyle(isSelected ? Color.tallyText : .tallySecondary)
                    Text(day.dayNumber).foregroundStyle(Color.tallySecondary)
                    Spacer(minLength: 0)
                    if day.isLocked {
                        Image(systemName: "lock.fill").font(.system(size: 10)).foregroundStyle(Color.tallySecondary)
                    }
                }
                .font(.system(size: 12))
                Text(TimeMath.formatHM(minutes: day.minutes))
                    .font(.system(size: 17, weight: day.minutes > 0 ? .semibold : .regular).monospacedDigit())
                    .foregroundStyle(day.minutes > 0 ? Color.tallyText : isSelected ? .tallySecondary : .tallyTertiary)
                HourMarks(minutes: day.minutes)
                    .foregroundStyle(Color.tallyText)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? Color.tallySelected : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(day.shortLabel) \(day.dayNumber)")
        .accessibilityValue(day.isLocked ? "\(TimeMath.formatHM(minutes: day.minutes)), locked" : TimeMath.formatHM(minutes: day.minutes))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

private struct EntryRow: View {
    @Environment(AppStore.self) private var store
    let detail: TimeEntryDetail
    let lock: TimeLock?

    private var isRunning: Bool { detail.runningSegment != nil }

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(detail.projectName).fontWeight(.semibold)
                    Text(detail.clientName).foregroundStyle(Color.tallySecondary)
                    if let lock {
                        Text(lock.label)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.tallySecondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.tallyFill, in: Capsule())
                    }
                }
                .font(.system(size: 14))
                Text(detail.entry.notes.isEmpty ? detail.taskName : "\(detail.taskName) · \(detail.entry.notes)")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.tallySecondary)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            if let range = detail.clockRange {
                Text(range)
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(Color.tallySecondary)
                    .lineLimit(1)
            }
            Text(TimeMath.formatHM(minutes: detail.totalMinutes(asOf: store.now)))
                .font(.system(size: 17, weight: .semibold).monospacedDigit())
                .foregroundStyle(isRunning ? Color.tallyAccent : lock == nil ? .tallyText : .tallySecondary)
                .frame(minWidth: 52, alignment: .trailing)
            if let lock {
                LockSymbol().help(lock.label)
            } else {
                TimerButton(isRunning: isRunning) { store.toggleTimer(for: detail) }
            }
        }
        .foregroundStyle(Color.tallyText)
        .padding(.vertical, 8)
    }
}

extension TimeEntryDetail {
    /// When this happened, such as `9:05 AM to 11:20 AM`, or how many separate stretches it took.
    var clockRange: String? {
        guard let first = segments.first, let start = DateFormatting.parseISO(first.startedAt) else { return nil }
        if segments.count > 1 { return "\(segments.count) sessions" }
        let from = start.formatted(date: .omitted, time: .shortened)
        guard let end = first.endedAt.flatMap(DateFormatting.parseISO) else { return "\(from) to now" }
        return "\(from) to \(end.formatted(date: .omitted, time: .shortened))"
    }
}

private struct WeekGrid: View {
    @Environment(AppStore.self) private var store

    private var rows: [WeekProject] {
        guard let ws = store.currentWorkspace else { return [] }
        return (try? store.repo.weekByProject(workspaceID: ws.id, memberID: ws.currentMemberID, weekStart: store.weekStart, asOf: store.now)) ?? []
    }

    var body: some View {
        let rows = rows
        if rows.isEmpty {
            EmptyMessage("Nothing tracked this week", message: "Each hour you track adds a mark.")
        } else {
            ScrollView {
                VStack(spacing: 0) {
                    line(title: { Text("Project") }, cells: store.weekDays.map { "\($0.shortLabel) \($0.dayNumber)" }, total: "Total")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.tallySecondary)
                        .frame(height: 32)
                    ForEach(rows) { row in
                        if row.id != rows.first?.id {
                            Divider().overlay(Color.tallySeparator).padding(.horizontal, 10)
                        }
                        projectLine(row)
                    }
                    totals
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 24)
            }
        }
    }

    private func projectLine(_ row: WeekProject) -> some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.projectName).font(.system(size: 14, weight: .semibold))
                Text(row.clientName).font(.system(size: 12)).foregroundStyle(Color.tallySecondary)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            ForEach(Array(row.minutes.enumerated()), id: \.offset) { _, minutes in
                hours(minutes)
            }
            hours(row.total).fontWeight(.semibold)
        }
        .padding(.horizontal, 10)
        .frame(height: 56)
        .accessibilityElement(children: .combine)
    }

    private var totals: some View {
        HStack(alignment: .bottom, spacing: 0) {
            Text("Day total").frame(maxWidth: .infinity, alignment: .leading)
            ForEach(store.weekDays) { day in
                VStack(alignment: .trailing, spacing: 6) {
                    HourMarks(minutes: day.minutes, height: 18)
                    hours(day.minutes)
                }
            }
            hours(store.weekTotalMinutes)
        }
        .fontWeight(.semibold)
        .padding(.horizontal, 10)
        .padding(.vertical, 14)
        .background(Color.tallyRow, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.top, 6)
    }

    private func line(title: () -> Text, cells: [String], total: String) -> some View {
        HStack(spacing: 0) {
            title().frame(maxWidth: .infinity, alignment: .leading)
            ForEach(cells, id: \.self) { Text($0).frame(width: 70, alignment: .trailing) }
            Text(total).frame(width: 70, alignment: .trailing)
        }
        .padding(.horizontal, 10)
    }

    private func hours(_ minutes: Int64) -> some View {
        Text(TimeMath.formatHM(minutes: minutes))
            .font(.system(size: 13).monospacedDigit())
            .foregroundStyle(minutes > 0 ? Color.tallyText : .tallyTertiary)
            .frame(width: 70, alignment: .trailing)
    }
}
