import Cocoa
import os
import Quartz
import WebKit

private let log = Logger(subsystem: "com.vincent.MarkdownViewer.QL", category: "Preview")

class PreviewViewController: NSViewController, QLPreviewingController, WKNavigationDelegate {

    private var webView: WKWebView?
    private var bundleReady = false
    private var markdown: String?
    private var completion: ((Error?) -> Void)?
    private var deadline: Task<Void, Never>?

    // MARK: - View

    override func loadView() {
        view = NSView()
        installWebView()
    }

    private func installWebView() {
        let webView = WKWebView(frame: .zero, configuration: PreviewPolicy.configuration())
        webView.navigationDelegate = self
        webView.autoresizingMask = [.width, .height]
        webView.frame = view.bounds
        bundleReady = false
        self.webView = webView
        view.subviews.forEach { $0.removeFromSuperview() }
        view.addSubview(webView)

        guard let webRoot = Bundle.main.resourceURL?.appendingPathComponent("web") else { return }
        let indexURL = webRoot.appendingPathComponent("index.html")
        guard FileManager.default.fileExists(atPath: indexURL.path) else { return }
        webView.loadFileURL(indexURL, allowingReadAccessTo: webRoot)
    }

    // MARK: - QLPreviewingController

    func preparePreviewOfFile(at url: URL, completionHandler handler: @escaping (Error?) -> Void) {
        guard let content = try? String(contentsOf: url, encoding: .utf8) else {
            handler(CocoaError(.fileReadUnknownStringEncoding))
            return
        }
        _ = view  // loads it: the file can arrive first
        finish()
        if webView == nil { installWebView() }  // the previous file ended as plain text
        markdown = content
        completion = handler
        // A blocked page answers nothing: only a timer on this side can give up.
        deadline = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            if !Task.isCancelled { self?.showPlainText() }
        }
        if bundleReady { render() }
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let root = Bundle.main.resourceURL?.appendingPathComponent("web")
        let permitted = action.navigationType == .other && PreviewPolicy.isBundle(action.request.url, root: root)
        decisionHandler(permitted ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didFinish _: WKNavigation!) {
        bundleReady = true
        applyTheme()
        render()
    }

    func webViewWebContentProcessDidTerminate(_: WKWebView) {
        showPlainText()
    }

    // MARK: - Private

    private func applyTheme() {
        let isDark = view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let theme = isDark ? "dark" : "light"
        webView?.evaluateJavaScript("window.setTheme && window.setTheme('\(theme)')") { _, error in
            if let error {
                log.error("setTheme failed: \(error.localizedDescription, privacy: .private)")
            }
        }
    }

    private func render() {
        guard let webView, let markdown else { return }
        // Not awaited: a suspended call would keep a blocked page alive.
        webView.callAsyncJavaScript(
            "window.renderMarkdown(input); await window.renderReady", arguments: ["input": markdown], in: nil, in: .page
        ) { [weak self, weak webView] result in
            // The answer may come late, from the page of an earlier file.
            guard let self, let webView, self.webView === webView, self.markdown == markdown else { return }
            if case .failure(let error) = result {
                log.error("renderMarkdown failed: \(error.localizedDescription, privacy: .private)")
                self.showPlainText()
            } else {
                self.finish()
            }
        }
    }

    private func finish() {
        deadline?.cancel()
        let handler = completion
        completion = nil
        handler?(nil)
    }

    /// Last resort without WebKit. Releasing the web view also stops a blocked page.
    private func showPlainText() {
        guard let markdown else { return }
        webView?.navigationDelegate = nil
        webView?.removeFromSuperview()
        webView = nil
        view.subviews.forEach { $0.removeFromSuperview() }
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = view.bounds
        scroll.autoresizingMask = [.width, .height]
        if let text = scroll.documentView as? NSTextView {
            text.isEditable = false
            text.isRichText = false
            text.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
            text.textContainerInset = NSSize(width: 24, height: 24)
            text.string = markdown
        }
        view.addSubview(scroll)
        finish()
    }
}
