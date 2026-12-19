import SwiftUI
import WebKit
import XCTest
@testable import MarkdownViewer

@MainActor
final class PreviewRecoveryTests: XCTestCase {
    /// Never awaits WebKit: a stopped process may not answer at all.
    private func wait(for web: WKWebView, _ script: String) async -> Bool {
        var found = false
        for _ in 0..<200 where !found {
            web.evaluateJavaScript(script) { value, _ in if value as? Bool == true { found = true } }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return found
    }

    func testPreviewReturnsAfterWebContentStops() async throws {
        let host = NSHostingView(rootView: MarkdownViewer.WebView(markdown: "# Title"))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                              styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        func find(_ view: NSView) -> WKWebView? {
            (view as? WKWebView) ?? view.subviews.lazy.compactMap(find).first
        }
        let web = try XCTUnwrap(find(host))
        let heading = "document.querySelector('h1')?.textContent === 'Title'"
        let plain = "document.querySelector('pre')?.textContent === '# Title' && !document.querySelector('h1')"
        func stop() async throws {
            let marked = await wait(for: web, "window.beforeStop = true")
            XCTAssertTrue(marked)
            let pid = try XCTUnwrap(web.value(forKey: "_webProcessIdentifier") as? pid_t)
            // kill(0) would stop the test process itself.
            guard pid > 1 else { throw XCTSkip("No web process to stop") }
            XCTAssertEqual(kill(pid, SIGKILL), 0)
            let reloaded = await wait(for: web, "window.beforeStop === undefined && !!document.getElementById('content')")
            XCTAssertTrue(reloaded)
        }

        var ok = await wait(for: web, heading)
        XCTAssertTrue(ok)
        try await stop()
        ok = await wait(for: web, heading)
        XCTAssertTrue(ok, "The first stop renders the document again")
        try await stop()
        ok = await wait(for: web, plain)
        XCTAssertTrue(ok, "A document that stops WebKit twice is shown as plain text")

        host.rootView = MarkdownViewer.WebView(markdown: "# Other")
        ok = await wait(for: web, "document.querySelector('h1')?.textContent === 'Other'")
        XCTAssertTrue(ok, "An edited document gets the full preview again")
    }
}
