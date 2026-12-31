import AppKit
import SwiftUI
import WebKit
import XCTest
@testable import MarkdownViewer

final class EditorAssistTests: XCTestCase {
    /// "|" is the caret; two of them are the ends of the selection.
    private func parse(_ marked: String) -> (NSString, NSRange) {
        let parts = marked.components(separatedBy: "|")
        let start = parts[0].utf16.count
        return (parts.joined() as NSString, NSRange(location: start, length: parts.count == 3 ? parts[1].utf16.count : 0))
    }

    private func show(_ edit: TextEdit?, in text: NSString) -> String? {
        guard let edit else { return nil }
        let result = NSMutableString(string: text.replacingCharacters(in: edit.range, with: edit.text))
        if edit.selection.length > 0 { result.insert("|", at: edit.selection.upperBound) }
        result.insert("|", at: edit.selection.location)
        return result as String
    }

    func testReturnContinuesListsAndQuotes() {
        let cases: [(String, String?)] = [
            ("- a|", "- a\n- |"), ("  * é🐈|", "  * é🐈\n  * |"), ("9. a|", "9. a\n10. |"), ("1) a|b", "1) a\n2) |b"),
            ("- [x] a|", "- [x] a\n- [ ] |"), ("> a|", "> a\n> |"), ("> - a|", "> - a\n> - |"), ("- a|b|c", "- a\n- |c"),
            ("x\n- |\ny", "x\n|\ny"), ("- [ ] |", "|"), ("> |", "|"), ("> - |", "> |"),
            // Plain Return.
            ("a|", nil), ("|- a", nil), ("-a|", nil), ("*a*|", nil), ("2.5|", nil), ("|", nil), ("    a|", nil), ("---|", nil),
            ("```\n- a|", nil), ("~~~yaml\n- a|\n~~~", nil), ("```\nx\n```\n- a|", "```\nx\n```\n- a\n- |"),
        ]
        for (source, expected) in cases {
            let (text, selection) = parse(source)
            XCTAssertEqual(show(EditorAssist.newline(in: text, selection: selection), in: text), expected, source)
        }
    }

    func testPairs() {
        let cases: [(String, String, String?)] = [
            ("|", "(", "(|)"), ("a |", "[", "a [|]"), ("|", "`", "`|`"), ("(a|)", ")", "(a)|"), ("[|]", "]", "[]|"),
            ("`a|`", "`", "`a`|"), ("a|b|c", "*", "a*|b|*c"), ("|x|", "[", "[|x|]"),
            ("|a", "(", nil), ("((a|)", ")", nil), ("a|", ")", nil), ("``|", "`", nil), ("don|", "`", nil), ("\\|", "[", nil),
            ("|", "*", nil), ("|", "_", nil), ("|a\nb|", "*", nil), ("a|", "b", nil), ("|a|", "b", nil),
        ]
        for (source, input, expected) in cases {
            let (text, selection) = parse(source)
            XCTAssertEqual(show(EditorAssist.typed(input, in: text, selection: selection), in: text), expected, "\(source) + \(input)")
        }
    }

    func testFormatting() {
        let cases: [(String, FormatCommand, String)] = [
            ("a|b|c", .bold, "a**|b|**c"), ("a**|b|**c", .bold, "a|b|c"), ("a*|b|*c", .bold, "a***|b|***c"),
            ("***|b|***", .bold, "*|b|*"), ("|b|", .italic, "*|b|*"), ("**|b|**", .italic, "***|b|***"),
            ("***|b|***", .italic, "**|b|**"), ("|", .bold, "**|**"), ("**|**", .bold, "|"),
            ("|b|", .link, "[b](|)"), ("|", .link, "[|]()"), ("|https://a.org|", .link, "[|](https://a.org)"),
        ]
        for (source, command, expected) in cases {
            let (text, selection) = parse(source)
            XCTAssertEqual(show(EditorAssist.format(command, in: text, selection: selection), in: text), expected, source)
        }
    }

    func testLineIndex() {
        let lines = LineIndex("a\né🐈\n\nb")
        XCTAssertEqual(lines.starts, [0, 2, 6, 7])
        XCTAssertEqual([0, 1, 2, 5, 6, 7, 99].map(lines.line(at:)), [0, 0, 1, 1, 2, 3, 3])
        XCTAssertEqual(LineIndex("").starts, [0])
    }

