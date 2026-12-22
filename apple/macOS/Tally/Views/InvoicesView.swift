import AppKit
import SwiftUI
import TallyCore
import TallyUI
import WebKit

struct InvoicesView: View {
    @Environment(AppStore.self) private var store
    @Binding var path: [DetailRoute]
    @Binding var clientID: String
    @State private var selection: Invoice.ID?
    @State private var voiding: Invoice?
    @State private var changes = ChangeRunner()

    private var newTitle: LocalizedStringKey {
        store.currentWorkspace.flatMap(InvoiceDraft.saved) == nil ? "New Invoice" : "Continue Invoice"
    }

    private var invoices: [Invoice] {
        store.invoices.filter { clientID.isEmpty || $0.clientID == clientID }
    }

    private var outstanding: String {
        let sent = store.invoices.filter { $0.status == .sent }
        guard !sent.isEmpty else { return "" }
        let cents = sent.filter { $0.currency == store.currency }.reduce(Int64(0)) { $0 + $1.totalCents }
        return "\(DateFormatting.formatCurrency(cents: cents, currency: store.currency)) waiting to be paid"
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if store.invoices.isEmpty {
                    EmptyMessage("No invoices yet", message: "Tally turns your billable time into an invoice you can send.") {
                        PrimaryButton(newTitle) { path = [.newInvoice] }
                            .tallyButtons()
                            .disabled(store.clients.isEmpty)
                    }
                } else {
                    table
                }
            }
            .background(Color.tallyBackground)
            .navigationTitle("Invoices")
            .navigationSubtitle(outstanding)
            .toolbar {
                ToolbarItem {
                    Picker("Client", selection: $clientID) {
                        Text("All Clients").tag("")
                        ForEach(store.clients) { Text($0.name).tag($0.id) }
                    }
                }
                if !store.invoices.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        PrimaryButton(newTitle) { path = [.newInvoice] }
                            .disabled(store.clients.isEmpty)
                    }
                }
            }
            .navigationDestination(for: DetailRoute.self) { route in
                switch route {
                case .newInvoice:
                    NewInvoiceView {
                        path = store.invoices.first.map { [.invoice($0.id)] } ?? []
                    } onDiscard: {
                        path = []
                    }
                case let .invoice(id):
                    if let invoice = store.invoices.first(where: { $0.id == id }) {
                        InvoiceDetailView(invoice: invoice)
                    }
                case .week: EmptyView()
                }
            }
        }
    }

    private var table: some View {
        DataTable("invoices", items: invoices, selection: $selection, columns: [
            DataColumn("number", "Number", width: 100, sortedBy: \.invoiceNumber) { Text($0.invoiceNumber).fontWeight(.semibold) },
            DataColumn("client", "Client", sortedBy: { store.clientName($0.clientID) }) { Text(store.clientName($0.clientID)) },
            DataColumn("issued", "Issued", width: 76, sortedBy: \.issueDate) { Text(DateFormatting.short($0.issueDate)).foregroundStyle(Color.tallySecondary) },
            DataColumn("due", "Due", width: 76, sortedBy: \.dueDate) { Text(DateFormatting.short($0.dueDate)).foregroundStyle(Color.tallySecondary) },
            DataColumn("status", "Status", width: 84, sortedBy: \.status.rawValue) { InvoiceStatusLabel(status: $0.status) },
            DataColumn("amount", "Amount", width: 116, alignment: .trailing, sortedBy: \.totalCents) { invoice in
                Text(DateFormatting.formatCurrency(cents: invoice.totalCents, currency: invoice.currency))
                    .fontWeight(.medium)
                    .monospacedDigit()
                    .foregroundStyle(invoice.status == .void ? Color.tallyTertiary : .tallyText)
            },
        ])
        .contextMenu(forSelectionType: Invoice.ID.self) { ids in
            if let invoice = store.invoices.first(where: { ids.contains($0.id) }) {
                Button("Open") { path = [.invoice(invoice.id)] }
                if invoice.status != .void {
                    Divider()
                    Button("Void…", role: .destructive) { voiding = invoice }
                }
            }
        } primaryAction: { ids in
            if let id = ids.first {
                path = [.invoice(id)]
            }
        }
        .confirmVoid($voiding) { invoice in changes.run(store) { try await $0.voidInvoice(invoice.id) } }
        .changeErrors(changes)
    }
}

private extension View {
    func confirmVoid(_ invoice: Binding<Invoice?>, perform: @escaping (Invoice) -> Void) -> some View {
        confirmationDialog("Void \(invoice.wrappedValue?.invoiceNumber ?? "")?", isPresented: Binding { invoice.wrappedValue != nil } set: {
            if !$0 {
                invoice.wrappedValue = nil
            }
        }, presenting: invoice.wrappedValue) { invoice in
            Button("Void Invoice", role: .destructive) { perform(invoice) }
        } message: { _ in
            Text("You can bill its time again, but you can’t undo this.")
        }
    }
}

