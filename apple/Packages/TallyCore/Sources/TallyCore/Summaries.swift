import Foundation

/// One row of a report, or one project's share of a week.
public struct ReportLine: Sendable, Equatable, Identifiable {
    public var id: String
    public var title: String
    public var subtitle: String
    public var minutes: Int64
    public var amountCents: Int64
    public var isBillable: Bool
}

public extension ReportSummary {
    func byProject(asOf now: Date = Date()) -> [ReportLine] {
        lines(asOf: now) { ($0.entry.projectID, $0.projectName, $0.clientName) }
    }

    func byPerson(asOf now: Date = Date()) -> [ReportLine] {
        lines(asOf: now) { ($0.entry.memberID, $0.memberName, "") }
    }

    private func lines(asOf now: Date, by key: (TimeEntryDetail) -> (id: String, title: String, subtitle: String)) -> [ReportLine] {
        var found: [String: ReportLine] = [:]
        for detail in entries {
            let k = key(detail)
            let minutes = detail.totalMinutes(asOf: now)
            var line = found[k.id] ?? ReportLine(id: k.id, title: k.title, subtitle: k.subtitle, minutes: 0, amountCents: 0, isBillable: false)
            line.minutes += minutes
            if detail.entry.billable {
                line.isBillable = true
                line.amountCents += TimeMath.computeLineAmountCents(minutes: minutes, hourlyRateCents: detail.entry.billableRateCents)
            }
            found[k.id] = line
        }
        return found.values.sorted { ($0.minutes, $1.title) > ($1.minutes, $0.title) }
    }
}

public struct WeekProject: Sendable, Equatable, Identifiable {
    public var id: String
    public var projectName: String
    public var clientName: String
    /// Minutes for each of the seven days.
    public var minutes: [Int64]
    public var total: Int64 {
        minutes.reduce(0, +)
    }
}

public extension WorkspaceRepository {
    func weekByProject(workspaceID: String, memberID: String, weekStart: Date, asOf now: Date = Date()) throws -> [WeekProject] {
        let calendar = Calendar.current
        let days = (0 ..< 7).compactMap { calendar.date(byAdding: .day, value: $0, to: weekStart) }.map { DateFormatting.ymd($0) }
        guard let first = days.first, let last = days.last else { return [] }
        var found: [String: WeekProject] = [:]
        for detail in try entries(workspaceID: workspaceID, fromDate: first, toDate: last, memberID: memberID) {
            guard let day = days.firstIndex(of: detail.entry.entryDate) else { continue }
            var row = found[detail.entry.projectID] ?? WeekProject(
                id: detail.entry.projectID, projectName: detail.projectName, clientName: detail.clientName, minutes: Array(repeating: 0, count: 7)
            )
            row.minutes[day] += detail.totalMinutes(asOf: now)
            found[detail.entry.projectID] = row
        }
        return found.values.sorted { $0.projectName.localizedCaseInsensitiveCompare($1.projectName) == .orderedAscending }
    }
}

/// Percentages kept as hundredths of a percent, so 8.5% is 850.
public enum Percent {
    /// Reads what people type for a percentage, such as `8.5` or `8.5%`.
    public static func bps(_ text: String) -> Int64? {
        let digits = text.filter { $0.isNumber || $0 == "." }
        guard !digits.isEmpty, let value = Double(digits), value <= 100 else { return nil }
        return Int64((value * 100).rounded())
    }

    public static func format(bps: Int64) -> String {
        "\((Double(bps) / 100).formatted(.number.precision(.fractionLength(0 ... 2)).locale(Locale(identifier: "en_US"))))%"
    }
}

public enum Money {
    /// Reads what people type for an amount, such as `$1,250.50`.
    public static func cents(_ text: String, locale: Locale = .current) -> Int64? {
        let separator = locale.decimalSeparator ?? "."
        let digits = text.filter { $0.isNumber || String($0) == separator }.replacingOccurrences(of: separator, with: ".")
        guard let value = Double(digits), value < 1_000_000_000 else { return nil }
        return Int64((value * 100).rounded())
    }
}
