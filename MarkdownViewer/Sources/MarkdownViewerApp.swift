import SwiftUI

#if os(macOS)
import AppKit
#if !APP_STORE
import Sparkle
#endif
#endif

@main
struct MarkdownViewerApp: App {
    #if os(macOS)
    private let colorSpacePinner = WindowColorSpacePinner()
    // A hosted test must never consume the user's real recovery marker.
    private let crashRecovery = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil
        ? CrashRecovery() : nil

    #if !APP_STORE
    private let updaterController: SPUStandardUpdaterController = {
        let controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
        // Stay prompt-based: Sparkle may *check* in the background, but it
        // must never download or install without user consent. Otherwise the
        // user's running app gets SIGKILLed mid-session and, if the swap
        // fails, restarted on the *old* version with no visible signal.
        controller.updater.automaticallyChecksForUpdates = true
        controller.updater.automaticallyDownloadsUpdates = false
        return controller
    }()
    #endif

    init() {
        FileWatcher.raiseDescriptorLimit()
    }
    #endif

    var body: some Scene {
        DocumentGroup(newDocument: MarkdownDocument()) { file in
            ContentView(document: file.$document, fileURL: file.fileURL)
        }
        .commands {
            DocumentCommands()
            #if os(macOS)
            // Le "Save As…" natif de DocumentGroup existe déjà, mais reste caché derrière
            // ⌥ (alternate de "Duplicate"). On ajoute un item toujours visible qui envoie
            // le même sélecteur NSDocument, sans toucher au groupe .saveItem par défaut —
            // le remplacer entièrement casse le bridge SwiftUI/NSDocument (Save lui-même
            // cesse de fonctionner, vérifié empiriquement).
            CommandGroup(after: .saveItem) {
                Button("Recover Drafts…") {
                    DraftStore.current.offerRecovery(automatic: false)
                }
                Button("Save As…") {
                    NSApp.sendAction(#selector(NSDocument.saveAs(_:)), to: nil, from: nil)
                }
            }

            CommandGroup(replacing: .appInfo) {
                AboutMenuButton()
            }
            #if !APP_STORE
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") {
                    updaterController.checkForUpdates(nil)
                }
            }
            #endif
            CommandGroup(replacing: .help) {
                HelpMenuButton()
                #if !APP_STORE
                WhatsNewMenuButton()
                #endif
            }
            #endif
        }

        #if os(macOS)
        Settings {
            ReadingSettings().frame(width: 520, height: 525)
        }

        Window("About MarkdownViewer", id: "about") {
            AboutWindowView()
        }
        .windowResizability(.contentSize)

        #if !APP_STORE
        Window("MarkdownViewer Help", id: "help") {
            HelpWindowView()
        }
        Window("What's New", id: "whats-new") {
            WhatsNewWindowView()
        }
        #endif
        #endif
    }

}

private struct CommandCenterKey: FocusedValueKey {
    typealias Value = NotificationCenter
}

extension FocusedValues {
    var documentCommands: NotificationCenter? {
        get { self[CommandCenterKey.self] }
        set { self[CommandCenterKey.self] = newValue }
    }
}

private struct DocumentCommands: Commands {
    @FocusedValue(\.documentCommands) private var center
    @AppStorage("syncScroll") private var syncScroll = true

    var body: some Commands {
        CommandGroup(after: .toolbar) {
            #if os(macOS)
            Button("Reload from Disk") { post(.reloadActiveDocument) }
                .keyboardShortcut("r", modifiers: .command)
            #endif
            Divider()
            Button("Toggle View Mode") { post(.toggleViewMode) }
                .keyboardShortcut("/", modifiers: .command)
            Divider()
            Button("Zoom In") { post(.zoomIn) }
                .keyboardShortcut("+", modifiers: .command)
            Button("Zoom Out") { post(.zoomOut) }
                .keyboardShortcut("-", modifiers: .command)
            Button("Actual Size") { post(.zoomReset) }
                .keyboardShortcut("0", modifiers: .command)
            Divider()
            Button("Toggle Focus Mode") { post(.toggleFocusMode) }
                .keyboardShortcut("f", modifiers: [.command, .shift])
            Button("Toggle Current-Line Highlight") { post(.toggleCurrentLineHighlight) }
            Toggle("Synchronize Scrolling in Split", isOn: $syncScroll)
        }

        CommandGroup(replacing: .printItem) {
            Button("Print…") { post(.printActiveDocument) }
                .keyboardShortcut("p", modifiers: .command)
            Button("Export as PDF…") { post(.exportPDFActiveDocument) }
        }

        CommandGroup(replacing: .textEditing) {
            Button("Find…") { post(.toggleFindBar) }
                .keyboardShortcut("f", modifiers: .command)
            Button("Find and Replace in Source…") { post(.findAndReplace) }
                .keyboardShortcut("f", modifiers: [.command, .option])
            Button("Find Next") { post(.findNext) }
                .keyboardShortcut("g", modifiers: .command)
            Button("Find Previous") { post(.findPrevious) }
                .keyboardShortcut("g", modifiers: [.command, .shift])
        }

        // Only the source editor answers, when it has the keyboard.
        CommandMenu("Format") {
            Button("Bold") { post(.formatText, FormatCommand.bold) }
                .keyboardShortcut("b", modifiers: .command)
            Button("Italic") { post(.formatText, FormatCommand.italic) }
                .keyboardShortcut("i", modifiers: .command)
            Button("Link") { post(.formatText, FormatCommand.link) }
                .keyboardShortcut("k", modifiers: [.command, .shift])
        }
    }

