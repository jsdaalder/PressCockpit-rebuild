import AppKit
import WebKit

@MainActor
final class WebPagePDFCapture: NSObject, WKNavigationDelegate {
    private let webView: WKWebView
    private var continuation: CheckedContinuation<(data: Data, title: String), any Error>?
    private var timeout: DispatchWorkItem?
    private var isRenderingPDF = false
    private var sourceURL: URL?

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 816, height: 1056), configuration: configuration)
        super.init()
        webView.navigationDelegate = self
    }

    func capture(_ url: URL) async throws -> (data: Data, title: String) {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            sourceURL = url
            let timeout = DispatchWorkItem { [weak self] in
                self?.finish(.failure(URLError(.timedOut)))
            }
            self.timeout = timeout
            DispatchQueue.main.asyncAfter(deadline: .now() + 30, execute: timeout)
            webView.load(URLRequest(url: url, timeoutInterval: 30))
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard !isRenderingPDF else { return }
        isRenderingPDF = true
        Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(500))
                guard let self, continuation != nil else { return }
                let heightValue = try await webView.evaluateJavaScript(
                    "Math.max(document.documentElement.scrollHeight, document.body?.scrollHeight || 0)")
                let height = max(webView.bounds.height, (heightValue as? NSNumber)?.doubleValue ?? webView.bounds.height)
                let configuration = WKPDFConfiguration()
                configuration.rect = CGRect(x: 0, y: 0, width: webView.bounds.width, height: height)
                let data = try await webView.pdf(configuration: configuration)
                finish(.success((data: data, title: webView.title?.trimmingCharacters(in: .whitespacesAndNewlines)
                    .nilIfEmpty ?? sourceURL?.host ?? "Web page")))
            } catch {
                self?.finish(.failure(error))
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        finish(.failure(error))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: any Error) {
        finish(.failure(error))
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        if let url = navigationAction.request.url, let scheme = url.scheme?.lowercased(),
           ["http", "https"].contains(scheme) {
            decisionHandler(.allow)
        } else {
            decisionHandler(.cancel)
        }
    }

    private func finish(_ result: Result<(data: Data, title: String), any Error>) {
        guard let continuation else { return }
        self.continuation = nil
        timeout?.cancel()
        timeout = nil
        isRenderingPDF = false
        webView.stopLoading()
        continuation.resume(with: result)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
