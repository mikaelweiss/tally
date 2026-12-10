import SwiftUI
import TallyCore
import TallyUI

/// A text field that saves when someone presses Return or moves on, not on every keystroke.
struct SavingField: View {
    let title: String
    let value: String
    var prompt: String?
    let onSave: (String) -> Void

    @State private var draft = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(title, text: $draft, prompt: prompt.map { Text($0) })
            .focused($isFocused)
            .onSubmit(save)
            .onChange(of: isFocused) { _, focused in
                if !focused { save() }
            }
            .onChange(of: value, initial: true) { _, new in
                if !isFocused { draft = new }
            }
            .onDisappear(perform: save)
    }

    private func save() {
        let text = draft.trimmingCharacters(in: .whitespaces)
        if text != value { onSave(text) }
        draft = text
    }
}

struct SavingMoneyField: View {
    let title: String
    let cents: Int64
    let currency: String
    let onSave: (Int64) -> Void

    var body: some View {
        SavingField(title: title, value: DateFormatting.formatCurrency(cents: cents, currency: currency)) { text in
            if let new = Money.cents(text), new != cents { onSave(new) }
        }
        .monospacedDigit()
    }
}

/// Runs workspace changes one at a time and shows what went wrong.
@MainActor
@Observable
final class ChangeRunner {
    var errorMessage: String?
    private(set) var isWorking = false
    private var last: Task<Void, Never>?

    func run(_ store: AppStore, _ operation: @escaping (WorkspaceCatalog) async throws -> Void, then: @escaping () -> Void = {}) {
        let previous = last
        isWorking = true
        last = Task {
            await previous?.value
            do {
                try await store.change(operation)
                then()
            } catch {
                errorMessage = error.localizedDescription
                store.refreshCurrentWorkspaceData()
            }
            isWorking = false
        }
    }
}

extension View {
    func changeErrors(_ runner: ChangeRunner) -> some View {
        alert("Couldn’t Save", isPresented: Binding { runner.errorMessage != nil } set: { if !$0 { runner.errorMessage = nil } }) {
            Button("OK") {}
        } message: {
            Text(runner.errorMessage ?? "")
        }
    }

    func tallyForm() -> some View {
        formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(Color.tallyBackground)
    }
}

enum Currencies {
    static let common = ["USD", "EUR", "GBP", "CAD", "AUD", "NZD", "CHF", "SEK", "NOK", "DKK", "JPY", "INR", "MXN", "BRL", "ZAR"]

    static func name(_ code: String) -> String {
        Locale.current.localizedString(forCurrencyCode: code) ?? code
    }
}

struct CurrencyPicker: View {
    @Binding var selection: String

    var body: some View {
        Picker("Currency", selection: $selection) {
            ForEach(Currencies.common.contains(selection) ? Currencies.common : [selection] + Currencies.common, id: \.self) {
                Text(Currencies.name($0)).tag($0)
            }
        }
    }
}

extension DateFormatting {
    /// `Dec 9` from `2026-12-09`.
    static func short(_ ymd: String) -> String {
        parseYMD(ymd)?.formatted(.dateTime.month(.abbreviated).day()) ?? ymd
    }

    /// `December 9, 2026` from `2026-12-09`.
    static func long(_ ymd: String) -> String {
        parseYMD(ymd)?.formatted(.dateTime.month(.wide).day().year()) ?? ymd
    }
}

/// One-line rows on soft rounded stripes, under column headings.
struct StripedList<Item: Identifiable, Heading: View, Row: View>: View {
    let items: [Item]
    @Binding var selection: Item.ID?
    @ViewBuilder let heading: Heading
    @ViewBuilder let row: (Item) -> Row

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) { heading }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.tallySecondary)
                .padding(.horizontal, 16)
                .frame(height: 30)
            List(selection: $selection) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    HStack(spacing: 12) { row(item) }
                        .lineLimit(1)
                        .frame(minHeight: 28)
                        .listRowSeparator(.hidden)
                        .listRowBackground(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(index.isMultiple(of: 2) ? Color.tallyRow : .clear)
                                .padding(.horizontal, 10)
                        )
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
        }
    }
}
