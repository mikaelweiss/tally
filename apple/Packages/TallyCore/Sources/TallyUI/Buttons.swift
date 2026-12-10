import SwiftUI

/// Text for a button filled with `tallyButton`. The system drops that fill when the button is disabled or its window is in the background.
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
            .foregroundStyle(isEnabled && appearsActive ? Color.tallyOnButton : .tallySecondary)
    }
}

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
        .buttonStyle(.borderedProminent)
        .tint(.tallyButton)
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

extension EmptyMessage where Actions == EmptyView {
    public init(_ title: LocalizedStringKey, message: LocalizedStringKey) {
        self.init(title, message: message) { EmptyView() }
    }
}