struct InvoiceStatusLabel: View {
    let status: InvoiceStatus

    private var title: LocalizedStringKey {
        switch status {
        case .draft: "Draft"
        case .sent: "Sent"
        case .paid: "Paid"
        case .void: "Void"
        }
    }

    private var color: Color {
        switch status {
        case .draft: .tallySecondary
        case .sent: .tallyText
        case .paid: .tallySuccess
        case .void: .tallyTertiary
        }
    }

    var body: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(status == .sent || status == .paid ? color : .clear)
                .strokeBorder(color, lineWidth: 1.5)
                .frame(width: 8, height: 8)
            Text(title).fontWeight(.medium)
        }
        .foregroundStyle(color)
    }
}

struct InvoiceDetailView: View {
    @Environment(AppStore.self) private var store
    let invoice: Invoice
    @State private var changes = ChangeRunner()
    @State private var voiding: Invoice?
    private let exporter = PDFExporter()

    private var html: String {
        guard let ws = store.currentWorkspace, let client = store.anyClient(invoice.clientID) else { return "" }
        let lines = (try? store.repo.invoiceLineItems(invoiceID: invoice.id)) ?? []
        return ExportRenderer.renderInvoiceHTML(invoice: invoice, lines: lines, client: client, business: ws.businessProfile)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            InvoicePaper(html: html)
            VStack(alignment: .leading, spacing: 14) {
                Form {
                    FormSection {
                        LabeledContent("Status") { InvoiceStatusLabel(status: invoice.status) }
                        LabeledContent("Issued", value: DateFormatting.long(invoice.issueDate))
                        LabeledContent("Due", value: DateFormatting.long(invoice.dueDate))
                    }
                }
                .tallyForm()
                .scrollDisabled(true)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, -20)
                .padding(.vertical, -18)
                actions
            }
            .frame(width: 256)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.tallyBackground)
        .navigationTitle(invoice.invoiceNumber)
        .navigationSubtitle(store.clientName(invoice.clientID))
        .changeErrors(changes)
        .confirmVoid($voiding) { invoice in changes.run(store) { try await $0.voidInvoice(invoice.id) } }
        .toolbar {
            if invoice.status != .void {
                ToolbarItem(placement: .primaryAction) {
                    Menu("More", systemImage: "ellipsis") {
                        Button("Void…", role: .destructive) { voiding = invoice }
                    }
                    .menuIndicator(.hidden)
                    .disabled(changes.isWorking)
                }
            }
        }
    }

    private var actions: some View {
        VStack(spacing: 8) {
            switch invoice.status {
            case .draft: wide("Mark as Sent", isPrimary: true) { setStatus(.sent) }
            case .sent: wide("Mark as Paid", isPrimary: true) { setStatus(.paid) }
            case .paid: wide("Mark as Not Paid") { setStatus(.sent) }
            case .void: EmptyView()
            }
            wide("Open in Mail") { export(toMail: true) }
            wide("Save PDF") { export(toMail: false) }
        }
        .tallyButtons()
        .disabled(changes.isWorking)
    }

    @ViewBuilder
    private func wide(_ title: LocalizedStringKey, isPrimary: Bool = false, action: @escaping () -> Void) -> some View {
        if isPrimary {
            Button(action: action) {
                PrimaryLabel(title).frame(maxWidth: .infinity)
            }
            .primaryButtonStyle()
        } else {
            Button(action: action) { Text(title).frame(maxWidth: .infinity) }
        }
    }

    private func setStatus(_ status: InvoiceStatus) {
        changes.run(store) { try await $0.setInvoice(invoice.id, status: status) }
    }

    private func export(toMail: Bool) {
        let html = html
        Task {
            do {
                let data = try await exporter.renderPDF(html: html)
                let filename = "\(invoice.invoiceNumber).pdf"
                if toMail {
                    PDFExporter.openInMail(
                        pdfData: data, filename: filename, recipientEmail: store.anyClient(invoice.clientID)?.email ?? "",
                        subject: "Invoice \(invoice.invoiceNumber)",
                        body: "Hello,\n\nInvoice \(invoice.invoiceNumber) is attached. It’s due \(DateFormatting.long(invoice.dueDate)).\n\nThank you."
                    )
                } else {
                    PDFExporter.savePDFWithPanel(data: data, suggestedFilename: filename)
                }
            } catch {
                changes.errorMessage = "The PDF couldn’t be created. Please try again."
            }
        }
    }
}

struct NewInvoiceView: View {
    @Environment(AppStore.self) private var store
    let onCreate: () -> Void
    let onDiscard: () -> Void
    @State private var draft = InvoiceDraft(client: nil)
    @State private var isConfirmingDiscard = false
    @State private var changes = ChangeRunner()

