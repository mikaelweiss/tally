import SwiftUI

/// Starts or stops a timer. The symbol keeps the same proportion to its circle at every size.
public struct TimerButton: View {
    private let isRunning: Bool
    private let size: CGFloat
    private let action: () -> Void

    public init(isRunning: Bool, size: CGFloat = 28, action: @escaping () -> Void) {
        self.isRunning = isRunning
        self.size = size
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            TimerSymbol(isRunning: isRunning, size: size)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isRunning ? "Stop Timer" : "Start Timer")
        .help(isRunning ? "Stop Timer" : "Start Timer")
    }
}

/// Takes the place of the timer button on time that can't change.
public struct LockSymbol: View {
    private let size: CGFloat

    public init(size: CGFloat = 28) {
        self.size = size
    }

    public var body: some View {
        Image(systemName: "lock.fill")
            .font(.system(size: size * 0.46, weight: .medium))
            .foregroundStyle(Color.tallySecondary)
            .frame(width: size, height: size)
            .accessibilityLabel("Locked")
    }
}

public struct TimerSymbol: View {
    private let isRunning: Bool
    private let size: CGFloat

    public init(isRunning: Bool, size: CGFloat = 28) {
        self.isRunning = isRunning
        self.size = size
    }

    public var body: some View {
        Image(systemName: isRunning ? "stop.fill" : "play.fill")
            .font(.system(size: size * 0.34, weight: isRunning ? .regular : .black))
            .foregroundStyle(isRunning ? Color.tallyOnAccent : Color.tallySecondary)
            .offset(x: isRunning ? 0 : size * 0.025)
            .frame(width: size, height: size)
            .background(isRunning ? Color.tallyAccent : Color.tallyFill, in: Circle())
            .contentShape(Circle())
    }
}
