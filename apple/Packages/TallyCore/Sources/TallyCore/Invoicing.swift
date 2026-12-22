import Foundation
import GRDB

public struct InvoiceOptions: Sendable, Equatable {
    public var clientID: String
    public var fromDate: String
    public var toDate: String
    public var issueDate: String
    public var dueDate: String
    public var grouping: GroupingMode
    public var rounding: RoundingMode
    public var includeNotes: Bool
    public var taxPercentBps: Int64
    public var notes: String

    public init(
        clientID: String, fromDate: String, toDate: String, issueDate: String, dueDate: String,
        grouping: GroupingMode = .task, rounding: RoundingMode = .none, includeNotes: Bool = false,
        taxPercentBps: Int64 = 0, notes: String = ""
    ) {
        self.clientID = clientID
        self.fromDate = fromDate
        self.toDate = toDate
        self.issueDate = issueDate
        self.dueDate = dueDate
        self.grouping = grouping
        self.rounding = rounding
        self.includeNotes = includeNotes
        self.taxPercentBps = taxPercentBps
        self.notes = notes
    }
}

public struct InvoicePreview: Sendable, Equatable {
    public var invoice: Invoice
    public var lines: [InvoiceLineItem]
    public var entryIDs: [String]
    public var minutes: Int64
}

public extension WorkspaceRepository {
    /// What an invoice would contain. Time with a running timer waits for the next one.
    func previewInvoice(workspace: Workspace, options: InvoiceOptions) throws -> InvoicePreview {
        guard let client = try listClients(workspaceID: workspace.id, includeArchived: true).first(where: { $0.id == options.clientID }) else {
            throw TallyUserError("Select a client before creating an invoice.")
        }
        let projectIDs = try Set(listProjects(workspaceID: workspace.id, includeArchived: true).filter { $0.clientID == client.id }.map(\.id))
        let eligible = try entries(workspaceID: workspace.id, fromDate: options.fromDate, toDate: options.toDate).filter {
            $0.entry.billable && $0.entry.invoiceID == nil && $0.runningSegment == nil
                && projectIDs.contains($0.entry.projectID) && $0.totalMinutes() > 0
        }
        let totals = InvoiceBuilder.build(
            entries: eligible.map {
                BillableEntryProjection(
                    id: $0.entry.id, entryDate: $0.entry.entryDate, projectID: $0.entry.projectID, projectName: $0.projectName,
                    taskID: $0.entry.taskID, taskName: $0.taskName, memberID: $0.entry.memberID, memberName: $0.memberName,
                    notes: $0.entry.notes, durationMinutes: $0.totalMinutes(), billableRateCents: $0.entry.billableRateCents
                )
            },
            grouping: options.grouping, rounding: options.rounding, taxBps: options.taxPercentBps, includeNotes: options.includeNotes
        )
        let invoice = Invoice(
            workspaceID: workspace.id, clientID: client.id,
            invoiceNumber: String(format: "%@%04d", workspace.invoicePrefix, workspace.nextInvoiceNumber),
            status: .draft, issueDate: options.issueDate, dueDate: options.dueDate, currency: client.currency,
            groupingMode: options.grouping, roundingMode: options.rounding, taxPercentBps: options.taxPercentBps,
            subtotalCents: totals.subtotalCents, taxCents: totals.taxCents, totalCents: totals.totalCents, notes: options.notes
        )
        return InvoicePreview(
            invoice: invoice,
            lines: totals.lines.enumerated().map { index, line in
                InvoiceLineItem(
                    workspaceID: workspace.id, invoiceID: invoice.id, sortOrder: index, description: line.description,
                    quantityMinutes: line.quantityMinutes, unitRateCents: line.unitRateCents, amountCents: line.amountCents
                )
            },
            entryIDs: eligible.map(\.entry.id),
            minutes: eligible.reduce(0) { $0 + $1.totalMinutes() }
        )
    }

    func createLocalInvoice(workspace: Workspace, options: InvoiceOptions) throws -> Invoice {
        let current = try listWorkspaces().first { $0.id == workspace.id } ?? workspace
        let preview = try previewInvoice(workspace: current, options: options)
        guard !preview.entryIDs.isEmpty else {
            throw TallyUserError("There are no uninvoiced billable entries in that date range.")
        }
        try db.queue.write { db in
            var ws = current
            ws.nextInvoiceNumber += 1
            try ws.update(db)
            try preview.invoice.insert(db)
            for line in preview.lines {
                try line.insert(db)
            }
            for id in preview.entryIDs {
                try db.execute(
                    sql: "UPDATE time_entries SET invoice_id = ?, locked_reason = 'invoiced' WHERE id = ?",
                    arguments: [preview.invoice.id, id]
                )
            }
        }
        return preview.invoice
    }

    func setLocalInvoiceStatus(invoiceID: String, status: InvoiceStatus, now: Date = Date()) throws {
        try db.queue.write { db in
            guard var invoice = try Invoice.fetchOne(db, key: invoiceID), invoice.status != .void else { return }
            invoice.status = status
            if status == .sent {
                invoice.sentAt = DateFormatting.iso(now)
            }
            if status == .paid {
                invoice.paidAt = DateFormatting.iso(now)
            }
            try invoice.update(db)
        }
    }

    func voidLocalInvoice(workspaceID: String, invoiceID: String) throws {
        try db.queue.write { db in
            try db.execute(
                sql: "UPDATE invoices SET status = 'void' WHERE id = ? AND workspace_id = ?",
                arguments: [invoiceID, workspaceID]
            )
            try db.execute(
                sql: "UPDATE time_entries SET invoice_id = NULL, locked_reason = 'none' WHERE workspace_id = ? AND invoice_id = ?",
                arguments: [workspaceID, invoiceID]
            )
        }
    }
}
