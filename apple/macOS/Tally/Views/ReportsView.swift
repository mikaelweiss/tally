import AppKit
import SwiftUI
import TallyCore
import TallyUI

struct ReportsView: View {
    enum Span: CaseIterable, Identifiable {
        case thisWeek, lastWeek, thisMonth, lastMonth, thisYear, custom

        var id: Self { self }

        var title: LocalizedStringKey {
            switch self {
            case .thisWeek: "This Week"
            case .lastWeek: "Last Week"
            case .thisMonth: "This Month"
            case .lastMonth: "Last Month"
            case .thisYear: "This Year"
            case .custom: "Custom"
            }
        }
    }

    enum Tab { case projects, people, entries }

    @Environment(AppStore.self) private var store
    @State private var span = Span.thisMonth
    @State private var customFrom = Date()
    @State private var customTo = Date()
    @State private var clientID = ""
    @State private var tab = Tab.projects
    @State private var selectedEntry: TimeEntryDetail.ID?

    private var dates: (from: Date, to: Date) {
        let calendar = Calendar.current
        let now = store.now
        let week = DateFormatting.weekStart(for: now, weekStartDay: store.currentWorkspace?.weekStartDay ?? 1)
        func interval(_ unit: Calendar.Component, _ date: Date) -> (Date, Date) {
            let found = calendar.dateInterval(of: unit, for: date) ?? DateInterval(start: date, duration: 0)
            return (found.start, calendar.date(byAdding: .day, value: -1, to: found.end) ?? found.end)
        }
        return switch span {
        case .thisWeek: (week, calendar.date(byAdding: .day, value: 6, to: week) ?? week)
        case .lastWeek: (calendar.date(byAdding: .day, value: -7, to: week) ?? week, calendar.date(byAdding: .day, value: -1, to: week) ?? week)
        case .thisMonth: interval(.month, now)
        case .lastMonth: interval(.month, calendar.date(byAdding: .month, value: -1, to: now) ?? now)
        case .thisYear: interval(.year, now)
        case .custom: (min(customFrom, customTo), max(customFrom, customTo))
        }
    }

    private var report: ReportSummary? {
        guard let ws = store.currentWorkspace else { return nil }
        return try? store.repo.computeReport(
            workspaceID: ws.id,
            fromDate: DateFormatting.ymd(dates.from),
            toDate: DateFormatting.ymd(dates.to),
            clientID: clientID.isEmpty ? nil : clientID,
            memberID: store.isAdmin ? nil : ws.currentMemberID,
            asOf: store.now
        )
    }

