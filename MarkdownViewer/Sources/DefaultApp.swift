#if os(macOS)
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Tells whether Finder opens Markdown files with this app, and changes it on request.
@MainActor
final class DefaultApp: ObservableObject {
    static let shared = DefaultApp()
    static let dismissedKey = "defaultAppPromptDismissed"

    @Published private(set) var isDefault = true
    @Published private(set) var failed = false

    /// A copy on a disk image or in a translocated folder disappears later:
    /// macOS must not be told to open files with it.
    let isInstalled: Bool

    private let appURL: URL
    private let identifier: String?
    private let handler: (UTType) -> String?
    private let assign: (URL, UTType) async throws -> Void

    init(appURL: URL = Bundle.main.bundleURL,
         identifier: String? = Bundle.main.bundleIdentifier,
         handler: @escaping (UTType) -> String? = { type in
             NSWorkspace.shared.urlForApplication(toOpen: type).flatMap { Bundle(url: $0)?.bundleIdentifier }
         },
         assign: @escaping (URL, UTType) async throws -> Void = { url, type in
             try await NSWorkspace.shared.setDefaultApplication(at: url, toOpen: type)
         }) {
        self.appURL = appURL
        self.identifier = identifier
        self.handler = handler
        self.assign = assign
        let path = appURL.path
        isInstalled = !path.hasPrefix("/Volumes/") && !path.contains("/AppTranslocation/")
        refresh()
    }

    /// The types macOS gives to .md and .markdown files on this Mac. Another app
    /// may have declared its own type for them.
    static var types: [UTType] {
        let found = ["md", "markdown"].compactMap { UTType(filenameExtension: $0) }.filter { !$0.isDynamic }
        return found.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    func refresh() {
        let current = Self.types.allSatisfy { handler($0) == identifier }
        if current != isDefault { isDefault = current }
        if current && failed { failed = false }
    }

    func makeDefault() async {
        guard isInstalled else { return }
        failed = false
        var cancelled = false
        for type in Self.types where handler(type) != identifier {
            do { try await assign(appURL, type) } catch {
                cancelled = cancelled || (error as? CocoaError)?.code == .userCancelled
            }
        }
        refresh()
        failed = !isDefault && !cancelled
    }
}

struct DefaultAppBar: View {
    @ObservedObject private var app = DefaultApp.shared
    @AppStorage(DefaultApp.dismissedKey) private var dismissed = false
    private static let testing = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    var body: some View {
        Group {
            if !app.isDefault && app.isInstalled && !dismissed && !Self.testing {
                HStack {
                    Image(systemName: "doc.badge.gearshape")
                    Text(app.failed ? DefaultAppSettings.failure
                         : "MarkdownViewer is not your default app for Markdown files.")
                        .font(.caption)
                    Spacer()
                    Button("Don't Ask Again") { dismissed = true }
                        .help("You can still change this later in Settings.")
                    Button("Set as Default") { Task { await app.makeDefault() } }
                }
                .padding(8)
                .background(.bar)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            app.refresh()
        }
    }
}

struct DefaultAppSettings: View {
    static let failure = "macOS did not change the default app. In Finder, select a .md file, choose Get Info, then Open with."
    @ObservedObject private var app = DefaultApp.shared

    var body: some View {
        Section {
            if app.isDefault {
                Label("MarkdownViewer opens your Markdown files.", systemImage: "checkmark.circle")
            } else {
                HStack {
                    Text("Another app opens your Markdown files.")
                    Spacer()
                    Button("Set as Default") { Task { await app.makeDefault() } }
                        .disabled(!app.isInstalled)
                }
            }
        } header: {
            Text("Default App")
        } footer: {
            if !app.isInstalled {
                Text("Move MarkdownViewer to the Applications folder first.")
            } else if app.failed {
                Text(Self.failure)
            }
        }
        .onAppear { app.refresh() }
    }
}
#endif
