import Foundation
@testable import TallyCore
import Testing

private struct Row { let name: String; let day: Int }

private let rows = [Row(name: "b", day: 2), Row(name: "a", day: 1), Row(name: "b", day: 1), Row(name: "a", day: 2)]

private func order(_ sort: TableSort) -> [String] {
    sort.sorted(rows) { column, a, b in
        column == "name" ? a.name.compare(b.name) : (a.day as NSNumber).compare(b.day as NSNumber)
    }.map { "\($0.name)\($0.day)" }
}

@Test func theLastColumnClickedSortsFirstAndTheOneBeforeBreaksTies() {
    var sort = TableSort()
    sort.click("day")
    #expect(order(sort) == ["a1", "b1", "b2", "a2"])
    sort.click("name")
    #expect(order(sort) == ["a1", "a2", "b1", "b2"])
    sort.click("name")
    #expect(order(sort) == ["b1", "b2", "a1", "a2"])
    #expect(TableSort(rawValue: sort.rawValue) == sort)
}

@Test func aThirdClickGoesBackToTheUsualOrder() {
    var sort = TableSort()
    for _ in 0 ..< 3 {
        sort.click("name")
    }
    #expect(order(sort) == ["b2", "a1", "b1", "a2"])
}
