import WebKit
import XCTest
@testable import MarkdownViewer

final class PreviewPolicyTests: XCTestCase {
    func testRevisionTracksCanonicalUnicodeEdits() async throws {
        let original = MarkdownDocument(text: "# Café")
        var edited = original
        XCTAssertEqual(edited.revision, original.revision)
        edited.text = "# Cafe\u{301}"
        XCTAssertEqual(edited.text, original.text)
        XCTAssertNotEqual(edited.revision, original.revision)
        let result = try await DocumentAnalysis.analyze(edited.text)
        XCTAssertEqual(result.words, 2)
        XCTAssertTrue(try XCTUnwrap(result.headings.first).title.utf8.elementsEqual("Cafe\u{301}".utf8))
    }

    func testReadingSettingsValidatePersistedValues() {
        var settings = StoredReading()
        settings.value.fontSize = 21
        settings.value.typeface = .serif
        XCTAssertEqual(StoredReading(rawValue: settings.rawValue), settings)
        settings.value.width = -10
        XCTAssertNil(StoredReading(rawValue: settings.rawValue))
        XCTAssertNil(StoredReading(rawValue: "bad data"))
    }

    func testExternalLinkPolicy() throws {
        for value in ["file:///tmp/test", "data:text/plain,abc", "custom://action", "http://example.org",
                      "https://user@example.org", "https:///path"] {
            XCTAssertFalse(PreviewPolicy.webLink(try XCTUnwrap(URL(string: value))))
        }
        XCTAssertTrue(PreviewPolicy.webLink(try XCTUnwrap(URL(string: "https://example.org"))))
        XCTAssertTrue(PreviewPolicy.webLink(try XCTUnwrap(URL(string: "http://example.org")), permitHTTP: true))
    }

    func testLocalScope() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = root.appendingPathComponent("docs")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let doc = folder.appendingPathComponent("index.md")
        let inside = folder.appendingPathComponent("file name.md")
        let outside = root.appendingPathComponent("outside.md")
        try Data().write(to: inside)
        try Data().write(to: outside)
        try fm.createSymbolicLink(at: folder.appendingPathComponent("alias.md"), withDestinationURL: outside)
        XCTAssertEqual(PreviewPolicy.local("file%20name.md#title", document: doc, extensions: ["md"])?.lastPathComponent,
                       inside.lastPathComponent)
        for ref in ["../outside.md", "%2e%2e/outside.md", "alias.md", outside.absoluteString, "//server/a.md"] {
            XCTAssertNil(PreviewPolicy.local(ref, document: doc, extensions: ["md"]))
        }
    }

    /// macOS silently ignores an extension that declares another identifier.
    func testQuickLookExtensionDeclaresThePreviewPoint() throws {
        let plugins = try XCTUnwrap(Bundle.main.builtInPlugInsURL)
        let bundle = try XCTUnwrap(Bundle(url: plugins.appendingPathComponent("MarkdownViewerQL.appex")))
        let info = try XCTUnwrap(bundle.object(forInfoDictionaryKey: "NSExtension") as? [String: Any])
        XCTAssertEqual(info["NSExtensionPointIdentifier"] as? String, "com.apple.quicklook.preview")
    }

    func testImagesDeniedByDefault() async {
        for src in ["https://example.invalid/image.png", "http://example.invalid/pixel.png", "file:///image.png"] {
            do {
                _ = try await PreviewImages.load(src, document: nil, remote: false)
                XCTFail("Unexpected access")
            } catch {
                XCTAssertEqual((error as? URLError)?.code, .noPermissionsToReadFile)
            }
        }
    }

    @MainActor
    func testBundledWebKitPolicyAndEnrichment() async throws {
        let config = PreviewPolicy.configuration()
        XCTAssertFalse(config.websiteDataStore.isPersistent)
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: config)
        let root = try XCTUnwrap(Bundle.main.resourceURL?.appendingPathComponent("web"))
        view.loadFileURL(root.appendingPathComponent("index.html"), allowingReadAccessTo: root)
        for _ in 0..<100 {
            if let ready = try? await view.evaluateJavaScript("typeof renderMarkdown === 'function'") as? Bool, ready { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        func check(_ expression: String) async throws {
            let result = try await view.evaluateJavaScript(expression)
            XCTAssertEqual(result as? Bool, true, expression)
        }
        try await check("renderMarkdown('# Intro') === false && !window.hljs && !window.katex && !window.mermaid")
        try await check("renderMarkdown('![a](https://example.invalid/pixel.png)', 'ask') && !document.querySelector('img')")
        try await check("!renderMarkdown('![a](https://example.invalid/pixel.png)') && !document.querySelector('img')")
        try await check("!renderMarkdown('![a](https://example.invalid/pixel.png)', 'allow') && document.querySelector('img').src.startsWith('mdasset:')")
        let enriched = """
        # Example

        $x^2$

        ```swift
        let value = 1
        ```

        ```mermaid
        graph TD
        A-->B
        ```
        """
        let ready = try await view.callAsyncJavaScript("renderMarkdown(input); await window.renderReady; return true",
                                               arguments: ["input": enriched], in: nil, contentWorld: .page) as? Bool
        XCTAssertEqual(ready, true)
        try await check("!!document.querySelector('.katex')")
        try await check("!!document.querySelector('.hljs-keyword')")
        try await check("window.copyCode(0).trim() === 'let value = 1'")
        try await check("window.setReadingStyle(\(StoredReading().rawValue)); document.getElementById('content').style.maxWidth === '880px'")
        try await check("!!document.querySelector('.mermaid svg')")
        // With Mermaid 10.9.1 this chart looped forever.
        let gantt = """
        ```mermaid
        gantt
          dateFormat YYYY-MM-DD
          excludes monday,tuesday,wednesday,thursday,friday,saturday,sunday
          section A
          Task :a1, 2024-01-01, 3d
        ```
        """
        _ = try await view.callAsyncJavaScript("renderMarkdown(input); await window.renderReady; return true",
                                               arguments: ["input": gantt], in: nil, contentWorld: .page)
        try await check("document.getElementById('content').childElementCount === 1")
        try await check("window.DOMPurify = undefined; renderMarkdown('# Raw'); document.querySelector('pre').textContent === '# Raw' && !document.querySelector('h1')")
    }
}