    var body: some View {
        let report = report
        VStack(alignment: .leading, spacing: 0) {
            if span == .custom {
                HStack {
                    DatePicker("From", selection: $customFrom, displayedComponents: .date)
                    DatePicker("To", selection: $customTo, displayedComponents: .date)
                }
                .fixedSize()
                .padding(.horizontal, 16)
                .padding(.bottom, 14)
            }
            if let report, !report.entries.isEmpty {
                summary(report)
                Picker("View", selection: $tab) {
                    Text("Projects").tag(Tab.projects)
                    if store.isAdmin, store.isShared { Text("People").tag(Tab.people) }
                    Text("Entries").tag(Tab.entries)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
                switch tab {
                case .projects: ShareList(heading: "Project", lines: report.byProject(asOf: store.now))
                case .people: ShareList(heading: "Person", lines: report.byPerson(asOf: store.now))
                case .entries: entries(report)
                }
            } else {
                EmptyMessage("No time in this range", message: "Try a longer range or a different client.") {
                    if span != .thisMonth || !clientID.isEmpty {
                        Button("Show This Month") {
                            span = .thisMonth
                            clientID = ""
                        }
                    }
                }
            }
        }
        .navigationTitle("Reports")
        .toolbar {
            ToolbarItem {
                Picker("Range", selection: $span) {
                    ForEach(Span.allCases) { Text($0.title).tag($0) }
                }
            }
            ToolbarItem {
                Picker("Client", selection: $clientID) {
                    Text("All Clients").tag("")
                    ForEach(store.clients) { Text($0.name).tag($0.id) }
                }
            }
            ToolbarItem {
                Button("Export", systemImage: "square.and.arrow.up") {
                    if let report { export(report) }
                }
                .help("Export as CSV")
                .disabled(report?.entries.isEmpty ?? true)
            }
        }
    }

    private func summary(_ report: ReportSummary) -> some View {
        HStack(alignment: .top, spacing: 12) {
            stat(store.isAdmin ? "Hours" : "Your hours", TimeMath.formatHM(minutes: report.totalMinutes))
            stat("Billable", TimeMath.formatHM(minutes: report.billableMinutes))
            if store.isAdmin {
                stat("Billable amount", money(report.billableCents))
                stat("Not invoiced", money(report.uninvoicedCents))
                stat("Cost", money(report.costCents))
                stat("Profit", money(report.profitCents))
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 20)
    }

    private func stat(_ title: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.tallySecondary)
            Text(value)
                .font(.system(size: 20, weight: .semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func money(_ cents: Int64) -> String {
        DateFormatting.formatCurrency(cents: cents, currency: store.currency)
    }

    private func entries(_ report: ReportSummary) -> some View {
        StripedList(items: report.entries, selection: $selectedEntry) {
            Text("Date").frame(width: 60, alignment: .leading)
            Text("Project").frame(maxWidth: .infinity, alignment: .leading)
            Text("Task").frame(width: 110, alignment: .leading)
            Text("Person").frame(width: 120, alignment: .leading)
            Text("Hours").frame(width: 60, alignment: .trailing)
        } row: { detail in
            Text(DateFormatting.short(detail.entry.entryDate)).foregroundStyle(Color.tallySecondary).frame(width: 60, alignment: .leading)
            HStack(spacing: 7) {
                Text(detail.projectName).fontWeight(.semibold)
                Text(detail.clientName).foregroundStyle(Color.tallySecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(detail.taskName).frame(width: 110, alignment: .leading)
            Text(detail.memberName).frame(width: 120, alignment: .leading)
            Text(TimeMath.formatHM(minutes: detail.totalMinutes(asOf: store.now))).fontWeight(.medium).monospacedDigit().frame(width: 60, alignment: .trailing)
        }
    }

    private func export(_ report: ReportSummary) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "Tally \(DateFormatting.ymd(dates.from)) to \(DateFormatting.ymd(dates.to)).csv"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try ExportRenderer.renderTimesheetCSV(entries: report.entries, asOf: store.now).write(to: url, atomically: true, encoding: .utf8)
            } catch {
                NSAlert(error: TallyUserError("The report couldn’t be saved there. Choose another folder and try again.")).runModal()
            }
        }
    }
}

private struct ShareList: View {
    @Environment(AppStore.self) private var store
    let heading: String
    let lines: [ReportLine]

    var body: some View {
        let longest = max(1, lines.map(\.minutes).max() ?? 1)
        ListHeading(heading) {
            Text("Hours").frame(width: 76, alignment: .trailing).padding(.trailing, store.isAdmin ? 6 : 0)
            if store.isAdmin { Text("Amount").frame(width: 110, alignment: .trailing) }
        }
        List(lines) { line in
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(line.title).font(.system(size: 14, weight: .semibold))
                    if !line.subtitle.isEmpty {
                        Text(line.subtitle).font(.system(size: 12)).foregroundStyle(Color.tallySecondary)
                    }
                }
                .lineLimit(1)
                .frame(width: 190, alignment: .leading)
                GeometryReader { space in
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(line.isBillable ? Color.tallyButton : .tallySeparator)
                        .frame(width: max(8, space.size.width * CGFloat(line.minutes) / CGFloat(longest)), height: 12)
                        .frame(maxHeight: .infinity)
                }
                .accessibilityHidden(true)
                Text(TimeMath.formatHM(minutes: line.minutes))
                    .fontWeight(.medium)
                    .frame(width: 76, alignment: .trailing)
                if store.isAdmin {
                    Text(line.isBillable ? DateFormatting.formatCurrency(cents: line.amountCents, currency: store.currency) : String(localized: "Not billable"))
                        .foregroundStyle(line.isBillable ? Color.tallyText : .tallySecondary)
                        .frame(width: 110, alignment: .trailing)
                }
            }
            .monospacedDigit()
            .frame(height: 44)
            .accessibilityElement(children: .combine)
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
    }
}
