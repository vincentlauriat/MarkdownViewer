import AppKit
import WebKit
import PDFKit
import XCTest
@testable import MarkdownViewer

@MainActor
final class FileWatcherTests: XCTestCase {

    private var tempDir: URL!
    private var fileURL: URL!

    private static let reason = "Watcher tests run without a window"

    override func setUp() async throws {
        // macOS quits an idle app without windows, which would end the test run.
        ProcessInfo.processInfo.disableAutomaticTermination(Self.reason)
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("FileWatcherTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        fileURL = tempDir.appendingPathComponent("doc.md")
        try "initial".write(to: fileURL, atomically: true, encoding: .utf8)
    }

    override func tearDown() async throws {
        ProcessInfo.processInfo.enableAutomaticTermination(Self.reason)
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

    /// Searchable but not readable: the folder cannot be watched, as in the App Store sandbox.
    func testReturnInUnreadableFolder() async throws {
        let returned = expectation(description: "onChange after the file came back")
        returned.assertForOverFulfill = false
        var deleted = false
        let gone = expectation(description: "onChange after deletion")
        gone.assertForOverFulfill = false
        let watcher = FileWatcher(url: fileURL) { deleted ? returned.fulfill() : gone.fulfill() }
        let manager = FileManager.default
        try manager.setAttributes([.posixPermissions: 0o300], ofItemAtPath: tempDir.path)
        defer { try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tempDir.path) }
        try manager.removeItem(at: fileURL)
        await fulfillment(of: [gone], timeout: 5)
        deleted = true
        try Data("back".utf8).write(to: fileURL)
        await fulfillment(of: [returned], timeout: 8)
        watcher.stop()
    }

    func testFolderRemovalAndRecreation() async throws {
        // Remove the folder before the rebind, then while waiting on it.
        for delay in [UInt64(0), 400_000_000] {
            let folder = tempDir.appendingPathComponent("a/b", isDirectory: true)
            let url = folder.appendingPathComponent("doc.md")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try "one".write(to: url, atomically: true, encoding: .utf8)
            var seen: [String] = []
            let watcher = FileWatcher(url: url) {
                if let text = try? String(contentsOf: url, encoding: .utf8) { seen.append(text) }
            }
            defer { watcher.stop() }
            try FileManager.default.removeItem(at: url)
            try await Task.sleep(nanoseconds: delay)
            try FileManager.default.removeItem(at: tempDir.appendingPathComponent("a"))
            try await Task.sleep(nanoseconds: 400_000_000)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try await Task.sleep(nanoseconds: 200_000_000)
            for text in ["two", "three"] {
                try text.write(to: url, atomically: true, encoding: .utf8)
                for _ in 0..<60 where seen.last != text { try await Task.sleep(nanoseconds: 50_000_000) }
                XCTAssertEqual(seen.last, text, "delay \(delay)")
            }
            try FileManager.default.removeItem(at: tempDir.appendingPathComponent("a"))
        }
    }

    func testParentLinkPointedElsewhereWhileWaiting() async throws {
        let fm = FileManager.default
        let old = tempDir.appendingPathComponent("old"), new = tempDir.appendingPathComponent("new")
        for folder in [old, new] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        let link = tempDir.appendingPathComponent("link")
        try fm.createSymbolicLink(at: link, withDestinationURL: old)
        try "new".write(to: new.appendingPathComponent("doc.md"), atomically: true, encoding: .utf8)
        let url = link.appendingPathComponent("doc.md")
        try "old".write(to: url, atomically: true, encoding: .utf8)
        var seen: [String] = []
        let watcher = FileWatcher(url: url) {
            if let text = try? String(contentsOf: url, encoding: .utf8) { seen.append(text) }
        }
        defer { watcher.stop() }
        try fm.removeItem(at: url)
        try await Task.sleep(nanoseconds: 400_000_000)
        try fm.removeItem(at: link)
        try fm.createSymbolicLink(at: link, withDestinationURL: new)
        for _ in 0..<60 where seen.last != "new" { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertEqual(seen.last, "new")
    }

    /// A link that leads to another link: pointing the second one elsewhere moves the folder.
    func testChainedParentLinkPointedElsewhereWhileWaiting() async throws {
        let fm = FileManager.default
        let old = tempDir.appendingPathComponent("old"), new = tempDir.appendingPathComponent("new")
        for folder in [old, new] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        let middle = tempDir.appendingPathComponent("middle"), link = tempDir.appendingPathComponent("link")
        try fm.createSymbolicLink(atPath: middle.path, withDestinationPath: "old")
        try fm.createSymbolicLink(atPath: link.path, withDestinationPath: "middle")
        try "new".write(to: new.appendingPathComponent("doc.md"), atomically: true, encoding: .utf8)
        let url = link.appendingPathComponent("doc.md")
        try "old".write(to: url, atomically: true, encoding: .utf8)
        var seen: [String] = []
        let watcher = FileWatcher(url: url) {
            if let text = try? String(contentsOf: url, encoding: .utf8) { seen.append(text) }
        }
        defer { watcher.stop() }
        try fm.removeItem(at: url)
        try await Task.sleep(nanoseconds: 400_000_000)
        try fm.removeItem(at: middle)
        try fm.createSymbolicLink(atPath: middle.path, withDestinationPath: "new")
        for _ in 0..<60 where seen.last != "new" { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertEqual(seen.last, "new")
    }

    func testResolveFollowsLinksOneHopAtATime() throws {
        let fm = FileManager.default
        // `resolvingSymlinksInPath` keeps `/var`, itself a link to `/private/var`.
        let real = URL(fileURLWithPath: try XCTUnwrap(realpath(tempDir.path, nil).map { path in
            defer { free(path) }
            return String(cString: path)
        }))
        let folder = real.appendingPathComponent("folder")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let relative = real.appendingPathComponent("relative"), absolute = real.appendingPathComponent("absolute")
        try fm.createSymbolicLink(atPath: relative.path, withDestinationPath: "folder")
        try fm.createSymbolicLink(atPath: absolute.path, withDestinationPath: relative.path)
        // Absolute link to a relative link, then a missing item.
        var result = FileWatcher.resolve(absolute.appendingPathComponent("missing/doc.md"))
        XCTAssertEqual(result.links.map(\.path), [absolute.path, relative.path])
        XCTAssertEqual(result.end.path, folder.path)
        // `..` in a target is taken from the folder the link sits in.
        let up = folder.appendingPathComponent("up")
        try fm.createSymbolicLink(atPath: up.path, withDestinationPath: "../folder/..")
        result = FileWatcher.resolve(up.appendingPathComponent("missing.md"))
        XCTAssertEqual(result.links.map(\.path), [up.path])
        XCTAssertEqual(result.end.path, real.path)
        // A loop stops, and each link is listed once.
        let a = real.appendingPathComponent("a"), b = real.appendingPathComponent("b")
        try fm.createSymbolicLink(atPath: a.path, withDestinationPath: "b")
        try fm.createSymbolicLink(atPath: b.path, withDestinationPath: "a")
        result = FileWatcher.resolve(a.appendingPathComponent("doc.md"))
        XCTAssertEqual(result.links.map(\.path), [a.path, b.path])
        // Nothing above the root.
        let root = real.appendingPathComponent("root")
        try fm.createSymbolicLink(atPath: root.path, withDestinationPath: String(repeating: "../", count: 40))
        XCTAssertEqual(FileWatcher.resolve(root.appendingPathComponent("missing")).end.path, "/")
    }

    /// A link to a folder that does not exist yet, away from the document's path: its creation is seen.
    func testBrokenLinkTargetCreatedElsewhere() async throws {
        let fm = FileManager.default
        let elsewhere = tempDir.appendingPathComponent("elsewhere")
        try fm.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        let target = elsewhere.appendingPathComponent("missing")
        let link = tempDir.appendingPathComponent("link")
        try fm.createSymbolicLink(atPath: link.path, withDestinationPath: target.path)
        let url = link.appendingPathComponent("doc.md")
        var seen: [String] = []
        let watcher = FileWatcher(url: url) {
            if let text = try? String(contentsOf: url, encoding: .utf8) { seen.append(text) }
        }
        defer { watcher.stop() }
        try await Task.sleep(nanoseconds: 300_000_000)
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        try await Task.sleep(nanoseconds: 300_000_000)
        try "back".write(to: target.appendingPathComponent("doc.md"), atomically: true, encoding: .utf8)
        for _ in 0..<60 where seen.last != "back" { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertEqual(seen.last, "back")
    }

    /// A folder above the one a broken link reaches is replaced: the new tree is followed.
    func testFolderAboveBrokenLinkTargetReplaced() async throws {
        let fm = FileManager.default
        let other = tempDir.appendingPathComponent("other")
        let target = other.appendingPathComponent("top/middle/missing")
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        let link = tempDir.appendingPathComponent("link")
        try fm.createSymbolicLink(atPath: link.path, withDestinationPath: target.path)
        let url = link.appendingPathComponent("doc.md")
        var seen: [String] = []
        let watcher = FileWatcher(url: url) {
            if let text = try? String(contentsOf: url, encoding: .utf8) { seen.append(text) }
        }
        defer { watcher.stop() }
        try await Task.sleep(nanoseconds: 300_000_000)
        // Nothing above `middle` is on the document's own path.
        try fm.moveItem(at: other.appendingPathComponent("top"), to: other.appendingPathComponent("old"))
        try await Task.sleep(nanoseconds: 300_000_000)
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        try await Task.sleep(nanoseconds: 300_000_000)
        try "back".write(to: target.appendingPathComponent("doc.md"), atomically: true, encoding: .utf8)
        for _ in 0..<60 where seen.last != "back" { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertEqual(seen.last, "back")
    }

    /// A folder above a link in the middle of a chain is replaced: the new link is followed.
    func testFolderAboveMiddleLinkReplaced() async throws {
        let fm = FileManager.default
        let box = tempDir.appendingPathComponent("hub/box")
        let fresh = tempDir.appendingPathComponent("fresh")
        for folder in [box, tempDir.appendingPathComponent("old"), fresh] {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let middle = box.appendingPathComponent("middle")
        try fm.createSymbolicLink(at: middle, withDestinationURL: tempDir.appendingPathComponent("old/missing"))
        let link = tempDir.appendingPathComponent("link")
        try fm.createSymbolicLink(at: link, withDestinationURL: middle)
        let url = link.appendingPathComponent("doc.md")
        var seen: [String] = []
        let watcher = FileWatcher(url: url) {
            if let text = try? String(contentsOf: url, encoding: .utf8) { seen.append(text) }
        }
        defer { watcher.stop() }
        try await Task.sleep(nanoseconds: 300_000_000)
        // Two levels above the link, and on neither the document's path nor the target's.
        try fm.moveItem(at: tempDir.appendingPathComponent("hub"), to: tempDir.appendingPathComponent("gone"))
        try fm.createDirectory(at: box, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: middle, withDestinationURL: fresh)
        try await Task.sleep(nanoseconds: 300_000_000)
        try "back".write(to: fresh.appendingPathComponent("doc.md"), atomically: true, encoding: .utf8)
        for _ in 0..<60 where seen.last != "back" { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertEqual(seen.last, "back")
    }

    /// The document is open through a link: replacing a folder above that link leads to another file.
    func testFolderAboveLinkReplacedWhileOpen() async throws {
        let fm = FileManager.default
        let box = tempDir.appendingPathComponent("hub/box")
        for folder in [box, tempDir.appendingPathComponent("first"), tempDir.appendingPathComponent("second")] {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try "first".write(to: tempDir.appendingPathComponent("first/doc.md"), atomically: true, encoding: .utf8)
        try "second".write(to: tempDir.appendingPathComponent("second/doc.md"), atomically: true, encoding: .utf8)
        let middle = box.appendingPathComponent("middle")
        try fm.createSymbolicLink(at: middle, withDestinationURL: tempDir.appendingPathComponent("first"))
        let link = tempDir.appendingPathComponent("link")
        try fm.createSymbolicLink(at: link, withDestinationURL: middle)
        let url = link.appendingPathComponent("doc.md")
        var seen: [String] = []
        let watcher = FileWatcher(url: url) {
            if let text = try? String(contentsOf: url, encoding: .utf8) { seen.append(text) }
        }
        defer { watcher.stop() }
        try await Task.sleep(nanoseconds: 300_000_000)
        // Two levels above the middle link, on neither the document's path nor the file's.
        try fm.moveItem(at: tempDir.appendingPathComponent("hub"), to: tempDir.appendingPathComponent("gone"))
        try fm.createDirectory(at: box, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: middle, withDestinationURL: tempDir.appendingPathComponent("second"))
        for _ in 0..<60 where seen.last != "second" { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertEqual(seen.last, "second")
        // The watcher now follows the new file.
        try "second, edited".write(to: tempDir.appendingPathComponent("second/doc.md"), atomically: false, encoding: .utf8)
        for _ in 0..<60 where seen.last != "second, edited" { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertEqual(seen.last, "second, edited")
    }

    /// The document is open: a folder above it is replaced by one holding another file.
    func testParentFolderReplacedWhileOpen() async throws {
        let fm = FileManager.default
        let folder = tempDir.appendingPathComponent("a/b")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("doc.md")
        try "first".write(to: url, atomically: true, encoding: .utf8)
        var seen: [String] = []
        let watcher = FileWatcher(url: url) {
            if let text = try? String(contentsOf: url, encoding: .utf8) { seen.append(text) }
        }
        defer { watcher.stop() }
        try await Task.sleep(nanoseconds: 300_000_000)
        try fm.moveItem(at: tempDir.appendingPathComponent("a"), to: tempDir.appendingPathComponent("gone"))
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try "second".write(to: url, atomically: true, encoding: .utf8)
        for _ in 0..<60 where seen.last != "second" { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertEqual(seen.last, "second")
        // The watcher now follows the new file.
        try "second, edited".write(to: url, atomically: false, encoding: .utf8)
        for _ in 0..<60 where seen.last != "second, edited" { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertEqual(seen.last, "second, edited")
    }

    /// Watching the folders above the document adds no reload: an atomic save is one change.
    func testAtomicSaveInWatchedFolderReloadsOnce() async throws {
        let folder = tempDir.appendingPathComponent("a/b")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("doc.md")
        try "first".write(to: url, atomically: true, encoding: .utf8)
        var count = 0
        let watcher = FileWatcher(url: url) { count += 1 }
        defer { watcher.stop() }
        try await Task.sleep(nanoseconds: 300_000_000)
        try "second".write(to: url, atomically: true, encoding: .utf8)
        try await Task.sleep(nanoseconds: 800_000_000)
        XCTAssertEqual(count, 1)
    }

    /// Apps opened from the Finder start with a limit of 256 open files; each document
    /// holds a descriptor per folder above it, so the limit is raised.
    func testDescriptorLimitIsRaised() {
        var saved = rlimit()
        XCTAssertEqual(getrlimit(RLIMIT_NOFILE, &saved), 0)
        defer { var restore = saved; setrlimit(RLIMIT_NOFILE, &restore) }
        var low = saved
        low.rlim_cur = 256
        XCTAssertEqual(setrlimit(RLIMIT_NOFILE, &low), 0)
        FileWatcher.raiseDescriptorLimit()
        var raised = rlimit()
        XCTAssertEqual(getrlimit(RLIMIT_NOFILE, &raised), 0)
        XCTAssertEqual(raised.rlim_cur, min(4096, saved.rlim_max))
    }

    /// The document is opened through two links: pointing the second one at another file is a change.
    func testChainedLinkPointedElsewhereWhileOpen() async throws {
        let fm = FileManager.default
        try "first".write(to: tempDir.appendingPathComponent("first.md"), atomically: true, encoding: .utf8)
        try "second".write(to: tempDir.appendingPathComponent("second.md"), atomically: true, encoding: .utf8)
        let middle = tempDir.appendingPathComponent("middle.md"), url = tempDir.appendingPathComponent("link.md")
        try fm.createSymbolicLink(atPath: middle.path, withDestinationPath: "first.md")
        try fm.createSymbolicLink(atPath: url.path, withDestinationPath: "middle.md")
        var seen: [String] = []
        let watcher = FileWatcher(url: url) {
            if let text = try? String(contentsOf: url, encoding: .utf8) { seen.append(text) }
        }
        defer { watcher.stop() }
        try await Task.sleep(nanoseconds: 300_000_000)
        try fm.removeItem(at: middle)
        try fm.createSymbolicLink(atPath: middle.path, withDestinationPath: "second.md")
        for _ in 0..<60 where seen.last != "second" { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertEqual(seen.last, "second")
        // The watcher now follows the new file.
        try "second, edited".write(to: tempDir.appendingPathComponent("second.md"), atomically: false, encoding: .utf8)
        for _ in 0..<60 where seen.last != "second, edited" { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertEqual(seen.last, "second, edited")
    }

    /// While the file is missing, its parents can be replaced at any level.
    func testParentReplacementWhileWaiting() async throws {
        let top = tempDir.appendingPathComponent("a")
        let folder = top.appendingPathComponent("b", isDirectory: true)
        let url = folder.appendingPathComponent("doc.md")
        let replacements: [(String, () async throws -> Void)] = [
            ("renamed", {
                try FileManager.default.moveItem(at: top, to: self.tempDir.appendingPathComponent("moved"))
            }),
            ("replaced by a file", {
                try FileManager.default.removeItem(at: top)
                try "file".write(to: top, atomically: false, encoding: .utf8)
                try await Task.sleep(nanoseconds: 300_000_000)
                try FileManager.default.removeItem(at: top)
            }),
        ]
        for (name, replace) in replacements {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try "one".write(to: url, atomically: true, encoding: .utf8)
            var seen: [String] = []
            let watcher = FileWatcher(url: url) {
                if let text = try? String(contentsOf: url, encoding: .utf8) { seen.append(text) }
            }
            defer { watcher.stop() }
            try FileManager.default.removeItem(at: url)
            try await Task.sleep(nanoseconds: 400_000_000)
            try await replace()
            try await Task.sleep(nanoseconds: 300_000_000)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for text in ["two", "three"] {
                try text.write(to: url, atomically: true, encoding: .utf8)
                for _ in 0..<60 where seen.last != text { try await Task.sleep(nanoseconds: 50_000_000) }
                XCTAssertEqual(seen.last, text, name)
            }
            try FileManager.default.removeItem(at: top)
        }
    }

    /// Another process removes the tree while the watcher reacts to each step.
    func testTreeRemovalByAnotherProcess() async throws {
        let top = tempDir.appendingPathComponent("a")
        let folder = top.appendingPathComponent("b", isDirectory: true)
        let url = folder.appendingPathComponent("doc.md")
        func shell(_ script: String) async throws {
            let path = top.path
            try await Task.detached {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/bin/sh")
                process.arguments = ["-c", script, "sh", path]
                try process.run()
                process.waitUntilExit()
            }.value
        }
        for round in 0..<12 {
            try await shell("mkdir -p \"$1/b\" && echo one > \"$1/b/doc.md\"")
            var last: String?
            let watcher = FileWatcher(url: url) { last = try? String(contentsOf: url, encoding: .utf8) }
            defer { watcher.stop() }
            try await shell("rm \"$1/b/doc.md\"")
            try await Task.sleep(nanoseconds: 250_000_000)
            try await shell(round % 2 == 0 ? "rm -rf \"$1\"" : "rm -rf \"$1\"; echo x > \"$1\"; rm \"$1\"")
            try await Task.sleep(nanoseconds: 250_000_000)
            try await shell("mkdir -p \"$1/b\" && echo two > \"$1/b/doc.md\"")
            for _ in 0..<30 where last != "two\n" { try await Task.sleep(nanoseconds: 50_000_000) }
            XCTAssertEqual(last, "two\n", "round \(round)")
        }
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

        // One window at a time: web processes that start together can share a slot of the
        // Metal shader cache on GitHub's macOS 15 machines, and one then waits on its lock forever.
        // Spacing the starts makes that collision unlikely (60 of 60 runs passed), not impossible.
        for index in 0..<5 {
            let url = tempDir.appendingPathComponent("window-\(index).md")
            try "# Title \(index)".write(to: url, atomically: true, encoding: .utf8)
            let (document, _) = try await NSDocumentController.shared.openDocument(
                withContentsOf: url, display: true
            )
            documents.append(document)
            try await waitForHeadings((0...index).map { "Title \($0)" })
        }
        var expected = (0..<5).map { "Title \($0)" }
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

        let web = try XCTUnwrap(preview(root))
        let pdf = tempDir.appendingPathComponent("current.pdf")
        try await PreviewPDF.write({ web }, to: pdf)
        XCTAssertEqual(PDFDocument(url: pdf)?.pageCount, 1)
        let content = try XCTUnwrap(PDFDocument(url: pdf)?.string)
        XCTAssertTrue(content.contains("Updated again"), content)

        let copy = tempDir.appendingPathComponent("copy.md")
        let type = try XCTUnwrap(documents[1].fileType)
        try await documents[1].save(to: copy, ofType: type, for: .saveAsOperation)
        XCTAssertEqual(try String(contentsOf: copy, encoding: .utf8), "# Updated again")
        XCTAssertEqual(documents[1].fileURL, copy)
        try "# Old file".write(to: url, atomically: true, encoding: .utf8)
        try await Task.sleep(nanoseconds: 350_000_000)
        try await waitForHeadings(expected)
        try "# New file".write(to: copy, atomically: true, encoding: .utf8)
        expected[1] = "New file"
        try await waitForHeadings(expected)

        let body = (0..<90).map { "Paragraph \($0)" }.joined(separator: "\n\n")
        try "# Longer document\n\n\(body)\n\nEnd marker".write(to: copy, atomically: true, encoding: .utf8)
        expected[1] = "Longer document"
        try await waitForHeadings(expected)
        let updatedView = try XCTUnwrap(preview(root))
        try await PreviewPDF.write({ updatedView }, to: pdf)
        let longer = try XCTUnwrap(PDFDocument(url: pdf))
        XCTAssertGreaterThan(longer.pageCount, 1)
        XCTAssertLessThan(longer.pageCount, 50)
        let result = try XCTUnwrap(longer.string)
        XCTAssertTrue(result.contains("Longer document"))
        XCTAssertTrue(result.contains("End marker"))

        // A PDF capture must reject a new render even after undo restores the same bytes.
        let renderer = try XCTUnwrap(updatedView.navigationDelegate as? MarkdownViewer.WebView.Coordinator)
        let original = renderer.documentMarkdown
        // Stabilize file URL and image policy before testing a text-only edit.
        renderer.update(.init(markdown: original, fileURL: copy))
        renderer.flushPending()
        let first = try XCTUnwrap(renderer.settledGeneration)
        renderer.update(.init(markdown: "# Temporary", fileURL: copy))
        XCTAssertNil(renderer.settledGeneration)
        renderer.flushPending()
        renderer.update(.init(markdown: original, fileURL: copy))
        renderer.flushPending()
        XCTAssertNotEqual(try XCTUnwrap(renderer.settledGeneration), first)
    }
}
