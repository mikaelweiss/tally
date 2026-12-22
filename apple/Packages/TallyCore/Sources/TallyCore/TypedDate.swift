import Foundation

/// Reads dates and times the way people type them.
public enum TypedDate {
    /// Reads `12/9`, `12/9/26`, `Dec 9`, and whatever the Mac's own date format is. A date without a year is in the year of `reference`.
    public static func day(_ text: String, near reference: Date, calendar: Calendar = .current) -> Date? {
        let typed = text.trimmingCharacters(in: .whitespaces)
        if typed.wholeMatch(of: /\d{4}-\d{2}-\d{2}/) != nil {
            return DateFormatting.parseYMD(typed)
        }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = calendar.locale ?? .current
        func numbers(_ text: String) -> [Int] {
            text.split { !$0.isNumber }.compactMap { Int($0).map { $0 % 100 } }
        }
        for template in ["yMd", "yMMMd", "yMMMMd", "Md", "MMMd", "MMMMd"] {
            formatter.setLocalizedDateFormatFromTemplate(template)
            // February 30 comes back as March 2, so what it reads has to be what was typed.
            guard let date = formatter.date(from: typed), numbers(formatter.string(from: date)) == numbers(typed) else { continue }
            var parts = calendar.dateComponents([.year, .month, .day], from: date)
            if template.first != "y" {
                parts.year = calendar.component(.year, from: reference)
            } else if let year = parts.year, year < 100 {
                parts.year = year + 2000
            }
            guard let day = parts.day, (1970 ... 2999).contains(parts.year ?? 0),
                  let found = calendar.date(from: parts), calendar.component(.day, from: found) == day else { continue }
            return found
        }
        return nil
    }

    /// Reads `9`, `930`, `9:30`, `9:30 pm`, and `21:30`, on the same day as `reference`. Without am or pm, it stays in the half of the day `reference` is in.
    public static func time(_ text: String, on reference: Date, calendar: Calendar = .current) -> Date? {
        let typed = text.lowercased()
        let digits = typed.split { !$0.isNumber }.map(String.init)
        guard let first = digits.first, digits.count <= 2, typed.allSatisfy({ $0.isNumber || $0.isWhitespace || ":.apm".contains($0) }) else { return nil }
        var hour: Int, minute: Int
        if digits.count == 2 {
            guard digits[1].count == 2, let h = Int(first), let m = Int(digits[1]) else { return nil }
            (hour, minute) = (h, m)
        } else {
            guard first.count <= 4, let number = Int(first) else { return nil }
            (hour, minute) = first.count > 2 ? (number / 100, number % 100) : (number, 0)
        }
        guard hour < 24, minute < 60 else { return nil }
        let isAfternoon = typed.contains("p") || (!typed.contains("a") && calendar.component(.hour, from: reference) >= 12)
        let isTwelveHour = typed.contains("p") || typed.contains("a") || (1 ... 12).contains(hour) && first.first != "0"
        if typed.contains("p") || typed.contains("a"), !(1 ... 12).contains(hour) {
            return nil
        }
        if isTwelveHour {
            hour = hour % 12 + (isAfternoon ? 12 : 0)
        }
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: reference)
    }
}
