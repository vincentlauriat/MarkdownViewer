import os
import SwiftUI
import WebKit

#if os(macOS)
import AppKit
import UniformTypeIdentifiers
#elseif os(iOS)
import UIKit
#endif

private let log = Logger(subsystem: "com.vincent.MarkdownViewer", category: "WebView")

#if os(macOS)
struct WebView: NSViewRepresentable {
    let markdown: String
    var zoom: Double = 1.0
    var theme: RenderTheme = .auto

    var commands = NotificationCenter()
    var showFrontmatter = false
    var fileURL: URL?
    var imagePolicy: ImagePolicy = .block
    var allowHTTP = false
    var reading = StoredReading()
    var syncScroll = false

    func makeCoordinator() -> Coordinator { Coordinator(commands: commands) }

    func makeNSView(context: Context) -> NSView {
        context.coordinator.themeOverride = theme
        context.coordinator.zoom = CGFloat(zoom)
        return context.coordinator.start()
    }

    func updateNSView(_: NSView, context: Context) {
        context.coordinator.update(self)
        if context.coordinator.themeOverride != theme {
            context.coordinator.setThemeOverride(theme)
        }
        if abs(context.coordinator.zoom - CGFloat(zoom)) > 0.001 {
            context.coordinator.zoom = CGFloat(zoom)
        }
    }
}
#elseif os(iOS)
struct WebView: UIViewRepresentable {
    let markdown: String
    var zoom: Double = 1.0  // ignoré sur iOS (WKWebView.pageZoom est macOS-only)
    var theme: RenderTheme = .auto

    var commands = NotificationCenter()
    var showFrontmatter = false
    var fileURL: URL?
    var imagePolicy: ImagePolicy = .block
    var allowHTTP = false
    var reading = StoredReading()
    var syncScroll = false

    func makeCoordinator() -> Coordinator { Coordinator(commands: commands) }

    func makeUIView(context: Context) -> UIView {
        context.coordinator.themeOverride = theme
        return context.coordinator.start()
    }

    func updateUIView(_: UIView, context: Context) {
        context.coordinator.update(self)
        if context.coordinator.themeOverride != theme {
            context.coordinator.setThemeOverride(theme)
        }
        // iOS has no app-wide appearance to observe: the environment reports the switch.
        let systemDark = context.environment.colorScheme == .dark
        if context.coordinator.systemDark != systemDark {
            context.coordinator.setSystemDark(systemDark)
        }
    }
}
#endif

extension WebView {
    @MainActor fileprivate static func makeWebView(for coordinator: Coordinator) -> WKWebView {
        let config = PreviewPolicy.configuration()
        config.setURLSchemeHandler(coordinator.images, forURLScheme: "mdasset")
        config.userContentController.add(ScrollReceiver(coordinator), name: "previewScroll")
        #if os(macOS) && DEBUG
        // Web Inspector (private WebKit KVC switch) — Debug builds only.
        config.preferences.setValue(true, forKey: "developerExtrasEnabled")
        #endif

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = coordinator
        #if os(macOS)
        // --- Crash workaround (macOS 27.0 beta) ---
        // CoreAnimation aborts during scroll with "Function image_rect_blit_frag_lph
        // was not found in the library". The "_lph" variant is the half-float /
        // extended-range (EDR / wide-gamut) image-blit shader, which is missing from
        // QuartzCore's Metal library on this OS seed. Forcing the WebView layer to
        // plain 8-bit sRGB contents (no EDR, no wide gamut) routes compositing to the
        // 8-bit blit shader, which is present. The window colour space is also pinned
        // to sRGB once the view is in a window (see Coordinator.pinSRGBColorSpace).
        webView.allowsBackForwardNavigationGestures = false
        webView.layer?.contentsFormat = .RGBA8Uint
        // Second escalation (2026-07-05, seed 26A5368g): the same abort came back
        // through tone-mapped draws (`CA::CG::fill_image(... CGToneMapping ...)`) and
        // path fills, both requesting the missing `_lph` half-float variants even with
        // the sRGB/RGBA8 pinning active. Tone mapping is the remaining trigger we can
        // switch off with public API — an SDR-only markdown viewer never needs it.
        if #available(macOS 15.0, *) {
            webView.layer?.toneMapMode = .never
        }
        // Opaque layer (drawsBackground defaults to true); solid background comes from
        // the page CSS, underPageBackgroundColor fills the overscroll area on-theme.
        if #available(macOS 12.0, *) {
            let isDark = NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            webView.underPageBackgroundColor = isDark ? WebPipeline.darkBackground : .white
        }
        #else
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        #endif

        return webView
    }

    @MainActor fileprivate static func loadBundle(into webView: WKWebView) {
        guard let resources = Bundle.main.resourceURL else { return }
        let webRoot = resources.appendingPathComponent("web", isDirectory: true)
        let indexURL = webRoot.appendingPathComponent("index.html")
        guard FileManager.default.fileExists(atPath: indexURL.path) else { return }
        webView.loadFileURL(indexURL, allowingReadAccessTo: webRoot)
    }
}

