import SwiftUI
import TallyCore

/// Asks where a timer's time should go when the day someone is looking at isn't today.
public struct TimerQuestion {
    public struct Choice: Identifiable {
        public let title: String
        public let action: () -> Void
        public var id: String {
            title
        }
    }

    public let title: String
    public let message: String
    public let choices: [Choice]

    /// `nil` when the day is today and there's nothing to ask.
    public init?(_ day: Date, start: @escaping (Date) -> Void, addTime: (() -> Void)? = nil) {
        let name = day.formatted(.dateTime.weekday(.wide).month(.wide).day())
        let today = Choice(title: String(localized: "Start Today")) { start(Date()) }
        let instead = addTime.map { [Choice(title: String(localized: "Add Time Instead"), action: $0)] } ?? []
        switch TimerDay(day) {
        case .today:
            return nil
        case .yesterday:
            title = String(localized: "Start this timer yesterday or today?")
            message = String(localized: "You’re on \(name). The timer starts now, and its time counts toward the day you choose.")
            choices = [Choice(title: String(localized: "Start Yesterday")) { start(day) }, today]
        case .future:
            title = String(localized: "\(name) isn’t here yet")
            message = addTime == nil
                ? String(localized: "A timer can’t start on a future day. You can start it today.")
                : String(localized: "A timer can’t start on a future day. You can start it today, or add time to that day.")
            choices = [today] + instead
        case .past:
            title = String(localized: "\(name) is too far back for a timer")
            message = addTime == nil
                ? String(localized: "A timer starts now, so its time can only count toward today or yesterday.")
                : String(localized: "A timer starts now, so its time can only count toward today or yesterday. You can add time to that day.")
            choices = [today] + instead
        }
    }
}

public extension View {
    func asks(_ question: Binding<TimerQuestion?>) -> some View {
        alert(
            question.wrappedValue?.title ?? "",
            isPresented: Binding { question.wrappedValue != nil } set: {
                if !$0 {
                    question.wrappedValue = nil
                }
            },
            presenting: question.wrappedValue
        ) { asked in
            ForEach(asked.choices) { Button($0.title, action: $0.action) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text($0.message)
        }
    }
}
