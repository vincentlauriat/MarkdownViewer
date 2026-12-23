import PDFKit
import SwiftUI
import WebKit
import XCTest
@testable import MarkdownViewer

@MainActor
final class ExportPDFTests: XCTestCase {
    /// The actions menu posts the export: the PDF lands in a temporary file, on white
    /// paper even in dark mode, and the share sheet opens with it.
    func testExportOpensShareSheetWithWhitePDF() async throws {
        let commands = NotificationCenter()
        let lines = (0..<60).map { "Paragraph \($0) of the exported text." }.joined(separator: "\n\n")
        let preview = MarkdownViewer.WebView(markdown: "# Exported\n\n\(lines)\n\nLast marker", commands: commands)
        let host = UIHostingController(rootView: preview)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = .dark
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        host.view.frame = CGRect(x: 0, y: 0, width: 390, height: 700)
        host.view.layoutIfNeeded()

        func find(_ view: UIView) -> WKWebView? {
            if let web = view as? WKWebView { return web }
            for child in view.subviews { if let web = find(child) { return web } }
            return nil
        }
        let web = try XCTUnwrap(find(host.view))
        func evaluate(_ script: String) async -> Any? { try? await web.evaluateJavaScript(script) }
        for _ in 0..<600 {
            if await evaluate("document.querySelector('h1')?.textContent") as? String == "Exported",
               await evaluate("document.body.dataset.theme") as? String == "dark" { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        let themeBefore = await evaluate("document.body.dataset.theme") as? String
        XCTAssertEqual(themeBefore, "dark")

        let exports = FileManager.default.temporaryDirectory.appendingPathComponent("Export", isDirectory: true)
        try? FileManager.default.removeItem(at: exports)
        commands.post(name: .exportPDFActiveDocument, object: nil)
        // A second request while the first runs is ignored: no second sheet.
        commands.post(name: .exportPDFActiveDocument, object: nil)
        for _ in 0..<400 where !(host.presentedViewController is UIActivityViewController) {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        let sheet = try XCTUnwrap(host.presentedViewController as? UIActivityViewController, "share sheet")
        XCTAssertNil(sheet.presentedViewController)
        let folders = try FileManager.default.contentsOfDirectory(at: exports, includingPropertiesForKeys: nil)
        XCTAssertEqual(folders.count, 1, "one export")
        let output = try XCTUnwrap(folders.first).appendingPathComponent(String(localized: "Untitled") + ".pdf")

        let document = try XCTUnwrap(PDFDocument(url: output))
        let text = try XCTUnwrap(document.string)
        XCTAssertTrue(text.contains("Exported") && text.contains("Paragraph 30") && text.contains("Last marker"))
        let page = try XCTUnwrap(document.page(at: 0))
        let size = page.bounds(for: .mediaBox).size
        XCTAssertTrue([CGSize(width: 595, height: 842), CGSize(width: 612, height: 792)].contains(size), "\(size)")

        let width = Int(size.width), height = Int(size.height)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = try XCTUnwrap(CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.drawPDFPage(try XCTUnwrap(page.pageRef))
        var dark = 0, total = 0
        for y in stride(from: 40, to: height - 40, by: 2) {
            for x in stride(from: 40, to: width - 40, by: 2) {
                let i = (y * width + x) * 4
                total += 1
                if (Int(pixels[i]) + Int(pixels[i + 1]) + Int(pixels[i + 2])) / 3 < 100 { dark += 1 }
            }
        }
        let share = Double(dark) / Double(total)
        XCTAssertGreaterThan(share, 0.001, "dark text")
        XCTAssertLessThan(share, 0.1, "white paper")

        // Closing the sheet removes the file.
        sheet.completionWithItemsHandler?(nil, false, nil, nil)
        host.dismiss(animated: false)
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.deletingLastPathComponent().path))

        // The window keeps its theme once the export is done.
        let themeAfter = await evaluate("document.body.dataset.theme") as? String
        XCTAssertEqual(themeAfter, "dark")
    }
}
