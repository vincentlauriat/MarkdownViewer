import AppKit
import WebKit
import XCTest
@testable import MarkdownViewer

@MainActor
final class FileWatcherTests: XCTestCase {

    private var tempDir: URL!
    private var fileURL: URL!

    override func setUp() async throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("FileWatcherTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        fileURL = tempDir.appendingPathComponent("doc.md")
        try "initial".write(to: fileURL, atomically: true, encoding: .utf8)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    func testInPlaceWriteTriggersOnChange() async throws {
        let changed = expectation(description: "onChange after in-place write")
        changed.assertForOverFulfill = false
        let watcher = FileWatcher(url: fileURL) { changed.fulfill() }

        // Non-atomic append so the event fires on the same file descriptor
        let handle = try FileHandle(forWritingTo: fileURL)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(" — edited".utf8))
        try handle.close()

        await fulfillment(of: [changed], timeout: 5)
        watcher.stop()
    }

    func testAtomicSaveTriggersOnChangeAndRebinds() async throws {
        let changed = expectation(description: "onChange after atomic save")
        changed.assertForOverFulfill = false
        let changedAgain = expectation(description: "onChange after post-rebind write")
        var count = 0
        let watcher = FileWatcher(url: fileURL) {
            count += 1
            if count == 1 { changed.fulfill() }
            if count == 2 { changedAgain.fulfill() }
        }
        try "atomic content".write(to: fileURL, atomically: true, encoding: .utf8)
        await fulfillment(of: [changed], timeout: 5)

        // The same observer must survive replacement of the original inode.
        try "atomic content 2".write(to: fileURL, atomically: true, encoding: .utf8)
        await fulfillment(of: [changedAgain], timeout: 5)

        watcher.stop()
    }

    func testDeletionAndDelayedRecreation() async throws {
        let deleted = expectation(description: "missing file")
        let restored = expectation(description: "file restored")
        let url = try XCTUnwrap(fileURL)
        let watcher = FileWatcher(url: url) {
            if FileManager.default.fileExists(atPath: url.path) {
                restored.fulfill()
            } else {
                deleted.fulfill()
            }
        }
        defer { watcher.stop() }
        try FileManager.default.removeItem(at: url)
        await fulfillment(of: [deleted], timeout: 3)
        try "restored".write(to: url, atomically: true, encoding: .utf8)
        await fulfillment(of: [restored], timeout: 3)
    }

    func testStopPreventsFurtherCallbacks() async throws {
        var callbackCount = 0
        let watcher = FileWatcher(url: fileURL) { callbackCount += 1 }
        watcher.stop()

        try "post-stop".write(to: fileURL, atomically: false, encoding: .utf8)
        try await Task.sleep(nanoseconds: 500_000_000) // > debounce (120 ms)

        XCTAssertEqual(callbackCount, 0)
    }
}


extension FileWatcherTests {
    /// Exercise the SwiftUI DocumentGroup bridge and the actual rendered DOM.
    func testExternalSaveUpdatesOnlyItsDocumentWindow() async throws {
        var documents: [NSDocument] = []
        defer { documents.forEach { $0.close() } }
        for index in 0..<5 {
            let url = tempDir.appendingPathComponent("window-\(index).md")
            try "# Title \(index)".write(to: url, atomically: true, encoding: .utf8)
            let (document, _) = try await NSDocumentController.shared.openDocument(
                withContentsOf: url, display: true
            )
            documents.append(document)
        }

        func preview(_ view: NSView) -> WKWebView? {
            if let web = view as? WKWebView { return web }
            for child in view.subviews {
                if let web = preview(child) { return web }
            }
            return nil
        }

        func waitForHeadings(_ expected: [String]) async throws {
            var actual: [String] = []
            for _ in 0..<80 {
                actual = []
                for document in documents {
                    guard let view = document.windowControllers.first?.window?.contentView,
                          let web = preview(view) else { continue }
                    let value = try? await web.evaluateJavaScript("document.querySelector('h1')?.textContent")
                    if let heading = value as? String { actual.append(heading) }
                }
                if actual == expected { return }
                try await Task.sleep(nanoseconds: 100_000_000)
            }
            XCTAssertEqual(actual, expected)
        }

        var expected = (0..<5).map { "Title \($0)" }
        try await waitForHeadings(expected)
        let url = try XCTUnwrap(documents[1].fileURL)
        let root = try XCTUnwrap(documents[1].windowControllers.first?.window?.contentView)
        let coordinator = try XCTUnwrap(preview(root)?.navigationDelegate as? MarkdownViewer.WebView.Coordinator)
        coordinator.commands.post(name: .toggleViewMode, object: nil)
        func editor(in view: NSView) -> NSTextView? {
            if let text = view as? NSTextView, text.delegate is MarkdownEditor.Coordinator {
                return text
            }
            for child in view.subviews {
                if let text = editor(in: child) { return text }
            }
            return nil
        }
        for _ in 0..<40 where editor(in: root) == nil {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertNotNil(editor(in: root))
        for index in [0, 2, 3, 4] {
            let other = try XCTUnwrap(documents[index].windowControllers.first?.window?.contentView)
            XCTAssertNil(editor(in: other))
        }
        try "# Updated".write(to: url, atomically: true, encoding: .utf8)
        expected[1] = "Updated"
        try await waitForHeadings(expected)
        XCTAssertFalse(documents.contains(where: \.isDocumentEdited))
        let textView = try XCTUnwrap(editor(in: root))
        XCTAssertEqual(textView.string, "# Updated")
        textView.insertText(" again", replacementRange: NSRange(location: 9, length: 0))
        expected[1] = "Updated again"
        try await waitForHeadings(expected)
    }
}
