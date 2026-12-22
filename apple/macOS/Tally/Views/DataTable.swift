import SwiftUI
import TallyCore
import TallyUI

struct DataColumn<Item>: Identifiable {
    let id: String
    let title: LocalizedStringKey
    /// The column without a width takes whatever space is left.
    let width: CGFloat?
    let alignment: Alignment
    let compare: ((Item, Item) -> ComparisonResult)?
    let cell: (Item) -> AnyView

    init(_ id: String, _ title: LocalizedStringKey, width: CGFloat? = nil, alignment: Alignment = .leading, sortedBy key: @escaping (Item) -> String, @ViewBuilder cell: @escaping (Item) -> some View) {
        self.init(id: id, title: title, width: width, alignment: alignment, compare: { key($0).localizedStandardCompare(key($1)) }, cell: { AnyView(cell($0)) })
    }

    init(_ id: String, _ title: LocalizedStringKey, width: CGFloat? = nil, alignment: Alignment = .leading, sortedBy key: @escaping (Item) -> Int64, @ViewBuilder cell: @escaping (Item) -> some View) {
        self.init(id: id, title: title, width: width, alignment: alignment, compare: { a, b in
            key(a) == key(b) ? .orderedSame : key(a) < key(b) ? .orderedAscending : .orderedDescending
        }, cell: { AnyView(cell($0)) })
    }

    /// A column that can't be sorted or resized, such as one that holds a button.
    init(_ id: String, width: CGFloat?, @ViewBuilder cell: @escaping (Item) -> some View) {
        self.init(id: id, title: "", width: width, alignment: .center, compare: nil, cell: { AnyView(cell($0)) })
    }

    private init(id: String, title: LocalizedStringKey, width: CGFloat?, alignment: Alignment, compare: ((Item, Item) -> ComparisonResult)?, cell: @escaping (Item) -> AnyView) {
        self.id = id
        self.title = title
        self.width = width
        self.alignment = alignment
        self.compare = compare
        self.cell = cell
    }
}

/// The one table style. Columns sort and resize, and each table remembers how it was left.
struct DataTable<Item: Identifiable>: View {
    enum Rows {
        /// One line, on soft stripes.
        case short
        /// Two lines, with a thin line between.
        case tall

        var height: CGFloat {
            self == .short ? 40 : 64
        }
    }

    private let items: [Item]
    @Binding private var selection: Item.ID?
    private let rows: Rows
    private let highlight: (Item) -> Color?
    private let columns: [DataColumn<Item>]