    /// Headings expected around a footnote that takes several lines.
    static let footnotes: [(source: String, titles: [String])] = [
        ("[^1]: note\nmore\n---\n\n# T", ["T"]),
        ("[^1]: note\nmore\n===\n---\n\n# T", ["T"]),
        ("text\n[^1]: note\nmore\n---\n\n# T", ["T"]),
        ("[^1]: note\nmore\n\nTitle\n---\n\n# T", ["Title", "T"]),
        ("[^1]: note\nmore\n# A\nTitle\n---", ["A", "Title"]),
        ("[^1]: note\nmore\n---\nTitle\n---", ["Title"]),
        ("[^1]: note\n***\nTitle\n---", ["Title"]),
        ("[^1]: note\n```\nx\n```\nTitle\n---", ["Title"]),
        ("[^1]:\nTitle\n---", ["Title"]),
        ("[^1]: # h\nTitle\n---", ["Title"]),
        ("[^1]: note\n    ---\nTitle\n---", ["Title"]),
        ("[^1]: note\n\n    more\nend\n---\n\n# T", ["T"]),
        ("[^1]: note\n$$\nx\n$$\nend\n---\n\n# T", ["T"]),
        ("***\n---\n\n# T", ["T"]),
    ]

    /// The outline and the page must number the same headings.
    func testFootnoteAboveARuleIsNotAHeading() {
        XCTAssertEqual(MarkdownOutline.headings(in: "a[^1]\n\n[^1]: note\n---\n\n# T").map(\.title), ["T"])
        XCTAssertEqual(MarkdownOutline.headings(in: "[^] a\n---").count, 1)
        // The same cases are rendered by PreviewPolicyTests.checkExtensions.
        for (source, titles) in Self.footnotes {
            XCTAssertEqual(MarkdownOutline.headings(in: source).map(\.title), titles, source)
        }
    }

    // MARK: - Native editor

