import AppKit
import Foundation
import PDFKit
import WebKit

@MainActor
final class PDFExporter: NSObject, WKNavigationDelegate {
    private var webView: WKWebView?
    private var continuation: CheckedContinuation<Data, Error>?

    func renderPDF(html: String) async throws -> Data {
        try await withCheckedThrowingContinuation { cont in
            self.continuation = cont
            let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: 612, height: 792))
            wv.navigationDelegate = self
            self.webView = wv
            wv.loadHTMLString(html, baseURL: nil)
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            do {
                self.continuation?.resume(returning: try await Self.paginate(webView))
            } catch {
                self.continuation?.resume(throwing: error)
            }
            self.continuation = nil
            self.webView = nil
        }
    }

    /// Splits the invoice into US Letter pages, moving any line that would be cut in half to the next page.
    private static func paginate(_ webView: WKWebView) async throws -> Data {
        let page = CGSize(width: 612, height: 792)
        let height = try await webView.evaluateJavaScript("""
            (() => {
              const page = \(page.height), margin = 48;
              for (const el of document.querySelectorAll('tbody tr, .sum, .total, .note')) {
                const box = el.getBoundingClientRect(), end = (Math.floor(box.top / page) + 1) * page;
                if (box.bottom <= end - margin || box.height > page - margin * 2) continue;
                const gap = document.createElement(el.tagName === 'TR' ? 'tr' : 'div'), space = end + margin - box.top;
                if (el.tagName === 'TR') gap.innerHTML = `<td colspan="4" style="border:0;padding:0;height:${space}px"></td>`;
                else gap.style.height = `${space}px`;
                el.before(gap);
              }
              const pages = Math.ceil(Math.max(document.body.scrollHeight, page) / page);
              document.documentElement.style.height = `${pages * page}px`;
              return pages * page;
            })()
            """) as? Double ?? page.height
        let result = PDFDocument()
        for index in 0..<max(1, Int((height / page.height).rounded(.up))) {
            let config = WKPDFConfiguration()
            config.rect = CGRect(origin: CGPoint(x: 0, y: CGFloat(index) * page.height), size: page)
            let data = try await webView.pdf(configuration: config)
            if let sheet = PDFDocument(data: data)?.page(at: 0) { result.insert(sheet, at: index) }
        }
        guard let data = result.dataRepresentation() else { throw CocoaError(.fileWriteUnknown) }
        return data
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in
            self.continuation?.resume(throwing: error)
            self.continuation = nil
            self.webView = nil
        }
    }

    static func savePDFWithPanel(data: Data, suggestedFilename: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = suggestedFilename
        if panel.runModal() == .OK, let url = panel.url {
            try? data.write(to: url, options: .atomic)
        }
    }

    static func openInMail(pdfData: Data, filename: String, recipientEmail: String, subject: String, body: String) {
        let tmpURL = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
        try? pdfData.write(to: tmpURL, options: .atomic)

        if let service = NSSharingService(named: .composeEmail) {
            if !recipientEmail.isEmpty {
                service.recipients = [recipientEmail]
            }
            service.subject = subject
            service.perform(withItems: [body, tmpURL])
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([tmpURL])
        }
    }
}
