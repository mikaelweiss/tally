import AppKit
import Foundation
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
            let config = WKPDFConfiguration()
            config.rect = CGRect(x: 0, y: 0, width: 612, height: 792)
            do {
                let data = try await webView.pdf(configuration: config)
                self.continuation?.resume(returning: data)
            } catch {
                self.continuation?.resume(throwing: error)
            }
            self.continuation = nil
            self.webView = nil
        }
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
