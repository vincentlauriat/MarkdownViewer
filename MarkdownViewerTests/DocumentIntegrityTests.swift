import AppKit
import PDFKit
import WebKit
import XCTest
@testable import MarkdownViewer

/// Drive real document windows: saves, external writes, moves and drafts.
@MainActor
final class DocumentIntegrityTests: XCTestCase {
    private var folder: URL!
    private var url: URL!
    private var document: NSDocument!
    private var editor: NSTextView!
    private var commands: NotificationCenter!
    private var fullHeight: CGFloat = 0

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("DocumentIntegrity-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        url = folder.appendingPathComponent("doc.md")
        try "# Start".write(to: url, atomically: true, encoding: .utf8)
        (document, _) = try await NSDocumentController.shared.openDocument(withContentsOf: url, display: true)
        try await wait { self.web?.navigationDelegate != nil }
        let coordinator = try XCTUnwrap(web?.navigationDelegate as? MarkdownViewer.WebView.Coordinator)
        try await wait { coordinator.settledGeneration != nil }
        commands = coordinator.commands
        commands.post(name: .toggleViewMode, object: nil)
        try await wait { self.find(NSTextView.self) { $0.delegate is MarkdownEditor.Coordinator } != nil }
        editor = find(NSTextView.self) { $0.delegate is MarkdownEditor.Coordinator }
        try await wait { self.editorHeight > 100 }
        fullHeight = editorHeight
        // Closed windows remove their drafts asynchronously.
        try await wait { self.drafts == 0 }
    }

    override func tearDown() async throws {
        window?.sheets.forEach { window?.endSheet($0) }
        document?.updateChangeCount(.changeCleared)
        document?.close()
        try? FileManager.default.removeItem(at: folder)
    }

    private var window: NSWindow? { document.windowControllers.first?.window }
    private var web: WKWebView? { find(WKWebView.self) { _ in true } }

    private func find<T: NSView>(_: T.Type, where match: (T) -> Bool) -> T? {
        func search(_ view: NSView) -> T? {
            if let found = view as? T, match(found) { return found }
            for child in view.subviews { if let found = search(child) { return found } }
            return nil
        }
        return window?.contentView.flatMap(search)
    }

    /// SwiftUI text has no NSView. Detect the bar by the height it takes from the editor.
    private var bannerIsVisible: Bool { editorHeight < fullHeight - 10 }
    private var editorHeight: CGFloat { editor.enclosingScrollView?.frame.height ?? 0 }

