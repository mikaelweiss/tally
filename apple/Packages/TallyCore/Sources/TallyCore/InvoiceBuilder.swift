import Foundation

public struct BillableEntryProjection: Sendable, Equatable {
    public var id: String
    public var entryDate: String
    public var projectID: String
    public var projectName: String
    public var taskID: String
    public var taskName: String
    public var memberID: String
    public var memberName: String
    public var notes: String
    public var durationMinutes: Int64
    public var billableRateCents: Int64

    public init(
        id: String,
        entryDate: String,
        projectID: String,
        projectName: String,
        taskID: String,
        taskName: String,
        memberID: String,
        memberName: String,
        notes: String = "",
        durationMinutes: Int64,
        billableRateCents: Int64
    ) {
        self.id = id
        self.entryDate = entryDate
        self.projectID = projectID
        self.projectName = projectName
        self.taskID = taskID
        self.taskName = taskName
        self.memberID = memberID
        self.memberName = memberName
        self.notes = notes
        self.durationMinutes = durationMinutes
        self.billableRateCents = billableRateCents
    }
}

public struct ComputedInvoiceLine: Sendable, Equatable {
    public var description: String
    public var quantityMinutes: Int64
    public var unitRateCents: Int64
    public var amountCents: Int64
}

public struct ComputedInvoiceTotals: Sendable, Equatable {
    public var lines: [ComputedInvoiceLine]
    public var subtotalCents: Int64
    public var discountCents: Int64
    public var taxCents: Int64
    public var totalCents: Int64
}

public enum InvoiceBuilder {
    public static func build(
        entries: [BillableEntryProjection],
        grouping: GroupingMode,
        rounding: RoundingMode,
        discountBps: Int64 = 0,
        taxBps: Int64 = 0,
        includeNotes: Bool = true
    ) -> ComputedInvoiceTotals {
        final class Bucket {
            let key: String
            let description: String
            let rateCents: Int64
            var totalMinutes: Int64 = 0
            var weightedCents: Int64 = 0
            var mixedRates = false
            var notes: [String] = []
            var seenNotes: Set<String> = []

            init(key: String, description: String, rateCents: Int64) {
                self.key = key
                self.description = description
                self.rateCents = rateCents
            }
        }

        var buckets: [String: Bucket] = [:]
        var order: [String] = []

        for e in entries {
            let mins = TimeMath.roundMinutes(e.durationMinutes, mode: rounding)
            guard mins > 0 else { continue }

            let key: String
            let desc: String
            switch grouping {
            case .project:
                key = "p:\(e.projectID):\(e.billableRateCents)"
                desc = e.projectName
            case .person:
                key = "m:\(e.memberID):\(e.billableRateCents)"
                desc = e.memberName
            case .detailed:
                key = "d:\(e.id)"
                desc = "\(e.projectName) — \(e.taskName) (\(e.entryDate))"
            case .total:
                key = "total"
                desc = "Professional Services"
            case .task:
                key = "t:\(e.projectID):\(e.taskID):\(e.billableRateCents)"
                desc = "\(e.taskName) — \(e.projectName)"
            }

            let bucket: Bucket
            if let existing = buckets[key] {
                bucket = existing
                if bucket.rateCents != e.billableRateCents {
                    bucket.mixedRates = true
                }
            } else {
                bucket = Bucket(key: key, description: desc, rateCents: e.billableRateCents)
                buckets[key] = bucket
                order.append(key)
            }

            bucket.totalMinutes += mins
            bucket.weightedCents += TimeMath.computeLineAmountCents(minutes: mins, hourlyRateCents: e.billableRateCents)
            let note = e.notes.trimmingCharacters(in: .whitespacesAndNewlines)
            if includeNotes && !note.isEmpty && bucket.seenNotes.insert(note).inserted {
                bucket.notes.append(note)
            }
        }

        if grouping != .detailed {
            order.sort()
        }

        var lines: [ComputedInvoiceLine] = []
        var subtotal: Int64 = 0
        for key in order {
            guard let b = buckets[key] else { continue }
            let desc = (includeNotes && !b.notes.isEmpty)
                ? b.description + "\n" + b.notes.joined(separator: "; ")
                : b.description
            let amount: Int64
            let unitRate: Int64
            if b.mixedRates {
                amount = b.weightedCents
                unitRate = Int64((Double(amount) * 60.0 / Double(b.totalMinutes)).rounded())
            } else {
                unitRate = b.rateCents
                amount = TimeMath.computeLineAmountCents(minutes: b.totalMinutes, hourlyRateCents: unitRate)
            }
            subtotal += amount
            lines.append(ComputedInvoiceLine(
                description: desc,
                quantityMinutes: b.totalMinutes,
                unitRateCents: unitRate,
                amountCents: amount
            ))
        }

        let discount = Int64((Double(subtotal) * Double(discountBps) / 10000.0).rounded())
        let taxable = max(0, subtotal - discount)
        let tax = Int64((Double(taxable) * Double(taxBps) / 10000.0).rounded())
        return ComputedInvoiceTotals(
            lines: lines,
            subtotalCents: subtotal,
            discountCents: discount,
            taxCents: tax,
            totalCents: taxable + tax
        )
    }
}
