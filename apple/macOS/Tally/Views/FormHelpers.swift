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

/// A field that takes only numbers. It updates as someone types and formats itself when they move on.
struct NumberField: View {
    enum Kind {
        case percent
        case money(currency: String)

        func parse(_ text: String) -> Int64? {
            switch self {
            case .percent: Percent.bps(text)
            case .money: Money.cents(text)
            }
        }

        func format(_ value: Int64) -> String {
            switch self {
            case .percent: Percent.format(bps: value)
            case .money(let currency): DateFormatting.formatCurrency(cents: value, currency: currency)
            }
        }
    }

    let title: String
    let kind: Kind
    @Binding var value: Int64?
    /// What an empty field shows. Zero, unless empty means something else.
    var prompt: String?
    var onCommit: () -> Void = {}

    @State private var draft = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(title, text: $draft, prompt: Text(verbatim: prompt ?? kind.format(0)))
            .monospacedDigit()
            .focused($isFocused)
            .onSubmit(commit)
            .onChange(of: draft) { old, new in
                let symbols = kind.format(0).filter { !$0.isNumber } + ",."
                let clean = new.filter { $0.isNumber || symbols.contains($0) }
                if clean != new {
                    draft = clean
                } else if kind.parse(new) == nil, new.contains(where: \.isNumber) {
                    draft = old
                } else if isFocused {
                    value = kind.parse(new)
                }
            }
            .onChange(of: isFocused) { _, focused in
                if !focused { commit() }
            }
            .onChange(of: value, initial: true) { _, new in
                if !isFocused { draft = new.map(kind.format) ?? "" }
            }
    }

    private func commit() {
        draft = value.map(kind.format) ?? ""
        onCommit()
    }
}

/// An amount that saves when someone presses Return or moves on.
struct SavingMoneyField: View {
    let title: String
    let cents: Int64
    let currency: String
    var prompt: String?
    let onSave: (Int64) -> Void

    @State private var value: Int64?
    /// What was last saved, until `cents` catches up.
    @State private var sent: Int64?

    private var shown: Int64? { prompt != nil && cents == 0 ? nil : cents }

    var body: some View {
        NumberField(title: title, kind: .money(currency: currency), value: $value, prompt: prompt, onCommit: save)
            .onChange(of: cents, initial: true) {
                sent = nil
                value = shown
            }
            .onDisappear(perform: save)
    }

    private func save() {
        guard let new = value ?? (prompt == nil ? nil : 0) else {
            value = shown
            return
        }
        guard new != cents, new != sent else { return }
        sent = new
        onSave(new)
    }
}

/// A date someone can type or pick from a calendar.
struct DateField: View {
    let title: LocalizedStringKey
    @Binding var date: Date
    var latest = Date.distantFuture
    @State private var isPicking = false

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 6) {
                TypedField(title: title, value: $date, width: 78) {
                    $0.formatted(.dateTime.year().month(.defaultDigits).day())
                } parse: { text in
                    TypedDate.day(text, near: date).map { min($0, latest) }
                }
                Button { isPicking = true } label: {
                    Image(systemName: "calendar")
                        .foregroundStyle(Color.tallySecondary)
                        .frame(width: 20, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Show Calendar")
                .accessibilityLabel("Show Calendar")
                .popover(isPresented: $isPicking, arrowEdge: .bottom) {
                    MonthCalendar(date: date, latest: latest) {
                        date = $0
                        isPicking = false
                    }
                }
            }
            .padding(.leading, 10)
            .padding(.trailing, 6)
            .background(Color.tallyFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }
}

/// A time of day someone can type, such as `9:30` or `2 pm`.
struct TimeField: View {
    let title: LocalizedStringKey
    @Binding var time: Date

    var body: some View {
        TypedField(title: title, value: $time, width: 62) {
            $0.formatted(date: .omitted, time: .shortened)
        } parse: { text in
            TypedDate.time(text, on: time)
        }
        .padding(.horizontal, 8)
        .background(Color.tallyFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// Reads what someone typed when they move on, and goes back to the last good value if it makes no sense.
private struct TypedField: View {
    let title: LocalizedStringKey
    @Binding var value: Date
    let width: CGFloat
    let format: (Date) -> String
    let parse: (String) -> Date?

    @State private var draft = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(title, text: $draft)
            .labelsHidden()
            .textFieldStyle(.plain)
            .multilineTextAlignment(.center)
            .monospacedDigit()
            .lineLimit(1)
            .focused($isFocused)
            .frame(width: width, height: 26)
            .onSubmit(commit)
            .onChange(of: isFocused) { _, focused in
                if !focused { commit() }
            }
            .onChange(of: value, initial: true) { draft = format(value) }
            .onDisappear(perform: commit)
    }

    private func commit() {
        if draft != format(value), let new = parse(draft) { value = new }
        draft = format(value)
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
}

/// A group of roomy rows in a grouped form.
struct FormSection<Rows: View, Accessory: View>: View {
    private let title: String?
    private let note: LocalizedStringKey?
    private let rows: Rows
    private let accessory: Accessory

    init(_ title: String? = nil, note: LocalizedStringKey? = nil, @ViewBuilder rows: () -> Rows, @ViewBuilder accessory: () -> Accessory = { EmptyView() }) {
        self.title = title
        self.note = note
        self.rows = rows()
        self.accessory = accessory()
    }

    /// An empty header or footer still takes up space, so a section without one leaves it out.
    var body: some View {
        switch (title, note) {
        case (nil, nil): Section { roomyRows }
        case (let title?, nil): Section { roomyRows } header: { header(title) }
        case (nil, let note?): Section { roomyRows } footer: { footer(note) }
        case (let title?, let note?): Section { roomyRows } header: { header(title) } footer: { footer(note) }
        }
    }

    private var roomyRows: some View {
        ForEach(subviews: rows) { row in
            row.padding(.horizontal, 6).frame(minHeight: 26)
        }
    }

    private func header(_ title: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            accessory
        }
        .padding(.horizontal, 6)
    }

    private func footer(_ note: LocalizedStringKey) -> some View {
        Text(note)
            .foregroundStyle(Color.tallySecondary)
            .padding(.horizontal, 6)
    }
}

extension View {
    func tallyForm() -> some View {
        formStyle(.grouped).scrollContentBackground(.hidden)
    }
}

/// A titled group in a plain list.
struct ListSection<Rows: View>: View {
    private let title: LocalizedStringKey
    private let rows: Rows

    init(_ title: LocalizedStringKey, @ViewBuilder rows: () -> Rows) {
        self.title = title
        self.rows = rows()
    }

    var body: some View {
        Section {
            rows
        } header: {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.tallySecondary)
                .padding(.leading, 10)
                .frame(height: 32)
        }
        .listSectionSeparator(.hidden)
    }
}

/// Choices with room for a description. The whole row is clickable.
struct ChoiceRow<Label: View>: View {
    let isSelected: Bool
    let action: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                label.frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: isSelected ? "circle.inset.filled" : "circle")
                    .font(.system(size: 16))
                    .foregroundStyle(isSelected ? Color.tallyButton : .tallyTertiary)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, minHeight: 26)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
            .padding(.horizontal, -16)
            .padding(.vertical, -10)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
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
                    // A scroll bar beside the rows would push them out of line with their column titles.
                    table.enclosingScrollView?.scrollerStyle = .overlay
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