    private var options: InvoiceOptions {
        let today = Date()
        return InvoiceOptions(
            clientID: draft.clientID, fromDate: DateFormatting.ymd(min(draft.from, draft.to)), toDate: DateFormatting.ymd(max(draft.from, draft.to)),
            issueDate: DateFormatting.ymd(today),
            dueDate: DateFormatting.ymd(Calendar.current.date(byAdding: .day, value: 30, to: today) ?? today),
            grouping: draft.grouping, rounding: draft.rounding, includeNotes: draft.includeNotes,
            taxPercentBps: draft.taxBps ?? 0, notes: draft.message
        )
    }

    private var preview: InvoicePreview? {
        store.currentWorkspace.flatMap { try? store.repo.previewInvoice(workspace: $0, options: options) }
    }

    /// Saves each change, but only what someone changed. The starting values aren't a draft.
    private var edited: Binding<InvoiceDraft> {
        Binding { draft } set: { new in
            guard new != draft else { return }
            var new = new
            if new.clientID != draft.clientID, let client = store.client(new.clientID) {
                new.rounding = client.defaultRounding
            }
            draft = new
            if let workspace = store.currentWorkspace {
                new.save(for: workspace)
            }
        }
    }

    var body: some View {
        let preview = preview
        HStack(alignment: .top, spacing: 8) {
            Form {
                FormSection {
                    Picker("Client", selection: edited.clientID) {
                        ForEach(store.clients) { Text($0.name).tag($0.id) }
                    }
                    DateField(title: "From", date: edited.from)
                    DateField(title: "To", date: edited.to)
                }
                FormSection {
                    Picker("Group by", selection: edited.grouping) {
                        ForEach(GroupingMode.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                    Picker("Rounding", selection: edited.rounding) {
                        ForEach(RoundingMode.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                    NumberField(title: String(localized: "Tax"), kind: .percent, value: edited.taxBps)
                    Toggle("Show notes", isOn: edited.includeNotes)
                }
                FormSection {
                    TextField("Message", text: edited.message, prompt: Text("Message to client"), axis: .vertical)
                        .labelsHidden()
                        .multilineTextAlignment(.leading)
                }
            }
            .tallyForm()
            .frame(width: 330)
            Group {
                if let preview, !preview.entryIDs.isEmpty, let client = store.client(draft.clientID), let ws = store.currentWorkspace {
                    InvoicePaper(html: ExportRenderer.renderInvoiceHTML(invoice: preview.invoice, lines: preview.lines, client: client, business: ws.businessProfile))
                } else {
                    EmptyMessage("Nothing to invoice", message: "This client has no billable time in these dates that hasn’t been invoiced.")
                }
            }
            .padding(.trailing, 26)
            .padding(.vertical, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.tallyBackground)
        .navigationTitle("New Invoice")
        .navigationSubtitle(preview.map { $0.entryIDs.isEmpty ? "" : "\(TimeMath.formatHM(minutes: $0.minutes)) from \($0.entryIDs.count) \($0.entryIDs.count == 1 ? "entry" : "entries")" } ?? "")
        .toolbar {
            ToolbarItem {
                Menu("More", systemImage: "ellipsis") {
                    Button("Discard…", role: .destructive) { isConfirmingDiscard = true }
                }
                .menuIndicator(.hidden)
            }
            ToolbarItem(placement: .primaryAction) {
                PrimaryButton("Create Invoice") {
                    let options = options
                    changes.run(store, { try await $0.createInvoice(options) }) {
                        forget()
                        onCreate()
                    }
                }
                .disabled(changes.isWorking || preview?.entryIDs.isEmpty ?? true)
            }
        }
        .changeErrors(changes)
        .confirmationDialog("Discard this invoice?", isPresented: $isConfirmingDiscard) {
            Button("Discard", role: .destructive) {
                forget()
                onDiscard()
            }
        } message: {
            Text("What you filled in will be lost. Your time isn’t affected.")
        }
        .onAppear {
            let saved = store.currentWorkspace.flatMap(InvoiceDraft.saved)
            draft = saved.flatMap { store.client($0.clientID) == nil ? nil : $0 } ?? InvoiceDraft(client: store.clients.first)
        }
    }

    private func forget() {
        if let workspace = store.currentWorkspace {
            InvoiceDraft.discard(for: workspace)
        }
    }
}

/// The invoice as it prints, so the preview and the PDF can't disagree.
private struct InvoicePaper: View {
    let html: String

    var body: some View {
        InvoiceWebView(html: html)
            .background(.white)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
            .aspectRatio(612.0 / 792.0, contentMode: .fit)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.bottom, 16)
    }
}

private struct InvoiceWebView: NSViewRepresentable {
    let html: String

    final class Coordinator { var loaded = "" }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context _: Context) -> FittingWebView {
        FittingWebView()
    }

    func updateNSView(_ view: FittingWebView, context: Context) {
        guard context.coordinator.loaded != html else { return }
        context.coordinator.loaded = html
        view.loadHTMLString(html, baseURL: nil)
    }
}

/// Scales a US Letter page to whatever space it has.
private final class FittingWebView: WKWebView {
    override func layout() {
        super.layout()
        if bounds.width > 0 {
            pageZoom = bounds.width / 612
        }
    }
}
