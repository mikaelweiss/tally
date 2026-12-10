import Foundation

public enum ExportRenderer {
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

        let rowsHTML = lines.map { line in
            let parts = line.description.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
            let title = esc(String(parts.first ?? ""))
            let sub = parts.count > 1 ? "<div class=\"sub\">\(esc(String(parts[1])))</div>" : ""
            let hours = String(format: "%.2f", Double(line.quantityMinutes) / 60.0)
            let rate = DateFormatting.formatCurrency(cents: line.unitRateCents, currency: invoice.currency)
            let amount = DateFormatting.formatCurrency(cents: line.amountCents, currency: invoice.currency)
            return """
            <tr>
              <td><div class="title">\(title)</div>\(sub)</td>
              <td class="num">\(hours)</td>
              <td class="num">\(rate)</td>
              <td class="num strong">\(amount)</td>
            </tr>
            """
        }.joined(separator: "\n")

        let subtotalStr = DateFormatting.formatCurrency(cents: invoice.subtotalCents, currency: invoice.currency)
        let taxStr = DateFormatting.formatCurrency(cents: invoice.taxCents, currency: invoice.currency)
        let totalStr = DateFormatting.formatCurrency(cents: invoice.totalCents, currency: invoice.currency)

        return """
        <!DOCTYPE html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <style>
          body { font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif; color: #1d1d1f; margin: 44px; font-size: 13px; line-height: 1.5; }
          .top { display: flex; justify-content: space-between; border-bottom: 1px solid #e5e5ea; padding-bottom: 20px; margin-bottom: 24px; }
          .company { font-size: 18px; font-weight: 600; }
          .muted { color: #6e6e73; font-size: 12px; }
          .inv-num { text-align: right; }
          .inv-num h1 { margin: 0; font-size: 18px; letter-spacing: 0.04em; }
          .meta { display: flex; justify-content: space-between; margin-bottom: 28px; }
          .label { font-size: 10px; font-weight: 600; color: #8e8e93; letter-spacing: 0.06em; margin-bottom: 4px; }
          table { width: 100%; border-collapse: collapse; }
          th { text-align: left; font-size: 10px; font-weight: 600; color: #8e8e93; letter-spacing: 0.05em; padding: 8px 0; border-top: 1px solid #e5e5ea; border-bottom: 1px solid #e5e5ea; }
          td { padding: 12px 0; border-bottom: 1px solid #f2f2f7; vertical-align: top; }
          .num { text-align: right; font-variant-numeric: tabular-nums; white-space: nowrap; padding-left: 16px; }
          .title { font-weight: 600; }
          .sub { color: #6e6e73; font-size: 11.5px; margin-top: 2px; }
          .strong { font-weight: 600; }
          .totals { margin-top: 24px; margin-left: auto; width: 260px; }
          .tot-row { display: flex; justify-content: space-between; padding: 5px 0; font-variant-numeric: tabular-nums; }
          .tot-final { border-top: 1px solid #d1d1d6; margin-top: 6px; padding-top: 10px; font-size: 16px; font-weight: 600; }
          .notes { margin-top: 32px; color: #6e6e73; font-size: 12px; }
        </style>
        </head>
        <body>
          <div class="top">
            <div>
              <div class="company">\(esc(business.companyName.isEmpty ? "Tally" : business.companyName))</div>
              <div class="muted">\(esc(business.email))</div>
              <div class="muted">\(esc(business.address))</div>
            </div>
            <div class="inv-num">
              <h1>INVOICE</h1>
              <div class="muted">#\(esc(invoice.invoiceNumber))</div>
            </div>
          </div>
          <div class="meta">
            <div>
              <div class="label">BILL TO</div>
              <div class="strong">\(esc(client.name))</div>
              <div class="muted">\(esc(client.email))</div>
              <div class="muted">\(esc(client.address))</div>
            </div>
            <div style="text-align:right">
              <div class="muted">Issued: \(esc(invoice.issueDate))</div>
              <div class="muted">Due: \(esc(invoice.dueDate))</div>
            </div>
          </div>
          <table>
            <thead>
              <tr>
                <th>DESCRIPTION</th>
                <th class="num">HOURS</th>
                <th class="num">RATE</th>
                <th class="num">AMOUNT</th>
              </tr>
            </thead>
            <tbody>
              \(rowsHTML)
            </tbody>
          </table>
          <div class="totals">
            <div class="tot-row"><span class="muted">Subtotal</span><span>\(subtotalStr)</span></div>
            \(invoice.taxCents > 0 ? "<div class=\"tot-row\"><span class=\"muted\">Tax</span><span>\(taxStr)</span></div>" : "")
            <div class="tot-row tot-final"><span>Total Due (\(esc(invoice.currency)))</span><span>\(totalStr)</span></div>
          </div>
          \(invoice.notes.isEmpty ? "" : "<div class=\"notes\">\(esc(invoice.notes))</div>")
        </body>
        </html>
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