    @AppStorage private var sort: TableSort
    @AppStorage private var savedWidths: String
    @State private var widths: [String: CGFloat] = [:]
    @State private var widthsBeforeDrag: [String: CGFloat]?
    /// The order rows were last put in. A running timer changes its hours, and that mustn't move its row.
    @State private var order: [Item.ID] = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ name: String, items: [Item], selection: Binding<Item.ID?>, rows: Rows = .short, highlight: @escaping (Item) -> Color? = { _ in nil }, columns: [DataColumn<Item>]) {
        self.items = items
        _selection = selection
        self.rows = rows
        self.highlight = highlight
        self.columns = columns
        _sort = AppStorage(wrappedValue: TableSort(), "table.\(name).sort")
        _savedWidths = AppStorage(wrappedValue: "", "table.\(name).widths")
    }

    private var sorted: [Item] {
        sort.sorted(items) { id, a, b in columns.first { $0.id == id }?.compare?(a, b) ?? .orderedSame }
    }

    private var shown: [Item] {
        let byID = Dictionary(items.map { ($0.id, $0) }) { first, _ in first }
        let kept = order.compactMap { byID[$0] }
        return kept.count == items.count ? kept : sorted
    }

    var body: some View {
        let shown = shown
        VStack(spacing: 0) {
            header
            List(selection: $selection) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, item in
                    HStack(spacing: 12) {
                        ForEach(columns) { column in
                            sized(column.cell(item), column)
                        }
                    }
                    .lineLimit(1)
                    .padding(.horizontal, 2)
                    .frame(height: rows.height - 1)
                    .contentShape(Rectangle())
                    .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
                    .listRowSeparator(rows == .short || highlight(item) != nil ? .hidden : .automatic)
                    .quietSelection(
                        item.id == selection,
                        otherwise: highlight(item) ?? (rows == .short && index.isMultiple(of: 2) ? .tallyRow : .clear),
                        radius: rows == .short ? 8 : 12
                    )
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .quietSelections()
            .rowHeight(rows.height)
            .contentMargins(.top, 0, for: .scrollContent)
            .fadeBottom()
        }
        .onAppear(perform: loadWidths)
        .onChange(of: sort, initial: true) { order = sorted.map(\.id) }
        .onChange(of: Set(items.map(\.id))) { order = sorted.map(\.id) }
    }

    private var header: some View {
        HStack(spacing: 12) {
            ForEach(Array(columns.enumerated()), id: \.element.id) { index, column in
                sized(title(column), column)
                    .overlay(alignment: .trailing) {
                        if index + 1 < columns.count, column.compare != nil, columns[index + 1].compare != nil {
                            divider(between: column, and: columns[index + 1])
                        }
                    }
            }
        }
        .padding(.horizontal, 26)
        .frame(height: 32)
    }

    @ViewBuilder
    private func title(_ column: DataColumn<Item>) -> some View {
        if column.compare == nil {
            Color.clear.frame(height: 1)
        } else {
            let isAscending = sort.direction(of: column.id)
            Button {
                withAnimation(reduceMotion ? nil : .default) {
                    sort.click(column.id)
                    order = sorted.map(\.id)
                }
            } label: {
                HStack(spacing: 4) {
                    Text(column.title).lineLimit(1)
                    Image(systemName: isAscending.map { $0 ? "chevron.up" : "chevron.down" } ?? "chevron.up.chevron.down")
                        .font(.system(size: 8.5, weight: .semibold))
                        .frame(width: 10)
                }
                .font(.system(size: 12, weight: isAscending == nil ? .medium : .semibold))
                .foregroundStyle(isAscending == nil ? Color.tallySecondary : .tallyText)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: column.alignment)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(column.title)
            .accessibilityValue(isAscending.map { $0 ? "Sorted up" : "Sorted down" } ?? "Not sorted")
            .accessibilityHint("Sorts the table")
        }
    }

    private func sized(_ view: some View, _ column: DataColumn<Item>) -> some View {
        let width = column.width.map { widths[column.id] ?? $0 }
        return view
            .frame(width: width, alignment: column.alignment)
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: column.alignment)
    }

    /// The edge between two columns. The one that fills the window has no width of its own to change.
    private func divider(between left: DataColumn<Item>, and right: DataColumn<Item>) -> some View {
        Rectangle()
            .fill(Color.tallySeparator)
            .frame(width: 1, height: 14)
            .opacity(widthsBeforeDrag == nil ? 0 : 1)
            .frame(width: 12, height: 32)
            .contentShape(Rectangle())
            .pointerStyle(.columnResize)
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { drag in
                        let start = widthsBeforeDrag ?? widths
                        widthsBeforeDrag = start
                        func current(_ column: DataColumn<Item>) -> CGFloat? {
                            column.width.map { start[column.id] ?? $0 }
                        }
                        let narrowest: CGFloat = 52
                        var move = drag.translation.width
                        if let width = current(left) {
                            move = max(move, narrowest - width)
                        }
                        if let width = current(right) {
                            move = min(move, width - narrowest)
                        }
                        if let width = current(left) {
                            widths[left.id] = width + move
                        }
                        if let width = current(right) {
                            widths[right.id] = width - move
                        }
                    }
                    .onEnded { _ in
                        widthsBeforeDrag = nil
                        savedWidths = widths.map { "\($0.key):\(Int($0.value))" }.sorted().joined(separator: ",")
                    }
            )
            .offset(x: 12)
            .accessibilityHidden(true)
    }

    private func loadWidths() {
        for part in savedWidths.split(separator: ",") {
            let parts = part.split(separator: ":")
            if parts.count == 2, let width = Double(parts[1]) {
                widths[String(parts[0])] = width
            }
        }
    }
}
