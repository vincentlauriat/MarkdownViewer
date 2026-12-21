import XCTest
@testable import MarkdownViewer

final class WebPipelineTests: XCTestCase {

    // MARK: - encodeForJS

    func testEncodeSimpleString() {
        XCTAssertEqual(WebPipeline.encodeForJS("hello"), "\"hello\"")
    }

    func testEncodeEmptyString() {
        XCTAssertEqual(WebPipeline.encodeForJS(""), "\"\"")
    }

    func testEncodeEscapesQuotesAndBackslashes() {
        let encoded = WebPipeline.encodeForJS(#"say "hi" \ bye"#)
        XCTAssertEqual(encoded, #""say \"hi\" \\ bye""#)
    }

    func testEncodeEscapesNewlines() {
        let encoded = WebPipeline.encodeForJS("line1\nline2")
        XCTAssertEqual(encoded, #""line1\nline2""#)
        XCTAssertFalse(encoded.contains("\n"), "raw newlines would break the JS injection")
    }

    func testEncodePreservesUnicode() {
        let encoded = WebPipeline.encodeForJS("héllo 🚀 中文")
        XCTAssertTrue(encoded.contains("héllo"))
        XCTAssertTrue(encoded.contains("🚀"))
        XCTAssertTrue(encoded.contains("中文"))
    }

    func testEncodedPayloadRoundTripsThroughJSONDecoding() throws {
        let original = "# Title\n\n```swift\nlet x = \"1\"\n```\n"
        let encoded = WebPipeline.encodeForJS(original)
        let decoded = try JSONSerialization.jsonObject(
            with: Data(encoded.utf8), options: [.fragmentsAllowed]
        ) as? String
        XCTAssertEqual(decoded, original)
    }

    // MARK: - hasFrontmatter

    func testDetectsClosedFrontmatter() {
        XCTAssertTrue(WebPipeline.hasFrontmatter("---\ntitle: Test\n---\n# Body"))
    }

    func testDetectsFrontmatterWithTrailingSpacesOnDelimiters() {
        XCTAssertTrue(WebPipeline.hasFrontmatter("--- \ntitle: Test\n  ---  \nbody"))
    }

    func testRejectsPlainDocument() {
        XCTAssertFalse(WebPipeline.hasFrontmatter("# Just a heading\n\nSome text."))
    }

    func testRejectsUnclosedFrontmatter() {
        XCTAssertFalse(WebPipeline.hasFrontmatter("---\ntitle: Test\nno closing delimiter"))
    }

    func testRejectsFrontmatterNotOnFirstLine() {
        XCTAssertFalse(WebPipeline.hasFrontmatter("\n---\ntitle: Test\n---\n"))
    }

    func testRejectsEmptyDocument() {
        XCTAssertFalse(WebPipeline.hasFrontmatter(""))
    }

    func testHorizontalRuleAloneIsNotFrontmatter() {
        XCTAssertFalse(WebPipeline.hasFrontmatter("some text\n\n---\n\nmore text"))
    }
}

final class DocumentReloadTests: XCTestCase {
    func testNativeSaveAndExternalChanges() throws {
        let local = MarkdownDocument(text: "draft")
        let disk = MarkdownDocument(text: "external")
        XCTAssertEqual(local.reloadDecision(disk: local, edited: true), .ignore)
        XCTAssertEqual(local.reloadDecision(disk: disk, edited: false), .reload)
        XCTAssertEqual(local.reloadDecision(disk: disk, edited: true), .confirm)
        XCTAssertEqual(local.reloadDecision(disk: disk, edited: true, confirmed: true), .reload)
    }

    func testEncodingAndLineEndings() throws {
        for prefix in ["", "\u{feff}"] {
            for newline in ["\n", "\r\n"] {
                let input = prefix + "é" + newline + "# 🐈"
                var document = try MarkdownDocument(data: Data(input.utf8))
                XCTAssertEqual(document.text, "é\n# 🐈")
                XCTAssertEqual(document.encoded, Data(input.utf8))
                document.text += "\nlast"
                XCTAssertEqual(document.encoded, Data((input + newline + "last").utf8))
            }
        }
        let mixed = Data("a\r\nb\nc\r\n".utf8)
        XCTAssertEqual(try MarkdownDocument(data: mixed).encoded, mixed)
        XCTAssertThrowsError(try MarkdownDocument(data: Data([0xff])))
    }

    func testFrontmatterIsConsistentAcrossViews() {
        for newline in ["\n", "\r\n"] {
            let input = ["--- ", "title: 👋", "---", "# Hello"].joined(separator: newline)
            XCTAssertTrue(WebPipeline.hasFrontmatter(input))
            XCTAssertEqual(MarkdownOutline.stripFrontmatter(input), "# Hello")
            XCTAssertEqual(MarkdownOutline.headings(in: input).map(\.title), ["Hello"])
        }
        XCTAssertEqual(MarkdownOutline.stripFrontmatter("---\n---\n# Body\n---\n"), "# Body\n---\n")
    }

    func testOutlineMenuKeepsTheTopLevelsThatFit() {
        func headings(_ levels: [Int]) -> [OutlineHeading] {
            levels.enumerated().map { OutlineHeading(id: $0.offset, level: $0.element, title: "\($0.offset)") }
        }
        // Within the limit: everything.
        var result = MarkdownOutline.menuEntries(headings([1, 2, 3]), limit: 3)
        XCTAssertEqual(result.shown.map(\.id), [0, 1, 2])
        XCTAssertEqual(result.hidden, 0)
        // Levels 1 and 2 fit, level 3 does not: ids stay those of the document.
        let mixed = headings([1, 2, 3, 3, 2, 3, 3, 1, 2, 3])
        result = MarkdownOutline.menuEntries(mixed, limit: 5)
        XCTAssertEqual(result.shown.map(\.id), [0, 1, 4, 7, 8])
        XCTAssertEqual(result.hidden, 5)
        // Even the top level does not fit: the first ones, in order.
        result = MarkdownOutline.menuEntries(headings(Array(repeating: 2, count: 7)), limit: 4)
        XCTAssertEqual(result.shown.map(\.id), [0, 1, 2, 3])
        XCTAssertEqual(result.hidden, 3)
        // One title, then many sections: the title and as many sections as fit.
        result = MarkdownOutline.menuEntries(headings([1] + Array(repeating: 2, count: 300)), limit: 200)
        XCTAssertEqual(result.shown.count, 200)
        XCTAssertEqual(result.shown.first?.level, 1)
        XCTAssertEqual(result.shown.last?.id, 199)
        XCTAssertEqual(result.hidden, 101)
        // Levels that are not contiguous: h2 first, then h4 in order.
        result = MarkdownOutline.menuEntries(headings([2, 4, 4, 2, 4]), limit: 3)
        XCTAssertEqual(result.shown.map(\.id), [0, 1, 3])
        // A negative limit is an empty menu, not a crash.
        XCTAssertEqual(MarkdownOutline.menuEntries(headings([1, 2]), limit: -1).shown.count, 0)
    }
}