extension WebView {
    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        private(set) weak var webView: WKWebView?
        #if os(macOS)
        private let container = NSView()
        var zoom: CGFloat = 1 { didSet { webView?.pageZoom = zoom } }
        #else
        private let container = UIView()
        #endif
        /// How long the page may stay blocked by one render. Shortened by the tests.
        static var renderLimit: TimeInterval = 15
        private var watchdog: Task<Void, Never>?
        private var lastRender: RenderState?
        #if os(iOS)
        private var interrupted = false
        private var backgroundToken: NSObjectProtocol?
        #endif
        private(set) var documentMarkdown: String = ""
        let images = PreviewImages()
        private var documentURL: URL?
        private var imagePolicy = ImagePolicy.block
        private var allowHTTP = false
        private var reading = StoredReading()
        private var syncScroll = false
        private var waitingScroll: ScrollPosition?
        private var scrolling = false
        private var pendingRender: Task<Void, Never>?
        private var generation = 0
        private var stops = 0
        var settledGeneration: Int? { bundleReady && pendingRender == nil ? generation : nil }
        var themeOverride: RenderTheme = .auto
        #if os(iOS)
        private(set) var systemDark: Bool?
        #endif
        /// Export and print put the page on white paper, whatever theme the window shows.
        /// Counted: an export and a print sheet can overlap.
        private var paperHolds = 0
        var paper: Bool { paperHolds > 0 }

        func holdPaper() {
            paperHolds += 1
            if paperHolds == 1 { applyTheme() }
        }

        func releasePaper() {
            guard paperHolds > 0 else { return }
            paperHolds -= 1
            if paperHolds == 0 { applyTheme() }
        }
        private var appliedTheme: String?
        let commands: NotificationCenter

        init(commands: NotificationCenter) {
            self.commands = commands
            images.onLocalFailure = { commands.post(name: .localFileBlocked, object: nil) }
        }

        private var bundleReady = false
        var lastFrontmatterVisible: Bool = false
        private var observers: [NSObjectProtocol] = []
        private var lastFindQuery: String = ""
        #if os(iOS)
        private var exporting = false
        #endif
        #if os(macOS)
        private var appearanceObservation: NSKeyValueObservation?
        #endif

        // MARK: - Page

        #if os(macOS)
        func start() -> NSView {
            installWebView()
            observeAppearance()
            observeCommands()
            return container
        }
        #else
        func start() -> UIView {
            installWebView()
            observeAppearance()
            observeCommands()
            return container
        }
        #endif

        private func installWebView() {
            let old = webView
            let new = WebView.makeWebView(for: self)
            scrolling = false
            #if os(macOS)
            new.pageZoom = zoom
            let hadFocus = (old?.window?.firstResponder as? NSView)?.isDescendant(of: container) == true
            new.autoresizingMask = [.width, .height]
            #else
            new.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            #endif
            new.frame = container.bounds
            bundleReady = false
            webView = new
            old?.navigationDelegate = nil
            old?.removeFromSuperview()
            container.addSubview(new)
            #if os(macOS)
            if hadFocus { container.window?.makeFirstResponder(new) }
            #endif
            WebView.loadBundle(into: new)
        }

