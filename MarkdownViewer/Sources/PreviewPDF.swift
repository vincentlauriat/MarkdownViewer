import WebKit

/// Capture a finite set of rectangles. NSPrintOperation can report an endless
/// page range when a split preview is hosted in a background window.
///
/// The page is drawn in the light theme for the time of the capture.
///
/// The view is only borrowed between steps: when the page blocks, the preview
/// releases it to stop its process, and the export must not keep it alive.
@MainActor
enum PreviewPDF {
    static func write(_ page: @escaping () -> WKWebView?, to url: URL) async throws {
        guard let coordinator = page()?.navigationDelegate as? WebView.Coordinator else {
            throw CocoaError(.fileWriteUnknown)
        }
        coordinator.flushPending()
        coordinator.holdPaper()
        defer { coordinator.releasePaper() }
        guard let generation = coordinator.settledGeneration else { throw CocoaError(.fileWriteUnknown) }
        try await withCheckedThrowingContinuation { (next: CheckedContinuation<Void, Error>) in
            guard let web = page() else { return next.resume(throwing: CocoaError(.fileWriteUnknown)) }
            web.whenPreviewReady(includingImages: true, onPaper: true) { next.resume(with: $0) }
        }
        guard let (viewWidth, zoom) = page().map({ ($0.bounds.width, $0.pageZoom) }) else {
            throw CocoaError(.fileWriteUnknown)
        }
        #if os(macOS)
        let paper = NSPrintInfo.shared.paperSize
        let width = viewWidth
        let fitPaper = ""
        defer {
            // Wrapped code changes the height of the page: go back to the same line.
            page()?.evaluateJavaScript("""
                setPaper(false);
                if (window.screenScroll) { scrollTo(...screenScroll); delete window.screenScroll; }
                """)
        }
        #else
        // A phone screen is much narrower than paper: lay the page out at the width
        // of the sheet, 96 CSS pixels per inch, so that text prints at its nominal size.
        let paper = paperSize
        let width = ((paper.width - 72) * 96 / 72).rounded()
        // The side padding of the page follows the screen, and the sheet has its margins.
        let fitPaper = """
            document.documentElement.style.width = '\(Int(width))px';
            document.body.style.paddingInline = '0';
            """
        let cover = page().flatMap(coverScreen)
        let place = page().map { ($0.scrollView.contentSize, $0.scrollView.contentOffset, $0.scrollView.zoomScale) }
        defer {
            let restore = """
                setPaper(false);
                document.documentElement.style.width = document.body.style.paddingInline = '';
                scrollTo(0, window.screenScroll?.[1] || 0);
                """
            if let web = page() {
                web.evaluateJavaScript(restore) { [weak web] _, _ in
                    Task { [weak web] in
                        // A script can neither zoom the page nor move it sideways, and the
                        // change of width may reset both, even a little after the script ran:
                        // put the view back itself, until it stays there.
                        var steady = 0
                        for _ in 0..<24 where steady < 6 {
                            guard let place, let view = web?.scrollView else { break }
                            if view.zoomScale != place.2 { view.setZoomScale(place.2, animated: false) }
                            if view.contentSize == place.0, view.contentOffset != place.1 {
                                view.contentOffset = place.1
                            }
                            let same = view.contentSize == place.0 && view.contentOffset == place.1
                            steady = same ? steady + 1 : 0
                            try? await Task.sleep(nanoseconds: 25_000_000)
                        }
                        cover.map(uncoverScreen)
                    }
                }
            } else {
                cover.map(uncoverScreen)
            }
        }
        #endif
        guard width > 0, paper.width > 72, paper.height > 72, zoom > 0 else {
            throw CocoaError(.fileWriteUnknown)
        }
        let scale = (paper.width - 72) / width
        let limit = (paper.height - 72) / (scale * zoom)
        // Break before a line of text or a figure crossing a page boundary.
        // Oversized elements may span several pages.
        let script = """
        (() => {
            window.screenScroll = [scrollX, scrollY];
            \(fitPaper)
            setPaper(true);
            const bottom = document.body.getBoundingClientRect().bottom + scrollY;
            const step = Math.floor(\(limit));
            if (!(step > 0 && bottom > 0 && bottom <= step * 2000)) return [];
            const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
            const range = document.createRange();
            const boxes = [];
            for (let node; (node = walker.nextNode());) {
                range.selectNodeContents(node);
                for (const rect of range.getClientRects()) boxes.push(rect);
            }
            for (const el of document.querySelectorAll('img,svg')) boxes.push(el.getBoundingClientRect());
            boxes.sort((a,b) => a.top - b.top);
            const edges = [0];
            let i = 0;
            while (edges.at(-1) < bottom && edges.length <= 2000) {
                const start = edges.at(-1);
                let end = Math.min(start + step, Math.ceil(bottom));
                while (i < boxes.length && boxes[i].top + scrollY < end) {
                    const box = boxes[i++];
                    const top = Math.floor(box.top + scrollY);
                    if (box.bottom + scrollY > end && top > start && box.height < step) {
                        end = top;
                        break;
                    }
                }
                edges.push(end);
            }
            return edges.at(-1) >= bottom ? edges : [];
        })()
        """
        guard let edges = try await evaluate(page, script) as? [Double], edges.count >= 2 else {
            throw CocoaError(.fileWriteUnknown)
        }
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: paper)
        guard let consumer = CGDataConsumer(data: data),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        for (start, end) in zip(edges, edges.dropFirst()) {
            let config = WKPDFConfiguration()
            let rect = CGRect(x: 0, y: start * zoom, width: width, height: (end - start) * zoom)
            config.rect = rect
            let slice = try await pdf(page, config)
            #if os(macOS)
            let sameWidth = page()?.bounds.width == viewWidth
            #else
            let sameWidth = true  // the layout does not depend on the screen
            #endif
            guard let web = page(), sameWidth, web.pageZoom == zoom,
                  web.navigationDelegate === coordinator, coordinator.settledGeneration == generation,
                  let provider = CGDataProvider(data: slice as CFData),
                  let page = CGPDFDocument(provider)?.page(at: 1) else {
                throw CocoaError(.fileWriteUnknown)
            }
            context.beginPDFPage(nil)
            let frame = CGRect(x: 36, y: paper.height - 36 - rect.height * scale,
                               width: paper.width - 72, height: rect.height * scale)
            context.concatenate(page.getDrawingTransform(.mediaBox, rect: frame, rotate: 0,
                                                          preserveAspectRatio: true))
            context.drawPDFPage(page)
            context.endPDFPage()
        }
        context.closePDF()
        try (data as Data).write(to: url, options: .atomic)
    }

    /// Run before printing. WebKit lays a page out at 1.25 CSS pixels per point of paper,
    /// whatever the zoom of the window.
    static var fitPrint: String {
        #if os(macOS)
        let paperSize = NSPrintInfo.shared.paperSize
        #endif
        return "fitPrint(\(Int((paperSize.width - 72) * 1.25)))"
    }

    #if os(iOS)
    /// A picture of the preview hides the page while it has the width of the paper.
    private static func coverScreen(_ web: WKWebView) -> UIView? {
        guard let cover = web.snapshotView(afterScreenUpdates: false) else { return nil }
        cover.frame = web.frame
        cover.autoresizingMask = web.autoresizingMask
        web.superview?.addSubview(cover)
        return cover
    }

    /// WebKit draws the restored page a little after the script ran.
    private static func uncoverScreen(_ cover: UIView) {
        UIView.animate(withDuration: 0.2, delay: 0.2) { cover.alpha = 0 } completion: { _ in
            cover.removeFromSuperview()
        }
    }

    /// iOS has no page setup: US Letter where it is the norm, A4 elsewhere.
    static var paperSize: CGSize {
        let letter: Set = ["US", "CA", "MX", "PH", "CL", "CO", "VE", "GT", "PR"]
        return letter.contains(Locale.current.region?.identifier ?? "")
            ? CGSize(width: 612, height: 792) : CGSize(width: 595, height: 842)
    }
    #endif

    // The view is held only while the request is sent; WebKit fails the
    // pending request if the view is released before it answers.
    private static func evaluate(_ page: () -> WKWebView?, _ script: String) async throws -> Any? {
        try await withCheckedThrowingContinuation { (next: CheckedContinuation<Any?, Error>) in
            guard let web = page() else { return next.resume(throwing: CocoaError(.fileWriteUnknown)) }
            web.evaluateJavaScript(script) { value, error in
                if let error { next.resume(throwing: error) } else { next.resume(returning: value) }
            }
        }
    }

    private static func pdf(_ page: () -> WKWebView?, _ config: WKPDFConfiguration) async throws -> Data {
        try await withCheckedThrowingContinuation { (next: CheckedContinuation<Data, Error>) in
            guard let web = page() else { return next.resume(throwing: CocoaError(.fileWriteUnknown)) }
            web.createPDF(configuration: config) { next.resume(with: $0) }
        }
    }
}
