import Foundation
import Testing
@testable import TallyCore

private let denver: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/Denver")!
    return calendar
}()

private func at(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
    denver.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
}

@Test func timersCountTowardTodayOrYesterdayOnly() {
    let justAfterMidnight = at(12, 9, 0, 5)
    #expect(TimerDay(at(12, 10, 0), now: justAfterMidnight, calendar: denver) == .future)
    #expect(TimerDay(at(12, 9, 23, 59), now: justAfterMidnight, calendar: denver) == .today)
    #expect(TimerDay(at(12, 8, 0), now: justAfterMidnight, calendar: denver) == .yesterday)
    #expect(TimerDay(at(12, 7, 23, 59), now: justAfterMidnight, calendar: denver) == .past)
}

@Test func theDayTheClocksChangeIsStillYesterday() {
    #expect(TimerDay(at(3, 8, 0), now: at(3, 9, 0, 30), calendar: denver) == .yesterday)
    #expect(TimerDay(at(11, 1, 0), now: at(11, 2, 0, 30), calendar: denver) == .yesterday)
}
