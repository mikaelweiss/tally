import SwiftUI

/// Text for a button with `primaryButtonStyle`.
public struct PrimaryLabel: View {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.appearsActive) private var appearsActive
    private let title: LocalizedStringKey

    public init(_ title: LocalizedStringKey) {
        self.title = title
    }

    public var body: some View {
        Text(title)
            .fontWeight(.semibold)
            .foregroundStyle(!isEnabled ? Color.tallyText.opacity(0.7) : appearsActive ? .tallyOnButton : .tallyText)
    }
}

private struct PrimaryButtonStyle: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content
            .buttonStyle(.borderedProminent)
            .tint(isEnabled ? Color.tallyButton : .tallyDisabledButton)
    }
}

public extension View {
    /// Fills a button for the main action. The system only fades the fill of a disabled button, which would leave it bright in dark mode.
    func primaryButtonStyle() -> some View {
        modifier(PrimaryButtonStyle())
    }
}

#if os(macOS)
    public extension View {
        /// One shape and height for every button outside a toolbar. The system draws smaller sizes with square corners.
        func tallyButtons() -> some View {
            buttonBorderShape(.capsule).controlSize(.large)
        }
    }
#endif

/// The main action on a screen.
public struct PrimaryButton: View {
    private let title: LocalizedStringKey
    private let action: () -> Void

    public init(_ title: LocalizedStringKey, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            PrimaryLabel(title).padding(.horizontal, 4)
        }
        .primaryButtonStyle()
    }
}

/// What a screen says when it has nothing to show.
public struct EmptyMessage<Actions: View>: View {
    private let title: LocalizedStringKey
    private let message: LocalizedStringKey
    private let actions: Actions

    public init(_ title: LocalizedStringKey, message: LocalizedStringKey, @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.message = message
        self.actions = actions()
    }

    public var body: some View {
        VStack(spacing: 8) {
            TallyDrawing()
                .padding(.bottom, 8)
            Text(title)
                .font(.title3.bold())
                .foregroundStyle(Color.tallyText)
            Text(message)
                .foregroundStyle(Color.tallySecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
            actions
                .padding(.top, 10)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

public extension EmptyMessage where Actions == EmptyView {
    init(_ title: LocalizedStringKey, message: LocalizedStringKey) {
        self.init(title, message: message) { EmptyView() }
    }
}
