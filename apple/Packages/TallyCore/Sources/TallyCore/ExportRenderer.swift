import Foundation

public enum ExportRenderer {
    private static let tallyMark = Bundle.module.url(forResource: "tally-mark", withExtension: "svg").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""

    /// Renders a minimalist print-ready HTML invoice for WKWebView.createPDF on macOS.
    public static func renderInvoiceHTML(
        invoice: Invoice,
        lines: [InvoiceLineItem],
        client: Client,
        business: BusinessProfile
    ) -> String {
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
        }

        func date(_ ymd: String) -> String {
            DateFormatting.parseYMD(ymd)?.formatted(.dateTime.month(.wide).day().year()) ?? ymd
        }
        func money(_ cents: Int64) -> String {
            esc(DateFormatting.formatCurrency(cents: cents, currency: invoice.currency))
        }
        func details(_ lines: [String]) -> String {
            lines.filter { !$0.isEmpty }.map { line -> String in "<div class=\"soft\">\(esc(line))</div>" }.joined()
        }

        // GRDB can also build SQL from interpolated text, so the closures name their type.
        let rows: String = lines.map { line -> String in
            let parts = line.description.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
            let notes = parts.count > 1 ? "<div class=\"soft\">\(esc(String(parts[1])))</div>" : ""
            return """
            <tr><td>\(esc(String(parts.first ?? "")))\(notes)</td><td class="n">\(TimeMath.formatHM(minutes: line.quantityMinutes))</td><td class="n">\(money(line.unitRateCents))</td><td class="n b">\(money(line.amountCents))</td></tr>
            """
        }.joined()
        let tax = invoice.taxPercentBps > 0 || invoice.taxCents > 0
            ? "<div class=\"sum\"><span>Subtotal</span><span>\(money(invoice.subtotalCents))</span></div><div class=\"sum\"><span>Tax\(invoice.taxPercentBps > 0 ? " (\(Percent.format(bps: invoice.taxPercentBps)))" : "")</span><span>\(money(invoice.taxCents))</span></div>"
            : ""

        return """
        <!DOCTYPE html>
        <html lang="en"><head><meta charset="utf-8"><style>
          * { box-sizing: border-box; }
          body { margin: 0; padding: 48px 48px 72px; font: 12px/1.45 -apple-system, "SF Pro Text", sans-serif; color: #1a1b1d; font-variant-numeric: tabular-nums; }
          .row { display: flex; justify-content: space-between; gap: 16px; }
          .soft { color: #5f6368; font-size: 11px; }
          .name { font-size: 18px; font-weight: 700; }
          .kind { font-size: 18px; color: #5f6368; }
          .facts { margin: 36px 0 32px; }
          .facts > div { white-space: nowrap; }
          .facts > div:first-child { flex: 1; white-space: normal; }
          .facts { gap: 28px; }
          .facts .b { margin-top: 2px; }
          .b { font-weight: 600; }
          table { width: 100%; border-collapse: collapse; }
          th { font-size: 11px; font-weight: 500; color: #5f6368; text-align: left; }
          th, td { padding: 10px 0; border-bottom: 1px solid #e2e4e7; vertical-align: top; }
          .n { text-align: right; white-space: nowrap; padding-left: 20px; }
          .sum { display: flex; justify-content: flex-end; gap: 24px; margin-top: 8px; color: #5f6368; }
          .sum span:last-child { min-width: 90px; text-align: right; }
          .total { display: flex; justify-content: flex-end; align-items: baseline; gap: 16px; margin-top: 24px; }
          .total .b { font-size: 22px; font-weight: 700; }
          .note { margin-top: 40px; white-space: pre-wrap; }
          .made { position: absolute; left: 0; right: 0; bottom: 24px; display: flex; justify-content: center; align-items: center; gap: 5px; font-size: 9px; color: #5f6368; }
          .made b { font-weight: 600; }
          .made svg { height: 13px; }
          html { position: relative; min-height: 792px; }
          ::-webkit-scrollbar { display: none; }
        </style></head><body>
          <div class="row">
            <div><div class="name">\(esc(business.companyName))</div>\(details([business.email, business.address, business.taxID.isEmpty ? "" : "Tax ID \(business.taxID)"]))</div>
            <div class="kind">Invoice</div>
          </div>
          <div class="row facts">
            <div><div class="soft">Billed to</div><div class="b">\(esc(client.name))</div>\(details([client.email, client.address]))</div>
            <div><div class="soft">Number</div><div class="b">\(esc(invoice.invoiceNumber))</div></div>
            <div><div class="soft">Issued</div><div class="b">\(esc(date(invoice.issueDate)))</div></div>
            <div><div class="soft">Due</div><div class="b">\(esc(date(invoice.dueDate)))</div></div>
          </div>
          <table><thead><tr><th>Description</th><th class="n">Hours</th><th class="n">Rate</th><th class="n">Amount</th></tr></thead><tbody>\(rows)</tbody></table>
          \(tax)
          <div class="total"><span class="soft">Total due</span><span class="b">\(money(invoice.totalCents))</span></div>
          \(invoice.notes.isEmpty ? "" : "<div class=\"note\">\(esc(invoice.notes))</div>")
          <div class="made">\(tallyMark)<b>Made with Tally</b> \(TallyCloud.url.host() ?? "")</div>
        </body></html>
        """
    }

    public static func renderTimesheetCSV(entries: [TimeEntryDetail], asOf now: Date = Date()) -> String {
        func csvEsc(_ s: String) -> String {
            if s.contains(",") || s.contains("\"") || s.contains("\n") {
                return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }
            return s
        }
        var lines = ["Date,Client,Project,Task,Person,Hours,Billable,Notes"]
        for d in entries {
            let hours = String(format: "%.2f", Double(d.totalMinutes(asOf: now)) / 60.0)
            lines.append([
                d.entry.entryDate,
                d.clientName,
                d.projectName,
                d.taskName,
                d.memberName,
                hours,
                d.entry.billable ? "Yes" : "No",
                d.entry.notes,
            ].map(csvEsc).joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
