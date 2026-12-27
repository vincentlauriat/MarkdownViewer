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

    /// The page is laid out for the paper, not for the screen: a phone and a wide
    /// iPad window give the same PDF, and the preview is left as it was.
    func testExportHasTheWidthOfThePaper() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let prose = String(repeating: "Some words to fill a line of text. ", count: 12)
        let body = (0..<40).map { "Paragraph \($0). \(prose)" }.joined(separator: "\n\n")
        let wide = "| " + (0..<14).map { "Column \($0)" }.joined(separator: " | ") + " |\n"
            + "|" + String(repeating: "---|", count: 14) + "\n"
            + "| " + (0..<14).map { "value\($0)" }.joined(separator: " | ") + " |"
        let markdown = "# Exported\n\n\(body)\n\n```mermaid\ngraph LR\n  A[Start] --> B[End]\n```\n\n\(wide)\n\nLast marker"
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        var pages: [Int] = [], heights: [CGFloat] = [], lines: [String] = []
        for (width, scale) in [(390.0, 1.0), (390.0, 2.0), (1000.0, 1.0)] {
            let host = UIHostingController(rootView: MarkdownViewer.WebView(markdown: markdown))
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: width, height: 700)
            window.rootViewController = host
            window.isHidden = false
            defer { window.isHidden = true }
            host.view.layoutIfNeeded()
            func find(_ view: UIView) -> WKWebView? {
                (view as? WKWebView) ?? view.subviews.lazy.compactMap(find).first
            }
            let web = try XCTUnwrap(find(host.view))
            func evaluate(_ script: String) async -> Any? { try? await web.evaluateJavaScript(script) }
            for _ in 0..<600 {
                if await evaluate("document.querySelector('.mermaid svg') != null") as? Bool == true { break }
                try await Task.sleep(nanoseconds: 50_000_000)
            }
            let state = "[innerWidth, document.body.offsetWidth, document.body.offsetHeight, scrollY, visualViewport.scale]"
            // Zoomed in and moved aside, the preview comes back to the same place.
            // The page may still be setting its own scale: ask until it holds.
            for _ in 0..<40 where scale > 1 {
                if await evaluate("visualViewport.scale") as? Double == scale { break }
                web.scrollView.setZoomScale(scale, animated: false)
                try await Task.sleep(nanoseconds: 200_000_000)
            }
            try await Task.sleep(nanoseconds: 300_000_000)
            _ = await evaluate("scrollTo(0, 900)")
            try await Task.sleep(nanoseconds: 300_000_000)
            if scale > 1 { web.scrollView.contentOffset.x = 160 }
            try await Task.sleep(nanoseconds: 300_000_000)
            let place = web.scrollView.contentOffset
            XCTAssertEqual(place.x, scale > 1 ? 160 : 0)
            let beforeExport = await evaluate(state) as? [Double]
            let before = try XCTUnwrap(beforeExport)
            XCTAssertEqual(before[3...], [900, scale])

            let output = folder.appendingPathComponent("\(Int(width))-\(Int(scale)).pdf")
            try await PreviewPDF.write({ web }, to: output)
            try await Task.sleep(nanoseconds: 1_000_000_000)
            let afterExport = await evaluate(state) as? [Double]
            let after = try XCTUnwrap(afterExport)
            XCTAssertEqual(after, before, "preview left as it was")
            XCTAssertEqual(web.scrollView.contentOffset.x, place.x, accuracy: 1)
            XCTAssertEqual(web.scrollView.contentOffset.y, place.y, accuracy: 1)
            XCTAssertEqual(web.superview?.subviews.count, 1, "cover removed")

            let document = try XCTUnwrap(PDFDocument(url: output))
            let start = try XCTUnwrap(document.findString("Paragraph 0.", withOptions: []).first)
            let page = try XCTUnwrap(start.pages.first)
            let line = start.bounds(for: page)
            // Inside the margins, 12 pt text: 16 CSS pixels at 96 per inch.
            XCTAssertEqual(line.minX, 36, accuracy: 1)
            heights.append(line.height)
            start.extendForLineBoundaries()
            lines.append(start.string ?? "")
            pages.append(document.pageCount)
            XCTAssertFalse(document.findString("Last marker", withOptions: []).isEmpty)
        }
        XCTAssertEqual(Set(pages).count, 1, "\(pages)")
        XCTAssertEqual(Set(lines).count, 1, "\(lines)")
        XCTAssertLessThan(heights.max()! - heights.min()!, 0.5)
        XCTAssertLessThan(heights[0], 18, "text at its nominal size")
    }

    /// Paper does not scroll: long code wraps, a wide table shrinks to the page, and the
    /// link that copies a code block stays on the screen.
    func testExportFitsWideContentInThePage() async throws { try await checkWideContent(printed: false) }

    func testPrintFitsWideContentInThePage() async throws { try await checkWideContent(printed: true) }

    private func checkWideContent(printed: Bool) async throws {
        let columns = printed ? 7 : 10
        let code = "let start = 1; " + String(repeating: "call(argument); ", count: 30) + "codeEnd()"
        let table = "| " + (0..<columns).map { "Heading\($0)" }.joined(separator: " | ") + " | TableEnd |\n"
            + "|" + String(repeating: "---|", count: columns + 1) + "\n"
            + "| " + (0..<columns).map { "value\($0)" }.joined(separator: " | ") + " | CellEnd |"
        // Too many columns even at the smallest size: words break, nothing is lost.
        let huge = "|" + String(repeating: " Column |", count: 24) + " Ω |\n|" + String(repeating: "---|", count: 25)
        let text = "# Wide\n\n```swift\n\(code)\n```\n\n\(table)\n\n\(huge)\n\n| Small | Fits |\n|---|---|\n| one | two |\n\nLast marker"
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let host = UIHostingController(rootView: MarkdownViewer.WebView(markdown: text))
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 700)
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        host.view.layoutIfNeeded()
        func find(_ view: UIView) -> WKWebView? {
            (view as? WKWebView) ?? view.subviews.lazy.compactMap(find).first
        }
        let web = try XCTUnwrap(find(host.view))
        var link: String?
        for _ in 0..<600 where link == nil {
            link = try? await web.evaluateJavaScript("document.querySelector('.code-tools-row a').textContent") as? String
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        let copy = try XCTUnwrap(link)
        _ = try await web.evaluateJavaScript("document.getElementById('content').classList.add('code-tools'); 0")
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("wide.pdf")
        try? FileManager.default.removeItem(at: output)
        if printed {
            _ = try await web.evaluateJavaScript(PreviewPDF.fitPrint)
            let sheet = CGRect(origin: .zero, size: PreviewPDF.paperSize)
            let renderer = UIPrintPageRenderer()
            renderer.addPrintFormatter(web.viewPrintFormatter(), startingAtPageAt: 0)
            renderer.setValue(sheet, forKey: "paperRect")
            renderer.setValue(sheet.insetBy(dx: 36, dy: 36), forKey: "printableRect")
            try UIGraphicsPDFRenderer(bounds: sheet).writePDF(to: output) { context in
                for page in 0..<renderer.numberOfPages {
                    context.beginPage()
                    renderer.drawPage(at: page, in: sheet)
                }
            }
        } else {
            try await PreviewPDF.write({ web }, to: output)
        }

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
}
