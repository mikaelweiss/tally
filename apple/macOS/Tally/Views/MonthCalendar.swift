import SwiftUI
import TallyCore
import TallyUI

/// One month to pick a day from.
struct MonthCalendar: View {
    @Environment(AppStore.self) private var store
    let date: Date
    let latest: Date
    let onPick: (Date) -> Void
    @State private var month: Date

    init(date: Date, latest: Date, onPick: @escaping (Date) -> Void) {
        self.date = date
        self.latest = latest
        self.onPick = onPick
        _month = State(initialValue: Calendar.current.dateInterval(of: .month, for: date)?.start ?? date)
    }

    private var calendar: Calendar {
        var calendar = Calendar.current
        calendar.firstWeekday = (store.currentWorkspace?.weekStartDay ?? 1) + 1
        return calendar
    }

    /// The days of the month, with empty places before the first so each lands under its weekday.
    private var days: [Date?] {
        let count = calendar.range(of: .day, in: .month, for: month)?.count ?? 0
        let blanks = (calendar.component(.weekday, from: month) - calendar.firstWeekday + 7) % 7
        return Array(repeating: nil, count: blanks) + (0 ..< count).map { calendar.date(byAdding: .day, value: $0, to: month) }
    }

    private var weekdays: [String] {
        let names = calendar.veryShortStandaloneWeekdaySymbols
        return (0 ..< 7).map { names[($0 + calendar.firstWeekday - 1) % 7] }
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 2) {
                Text(month.formatted(.dateTime.month(.wide).year()))
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.leading, 8)
                Spacer()
                step("Previous Month", symbol: "chevron.left", by: -1)
                step("Next Month", symbol: "chevron.right", by: 1)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 0), count: 7), spacing: 2) {
                ForEach(Array(weekdays.enumerated()), id: \.offset) { _, name in
                    Text(name)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color.tallyTertiary)
                        .frame(height: 18)
                        .accessibilityHidden(true)
                }
                ForEach(Array(days.enumerated()), id: \.offset) { _, day in
                    if let day {
                        cell(day)
                    } else {
                        Color.clear.frame(height: 30)
                    }
                }
            }
        }
        .padding(12)
        .frame(width: 234, height: 270, alignment: .top)
        .foregroundStyle(Color.tallyText)
        .background(Color.tallyRaised.ignoresSafeArea())
    }

    private func cell(_ day: Date) -> some View {
        let isSelected = calendar.isDate(day, inSameDayAs: date)
        let isToday = calendar.isDateInToday(day)
        let isAvailable = day <= latest
        return Button { onPick(day) } label: {
            Text(day.formatted(.dateTime.day()))
                .font(.system(size: 12, weight: isSelected || isToday ? .semibold : .regular).monospacedDigit())
                .foregroundStyle(isSelected ? Color.tallyOnButton : isToday ? .tallyAccent : isAvailable ? .tallyText : .tallyTertiary.opacity(0.5))
                .frame(width: 30, height: 30)
                .background(isSelected ? Color.tallyButton : .clear, in: Circle())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isAvailable)
        .accessibilityLabel(day.formatted(date: .long, time: .omitted))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func step(_ title: LocalizedStringKey, symbol: String, by months: Int) -> some View {
        Button { month = calendar.date(byAdding: .month, value: months, to: month) ?? month } label: {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.tallySecondary)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
    }
}
