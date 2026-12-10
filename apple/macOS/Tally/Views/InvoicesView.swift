import AppKit
import SwiftUI
import TallyCore
import TallyUI
import WebKit

struct HTMLPreviewWebView: NSViewRepresentable {
    let html: String

    func makeNSView(context: Context) -> WKWebView {
        let wv = WKWebView()
        wv.setValue(false, forKey: "drawsBackground")
        return wv
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        webView.loadHTMLString(html, baseURL: nil)
    }
}

struct InvoicesView: View {
    @Environment(AppStore.self) private var store
    @State private var selectedClientID: String = ""
    @State private var fromDate: Date = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date()
    @State private var toDate: Date = Date()
    @State private var grouping: GroupingMode = .task
    @State private var rounding: RoundingMode = .none
    @State private var includeNotes: Bool = true
    @State private var taxPercent: String = "0"
    @State private var notes: String = ""
    @State private var selectedInvoiceID: String?
    @State private var statusMessage: String?

    private let pdfExporter = PDFExporter()

    private var selectedClient: Client? {
        store.clients.first(where: { $0.id == selectedClientID }) ?? store.clients.first
    }

    private var previewHTML: String {
        guard let ws = store.currentWorkspace else { return "" }
        if let invID = selectedInvoiceID,
           let inv = store.invoices.first(where: { $0.id == invID }),
           let client = store.clients.first(where: { $0.id == inv.clientID }) {
            let lines = (try? store.repo.invoiceLineItems(invoiceID: inv.id)) ?? []
            return ExportRenderer.renderInvoiceHTML(invoice: inv, lines: lines, client: client, business: ws.businessProfile)
        }

        guard let client = selectedClient else { return "" }
        let fromStr = DateFormatting.ymd(fromDate)
        let toStr = DateFormatting.ymd(toDate)
        let allEntries = (try? store.repo.entries(workspaceID: ws.id, fromDate: fromStr, toDate: toStr)) ?? []
        let projByID = Dictionary(uniqueKeysWithValues: store.projects.map { ($0.id, $0) })
        let eligible = allEntries.filter {
            $0.entry.billable && $0.entry.invoiceID == nil && projByID[$0.entry.projectID]?.clientID == client.id
        }
        let projections = eligible.map { d in
            BillableEntryProjection(
                id: d.entry.id, entryDate: d.entry.entryDate, projectID: d.entry.projectID,
                projectName: d.projectName, taskID: d.entry.taskID, taskName: d.taskName,
                memberID: d.entry.memberID, memberName: d.memberName, notes: d.entry.notes,
                durationMinutes: d.totalMinutes(asOf: store.now), billableRateCents: d.entry.billableRateCents
            )
        }
        let taxBps = Int64(((Double(taxPercent) ?? 0) * 100.0).rounded())
        let computed = InvoiceBuilder.build(
            entries: projections, grouping: grouping, rounding: rounding,
            discountBps: 0, taxBps: taxBps, includeNotes: includeNotes
        )
        let draftNum = String(format: "%@%04d", ws.invoicePrefix, ws.nextInvoiceNumber)
        let draft = Invoice(
            workspaceID: ws.id, clientID: client.id, invoiceNumber: draftNum,
            status: .draft, issueDate: DateFormatting.ymd(Date()),
            dueDate: DateFormatting.ymd(Calendar.current.date(byAdding: .day, value: 30, to: Date()) ?? Date()),
            currency: client.currency, groupingMode: grouping, roundingMode: rounding,
            taxPercentBps: taxBps, subtotalCents: computed.subtotalCents,
            taxCents: computed.taxCents, totalCents: computed.totalCents, notes: notes
        )
        let items = computed.lines.enumerated().map { idx, l in
            InvoiceLineItem(
                workspaceID: ws.id, invoiceID: draft.id, sortOrder: idx,
                description: l.description, quantityMinutes: l.quantityMinutes,
                unitRateCents: l.unitRateCents, amountCents: l.amountCents
            )
        }
        return ExportRenderer.renderInvoiceHTML(invoice: draft, lines: items, client: client, business: ws.businessProfile)
    }

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                Form {
                    Section("New Invoice") {
                        Picker("Client", selection: $selectedClientID) {
                            ForEach(store.clients) { c in Text(c.name).tag(c.id) }
                        }
                        DatePicker("From", selection: $fromDate, displayedComponents: .date)
                        DatePicker("To", selection: $toDate, displayedComponents: .date)
                    }
                    Section("Formatting") {
                        Picker("Group by", selection: $grouping) {
                            ForEach(GroupingMode.allCases, id: \.self) { g in
                                Text(g.displayName).tag(g)
                            }
                        }
                        Picker("Rounding", selection: $rounding) {
                            ForEach(RoundingMode.allCases, id: \.self) { r in
                                Text(r.displayName).tag(r)
                            }
                        }
                        Toggle("Include notes", isOn: $includeNotes)
                        TextField("Tax %", text: $taxPercent)
                        TextField("Invoice notes", text: $notes)
                    }
                    Section {
                        Button("Create & Lock Entries") {
                            createInvoice()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color.tallyAccent)
                        .disabled(selectedClient == nil)
                    }

                    if !store.invoices.isEmpty {
                        Section("Saved Invoices") {
                            ForEach(store.invoices) { inv in
                                Button {
                                    selectedInvoiceID = inv.id
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(inv.invoiceNumber).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                                            Text("\(inv.issueDate) · \(inv.status.rawValue.capitalized)")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Text(DateFormatting.formatCurrency(cents: inv.totalCents, currency: inv.currency))
                                            .monospacedDigit()
                                    }
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    if inv.status != .void {
                                        Button("Void Invoice (Release Entries)", role: .destructive) {
                                            if let ws = store.currentWorkspace {
                                                try? store.repo.voidLocalInvoice(workspaceID: ws.id, invoiceID: inv.id)
                                                store.refreshCurrentWorkspaceData()
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .formStyle(.grouped)

                if let msg = statusMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(10)
                }
            }
            .frame(minWidth: 280, idealWidth: 310, maxWidth: 360)

            VStack(spacing: 0) {
                HTMLPreviewWebView(html: previewHTML)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .shadow(color: .black.opacity(0.08), radius: 10, y: 4)
                    .padding(20)
            }
            .frame(minWidth: 380)
            .background(Color(nsColor: .underPageBackgroundColor))
        }
        .navigationTitle(selectedInvoiceID == nil ? "New Invoice" : "Invoice")
        .toolbar {
            ToolbarItemGroup(placement: .automatic) {
                if selectedInvoiceID != nil {
                    Button("New Draft") { selectedInvoiceID = nil }
                }
                Button("Save PDF") { exportPDF(openMail: false) }
                Button("Open in Mail") { exportPDF(openMail: true) }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.tallyAccent)
            }
        }
        .onAppear {
            if selectedClientID.isEmpty {
                selectedClientID = store.clients.first?.id ?? ""
            }
        }
    }

    private func createInvoice() {
        guard let ws = store.currentWorkspace, let client = selectedClient else { return }
        let taxBps = Int64(((Double(taxPercent) ?? 0) * 100.0).rounded())
        do {
            let (inv, _) = try store.repo.createLocalInvoice(
                workspace: ws,
                clientID: client.id,
                fromDate: DateFormatting.ymd(fromDate),
                toDate: DateFormatting.ymd(toDate),
                issueDate: DateFormatting.ymd(Date()),
                dueDate: DateFormatting.ymd(Calendar.current.date(byAdding: .day, value: 30, to: Date()) ?? Date()),
                grouping: grouping,
                rounding: rounding,
                includeNotes: includeNotes,
                taxPercentBps: taxBps,
                notes: notes
            )
            selectedInvoiceID = inv.id
            statusMessage = "Created \(inv.invoiceNumber) and locked billed entries."
            store.reloadAll()
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    private func exportPDF(openMail: Bool) {
        let html = previewHTML
        let clientEmail = selectedClient?.email ?? ""
        let filename = "\(selectedInvoiceID.flatMap { id in store.invoices.first(where: { $0.id == id })?.invoiceNumber } ?? "Invoice").pdf"
        Task {
            do {
                let data = try await pdfExporter.renderPDF(html: html)
                if openMail {
                    PDFExporter.openInMail(
                        pdfData: data,
                        filename: filename,
                        recipientEmail: clientEmail,
                        subject: "Invoice \(filename.replacingOccurrences(of: ".pdf", with: ""))",
                        body: "Please find the attached invoice."
                    )
                } else {
                    PDFExporter.savePDFWithPanel(data: data, suggestedFilename: filename)
                }
            } catch {
                statusMessage = "Could not generate the PDF. Please try again."
            }
        }
    }
}
