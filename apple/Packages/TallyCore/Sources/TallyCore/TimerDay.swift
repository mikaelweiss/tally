import Foundation

/// How a day relates to a timer. A timer always starts now, so its time can only count toward today or yesterday.
public enum TimerDay: Sendable, Equatable {
    case future, today, yesterday, past

    public init(_ day: Date, now: Date = Date(), calendar: Calendar = .current) {
        let daysAgo = calendar.dateComponents([.day], from: calendar.startOfDay(for: day), to: calendar.startOfDay(for: now)).day ?? 0
        self = switch daysAgo {
        case ..<0: .future
        case 0: .today
        case 1: .yesterday
        default: .past
        }
    }

    public var canHoldTimer: Bool {
        self == .today || self == .yesterday
    }
}
