import AppKit
import SwiftUI
import TallyCore
import TallyUI
import WebKit

struct InvoicesView: View {
    private enum Route: Hashable {
        case new
        case invoice(Invoice.ID)
    }

    @Environment(AppStore.self) private var store
    @State private var path: [Route] = []
    @State private var selection: Invoice.ID?
    @State private var clientID = ""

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
                        PrimaryButton("New Invoice") { path = [.new] }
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
                ToolbarItem(placement: .primaryAction) {
                    Button("New Invoice", systemImage: "plus") { path = [.new] }
                        .help("New Invoice")
                        .disabled(store.clients.isEmpty)
                }
            }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .new:
                    NewInvoiceView { path = store.invoices.first.map { [.invoice($0.id)] } ?? [] }
                case .invoice(let id):
                    if let invoice = store.invoices.first(where: { $0.id == id }) {
                        InvoiceDetailView(invoice: invoice)
                    }
                }
            }
        }
    }

    private var table: some View {
        StripedList(items: invoices, selection: $selection) {
            Text("Number").frame(width: 92, alignment: .leading)
            Text("Client").frame(maxWidth: .infinity, alignment: .leading)
            Text("Issued").frame(width: 70, alignment: .leading)
            Text("Due").frame(width: 70, alignment: .leading)
            Text("Status").frame(width: 80, alignment: .leading)
            Text("Amount").frame(width: 110, alignment: .trailing)
        } row: { invoice in
            Text(invoice.invoiceNumber).fontWeight(.semibold).frame(width: 92, alignment: .leading)
            Text(store.clientName(invoice.clientID)).frame(maxWidth: .infinity, alignment: .leading)
            Text(DateFormatting.short(invoice.issueDate)).foregroundStyle(Color.tallySecondary).frame(width: 70, alignment: .leading)
            Text(DateFormatting.short(invoice.dueDate)).foregroundStyle(Color.tallySecondary).frame(width: 70, alignment: .leading)
            InvoiceStatusLabel(status: invoice.status).frame(width: 80, alignment: .leading)
            Text(DateFormatting.formatCurrency(cents: invoice.totalCents, currency: invoice.currency))
                .fontWeight(.medium)
                .monospacedDigit()
                .foregroundStyle(invoice.status == .void ? Color.tallyTertiary : .tallyText)
                .frame(width: 110, alignment: .trailing)
        }
        .contextMenu(forSelectionType: Invoice.ID.self) { ids in
            if let id = ids.first { Button("Open") { path = [.invoice(id)] } }
        } primaryAction: { ids in
            if let id = ids.first { path = [.invoice(id)] }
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
    @State private var isConfirmingVoid = false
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
                    LabeledContent("Status") { InvoiceStatusLabel(status: invoice.status) }
                    LabeledContent("Issued", value: DateFormatting.long(invoice.issueDate))
                    LabeledContent("Due", value: DateFormatting.long(invoice.dueDate))
                }
                .formStyle(.grouped)
                .scrollDisabled(true)
                .scrollContentBackground(.hidden)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, -20)
                .padding(.vertical, -18)
                actions
            }
            .frame(width: 236)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.tallyBackground)
        .navigationTitle(invoice.invoiceNumber)
        .navigationSubtitle(store.clientName(invoice.clientID))
        .changeErrors(changes)
        .confirmationDialog("Void \(invoice.invoiceNumber)?", isPresented: $isConfirmingVoid) {
            Button("Void Invoice", role: .destructive) { changes.run(store, { try await $0.voidInvoice(invoice.id) }) }
        } message: {
            Text("You can bill its time again, but you can’t undo this.")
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
            if invoice.status != .void {
                Button(role: .destructive) { isConfirmingVoid = true } label: {
                    Text("Void Invoice").foregroundStyle(Color.tallyDanger).frame(maxWidth: .infinity)
                }
                Text("Voiding an invoice lets you bill its time again.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.tallySecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 4)
            }
        }
        .controlSize(.large)
        .disabled(changes.isWorking)
    }

    @ViewBuilder
    private func wide(_ title: LocalizedStringKey, isPrimary: Bool = false, action: @escaping () -> Void) -> some View {
        if isPrimary {
            Button(action: action) {
                PrimaryLabel(title).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.tallyButton)
        } else {
            Button(action: action) { Text(title).frame(maxWidth: .infinity) }
        }
    }

    private func setStatus(_ status: InvoiceStatus) {
        changes.run(store, { try await $0.setInvoice(invoice.id, status: status) })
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
    @State private var clientID = ""
    @State private var from = Date()
    @State private var to = Date()
    @State private var grouping = GroupingMode.task
    @State private var rounding = RoundingMode.none
    @State private var tax = ""
    @State private var includeNotes = false
    @State private var message = ""
    @State private var changes = ChangeRunner()

    private var options: InvoiceOptions {
        let today = Date()
        return InvoiceOptions(
            clientID: clientID, fromDate: DateFormatting.ymd(min(from, to)), toDate: DateFormatting.ymd(max(from, to)),
            issueDate: DateFormatting.ymd(today),
            dueDate: DateFormatting.ymd(Calendar.current.date(byAdding: .day, value: 30, to: today) ?? today),
            grouping: grouping, rounding: rounding, includeNotes: includeNotes,
            taxPercentBps: Int64(((Double(tax.filter { $0.isNumber || $0 == "." }) ?? 0) * 100).rounded()), notes: message
        )
    }

    private var preview: InvoicePreview? {
        store.currentWorkspace.flatMap { try? store.repo.previewInvoice(workspace: $0, options: options) }
    }

    var body: some View {
        let preview = preview
        HStack(alignment: .top, spacing: 8) {
            Form {
                Section {
                    Picker("Client", selection: $clientID) {
                        ForEach(store.clients) { Text($0.name).tag($0.id) }
                    }
                    DatePicker("From", selection: $from, displayedComponents: .date)
                    DatePicker("To", selection: $to, displayedComponents: .date)
                }
                Section {
                    Picker("Group by", selection: $grouping) {
                        ForEach(GroupingMode.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                    Picker("Rounding", selection: $rounding) {
                        ForEach(RoundingMode.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                    TextField("Tax", text: $tax, prompt: Text("0%"))
                    Toggle("Show notes", isOn: $includeNotes)
                }
                Section {
                    TextField("Message", text: $message, prompt: Text("Message to client"), axis: .vertical)
                        .labelsHidden()
                        .multilineTextAlignment(.leading)
                }
            }
            .tallyForm()
            .frame(width: 320)
            Group {
                if let preview, !preview.entryIDs.isEmpty, let client = store.client(clientID), let ws = store.currentWorkspace {
                    InvoicePaper(html: ExportRenderer.renderInvoiceHTML(invoice: preview.invoice, lines: preview.lines, client: client, business: ws.businessProfile))
                } else {
                    EmptyMessage("Nothing to invoice", message: "This client has no billable time in these dates that hasn’t been invoiced.")
                }
            }
            .padding(.trailing, 24)
            .padding(.vertical, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.tallyBackground)
        .navigationTitle("New Invoice")
        .navigationSubtitle(preview.map { $0.entryIDs.isEmpty ? "" : "\(TimeMath.formatHM(minutes: $0.minutes)) from \($0.entryIDs.count) entries" } ?? "")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                PrimaryButton("Create Invoice") {
                    let options = options
                    changes.run(store, { try await $0.createInvoice(options) }, then: onCreate)
                }
                .disabled(changes.isWorking || preview?.entryIDs.isEmpty ?? true)
            }
        }
        .changeErrors(changes)
        .onAppear {
            guard clientID.isEmpty else { return }
            clientID = store.clients.first?.id ?? ""
            let calendar = Calendar.current
            from = calendar.date(byAdding: .month, value: -1, to: calendar.dateInterval(of: .month, for: Date())?.start ?? Date()) ?? Date()
        }
        .onChange(of: clientID) { _, id in
            if let client = store.client(id) { rounding = client.defaultRounding }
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

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> FittingWebView { FittingWebView() }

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
        if bounds.width > 0 { pageZoom = bounds.width / 612 }
    }
}
