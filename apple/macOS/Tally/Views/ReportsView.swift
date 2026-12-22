import AppKit
import SwiftUI
import TallyCore
import TallyUI

struct ReportsView: View {
    enum Span: CaseIterable, Identifiable {
        case thisWeek, lastWeek, thisMonth, lastMonth, thisYear, custom

        var id: Self {
            self
        }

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

    struct Options {
        var span = Span.thisMonth
        var customFrom = Date()
        var customTo = Date()
        var clientID = ""
        var tab = Tab.projects
    }

    @Environment(AppStore.self) private var store
    @Binding var options: Options
    @State private var selectedEntry: TimeEntryDetail.ID?

    private var showsPeople: Bool {
        store.isAdmin && store.isShared
    }

    private var tab: Tab {
        options.tab == .people && !showsPeople ? .projects : options.tab
    }

    private var dates: (from: Date, to: Date) {
        let calendar = Calendar.current
        let now = store.now
        let week = DateFormatting.weekStart(for: now, weekStartDay: store.currentWorkspace?.weekStartDay ?? 1)
        func interval(_ unit: Calendar.Component, _ date: Date) -> (Date, Date) {
            let found = calendar.dateInterval(of: unit, for: date) ?? DateInterval(start: date, duration: 0)
            return (found.start, calendar.date(byAdding: .day, value: -1, to: found.end) ?? found.end)
        }
        return switch options.span {
        case .thisWeek: (week, calendar.date(byAdding: .day, value: 6, to: week) ?? week)
        case .lastWeek: (calendar.date(byAdding: .day, value: -7, to: week) ?? week, calendar.date(byAdding: .day, value: -1, to: week) ?? week)
        case .thisMonth: interval(.month, now)
        case .lastMonth: interval(.month, calendar.date(byAdding: .month, value: -1, to: now) ?? now)
        case .thisYear: interval(.year, now)
        case .custom: (min(options.customFrom, options.customTo), max(options.customFrom, options.customTo))
        }
    }

    private var report: ReportSummary? {
        guard let ws = store.currentWorkspace else { return nil }
        return try? store.repo.computeReport(
            workspaceID: ws.id,
            fromDate: DateFormatting.ymd(dates.from),
            toDate: DateFormatting.ymd(dates.to),
            clientID: options.clientID.isEmpty ? nil : options.clientID,
            memberID: store.isAdmin ? nil : ws.currentMemberID,
            asOf: store.now
        )
    }

