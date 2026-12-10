import Testing
@testable import TallyUI

@Test func hourMarksGroupByFiveAndDrawTheHourInProgress() {
    #expect(MarkGroup.groups(minutes: 0).isEmpty)
    #expect(MarkGroup.groups(minutes: 60) == [MarkGroup(count: 1, lastFraction: 1)])
    #expect(MarkGroup.groups(minutes: 61) == [MarkGroup(count: 2, lastFraction: 1.0 / 60)])
    #expect(MarkGroup.groups(minutes: 270) == [MarkGroup(count: 5, lastFraction: 0.5)])
    #expect(MarkGroup.groups(minutes: 300) == [MarkGroup(count: 5, lastFraction: 1)])
    #expect(MarkGroup.groups(minutes: 450) == [MarkGroup(count: 5, lastFraction: 1), MarkGroup(count: 3, lastFraction: 0.5)])
}