        /// A blocked page answers nothing, not even its own timers. Only releasing
        /// its view stops the process, so use a new view and go straight to plain text.
        private func watch(_ webView: WKWebView) {
            let waiting = watchdog != nil && lastRender?.finished == false
            let render = RenderState()
            lastRender = render
            webView.callAsyncJavaScript("await window.renderReady", arguments: [:], in: nil, in: .page) { [weak self] _ in
                render.finished = true
                // The page moves on: give the newer render its full time.
                if let self, self.lastRender !== render, self.lastRender?.finished == false { self.startWatchdog() }
            }
            // Edits made while the page is blocked must not postpone the check.
            if !waiting { startWatchdog() }
        }

        private func stopWatchdog() {
            watchdog?.cancel()
            watchdog = nil
            lastRender = nil
        }

        private func startWatchdog() {
            watchdog?.cancel()
            watchdog = Task { [weak self] in
                // A page that still answers is only slow: check it a few times, then let it be.
                // Blocked means silent for the whole interval, not just at its end.
                for _ in 0..<4 {
                    guard self?.lastRender?.finished == false else { break }
                    let probe = RenderState()
                    #if os(iOS)
                    self?.interrupted = false
                    #endif
                    self?.webView?.evaluateJavaScript("1") { _, _ in probe.finished = true }
                    try? await Task.sleep(nanoseconds: UInt64((Self.renderLimit + 3) * 1_000_000_000))
                    guard !Task.isCancelled else { return }
                    #if os(iOS)
                    // iOS suspends the page in the background: that silence proves nothing.
                    guard self?.interrupted == false, UIApplication.shared.applicationState == .active else { continue }
                    #endif
                    guard let self, self.lastRender?.finished == false else { break }
                    if !probe.finished {
                        self.replaceBlockedPage()
                        return
                    }
                }
                self?.watchdog = nil
            }
        }

        private func replaceBlockedPage() {
            log.error("Render did not end: replacing the page")
            // The old page still reports an error once released: make it stale first.
            generation += 1
            stopWatchdog()
            stops = 2
            installWebView()
        }

        // MARK: - Theme