    var body: some View {
        let report = report
        VStack(alignment: .leading, spacing: 0) {
            if options.span == .custom {
                HStack(spacing: 16) {
                    DateField(title: "From", date: $options.customFrom)
                    DateField(title: "To", date: $options.customTo)
                }
                .fixedSize()
                .padding(.horizontal, 26)
                .padding(.bottom, 14)
            }
            if let report, !report.entries.isEmpty {
                summary(report)
                Group {
                    switch tab {
                    case .projects: ShareTable(name: "reportProjects", heading: "Project", lines: report.byProject(asOf: store.now))
                    case .people: ShareTable(name: "reportPeople", heading: "Person", lines: report.byPerson(asOf: store.now))
                    case .entries: entries(report)
                    }
                }
                .id([DateFormatting.ymd(dates.from), DateFormatting.ymd(dates.to), options.clientID])
            } else {
                EmptyMessage("No time in this range", message: "Try a longer range or a different client.") {
                    if options.span != .thisMonth || !options.clientID.isEmpty {
                        Button("Show This Month") {
                            options.span = .thisMonth
                            options.clientID = ""
                        }
                        .tallyButtons()
                    }
                }
            }
        }
        .navigationTitle("Reports")
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("View", selection: Binding { tab } set: { options.tab = $0 }) {
                    Text("Projects").tag(Tab.projects)
                    if showsPeople {
                        Text("People").tag(Tab.people)
                    }
                    Text("Entries").tag(Tab.entries)
                }
                .pickerStyle(.segmented)
            }
            ToolbarItem {
                Picker("Range", selection: $options.span) {
                    ForEach(Span.allCases) { Text($0.title).tag($0) }
                }
            }
            ToolbarItem {
                Picker("Client", selection: $options.clientID) {
                    Text("All Clients").tag("")
                    ForEach(store.clients) { Text($0.name).tag($0.id) }
                }
            }
            ToolbarItem {
                Button("Export", systemImage: "square.and.arrow.up") {
                    if let report {
                        export(report)
                    }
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
        .padding(.horizontal, 26)
        .padding(.top, 6)
        .padding(.bottom, 20)
    }

    private func stat(_ title: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.tallySecondary)
            Text(value)
                .font(.system(size: 18, weight: .semibold).monospacedDigit())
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
        DataTable("reportEntries", items: report.entries, selection: $selectedEntry, columns: [
            DataColumn("date", "Date", width: 72, sortedBy: \.entry.entryDate) {
                Text(DateFormatting.short($0.entry.entryDate)).foregroundStyle(Color.tallySecondary)
            },
            DataColumn("project", "Project", sortedBy: \.projectName) { detail in
                HStack(spacing: 7) {
                    Text(detail.projectName).fontWeight(.semibold)
                    Text(detail.clientName).foregroundStyle(Color.tallySecondary)
                }
            },
            DataColumn("task", "Task", width: 120, sortedBy: \.taskName) { Text($0.taskName) },
            DataColumn("person", "Person", width: 130, sortedBy: \.memberName) { Text($0.memberName) },
            DataColumn("hours", "Hours", width: 68, alignment: .trailing, sortedBy: { $0.totalMinutes(asOf: store.now) }) {
                Text(TimeMath.formatHM(minutes: $0.totalMinutes(asOf: store.now))).fontWeight(.medium).monospacedDigit()
            },
        ])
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

private struct ShareTable: View {
    @Environment(AppStore.self) private var store
    let name: String
    let heading: LocalizedStringKey
    let lines: [ReportLine]
    @State private var selection: ReportLine.ID?

    var body: some View {
        let total = max(1, lines.reduce(0) { $0 + $1.minutes })
        DataTable(name, items: lines, selection: $selection, rows: .tall, columns: [
            DataColumn("title", heading, sortedBy: \.title) { line in
                HStack(spacing: 24) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(line.title).font(.system(size: 14, weight: .semibold))
                        if !line.subtitle.isEmpty {
                            Text(line.subtitle).font(.system(size: 12)).foregroundStyle(Color.tallySecondary)
                        }
                    }
                    .frame(width: 180, alignment: .leading)
                    if lines.count > 1 {
                        ShareBar(fraction: Double(line.minutes) / Double(total))
                    }
                    Spacer(minLength: 0)
                }
            },
            DataColumn("hours", "Hours", width: 76, alignment: .trailing, sortedBy: \.minutes) {
                Text(TimeMath.formatHM(minutes: $0.minutes)).fontWeight(.medium).monospacedDigit()
            },
        ] + (store.isAdmin ? [
            DataColumn("amount", "Amount", width: 110, alignment: .trailing, sortedBy: \.amountCents) { line in
                Text(line.isBillable ? DateFormatting.formatCurrency(cents: line.amountCents, currency: store.currency) : String(localized: "Not billable"))
                    .monospacedDigit()
                    .foregroundStyle(line.isBillable ? Color.tallyText : .tallySecondary)
            },
        ] : []))
    }
}

/// How much of the whole something is.
private struct ShareBar: View {
    let fraction: Double

    var body: some View {
        Capsule()
            .fill(Color.tallyFill)
            .overlay(alignment: .leading) {
                GeometryReader { space in
                    Capsule()
                        .fill(Color.tallyTertiary)
                        .frame(width: max(6, space.size.width * fraction))
                }
            }
            .frame(maxWidth: 320)
            .frame(height: 6)
            .accessibilityHidden(true)
    }
}
