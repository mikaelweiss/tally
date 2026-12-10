import Foundation
import Testing
@testable import TallyCore

private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.locale = Locale(identifier: "en_US")
    calendar.timeZone = TimeZone(identifier: "America/Denver")!
    return calendar
}()

private func moment(_ hour: Int) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: hour, minute: 15))!
}

@Test(arguments: ["11/5/2026", "11/5/26", "11/5", "Nov 5", "Nov 5, 2026", "November 5, 2026", " 11/05/2026 "])
func datesReadWhatPeopleType(text: String) {
    let date = TypedDate.day(text, near: moment(9), calendar: calendar)
    #expect(date.map { DateFormatting.ymd($0, calendar: calendar) } == "2026-11-05")
}

@Test(arguments: ["", "soon", "13/45/2026", "2/30", "2/30/2026", "11"])
func datesRefuseAnythingElse(text: String) {
    #expect(TypedDate.day(text, near: moment(9), calendar: calendar) == nil)
}

@Test(arguments: [
    ("9", 8, 9, 0), ("9", 14, 21, 0), ("9:30", 8, 9, 30), ("930", 8, 9, 30), ("9:30 pm", 8, 21, 30), ("9:30 AM", 14, 9, 30),
    ("12 am", 14, 0, 0), ("12 pm", 8, 12, 0), ("12:15", 14, 12, 15), ("21:30", 8, 21, 30), ("0:05", 14, 0, 5),
])
func timesReadWhatPeopleType(text: String, near: Int, hour: Int, minute: Int) throws {
    let time = try #require(TypedDate.time(text, on: moment(near), calendar: calendar))
    #expect(calendar.dateComponents([.day, .hour, .minute], from: time) == DateComponents(day: 9, hour: hour, minute: minute))
}

@Test(arguments: ["", "noon", "25", "9:75", "9:3", "1:2:3", "15 pm"])
func timesRefuseAnythingElse(text: String) {
    #expect(TypedDate.time(text, on: moment(9), calendar: calendar) == nil)
}
