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
        let commands = NotificationCenter()
        var simplified = false
        let token = commands.addObserver(forName: .previewSimplified, object: nil, queue: nil) {
            simplified = $0.object as? Bool ?? false
        }
        defer { commands.removeObserver(token) }
        let host = NSHostingView(rootView: MarkdownViewer.WebView(markdown: "# Title", commands: commands))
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
            guard pid > 1 else { throw CocoaError(.featureUnsupported) }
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

        XCTAssertTrue(simplified, "The window is told about it")
        commands.post(name: .retryPreview, object: nil)
        ok = await wait(for: web, heading)
        XCTAssertTrue(ok, "Try Again renders the document")
        XCTAssertFalse(simplified)

        try await stop()
        try await stop()
        ok = await wait(for: web, plain)
        XCTAssertTrue(ok)
        host.rootView = MarkdownViewer.WebView(markdown: "# Other", commands: commands)
        ok = await wait(for: web, "document.querySelector('h1')?.textContent === 'Other'")
        XCTAssertTrue(ok, "An edited document gets the full preview again")
    }

    func testBlockedRenderIsReplacedByPlainText() async throws {
        let limit = MarkdownViewer.WebView.Coordinator.renderLimit
        MarkdownViewer.WebView.Coordinator.renderLimit = 1
        defer { MarkdownViewer.WebView.Coordinator.renderLimit = limit }
        let commands = NotificationCenter()
        var reports: [Bool] = []
        let token = commands.addObserver(forName: .previewSimplified, object: nil, queue: nil) {
            reports.append($0.object as? Bool ?? false)
        }
        defer { commands.removeObserver(token) }
        let host = NSHostingView(rootView: MarkdownViewer.WebView(markdown: "# Title", zoom: 1.5, commands: commands))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                              styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        func find(_ view: NSView) -> WKWebView? {
            (view as? WKWebView) ?? view.subviews.lazy.compactMap(find).first
        }
        weak var blocked: WKWebView?
        var waiting = true
        var exportFailed = false
        var exportWaited = false
        let pdf = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: pdf) }
        var pid: pid_t = 0
        do {
            let web = try XCTUnwrap(find(host))
            let ok = await wait(for: web, "document.querySelector('h1')?.textContent === 'Title'")
            XCTAssertTrue(ok)
            pid = try XCTUnwrap(web.value(forKey: "_webProcessIdentifier") as? pid_t)
            let armed = await wait(for: web, "window.renderMarkdown = () => { for (;;) {} }; true")
            XCTAssertTrue(armed)
            blocked = web
        }
        guard pid > 1 else { throw CocoaError(.featureUnsupported) }
        // Keep typing, with pauses long enough for each edit to reach the page.
        var edits = 0
        for step in 0..<200 where edits == 0 || find(host) === blocked || find(host) == nil {
            if step % 6 == 0 {
                edits += 1
                host.rootView = MarkdownViewer.WebView(markdown: "# Blocks \(edits)", zoom: 1.5, commands: commands)
            }
            if step == 12 {
                blocked?.whenPreviewReady { _ in waiting = false }
                Task {
                    do { try await PreviewPDF.write({ blocked }, to: pdf) } catch { exportFailed = true }
                }
            }
            if step == 14 { exportWaited = !exportFailed }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        let web = try XCTUnwrap(find(host))
        XCTAssertFalse(web === blocked)
        var ok = await wait(for: web, "document.querySelector('pre')?.textContent === '# Blocks \(edits)'")
        XCTAssertTrue(ok, "The text stays readable")
        XCTAssertEqual(web.pageZoom, 1.5)
        XCTAssertEqual(web.frame, host.bounds)
        for _ in 0..<100 where kill(pid, 0) == 0 { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertNotEqual(kill(pid, 0), 0, "The blocked process is gone")
        XCTAssertFalse(waiting, "A pending print is told")
        XCTAssertTrue(exportWaited, "The export was waiting on the blocked page")
        for _ in 0..<100 where !exportFailed { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertTrue(exportFailed, "A pending export fails instead of keeping the page")
        XCTAssertEqual(reports.last, true, "The answer of the old page does not hide the bar")

        commands.post(name: .retryPreview, object: nil)
        ok = await wait(for: web, "document.querySelector('h1')?.textContent === 'Blocks \(edits)'")
        XCTAssertTrue(ok)
    }
}