extension PreviewPolicyTests {
    func testAnalysisMatchesOutlineAndWordCount() async throws {
        let source = "---\ntitle: metadata\n---\n# First\n\nAnother\tword\n# Last"
        let analysis = try await DocumentAnalysis.analyze(source)
        XCTAssertEqual(analysis.words, 6)
        XCTAssertTrue(analysis.hasFrontmatter)
        XCTAssertEqual(analysis.headings.map(\.title), ["First", "Last"])
    }
}

final class AdaptiveLayoutTests: XCTestCase {
    func testCompactWideAndBook() throws {
        XCTAssertNil(SplitFrames.resolve(size: CGSize(width: 380, height: 750)))
        let size = CGSize(width: 740, height: 680)
        let flat = try XCTUnwrap(SplitFrames.resolve(size: size))
        XCTAssertEqual(flat.source.width, flat.preview.width)
        let book = try XCTUnwrap(SplitFrames.resolve(size: size, division: CGRect(x: 324, y: 0, width: 14, height: 680)))
        XCTAssertLessThan(book.source.maxX, 324)
        XCTAssertGreaterThan(book.preview.minX, 338)
        XCTAssertNil(SplitFrames.resolve(size: CGSize(width: 620, height: 750), largeText: true))
    }

    func testTabletopAndKeyboard() throws {
        let fold = CGRect(x: 0, y: 350, width: 740, height: 12)
        let layout = try XCTUnwrap(SplitFrames.resolve(size: CGSize(width: 740, height: 730), division: fold))
        XCTAssertLessThan(layout.preview.maxY, fold.minY)
        XCTAssertGreaterThan(layout.source.minY, fold.maxY)
        XCTAssertNil(SplitFrames.resolve(size: CGSize(width: 740, height: 450), division: fold))
    }
}
