import AppKit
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
    /// What was last saved, until `value` catches up.
    @State private var sent: String?
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(title, text: $draft, prompt: prompt.map { Text($0) })
            .focused($isFocused)
            .onSubmit(save)
            .onChange(of: isFocused) { _, focused in
                if !focused { save() }
            }
            .onChange(of: value, initial: true) { _, new in
                sent = nil
                if !isFocused { draft = new }
            }
            .onDisappear(perform: save)
    }

    private func save() {
        let text = draft.trimmingCharacters(in: .whitespaces)
        draft = text
        guard text != value, text != sent else { return }
        sent = text
        onSave(text)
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

    func confirmArchive(_ name: String, isPresented: Binding<Bool>, perform: @escaping () -> Void) -> some View {
        confirmationDialog("Archive \(name)?", isPresented: isPresented) {
            Button("Archive", action: perform)
        } message: {
            Text("You won’t be able to track time to it. Time you already tracked stays, and you can restore it from Archived.")
        }
    }

    func confirmDelete(_ entry: Binding<TimeEntryDetail?>, perform: @escaping (TimeEntryDetail) -> Void) -> some View {
        confirmationDialog("Delete this entry?", isPresented: Binding { entry.wrappedValue != nil } set: { if !$0 { entry.wrappedValue = nil } }, presenting: entry.wrappedValue) { detail in
            Button("Delete", role: .destructive) { perform(detail) }
        } message: { detail in
            Text("\(TimeMath.formatHM(minutes: detail.totalMinutes())) on \(detail.projectName) will be deleted. You can’t undo this.")
        }
    }

    /// Fades out rows as they scroll under the bar below a list.
    func fadeBottom(_ height: CGFloat = 36) -> some View {
        contentMargins(.bottom, height * 0.6, for: .scrollContent)
            .overlay(alignment: .bottom) {
                LinearGradient(colors: [.tallyBackground.opacity(0), .tallyBackground], startPoint: .top, endPoint: .bottom)
                    .frame(height: height)
                    .allowsHitTesting(false)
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
                        .quietSelection(item.id == selection, otherwise: index.isMultiple(of: 2) ? .tallyRow : .clear)
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .quietSelections()
            .rowHeight(36)
        }
    }
}

extension View {
    /// Marks the selected row in a neutral color. Use with `quietSelections` on the list.
    func quietSelection(_ isSelected: Bool, otherwise color: Color = .clear, radius: CGFloat = 8) -> some View {
        listRowBackground(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(isSelected ? Color.tallySelected : color)
                .padding(.horizontal, 10)
        )
    }

    /// Turns off the system's selection color in a list. It turns blue when the list has focus, which hides the colored stroke in the chalk icons.
    func quietSelections() -> some View {
        background(SystemHighlightRemover())
    }

    /// Sets how tall rows start out. Without this, macOS can leave a row added at the top of a list cut off.
    func rowHeight(_ height: CGFloat) -> some View {
        environment(\.defaultMinListRowHeight, height)
    }
}

private struct SystemHighlightRemover: NSViewRepresentable {
    final class Finder: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in self?.removeHighlight() }
        }

        /// The table is in a nearby branch of the view tree, so this looks through each parent until one contains it.
        private func removeHighlight() {
            var parent = superview
            while let current = parent {
                if let table = Self.table(in: current) {
                    table.selectionHighlightStyle = .none
                    return
                }
                parent = current.superview
            }
        }

        private static func table(in view: NSView) -> NSTableView? {
            if let table = view as? NSTableView { return table }
            return view.subviews.lazy.compactMap(table).first
        }
    }

    func makeNSView(context: Context) -> Finder { Finder() }
    func updateNSView(_ view: Finder, context: Context) {}
}

/// Two or more choices that fill the width, in the neutral colors the toolbar uses.
struct ChoiceBar<Value: Hashable>: View {
    let title: LocalizedStringKey
    @Binding var selection: Value
    let choices: [(value: Value, label: LocalizedStringKey)]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(choices, id: \.value) { choice in
                let isSelected = choice.value == selection
                Button { selection = choice.value } label: {
                    Text(choice.label)
                        .fontWeight(isSelected ? .semibold : .regular)
                        .foregroundStyle(isSelected ? Color.tallyText : .tallySecondary)
                        .frame(maxWidth: .infinity, minHeight: 28)
                        .background(isSelected ? Color.tallyChoice : .clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Color.tallyFill, in: Capsule())
        .accessibilityRepresentation {
            Picker(title, selection: $selection) {
                ForEach(choices, id: \.value) { Text($0.label).tag($0.value) }
            }
            .pickerStyle(.segmented)
        }
    }
}