    private func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<100 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTFail("Timed out")
    }

    private func pause() async throws { try await Task.sleep(nanoseconds: 900_000_000) }

    /// XCTest never finishes the AppKit event that would close the undo group and
    /// mark the document edited, so group each insertion explicitly.
    private func type(_ text: String) async throws {
        let undo = try XCTUnwrap(document.undoManager)
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        editor.insertText(text, replacementRange: NSRange(location: editor.string.utf16.count, length: 0))
        undo.endUndoGrouping()
        for _ in 0..<50 where !document.isDocumentEdited {
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTAssertTrue(document.isDocumentEdited)
    }

    /// Deliver the watcher's event now instead of racing its debounce.
    private func reportDiskChange() { commands.post(name: .diskChanged, object: document.fileURL) }

    private var drafts: Int {
        ((try? FileManager.default.contentsOfDirectory(atPath: DraftStore.current.directory.path)) ?? [])
            .filter { $0.hasSuffix(".draft") }.count
    }

    func testTypingAfterOwnSaveIsNotAConflict() async throws {
        try await type(" one")
        try await document.save(to: url, ofType: XCTUnwrap(document.fileType), for: .saveOperation)
        try await type(" two")
        reportDiskChange()
        try await pause()
        XCTAssertEqual(window?.sheets.count, 0)
        XCTAssertEqual(editor.string, "# Start one two")
    }

    func testTypingAfterAutosaveIsNotAConflict() async throws {
        try await type(" one")
        try await document.autosave(withImplicitCancellability: false)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "# Start one")
        try await type(" two")
        reportDiskChange()
        try await pause()
        XCTAssertEqual(window?.sheets.count, 0)
        XCTAssertEqual(editor.string, "# Start one two")
        XCTAssertEqual(drafts, 1)
    }

    func testAutosaveDoesNotOverwriteExternalContent() async throws {
        try await type(" mine")
        try "# Theirs".write(to: url, atomically: true, encoding: .utf8)
        try await pause()
        let saving = Task { try await document.autosave(withImplicitCancellability: false) }
        try await pause()
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "# Theirs")
        XCTAssertEqual(editor.string, "# Start mine")
        saving.cancel()
    }

    func testMarkerKeepsDocumentsAwaitingRecovery() {
        let a = URL(fileURLWithPath: "/tmp/a.md"), b = URL(fileURLWithPath: "/tmp/b.md")
        XCTAssertEqual(CrashRecovery.markerDocuments(open: [], awaiting: [a, b]), [a, b])
        XCTAssertEqual(CrashRecovery.markerDocuments(open: [b, b], awaiting: [a, b]), [b, a])
    }

    func testWholeSecondDatesDoNotHideAnExternalWrite() async throws {
        let date = Date(timeIntervalSinceReferenceDate: 800_000_000)
        try await type(" mine")
        try "# Theirs".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        document.fileModificationDate = date
        reportDiskChange()
        try await pause()
        XCTAssertEqual(window?.sheets.count, 1)
        XCTAssertEqual(editor.string, "# Start mine")
    }

    func testExternalWriteOverEditsIsAConflict() async throws {
        try await type(" mine")
        try "# Theirs".write(to: url, atomically: true, encoding: .utf8)
        try await pause()
        XCTAssertEqual(window?.sheets.count, 1)
        XCTAssertEqual(editor.string, "# Start mine")
    }

    func testExternalMoveIsFollowedSilently() async throws {
        let moved = folder.appendingPathComponent("moved.md")
        try FileManager.default.moveItem(at: url, to: moved)
        // macOS reports an uncoordinated move after up to a second or so.
        let notified = expectation(forNotification: .documentMoved, object: nil)
        try await wait { self.document.fileURL?.lastPathComponent == "moved.md" }
        await fulfillment(of: [notified], timeout: 3)
        // The session marker lists the windows' represented files.
        XCTAssertEqual(window?.representedURL?.lastPathComponent, "moved.md")
        try await pause()
        XCTAssertFalse(bannerIsVisible)
        XCTAssertEqual(window?.sheets.count, 0)
        XCTAssertEqual(editor.string, "# Start")
        try "# After move".write(to: moved, atomically: true, encoding: .utf8)
        try await wait { self.editor.string == "# After move" }
        XCTAssertEqual(window?.sheets.count, 0)
    }

    func testExternalDeletionKeepsTextUntilFileReturns() async throws {
        try FileManager.default.removeItem(at: url)
        try await pause()
        XCTAssertEqual(window?.sheets.count, 0)
        XCTAssertEqual(editor.string, "# Start")
        try await wait { self.bannerIsVisible }
        try "# Back".write(to: url, atomically: true, encoding: .utf8)
        try await pause()
        XCTAssertEqual(editor.string, "# Back")
        try await wait { !self.bannerIsVisible }
    }

    /// macOS follows a trashed file and keeps saving edits into the Trash.
    func testTrashedFileIsReported() async throws {
        let trash = folder.appendingPathComponent(".Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: url, to: trash.appendingPathComponent("doc.md"))
        try await wait { self.bannerIsVisible }
        try FileManager.default.moveItem(at: trash.appendingPathComponent("doc.md"), to: url)
        try await wait { !self.bannerIsVisible }
    }

    func testDiskStatus() throws {
        XCTAssertEqual(DiskStatus(nil), .available)
        XCTAssertEqual(DiskStatus(url), .available)
        XCTAssertEqual(DiskStatus(folder.appendingPathComponent("none.md")), .missing)
        for path in [".Trash", ".Trashes/501"] {
            let trash = folder.appendingPathComponent(path, isDirectory: true)
            let file = trash.appendingPathComponent("a.md")
            try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
            try "a".write(to: file, atomically: true, encoding: .utf8)
            XCTAssertEqual(DiskStatus(file), .trashed)
            // Emptying the Trash leaves the text in the window only.
            try FileManager.default.removeItem(at: file)
            XCTAssertEqual(DiskStatus(file), .missing)
        }
    }

    func testUndoAfterReloadDoesNotCorruptText() async throws {
        try await type(" a long edit that will be saved")
        try await document.save(to: url, ofType: XCTUnwrap(document.fileType), for: .saveOperation)
        try await pause()
        try "# X".write(to: url, atomically: true, encoding: .utf8)
        try await wait { self.editor.string == "# X" }
        editor.undoManager?.undo()
        try await pause()
        XCTAssertEqual(editor.string, "# X")
    }

    func testSaveAsClearsDraft() async throws {
        try await type(" draft")
        try await pause()
        let before = drafts
        try await document.save(to: folder.appendingPathComponent("copy.md"),
                                ofType: XCTUnwrap(document.fileType), for: .saveAsOperation)
        try await pause()
        XCTAssertEqual(before, 1)
        XCTAssertEqual(drafts, 0)
    }

    func testExportIgnoresScrollAndZoom() async throws {
        let body = (0..<150).map { "Paragraph \($0)" }.joined(separator: "\n\n")
        try "# First\n\n\(body)\n\nLast marker".write(to: url, atomically: true, encoding: .utf8)
        try await wait { self.editor.string.hasPrefix("# First") }
        try await pause()
        let view = try XCTUnwrap(web)
        let output = folder.appendingPathComponent("out.pdf")
        for zoom in [1.0, 1.5] {
            view.pageZoom = zoom
            _ = try await view.evaluateJavaScript("window.scrollTo(0, 1500); window.scrollY")
            try await PreviewPDF.write({ view }, to: output)
            let text = try XCTUnwrap(PDFDocument(url: output)?.string)
            let missing = (0..<150).filter { !text.contains("Paragraph \($0)") }
            XCTAssertTrue(missing.isEmpty)
            XCTAssertTrue(text.contains("First") && text.contains("Last marker"))
        }
    }

    /// Paper does not scroll: long code wraps, a wide table shrinks to the page, and the
    /// link that copies a code block stays on the screen.
    func testExportFitsWideContentInThePage() async throws { try await checkWideContent(printed: false) }

    func testPrintFitsWideContentInThePage() async throws { try await checkWideContent(printed: true) }

    func testZoomedPrintFitsWideContentInThePage() async throws { try await checkWideContent(printed: true, zoom: 1.5) }

    private func checkWideContent(printed: Bool, zoom: CGFloat = 1) async throws {
        let columns = printed ? (zoom > 1 ? 4 : 7) : 10  // the printed page is laid out narrower than this window
        let code = "let start = 1; " + String(repeating: "call(argument); ", count: 30) + "codeEnd()"
        let table = "| " + (0..<columns).map { "Heading\($0)" }.joined(separator: " | ") + " | TableEnd |\n"
            + "|" + String(repeating: "---|", count: columns + 1) + "\n"
            + "| " + (0..<columns).map { "value\($0)" }.joined(separator: " | ") + " | CellEnd |"
        // Too many columns even at the smallest size: words break, nothing is lost.
        let huge = "|" + String(repeating: " Column |", count: 24) + " Ω |\n|" + String(repeating: "---|", count: 25)
        let text = "# Wide\n\n```swift\n\(code)\n```\n\n\(table)\n\n\(huge)\n\n| Small | Fits |\n|---|---|\n| one | two |\n\nLast marker"
        try text.write(to: url, atomically: true, encoding: .utf8)
        try await wait { self.editor.string.hasPrefix("# Wide") }
        try await pause()
        let view = try XCTUnwrap(web)
        view.window?.setContentSize(NSSize(width: 1700, height: 500))  // half for the editor
        try await wait { view.bounds.width > 700 }
        view.pageZoom = zoom
        _ = try await view.evaluateJavaScript("document.getElementById('content').classList.add('code-tools'); scrollTo(0, 120)")
        let link = try await view.evaluateJavaScript("document.querySelector('.code-tools-row a').textContent")
        let copy = try XCTUnwrap(link as? String)
        let state = "[scrollY, document.body.offsetHeight, document.querySelector('.code-tools-row').offsetHeight]"
        let before = try await view.evaluateJavaScript(state) as? [Double]
        let output = folder.appendingPathComponent("wide.pdf")
        if printed {
            _ = try await view.evaluateJavaScript(PreviewPDF.fitPrint(zoom: zoom))
            let info = try XCTUnwrap(NSPrintInfo.shared.copy() as? NSPrintInfo)
            info.topMargin = 36; info.bottomMargin = 36
            info.leftMargin = 36; info.rightMargin = 36
            info.jobDisposition = .save
            info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = output
            let operation = view.printOperation(with: info)
            operation.showsPrintPanel = false
            operation.showsProgressPanel = false
            operation.view?.frame = NSRect(x: 0, y: 0, width: 800, height: 1100)
            operation.runModal(for: try XCTUnwrap(view.window), delegate: nil, didRun: nil, contextInfo: nil)
            try await wait { PDFDocument(url: output) != nil }
        } else {
            try await PreviewPDF.write({ view }, to: output)
        }
        try await pause()
        let after = try await view.evaluateJavaScript(state) as? [Double]
        for (now, then) in zip(try XCTUnwrap(after), try XCTUnwrap(before)) {
            XCTAssertEqual(now, then, accuracy: 1, "preview left as it was")  // heights are rounded
        }
        XCTAssertGreaterThan(try XCTUnwrap(before)[2], 0, "copy link shown on the screen")

        let scales = try await view.evaluateJavaScript(
            "[...document.querySelectorAll('table')].map(t => [t.style.getPropertyValue('--paper-scale'), t.className].join())")
        let styles = try XCTUnwrap(scales as? [String])
        XCTAssertFalse(styles[0].contains("paper"), "words kept whole: \(styles)")
        XCTAssertGreaterThan(try XCTUnwrap(Double(styles[0].dropLast())), 0.6, "\(styles)")
        XCTAssertEqual(styles[2], ",", "normal size")
        let document = try XCTUnwrap(PDFDocument(url: output))
        for marker in ["codeEnd()", "TableEnd", "CellEnd", "Ω", "Last marker"] {
            let found = try XCTUnwrap(document.findString(marker, withOptions: []).first, marker)
            let page = try XCTUnwrap(found.pages.first)
            let box = found.bounds(for: page)
            XCTAssertLessThanOrEqual(box.maxX, page.bounds(for: .mediaBox).width - 35, marker)
            XCTAssertGreaterThan(box.height, 4, "\(marker) is readable")
        }
        XCTAssertTrue(document.findString(copy, withOptions: []).isEmpty, "copy link")
        // Only the table that needs it is made smaller.
        let small = try XCTUnwrap(document.findString("Fits", withOptions: []).first)
        let normal = try XCTUnwrap(document.findString("Last marker", withOptions: []).first)
        XCTAssertEqual(small.bounds(for: try XCTUnwrap(small.pages.first)).height,
                       normal.bounds(for: try XCTUnwrap(normal.pages.first)).height, accuracy: 1)
    }

    /// Paper is white whatever theme the window shows: dark text, light diagrams.
    func testExportIsDarkTextOnWhiteInDarkTheme() async throws {
        let body = "Some text to print.\n\n```mermaid\ngraph TD\n  A[Start] --> B[End]\n```\n\n```swift\nlet x = 1\n```"
        let view = try XCTUnwrap(web)
        let coordinator = try XCTUnwrap(view.navigationDelegate as? MarkdownViewer.WebView.Coordinator)
        // The window follows a dark system (theme Auto, which SwiftUI keeps applying),
        // from before the text arrives, so the diagram is first drawn dark.
        let appearance = NSApp.appearance
        NSApp.appearance = NSAppearance(named: .darkAqua)
        defer { NSApp.appearance = appearance }
        try await wait {
            NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                && coordinator.settledGeneration != nil
        }
        try "# Title\n\n\(body)".write(to: url, atomically: true, encoding: .utf8)
        try await wait { self.editor.string.hasPrefix("# Title") }
        try await wait { coordinator.settledGeneration != nil }
        try await pause()
        // The first diagram node, in page coordinates.
        let corner = try await view.evaluateJavaScript(
            "(() => { const r = document.querySelector('.mermaid .node rect').getBoundingClientRect(); return [r.left, r.top + scrollY, r.width, r.height]; })()")
        let node = try XCTUnwrap(corner as? [Double])
        let output = folder.appendingPathComponent("dark.pdf")
        try await PreviewPDF.write({ view }, to: output)

        let page = try XCTUnwrap(PDFDocument(url: output)?.page(at: 0))
        let size = page.bounds(for: .mediaBox).size
        let width = Int(size.width), height = Int(size.height)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = try XCTUnwrap(CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.drawPDFPage(try XCTUnwrap(page.pageRef))
        func luminance(_ x: Int, _ y: Int) -> Int {
            let i = (y * width + x) * 4  // row 0 is the top of the page
            return (Int(pixels[i]) + Int(pixels[i + 1]) + Int(pixels[i + 2])) / 3
        }
        // Mostly light, with some dark text. In the dark theme, 73% of it was dark.
        var dark = 0, total = 0
        for y in stride(from: 40, to: height / 2, by: 2) {
            for x in stride(from: 40, to: width - 40, by: 2) {
                total += 1
                if luminance(x, y) < 100 { dark += 1 }
            }
        }
        // Around the first node: its fill is light, only the label is dark. Drawn
        // in the dark theme, most of the node was. The area is wide: the page may
        // move a little when it is drawn again.
        let scale = (NSPrintInfo.shared.paperSize.width - 72) / view.bounds.width
        var nodeDark = 0, nodeTotal = 0
        for y in Int(36 + (node[1] - 10) * scale)...Int(36 + (node[1] + node[3] + 10) * scale) {
            for x in Int(36 + node[0] * scale)...Int(36 + (node[0] + node[2]) * scale) {
                nodeTotal += 1
                if luminance(x, y) < 60 { nodeDark += 1 }
            }
        }
        XCTAssertLessThan(Double(nodeDark) / Double(nodeTotal), 0.15, "diagram")
        let share = Double(dark) / Double(total)
        XCTAssertGreaterThan(share, 0.001, "dark text")
        XCTAssertLessThan(share, 0.1, "light page")
        // The window keeps its theme.
        try await wait { coordinator.settledGeneration != nil }
        let theme = try await view.evaluateJavaScript("document.body.dataset.theme") as? String
        XCTAssertEqual(theme, "dark")
    }

    /// Press the sheet's default button, "Keep My Edits".
    private func keepEdits() throws {
        let sheet = try XCTUnwrap(window?.sheets.first)
        let key = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: sheet.windowNumber, context: nil, characters: "\r",
            charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        XCTAssertTrue(sheet.performKeyEquivalent(with: key))
    }

    func testAutosaveAfterKeepingEditsDoesNotOverwriteDisk() async throws {
        try await type(" mine")
        try "# Theirs".write(to: url, atomically: true, encoding: .utf8)
        try await wait { self.window?.sheets.count == 1 }
        try keepEdits()
        try await wait { self.window?.sheets.isEmpty == true }
        do {
            try await document.autosave(withImplicitCancellability: false)
            XCTFail("Autosave must refuse to replace the external version")
        } catch {}
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "# Theirs")
        XCTAssertEqual(editor.string, "# Start mine")
        XCTAssertTrue(document.isDocumentEdited)
    }
}
