import SwiftUI
import WebKit
import XCTest
@testable import MarkdownViewer

private struct SplitFixture: View {
    @State private var draft = "# Hello"
    var body: some View {
        AdaptiveSplitView(editor: MarkdownEditor(text: $draft),
                          preview: MarkdownViewer.WebView(markdown: draft))
    }
}

@MainActor
final class AdaptiveSplitTests: XCTestCase {
    func testResizingKeepsEditorAndDraft() async throws {
        let host = UIHostingController(rootView: SplitFixture())
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let container = UIViewController()
        window.rootViewController = container
        window.isHidden = false
        defer { window.isHidden = true }
        container.addChild(host)
        container.view.addSubview(host.view)
        host.didMove(toParent: container)
        func resize(_ width: CGFloat) async throws {
            host.view.frame = CGRect(x: 0, y: 0, width: width, height: 600)
            host.view.layoutIfNeeded()
            try await Task.sleep(nanoseconds: 200_000_000)
        }
        func editor(_ view: UIView) -> UITextView? {
            if let text = view as? UITextView, text.delegate is MarkdownEditor.Coordinator { return text }
            for child in view.subviews {
                if let result = editor(child) { return result }
            }
            return nil
        }
        func preview(_ view: UIView) -> WKWebView? {
            if let web = view as? WKWebView { return web }
            for child in view.subviews {
                if let result = preview(child) { return result }
            }
            return nil
        }
        try await resize(780)
        let web = try XCTUnwrap(preview(host.view))
        func waitForTitle(_ expected: String) async throws {
            for _ in 0..<600 {
                let title = try? await web.evaluateJavaScript("document.querySelector('h1')?.textContent") as? String
                if title == expected { return }
                try await Task.sleep(nanoseconds: 50_000_000)
            }
            XCTFail("Missing preview title: \(expected)")
        }
        try await waitForTitle("Hello")
        let original = try XCTUnwrap(editor(host.view))
        XCTAssertLessThan(original.bounds.width, 500)
        original.selectedRange = NSRange(location: original.text.utf16.count, length: 0)
        original.insertText(" Duo")
        try await waitForTitle("Hello Duo")
        let selection = original.selectedRange
        try await resize(360)
        XCTAssertTrue(editor(host.view) === original)
        XCTAssertEqual(original.bounds.width, 360, accuracy: 1)
        original.insertText("!")
        let afterEdit = original.selectedRange
        XCTAssertEqual(afterEdit.location, selection.location + 1)
        try await resize(780)
        XCTAssertTrue(preview(host.view) === web)
        try await waitForTitle("Hello Duo!")
        XCTAssertTrue(editor(host.view) === original)
        XCTAssertEqual(original.selectedRange, afterEdit)
        XCTAssertEqual(original.text, "# Hello Duo!")
    }

    func testTypingHelpInTheEditor() async throws {
        final class Box { var text = "é🐈\n- a" }
        let box = Box()
        let host = UIHostingController(rootView: MarkdownEditor(text: Binding(get: { box.text }, set: { box.text = $0 })))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        host.view.layoutIfNeeded()
        func find(_ view: UIView) -> UITextView? { (view as? UITextView) ?? view.subviews.lazy.compactMap(find).first }
        let view = try XCTUnwrap(find(host.view))
        // Typing asks the delegate first; insertText called from code does not.
        func type(_ text: String) {
            let range = view.selectedRange
            if view.delegate?.textView?(view, shouldChangeTextIn: range, replacementText: text) != false { view.insertText(text) }
        }
        XCTAssertTrue(view.becomeFirstResponder())
        view.selectedRange = NSRange(location: view.text.utf16.count, length: 0)
        type("\n")
        type("(")
        type("b")
        type(")")
        XCTAssertEqual(view.text, "é🐈\n- a\n- (b)")
        XCTAssertEqual(box.text, view.text)
        XCTAssertEqual(view.selectedRange.location, view.text.utf16.count)
        view.undoManager?.undo()
        XCTAssertNotEqual(view.text, "é🐈\n- a\n- (b)")

        // Only typing surrounds the selection, not a paste nor Replace in the find bar.
        func select() {
            view.text = "word"
            view.selectedRange = NSRange(location: 0, length: 4)
        }
        select()
        type("*")
        XCTAssertEqual(view.text, "*word*")
        select()
        UIPasteboard.general.string = "*"
        view.paste(nil)
        for _ in 0..<100 where view.text == "word" { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertEqual(view.text, "*")
        XCTAssertEqual(box.text, "*")
        XCTAssertEqual(view.selectedRange, NSRange(location: 1, length: 0))
        select()
        view.resignFirstResponder()
        type("*")
        XCTAssertEqual(view.text, "*")
    }
}