        func observeAppearance() {
            applyTheme()
            #if os(macOS)
            appearanceObservation = NSApp?.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in self?.applyTheme() }
            }
            #endif
        }

        func setThemeOverride(_ theme: RenderTheme) {
            themeOverride = theme
            applyTheme()
        }

        #if os(iOS)
        func setSystemDark(_ dark: Bool) {
            systemDark = dark
            applyTheme()
        }
        #endif

        private func applyTheme() {
            guard bundleReady, let webView else { return }
            // Force the view appearance for non-auto themes so the CSS
            // prefers-color-scheme media queries (github-markdown.css
            // palettes) agree with the requested theme.
            let requested = paper ? RenderTheme.light : themeOverride
            #if os(macOS)
            if let forceDark = requested.forcesDarkAppearance {
                webView.appearance = NSAppearance(named: forceDark ? .darkAqua : .aqua)
            } else {
                webView.appearance = nil
            }
            #elseif os(iOS)
            if let forceDark = requested.forcesDarkAppearance {
                webView.overrideUserInterfaceStyle = forceDark ? .dark : .light
            } else {
                webView.overrideUserInterfaceStyle = .unspecified
            }
            #endif
            let systemIsDark: Bool = {
                #if os(macOS)
                return NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                #elseif os(iOS)
                return systemDark ?? (webView.traitCollection.userInterfaceStyle == .dark)
                #endif
            }()
            let theme = requested.cssName(systemIsDark: systemIsDark)
            webView.evaluateJavaScript("window.setTheme && window.setTheme('\(theme)')") { _, error in
                if let error {
                    log.error("setTheme failed: \(error.localizedDescription, privacy: .private)")
                }
            }
            // Diagrams keep the colours they were drawn with: draw them again
            // when their palette changes (dark, or default for the others).
            let redraw = appliedTheme.map { ($0 == "dark") != (theme == "dark") } == true
                && documentMarkdown.contains("mermaid")
            appliedTheme = theme
            if redraw { flush() }
            #if os(macOS)
            // Match the opaque overscroll area to the page CSS background
            // (#ffffff light / #0d1117 dark / #f4ecd8 sepia) so the
            // rubber-band edge and any pre-paint frame stay on-theme.
            if #available(macOS 12.0, *) {
                switch theme {
                case "dark": webView.underPageBackgroundColor = WebPipeline.darkBackground
                case "sepia": webView.underPageBackgroundColor = WebPipeline.sepiaBackground
                default: webView.underPageBackgroundColor = .white
                }
            }
            #endif
        }

        // MARK: - Notifications

        func observeCommands() {
            #if os(iOS)
            backgroundToken = NotificationCenter.default.addObserver(
                forName: UIApplication.willResignActiveNotification, object: nil, queue: .main
            ) { [weak self] _ in MainActor.assumeIsolated { self?.interrupted = true } }
            #endif
            observe(.printActiveDocument) { [weak self] _ in self?.printDocument() }
            observe(.findRequest) { [weak self] note in
                // Without a query: the last one again.
                guard let info = note.userInfo, let forward = info["forward"] as? Bool else { return }
                self?.runFind(query: info["query"] as? String, forward: forward)
            }
            observe(.retryPreview) { [weak self] _ in self?.retryPreview() }
            observe(.refreshPreview) { [weak self] _ in self?.flush() }
            observe(.scrollToHeadingRequest) { [weak self] note in
                guard let index = note.userInfo?["index"] as? Int else { return }
                self?.scrollToHeading(index: index)
            }
            observe(.editorScrolled) { [weak self] note in
                guard let self, self.syncScroll, let position = note.object as? ScrollPosition else { return }
                self.waitingScroll = position
                self.sendScroll()
            }
            observe(.exportPDFActiveDocument) { [weak self] _ in self?.exportPDF() }
        }

        private func observe(_ name: Notification.Name, action: @escaping @MainActor @Sendable (Notification) -> Void) {
            let token = commands.addObserver(forName: name, object: nil, queue: .main) { note in
                Task { @MainActor in action(note) }
            }
            observers.append(token)
        }

        // MARK: - Render

        func webView(_ webView: WKWebView, didFinish _: WKNavigation!) {
            guard webView === self.webView else { return }
            bundleReady = true
            appliedTheme = nil
            applyReadingStyle()
            applyTheme()
            flush()
            #if os(macOS)
            pinSRGBColorSpace()
            #endif
        }

        /// WebKit leaves a blank page when its process crashes or is killed.
        /// Load it again, and drop to plain text if this document keeps stopping it.
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            guard webView === self.webView else { return }
            stopWatchdog()
            bundleReady = false
            pendingRender?.cancel()
            pendingRender = nil
            stops += 1
            log.error("Web content process stopped (\(self.stops))")
            if stops <= 3 {
                WebView.loadBundle(into: webView)
            } else {
                commands.post(name: .previewSimplified, object: true)
            }
        }

        private func retryPreview() {
            guard stops > 0, let webView else { return }
            stops = 0
            if bundleReady { flush() } else { WebView.loadBundle(into: webView) }
        }

        private func applyReadingStyle() {
            guard bundleReady else { return }
            webView?.evaluateJavaScript("window.setReadingStyle(\(reading.rawValue))")
        }

        func update(_ view: WebView) {
            if reading != view.reading {
                reading = view.reading
                applyReadingStyle()
            }
            let textChanged = !documentMarkdown.utf8.elementsEqual(view.markdown.utf8)
            let policyChanged = imagePolicy != view.imagePolicy || documentURL != view.fileURL
            let visibilityChanged = lastFrontmatterVisible != view.showFrontmatter
            allowHTTP = view.allowHTTP
            if syncScroll, !view.syncScroll {
                waitingScroll = nil
                stopFollowingEditor()
            }
            syncScroll = view.syncScroll
            documentURL = view.fileURL
            imagePolicy = view.imagePolicy
            images.configure(document: documentURL, remote: imagePolicy == .allow)
            documentMarkdown = view.markdown
            lastFrontmatterVisible = view.showFrontmatter
            if textChanged, stops > 0 {
                let gaveUp = stops > 3
                stops = 0
                if gaveUp, let webView { WebView.loadBundle(into: webView) }
            }
            guard bundleReady else { return }
            if visibilityChanged {
                webView?.evaluateJavaScript("window.setFrontmatterVisible(\(lastFrontmatterVisible))")
            }
            if policyChanged {
                flush()
            } else if textChanged {
                pendingRender?.cancel()
                pendingRender = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 140_000_000)
                    if !Task.isCancelled { self?.flush() }
                }
            }
        }

        func flushPending() {
            if pendingRender != nil { flush() }
        }

        func flush() {
            pendingRender?.cancel()
            pendingRender = nil
            generation += 1
            let current = generation
            guard bundleReady, let webView else { return }
            let payload = WebPipeline.encodeForJS(documentMarkdown)
            let visible = lastFrontmatterVisible ? "true" : "false"
            let simplified = stops >= 2
            let render = !simplified ? "window.renderMarkdown(\(payload), '\(imagePolicy.rawValue)')"
                : "window.renderPlain(\(payload))"
            webView.evaluateJavaScript(
                "window.setFrontmatterVisible && window.setFrontmatterVisible(\(visible)); \(render)"
            ) { [weak self] result, error in
                guard let self, self.generation == current else { return }
                self.commands.post(name: .remoteImagesDetected, object: result as? Bool ?? false)
                self.commands.post(name: .previewSimplified, object: simplified)
                if let error {
                    log.error("renderMarkdown failed: \(error.localizedDescription, privacy: .private)")
                }
            }
            watch(webView)
        }

        #if os(macOS)
        // Pin the document window to plain sRGB so CoreAnimation never requests the
        // half-float/EDR image-blit shader (image_rect_blit_frag_lph) that is missing
        // from QuartzCore's Metal library on the macOS 27.0 beta seed and aborts the
        // app during scroll. A markdown viewer has no need for EDR / wide gamut.
        private var didPinColorSpace = false
        private func pinSRGBColorSpace() {
            guard !didPinColorSpace, let window = webView?.window else { return }
            window.colorSpace = .sRGB
            didPinColorSpace = true
        }

        #endif

        // MARK: - Print

        private func printDocument() {
            // While exporting, the page has the layout of the sheet.
            guard let webView, isActiveWebView(), !paper else { return }
            #if os(iOS)
            guard !exporting else { return }
            #endif
            flushPending()
            holdPaper()
            webView.whenPreviewReady(includingImages: true, onPaper: true) { [weak self, weak webView] result in
                switch result {
                case .success:
                    guard let webView else { self?.releasePaper(); return }
                    webView.evaluateJavaScript(PreviewPDF.fitPrint) { [weak self, weak webView] _, _ in
                        if let self, let webView { self.presentPrintPanel(webView) } else { self?.releasePaper() }
                    }
                case .failure(let error):
                    // Closing the window also ends the wait: nothing to report then.
                    guard let self else { return }
                    self.releasePaper()
                    #if os(macOS)
                    Task { NSApp.presentError(error) }
                    #else
                    log.error("print failed: \(error.localizedDescription, privacy: .private)")
                    #endif
                }
            }
        }

        private func presentPrintPanel(_ webView: WKWebView) {
            #if os(macOS)
            let info = NSPrintInfo.shared
            info.topMargin = 36; info.bottomMargin = 36
            info.leftMargin = 36; info.rightMargin = 36
            let op = webView.printOperation(with: info)
            op.view?.frame = NSRect(x: 0, y: 0, width: 800, height: 1100)
            if let window = webView.window {
                op.runModal(for: window, delegate: self,
                            didRun: #selector(printOperationDidRun(_:success:contextInfo:)), contextInfo: nil)
            } else {
                op.run()
                releasePaper()
            }
            #elseif os(iOS)
            let formatter = webView.viewPrintFormatter()
            let printController = UIPrintInteractionController.shared
            printController.printFormatter = formatter
            // No completion when another print is already showing.
            if !printController.present(animated: true, completionHandler: { [weak self] _, _, _ in self?.releasePaper() }) {
                releasePaper()
            }
            #endif
        }

        #if os(macOS)
        @objc private func printOperationDidRun(_: NSPrintOperation, success _: Bool,
                                                contextInfo _: UnsafeMutableRawPointer?) {
            releasePaper()
        }
        #endif

        #if os(macOS)
        private func exportPDF() {
            guard let webView, isActiveWebView(), !paper else { return }
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.pdf]
            let base = webView.window?.representedURL?.deletingPathExtension().lastPathComponent ?? String(localized: "Untitled")
            panel.nameFieldStringValue = base + ".pdf"
            panel.canCreateDirectories = true
            guard panel.runModal() == .OK, let url = panel.url else { return }
            flushPending()
            webView.whenPreviewReady(includingImages: true) { [weak self, weak webView] result in
                guard self != nil else { return }
                if case .failure(let error) = result {
                    Task { NSApp.presentError(error) }
                    return
                }
                guard webView != nil else { return }
                Task {
                    guard self?.paper == false else { return }
                    do { try await PreviewPDF.write({ webView }, to: url) }
                    catch { NSApp.presentError(error) }
                }
            }
        }
        #elseif os(iOS)
        /// iOS has no save panel: the PDF is written to a temporary file and handed
        /// to the share sheet (Save to Files, Mail, AirDrop…).
        private func exportPDF() {
            // One export at a time: a second tap would stack a second share sheet.
            guard let webView, isActiveWebView(), !exporting, !paper else { return }
            exporting = true
            let base = documentURL?.deletingPathExtension().lastPathComponent ?? String(localized: "Untitled")
            // A folder per export: two documents of the same name never share a file.
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("Export", isDirectory: true)
                .appendingPathComponent(UUID().uuidString, isDirectory: true)
            let url = folder.appendingPathComponent(base + ".pdf")
            Task { [weak self, weak webView] in
                do {
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    try await PreviewPDF.write({ webView }, to: url)
                    guard let self, self.share(url, removing: folder) else {
                        try? FileManager.default.removeItem(at: folder)
                        self?.exporting = false
                        return
                    }
                } catch {
                    try? FileManager.default.removeItem(at: folder)
                    self?.exporting = false
                    self?.showExportError(error)
                }
            }
        }

        private func presenter() -> UIViewController? {
            var top = webView?.window?.rootViewController
            while let next = top?.presentedViewController { top = next }
            return top
        }

        /// False when nothing could show the sheet.
        private func share(_ url: URL, removing folder: URL) -> Bool {
            guard let webView, let host = presenter() else { return false }
            let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            // iPad shows the sheet as a popover: anchor it under the toolbar, top right.
            sheet.popoverPresentationController?.sourceView = webView
            sheet.popoverPresentationController?.sourceRect = CGRect(x: webView.bounds.maxX - 44, y: 0, width: 1, height: 1)
            // The file is copied by the chosen activity before this runs.
            sheet.completionWithItemsHandler = { [weak self] _, _, _, _ in
                try? FileManager.default.removeItem(at: folder)
                self?.exporting = false
            }
            host.present(sheet, animated: true)
            return true
        }

        private func showExportError(_ error: Error) {
            log.error("PDF export failed: \(error.localizedDescription, privacy: .private)")
            guard let host = presenter() else { return }
            let alert = UIAlertController(title: String(localized: "Cannot export PDF"),
                                          message: error.localizedDescription, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
            host.present(alert, animated: true)
        }
        #endif

        // MARK: - Synchronized scrolling

        /// One call at a time, always with the latest position: the editor moves faster than the page.
        private func sendScroll() {
            guard !scrolling, bundleReady, !paper, let webView, let position = waitingScroll else { return }
            waitingScroll = nil
            scrolling = true
            webView.evaluateJavaScript("window.scrollToLine(\(position.line), \(position.atEnd))") { [weak self] _, _ in
                self?.scrolling = false
                self?.sendScroll()
            }
        }

        /// The next render leaves the page where it is.
        private func stopFollowingEditor() {
            guard bundleReady else { return }
            webView?.evaluateJavaScript("window.stopFollowingEditor()")
        }

        fileprivate func previewScrolled(_ body: Any) {
            guard syncScroll, !paper, let body = body as? [String: Any],
                  let line = body["line"] as? Double, line.isFinite, let atEnd = body["atEnd"] as? Bool else { return }
            commands.post(name: .previewScrolled, object: ScrollPosition(line: line, atEnd: atEnd))
        }

        // MARK: - Outline

        private func scrollToHeading(index: Int) {
            guard let webView, isActiveWebView() else { return }
            flushPending()
            webView.evaluateJavaScript("window.scrollToHeadingIndex && window.scrollToHeadingIndex(\(index))") { _, error in
                if let error {
                    log.error("scrollToHeadingIndex failed: \(error.localizedDescription, privacy: .private)")
                }
            }
        }

        // MARK: - Find

        private func runFind(query: String?, forward: Bool) {
            guard let webView, isActiveWebView() else { return }
            let q = query ?? lastFindQuery
            guard !q.isEmpty else { return }
            lastFindQuery = q
            stopFollowingEditor()
            let config = WKFindConfiguration()
            config.backwards = !forward
            config.caseSensitive = false
            config.wraps = true
            webView.find(q, configuration: config) { result in
                if !result.matchFound {
                    log.debug("find: no match for \(q, privacy: .private)")
                }
            }
        }

        private func isActiveWebView() -> Bool {
            #if os(macOS)
            return webView?.window?.isKeyWindow == true
            #else
            return true
            #endif
        }

        // MARK: - External links

        func webView(
            _: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = navigationAction.request.url else { decisionHandler(.cancel); return }
            if navigationAction.navigationType == .other,
               PreviewPolicy.isBundle(url, root: Bundle.main.resourceURL?.appendingPathComponent("web")) {
                decisionHandler(.allow)
                return
            }
            decisionHandler(.cancel)
            guard navigationAction.navigationType == .linkActivated else { return }
            if url.scheme == "mdcopy", let index = Int(url.lastPathComponent), index >= 0 {
                webView?.evaluateJavaScript("window.copyCode(\(index))") { value, _ in
                    guard let text = value as? String else { return }
                    #if os(macOS)
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    #else
                    UIPasteboard.general.string = text
                    #endif
                }
                return
            }
            if url.scheme == "mddoc",
               let path = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value,
               let file = PreviewPolicy.local(path, document: documentURL, extensions: ["md", "markdown", "mdown"]) {
                commands.post(name: .openRelativeDocument, object: file)
                return
            }
            guard PreviewPolicy.webLink(url, permitHTTP: allowHTTP) || url.scheme?.lowercased() == "mailto" else {
                #if APP_STORE && os(macOS)
                if url.scheme == "mddoc", FolderAccess.isDenied(documentURL) {
                    commands.post(name: .localFileBlocked, object: nil)
                    return
                }
                #endif
                commands.post(name: .linkBlocked, object: nil)
                return
            }
            #if os(macOS)
            NSWorkspace.shared.open(url)
            #elseif os(iOS)
            UIApplication.shared.open(url)
            #endif
        }

        deinit {
            watchdog?.cancel()
            #if os(iOS)
            if let backgroundToken { NotificationCenter.default.removeObserver(backgroundToken) }
            #endif
            for token in observers {
                commands.removeObserver(token)
            }
        }
    }
}

/// WebKit keeps its message handler alive: it must not keep the coordinator too.
@MainActor
private final class ScrollReceiver: NSObject, WKScriptMessageHandler {
    private weak var coordinator: WebView.Coordinator?

    init(_ coordinator: WebView.Coordinator) { self.coordinator = coordinator }

    func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
        coordinator?.previewScrolled(message.body)
    }
}

@MainActor
private final class RenderState {
    var finished = false
}