    private func post(_ name: Notification.Name, _ object: Any? = nil) {
        center?.post(name: name, object: object)
    }
}

#if os(macOS)
/// Pins every window of the app to plain sRGB as soon as it becomes key, and
/// disables tone mapping on its whole layer tree.
///
/// Workaround for the missing half-float CoreAnimation shaders on macOS 26.5 / 27
/// (see the matching per-WebView pinning in WebView.swift and
/// docs/apple-feedback-coreanimation-crash.md). The WebView-level pinning covered
/// the scroll-blit path, but on macOS 27 beta 26A5368g the same missing-shader
/// abort came back through a tone-mapped CG image draw (`CA::CG::fill_image`)
/// that can run for any window, before and outside the WebView pinning. On
/// 2026-07-05 (same seed) it recurred again through path fills
/// (`CA::CG::fill_path` → `attachment_clear_frag_lph`) with the sRGB pinning
/// active, so every layer now also gets `toneMapMode = .never` — the last
/// half-float trigger reachable through public API. A markdown viewer has no
/// need for EDR / wide gamut anywhere, so pinning every window is free.
@MainActor
final class WindowColorSpacePinner {
    private var token: NSObjectProtocol?

    init() {
        token = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: nil,
            queue: .main
        ) { note in
            Task { @MainActor in
                guard let window = note.object as? NSWindow else { return }
                if window.colorSpace != .sRGB {
                    window.colorSpace = .sRGB
                }
                if #available(macOS 15.0, *) {
                    // Walk from the theme frame (contentView's superview) so the
                    // titlebar and toolbar layers are covered too. Re-run on every
                    // didBecomeKey to catch layers created since the last pass.
                    let root = window.contentView?.superview ?? window.contentView
                    Self.disableToneMapping(root?.layer)
                }
            }
        }
    }

    @available(macOS 15.0, *)
    private static func disableToneMapping(_ layer: CALayer?) {
        guard let layer else { return }
        layer.toneMapMode = .never
        layer.sublayers?.forEach { disableToneMapping($0) }
    }

    deinit {
        if let token {
            NotificationCenter.default.removeObserver(token)
        }
    }
}

private struct AboutMenuButton: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button("About MarkdownViewer") { openWindow(id: "about") }
    }
}

/// The App Store copy opens the website: the in-app Help shows the README
/// and the What's New window the GitHub releases, both about the DMG and Sparkle.
private struct HelpMenuButton: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button("MarkdownViewer Help") {
            #if APP_STORE
            NSWorkspace.shared.open(AppLinks.website)
            #else
            openWindow(id: "help")
            #endif
        }
        .keyboardShortcut("?", modifiers: .command)
    }
}

#if !APP_STORE
private struct WhatsNewMenuButton: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button("What's New…") { openWindow(id: "whats-new") }
    }
}
#endif
#endif

extension Notification.Name {
    static let toggleFocusMode = Notification.Name("MarkdownViewer.toggleFocusMode")
    static let remoteImagesDetected = Notification.Name("MarkdownViewer.remoteImagesDetected")
    static let openRelativeDocument = Notification.Name("MarkdownViewer.openRelativeDocument")
    static let previewSimplified = Notification.Name("MarkdownViewer.previewSimplified")
    static let refreshPreview = Notification.Name("MarkdownViewer.refreshPreview")
    static let retryPreview = Notification.Name("MarkdownViewer.retryPreview")
    static let localFileBlocked = Notification.Name("MarkdownViewer.localFileBlocked")
    static let linkBlocked = Notification.Name("MarkdownViewer.linkBlocked")
    static let documentMoved = Notification.Name("MarkdownViewer.documentMoved")
    static let diskChanged = Notification.Name("MarkdownViewer.diskChanged")
    static let reloadActiveDocument = Notification.Name("MarkdownViewer.reloadActiveDocument")
    static let printActiveDocument = Notification.Name("MarkdownViewer.printActiveDocument")
    static let toggleFindBar = Notification.Name("MarkdownViewer.toggleFindBar")
    static let findAndReplace = Notification.Name("MarkdownViewer.findAndReplace")
    static let editorFind = Notification.Name("MarkdownViewer.editorFind")
    static let formatText = Notification.Name("MarkdownViewer.formatText")
    static let editorScrolled = Notification.Name("MarkdownViewer.editorScrolled")
    static let previewScrolled = Notification.Name("MarkdownViewer.previewScrolled")
    static let findRequest = Notification.Name("MarkdownViewer.findRequest")
    static let findNext = Notification.Name("MarkdownViewer.findNext")
    static let findPrevious = Notification.Name("MarkdownViewer.findPrevious")
    static let toggleViewMode = Notification.Name("MarkdownViewer.toggleViewMode")
    static let zoomIn = Notification.Name("MarkdownViewer.zoomIn")
    static let zoomOut = Notification.Name("MarkdownViewer.zoomOut")
    static let zoomReset = Notification.Name("MarkdownViewer.zoomReset")
    static let toggleCurrentLineHighlight = Notification.Name("MarkdownViewer.toggleCurrentLineHighlight")
    static let scrollToHeadingRequest = Notification.Name("MarkdownViewer.scrollToHeadingRequest")
    static let exportPDFActiveDocument = Notification.Name("MarkdownViewer.exportPDFActiveDocument")
}
