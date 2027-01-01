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
        try await checkMath(in: view)
        try await checkExtensions(in: view)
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
        // A diagram must not be able to loosen its own sanitizer.
        let hostile = #"""
        ```mermaid
        %%{init: {"secure":[],"securityLevel":"loose","dompurifyConfig":{"ADD_TAGS":["script"],"ADD_ATTR":["onerror"]}}}%%
        graph TD
        A["<img src=x onerror=window.pwned=1>"]-->B
        click B "javascript:window.pwned=1"
        ```

        ```mermaid
        ---
        config:
          securityLevel: loose
          dompurifyConfig:
            ADD_ATTR: ["onerror"]
        ---
        graph TD
        A["<img src=x onerror=window.pwned=1>"]-->B
        click B "javascript:window.pwned=1"
        ```
        """#
        _ = try await view.callAsyncJavaScript("renderMarkdown(input); await window.renderReady; return true",
                                               arguments: ["input": hostile], in: nil, contentWorld: .page)
        try await check("document.querySelectorAll('.mermaid svg').length === 2")
        try await check("!window.pwned && !document.querySelector('#content script, #content [onerror]')")
        try await check("!/javascript:/i.test(document.getElementById('content').innerHTML)")
        // One broken diagram leaves the others alone, and nothing draws outside its diagram.
        let mixed = #"""
        # Top

        ```mermaid
        %%{init: {"theme":"base","themeVariables":{"primaryColor":"notacolor"}}}%%
        graph TD
        A-->B
        ```

        ```mermaid
        graph TD
        A[broken-->
        ```

        ```mermaid
        graph TD
        A["<div style='position:fixed;top:0;left:0;width:2000px;height:2000px'>x</div>"]-->B
        ```

        ```mermaid
        treeView-beta
        "root"
            "file"
        ```
        """#
        _ = try await view.callAsyncJavaScript("setTheme('dark'); renderMarkdown(input); await window.renderReady; return true",
                                               arguments: ["input": mixed], in: nil, contentWorld: .page)
        try await check("""
            [...document.querySelectorAll('.mermaid')].map(e => !!e.querySelector('svg')).join() === 'false,false,true,true'
            """)
        try await check("""
            [...document.querySelectorAll('.mermaid')].filter(e => e.textContent === 'Diagram unavailable').length === 2
            """)
        try await check("getComputedStyle(document.querySelector('.treeView-node-label')).fill !== 'rgb(0, 0, 0)'")
        try await check("""
            (() => { const r = document.querySelector('h1').getBoundingClientRect();
                return document.elementFromPoint(r.left + 5, r.top + 5).tagName === 'H1'; })()
            """)
        // Once corrected, the document draws again. A diagram wider than the page can be scrolled.
        let wide = """
        ```mermaid
        %%{init: {"flowchart":{"useMaxWidth":false}}}%%
        graph LR
        \((0..<40).map { "N\($0)[Step number \($0)]" }.joined(separator: "-->"))
        ```
        """
        _ = try await view.callAsyncJavaScript("renderMarkdown(input); await window.renderReady; return true",
                                               arguments: ["input": wide], in: nil, contentWorld: .page)
        try await check("""
            (() => { const e = document.querySelector('.mermaid'); e.scrollLeft = 1e6;
                return !!e.querySelector('svg') && e.scrollLeft > 1000; })()
            """)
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

    func testOnlyInteriorRegionsDivide() {
        let book = CGSize(width: 740, height: 680)
        XCTAssertTrue(SplitFrames.divides(CGRect(x: 324, y: 0, width: 14, height: 680), size: book))
        XCTAssertTrue(SplitFrames.divides(CGRect(x: 0, y: 350, width: 740, height: 12), size: book))
        // Reported by iPadOS 27.1 on an iPad in landscape.
        let iPad = CGSize(width: 1180, height: 670.5)
        XCTAssertFalse(SplitFrames.divides(CGRect(x: 0, y: -86, width: 32, height: 820), size: iPad))
        XCTAssertFalse(SplitFrames.divides(CGRect(x: 1148, y: -86, width: 32, height: 820), size: iPad))
    }

    func testTabletopAndKeyboard() throws {
        let fold = CGRect(x: 0, y: 350, width: 740, height: 12)
        let layout = try XCTUnwrap(SplitFrames.resolve(size: CGSize(width: 740, height: 730), division: fold))
        XCTAssertLessThan(layout.preview.maxY, fold.minY)
        XCTAssertGreaterThan(layout.source.minY, fold.maxY)
        XCTAssertNil(SplitFrames.resolve(size: CGSize(width: 740, height: 450), division: fold))
    }
}

extension PreviewPolicyTests {
    /// Every formula must reach KaTeX exactly as written; other dollars stay text.
    @MainActor
    private func checkMath(in view: WKWebView) async throws {
        let script = """
            renderMarkdown(input); await window.renderReady;
            return {tex: Array.from(document.querySelectorAll('annotation')).map(e => e.textContent.trim()),
                    display: document.querySelectorAll('.katex-display').length,
                    errors: document.querySelectorAll('.katex-error').length,
                    headings: document.querySelectorAll('#content > h1, #content > h2').length,
                    text: document.getElementById('content').innerText.trim()}
            """
        let cases: [(source: String, tex: [String], display: Int)] = [
            (#"$$\begin{pmatrix} a & b \\ c & d \end{pmatrix}$$"#, [#"\begin{pmatrix} a & b \\ c & d \end{pmatrix}"#], 1),
            (#"Inline $x\,dx$, $a_1 * b_1 * c_1$ and $\{a\}$."#, [#"x\,dx"#, "a_1 * b_1 * c_1", #"\{a\}"#], 0),
            ("where\n$$\na\n=\n- b\n$$\nend\n\n# Title", ["a\n=\n- b"], 1),
            // KaTeX refuses "#", but it must not become a heading.
            ("$$\n# c\n$$\n\n# Title", [], 0),
            ("> $$\n> x \\\\\n> y\n> $$", ["x \\\\\ny"], 1),
            ("- item\n  $$\n  x\n  $$", ["x"], 1),
            ("Text $$x$$ text", ["x"], 1),
            (#"\\(a+b\\) and \\[c\\]"#, ["a+b", "c"], 1),
            (#"$\text{\$5}$"#, [#"\text{\$5}"#], 0),
            ("| a |\n|---|\n| $x_1$ |", ["x_1"], 0),
            ("$5 and $10, $HOME and $PATH", [], 0),
            (#"\$a\$ \[b\] \(c\)"#, [], 0),
            ("`$x$`\n\n```\n$$\ny\n$$\n```\n\n    $z$", [], 0),
            ("$$\nnot closed\n\n# Title", [], 0),
            ("$$ $$\n\n$$$$", [], 0),
        ]
        for item in cases {
            let value = try await view.callAsyncJavaScript(script, arguments: ["input": item.source], in: nil, contentWorld: .page)
            let result = try XCTUnwrap(value as? [String: Any])
            XCTAssertEqual(result["tex"] as? [String], item.tex, item.source)
            XCTAssertEqual(result["display"] as? Int, item.display, item.source)
            XCTAssertEqual(result["headings"] as? Int, MarkdownOutline.headings(in: item.source).count, item.source)
            if !item.source.contains("# c") { XCTAssertEqual(result["errors"] as? Int, 0, item.source) }
            if item.source.hasPrefix("$5") { XCTAssertEqual(result["text"] as? String, item.source) }
        }
        let macro = try await view.callAsyncJavaScript(
            #"renderMarkdown('$\\gdef\\foo{\\mathbb{R}}$ then $\\foo$'); await window.renderReady; return document.querySelectorAll('.katex-html')[1].textContent"#,
            arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(macro as? String, "R", "A macro applies to the next formulas")
        let many = try await view.callAsyncJavaScript(
            "renderMarkdown('$x$ '.repeat(10001)); await window.renderReady; return document.querySelectorAll('.katex').length",
            arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(many as? Int, 10000, "Later formulas stay as source")
        let escaped = try await view.evaluateJavaScript(#"renderMarkdown('$<img src=x onerror=alert(1)>$'); document.querySelector('#content img') === null"#)
        XCTAssertEqual(escaped as? Bool, true)
    }

    /// Footnotes, GitHub alerts and wiki links.
    @MainActor
    private func checkExtensions(in view: WKWebView) async throws {
        let cases: [(source: String, check: String)] = [
            ("a[^1]\n\n[^1]: note", "c.querySelector('.footnotes li').id === 'fn1' && c.querySelector('sup a').hash === '#fn1'"),
            ("x^[2]", "c.textContent.trim() === 'x^[2]'"),
            ("> [!WARNING]\n> Hot", "c.querySelector('.markdown-alert-warning').children.length === 2 && !c.querySelector('blockquote')"),
            ("> [!TIP]", "c.querySelector('blockquote').textContent.trim() === '[!TIP]'"),
            ("> [!OTHER]\n> a", "!!c.querySelector('blockquote')"),
            ("[[My Note|label]]", "c.querySelector('a').href === 'mddoc://open/?path=My%2520Note.md' && c.textContent.trim() === 'label'"),
            ("[[#A title]]\n\n# A title", "c.querySelector('a').getAttribute('href') === '#a-title'"),
            ("![[pic.png]]", "c.querySelector('img').src.startsWith('mdasset:')"),
            ("[[javascript:alert(1)]]", "c.querySelector('a').protocol === 'mddoc:'"),
            ("[[1]](https://example.org)", "c.querySelector('a').href === 'https://example.org/' && c.textContent.trim() === '[1]'"),
            ("if [[ -f x ]]; `[[a]]`", "!c.querySelector('a')"),
            ("---\na: 1\n---\n# T\n\n```js\nx\n```", "c.querySelector('h1').dataset.line === '3' && c.querySelector('pre[data-line]').dataset.line === '5'"),
        ]
        for item in cases {
            let value = try await view.callAsyncJavaScript(
                "renderMarkdown(input, 'ask'); await window.renderReady; const c = document.getElementById('content'); return \(item.check)",
                arguments: ["input": item.source], in: nil, contentWorld: .page)
            XCTAssertEqual(value as? Bool, true, item.source)
        }
        // The outline numbers the same headings: see testFootnoteAboveARuleIsNotAHeading.
        for item in EditorAssistTests.footnotes {
            let titles = try await view.callAsyncJavaScript(
                "renderMarkdown(input); await renderReady; return [...document.querySelectorAll('[data-slug]')].map(h => h.textContent)",
                arguments: ["input": item.source], in: nil, contentWorld: .page)
            XCTAssertEqual(titles as? [String], item.titles, item.source)
        }
        // A heading chosen in the outline stays in place during the next render.
        let kept = try await view.callAsyncJavaScript("""
            const text = Array.from({length: 60}, (_, i) => '# H' + i + '\\n\\ntext').join('\\n\\n');
            renderMarkdown(text); await renderReady;
            scrollToLine(20);
            const editor = scrollY;
            scrollToHeadingIndex(40);
            const heading = scrollY;
            renderMarkdown(text + 'x'); await renderReady;
            return editor > 0 && heading > editor && Math.abs(scrollY - heading) < 2;
            """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(kept as? Bool, true, "The preview went back to the editor's line")
        // Diagrams drawn again above it do not move it either, even near the end of the page.
        let drift = try await view.callAsyncJavaScript("""
            const graph = '```mermaid\\ngraph TD\\n' + Array.from({length: 12}, (_, i) => `A${i}-->A${i + 1}`).join('\\n') + '\\n```\\n\\n';
            const text = '# top\\n\\n' + graph + graph + '# Last\\n\\n' + 'x\\n\\n'.repeat(15);
            renderMarkdown(text); await renderReady;
            scrollToHeadingIndex(1);
            const y = scrollY;
            renderMarkdown(text + 'y'); renderMarkdown(text + 'yz'); await renderReady;
            return y > 0 ? Math.abs(scrollY - y) : -1;
            """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(try XCTUnwrap(drift as? Double), 0, accuracy: 2)
        // A place reached without any gesture is kept too, not the one of an earlier render.
        let moved = try await view.callAsyncJavaScript("""
            const text = 'line\\n\\n'.repeat(200);
            stopFollowingEditor();
            renderMarkdown(text); await renderReady;
            scrollTo(0, 800);
            renderMarkdown(text + '```js\\nlet a = 1\\n```'); await renderReady;
            return scrollY;
            """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(try XCTUnwrap(moved as? Double), 800, accuracy: 2)
        // Plain text has no block positions: its lines share the height.
        let plain = try await view.callAsyncJavaScript("""
            renderMarkdown('one line'); await renderReady;
            renderPlain(Array.from({length: 300}, (_, i) => 'line ' + i).join('\\n'));
            scrollToLine(150);
            return scrollY / document.documentElement.scrollHeight;
            """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(try XCTUnwrap(plain as? Double), 0.5, accuracy: 0.05)
    }
}
