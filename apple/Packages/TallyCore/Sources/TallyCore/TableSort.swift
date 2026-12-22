import Foundation

/// How a table is sorted. The last column clicked sorts first, and the one before it breaks ties.
public struct TableSort: Equatable, Sendable {
    public struct Key: Equatable, Sendable {
        public let column: String
        public let isAscending: Bool
    }

    public private(set) var keys: [Key] = []

    public init() {}

    /// Sorts up, then down, then goes back to the usual order.
    public mutating func click(_ column: String) {
        guard let first = keys.first, first.column == column else {
            keys = [Key(column: column, isAscending: true)] + keys.prefix(1)
            return
        }
        keys = first.isAscending ? [Key(column: column, isAscending: false)] + keys.dropFirst() : []
    }

    public func direction(of column: String) -> Bool? {
        keys.first { $0.column == column }?.isAscending
    }

    /// Rows that tie on every column keep their usual order.
    public func sorted<Row>(_ rows: [Row], by compare: (String, Row, Row) -> ComparisonResult) -> [Row] {
        guard !keys.isEmpty else { return rows }
        return rows.enumerated().sorted { a, b in
            for key in keys {
                let result = compare(key.column, a.element, b.element)
                if result != .orderedSame {
                    return (result == .orderedAscending) == key.isAscending
                }
            }
            return a.offset < b.offset
        }.map(\.element)
    }
}

extension TableSort: RawRepresentable {
    public init?(rawValue: String) {
        keys = rawValue.split(separator: ",").compactMap { part in
            let parts = part.split(separator: ":")
            return parts.count == 2 ? Key(column: String(parts[0]), isAscending: parts[1] == "up") : nil
        }
    }

    public var rawValue: String {
        keys.map { "\($0.column):\($0.isAscending ? "up" : "down")" }.joined(separator: ",")
    }
}