    @MainActor
    private func makeEditor(_ text: String, file: URL? = nil) throws -> (NSWindow, MarkdownTextView, () -> String) {
        final class Box { var text = "" }
        let box = Box()
        box.text = text
        let host = NSHostingView(rootView: MarkdownEditor(
            text: Binding(get: { box.text }, set: { box.text = $0 }), fileURL: file))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 400), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        func find(_ view: NSView) -> MarkdownTextView? {
            (view as? MarkdownTextView) ?? view.subviews.lazy.compactMap(find).first
        }
        let view = try XCTUnwrap(find(host), "The editor must accept images")
        window.makeFirstResponder(view)
        view.setSelectedRange(NSRange(location: text.utf16.count, length: 0))
        return (window, view, { box.text })
    }

    @MainActor
    func testTypingInTheEditorCanBeUndone() throws {
        let (window, view, saved) = try makeEditor("- a")
        defer { window.close() }
        let undo = try XCTUnwrap(view.undoManager)
        func type(_ text: String) { view.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0)) }
        view.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(view.string, "- a\n- ")
        XCTAssertEqual(saved(), "- a\n- ")
        type("(")
        XCTAssertEqual(view.string, "- a\n- ()")
        XCTAssertEqual(view.selectedRange().location, 7)
        type("b")
        type(")")
        XCTAssertEqual(view.string, "- a\n- (b)")
        XCTAssertEqual(view.selectedRange().location, 9)
        // A user undoes in a later event: AppKit does not report an undo made in the same one.
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        undo.undo()
        XCTAssertEqual(view.string, "- a")
        XCTAssertEqual(saved(), "- a")
        undo.redo()
        XCTAssertEqual(view.string, "- a\n- (b)")
    }

    @MainActor
    private func find(_ action: NSTextFinder.Action, in view: NSTextView) {
        let sender = NSMenuItem()
        sender.tag = action.rawValue
        view.performTextFinderAction(sender)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    }

    /// The searched text is shared by all apps: give it back.
    @MainActor
    private func keepSearchedText() {
        let old = NSPasteboard(name: .find).string(forType: .string)
        addTeardownBlock { @MainActor in
            NSPasteboard(name: .find).clearContents()
            if let old { NSPasteboard(name: .find).setString(old, forType: .string) }
        }
    }

    /// Only typing surrounds the selection.
    @MainActor
    func testReplacingOrPastingOneCharacterReplacesTheSelection() throws {
        keepSearchedText()
        let (window, view, saved) = try makeEditor("a word here")
        defer { window.close() }
        let word = NSRange(location: 2, length: 4)
        view.setSelectedRange(word)
        find(.setSearchString, in: view)
        find(.showReplaceInterface, in: view)
        func fields(_ view: NSView) -> [NSTextField] { (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap(fields) }
        let replacement = try XCTUnwrap(fields(try XCTUnwrap(view.enclosingScrollView)).last { $0.isEditable })
        replacement.stringValue = "_"
        if let action = replacement.action { NSApp.sendAction(action, to: replacement.target, from: replacement) }
        view.setSelectedRange(word)
        find(.replace, in: view)
        XCTAssertEqual(view.string, "a _ here")
        XCTAssertEqual(saved(), "a _ here")

        let pasteboard = NSPasteboard(name: .init(UUID().uuidString))
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setString("*", forType: .string)
        view.setSelectedRange(NSRange(location: 4, length: 4))
        XCTAssertTrue(view.readSelection(from: pasteboard, type: .string))
        XCTAssertEqual(view.string, "a _ *")

        view.string = "word"
        view.setSelectedRange(NSRange(location: 0, length: 4))
        view.insertText("*", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(view.string, "*word*")
    }

    private struct SearchFixture: View {
        let commands: NotificationCenter
        let mode: ViewMode
        @State private var showFind = false
        @State private var query = ""

        var body: some View {
            MarkdownEditor(text: .constant("word one word two word"), commands: commands)
                .modifier(SearchCommands(commands: commands, mode: mode, showFind: $showFind, query: $query))
        }
    }

    /// In Split, Find Next goes to the pane searched last.
    @MainActor
    func testFindNextGoesToThePaneSearchedLast() throws {
        keepSearchedText()
        for mode in [ViewMode.split, .code] {
            let commands = NotificationCenter()
            let host = NSHostingView(rootView: SearchFixture(commands: commands, mode: mode))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled],
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.orderFront(nil)
            defer { window.close() }
            var preview: [Bool] = []
            let token = commands.addObserver(forName: .findRequest, object: nil, queue: nil) {
                if let forward = $0.userInfo?["forward"] as? Bool { preview.append(forward) }
            }
            defer { commands.removeObserver(token) }
            func editor(_ view: NSView) -> MarkdownTextView? {
                (view as? MarkdownTextView) ?? view.subviews.lazy.compactMap(editor).first
            }
            func post(_ name: Notification.Name) {
                commands.post(name: name, object: nil)
                RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            }
            host.layoutSubtreeIfNeeded()
            let view = try XCTUnwrap(editor(host))
            let first = NSRange(location: 0, length: 4)
            view.setSelectedRange(first)
            find(.setSearchString, in: view)
            if mode == .split {
                post(.findNext)
                XCTAssertEqual(preview, [true], "The source was not searched yet")
                XCTAssertEqual(view.selectedRange(), first)
            }
            post(.findAndReplace)
            view.setSelectedRange(first)
            post(.findNext)
            XCTAssertEqual(view.selectedRange(), NSRange(location: 9, length: 4))
            post(.findPrevious)
            XCTAssertEqual(view.selectedRange(), first)
            XCTAssertEqual(preview.count, mode == .split ? 1 : 0)
            if mode == .split {
                post(.toggleFindBar)  // back to the preview
                post(.findPrevious)
                XCTAssertEqual(preview, [true, false])
                XCTAssertEqual(view.selectedRange(), first)
            }
        }
    }

    @MainActor
    func testPastedImagesAreStoredNextToTheDocument() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let docs = root.appendingPathComponent("docs")
        try fm.createDirectory(at: docs, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let document = docs.appendingPathComponent("a.md")
        let pasteboard = NSPasteboard(name: .init(UUID().uuidString))
        defer { pasteboard.releaseGlobally() }
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))

        pasteboard.clearContents()
        pasteboard.setData(try XCTUnwrap(bitmap.tiffRepresentation), forType: .tiff)
        let (window, view, _) = try makeEditor("", file: document)
        defer { window.close() }
        XCTAssertTrue(view.readSelection(from: pasteboard, type: .tiff))
        let match = try XCTUnwrap(view.string.range(of: #"assets/image-\d{8}-\d{6}\.png"#, options: .regularExpression))
        XCTAssertEqual(view.string, "![](\(view.string[match]))")
        XCTAssertNotNil(PreviewPolicy.local(String(view.string[match]), document: document, extensions: ["png"]))

        // A file elsewhere is copied, never over another one. A file already below stays in place.
        let outside = root.appendingPathComponent("my pic (1).png")
        let inside = docs.appendingPathComponent("in side.png")
        try png.write(to: outside)
        try png.write(to: inside)
        pasteboard.clearContents()
        pasteboard.writeObjects([outside as NSURL])
        XCTAssertEqual(try ImageAssets.markdown(from: pasteboard, document: document), "![my pic (1)](assets/my%20pic%20%281%29.png)")
        XCTAssertEqual(try ImageAssets.markdown(from: pasteboard, document: document), "![my pic (1)](assets/my%20pic%20%281%29-2.png)")
        pasteboard.clearContents()
        pasteboard.writeObjects([inside as NSURL])
        XCTAssertEqual(try ImageAssets.markdown(from: pasteboard, document: document), "![in side](in%20side.png)")
        XCTAssertThrowsError(try ImageAssets.markdown(from: pasteboard, document: nil))

        // Text copied with its picture stays text.
        pasteboard.clearContents()
        pasteboard.setString("words", forType: .string)
        pasteboard.setData(png, forType: .png)
        view.string = ""
        XCTAssertTrue(view.readSelection(from: pasteboard, type: .string))
        XCTAssertEqual(view.string, "words")
    }

    // MARK: - Split

    @MainActor
    func testSplitPanesFollowEachOther() async throws {
        let commands = NotificationCenter()
        let source = (0..<200).map { $0 % 10 == 0 ? "# Heading \($0)" : ($0 % 2 == 1 ? "Line \($0)" : "") }.joined(separator: "\n")
        let host = NSHostingView(rootView: HStack(spacing: 0) {
            MarkdownEditor(text: .constant(source), commands: commands, syncScroll: true)
            MarkdownViewer.WebView(markdown: source, commands: commands, syncScroll: true)
        })
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 400), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFront(nil)
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
            (view as? T) ?? view.subviews.lazy.compactMap { find(type, in: $0) }.first
        }
        let editor = try XCTUnwrap(find(MarkdownTextView.self, in: host))
        let clip = try XCTUnwrap(editor.enclosingScrollView?.contentView)
        let web = try XCTUnwrap(find(WKWebView.self, in: host))
        func topHeading() async throws -> String? {
            try await web.evaluateJavaScript("""
                [...document.querySelectorAll('h1')].find(h => h.getBoundingClientRect().top > -5)?.textContent
                """) as? String
        }
        for _ in 0..<200 {
            if (try? await web.evaluateJavaScript("document.querySelectorAll('h1').length")) as? Int == 20 { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        let layout = try XCTUnwrap(editor.layoutManager), container = try XCTUnwrap(editor.textContainer)
        let lines = LineIndex(source)
        for line in [0.0, 50.5, 120.25] {
            XCTAssertEqual(layout.sourceLine(at: layout.y(ofSourceLine: line, in: container, lines: lines) + 0.01,
                                             in: container, lines: lines), line, accuracy: 0.05)
        }
        // Editor to preview.
        let y = layout.y(ofSourceLine: 100, in: container, lines: lines) + editor.textContainerOrigin.y
        clip.scroll(to: NSPoint(x: 0, y: y))
        for _ in 0..<60 {
            if try await topHeading() == "Heading 100" { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        let heading = try await topHeading()
        XCTAssertEqual(heading, "Heading 100")
        XCTAssertEqual(clip.bounds.minY, y, accuracy: 1, "The preview must not push back")
        // Preview to editor, only for a move made by the reader.
        _ = try await web.evaluateJavaScript("""
            dispatchEvent(new WheelEvent('wheel'));
            scrollTo(0, document.getElementById('md-heading-4').getBoundingClientRect().top + scrollY)
            """)
        let expected = layout.y(ofSourceLine: 40, in: container, lines: lines) + editor.textContainerOrigin.y
        for _ in 0..<60 where abs(clip.bounds.minY - expected) > 3 {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(clip.bounds.minY, expected, accuracy: 3)
    }
}
