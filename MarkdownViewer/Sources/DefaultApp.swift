#if os(macOS)
import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

/// Tells whether Finder opens Markdown files with this app, and changes it on request.
@MainActor
final class DefaultApp: ObservableObject {
    static let shared = DefaultApp()
    static let dismissedKey = "defaultAppPromptDismissed"

    @Published private(set) var isDefault = true
    @Published private(set) var failed = false
    @Published private(set) var isWorking = false

    /// A copy on a disk image or in a translocated folder disappears later:
    /// macOS must not be told to open files with it.
    let isInstalled: Bool

    private var activation: AnyCancellable?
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
        // One observer for every window and Settings: the choice can change in Finder.
        activation = NotificationCenter.default
            .publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.refresh() }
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
        // macOS may ask for consent: ignore clicks until it answers.
        guard isInstalled, !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        failed = false
        var cancelled = false
        var refused = false
        for type in Self.types where handler(type) != identifier {
            do { try await assign(appURL, type) } catch {
                refused = true
                cancelled = cancelled || (error as? CocoaError)?.code == .userCancelled
            }
        }
        refresh()
        if !isDefault && !refused {
            // Launch Services may need a moment to report an accepted change.
            try? await Task.sleep(nanoseconds: 500_000_000)
            refresh()
        }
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
                ViewThatFits(in: .horizontal) {
                    HStack { message; Spacer(); buttons }
                    VStack(alignment: .leading) {
                        message.fixedSize(horizontal: false, vertical: true)
                        HStack { Spacer(); buttons }
                    }
                }
                .padding(8)
                .background(.bar)
            }
        }
    }

    private var message: some View {
        Label(app.failed ? DefaultAppSettings.failure
              : String(localized: "MarkdownViewer is not your default app for Markdown files."),
              systemImage: "doc.badge.gearshape")
            .font(.caption)
    }

    @ViewBuilder private var buttons: some View {
        Button("Don't Ask Again") { dismissed = true }
            .help("You can still change this later in Settings.")
        Button("Set as Default") { Task { await app.makeDefault() } }
            .disabled(app.isWorking)
    }
}

struct DefaultAppSettings: View {
    static let failure = String(localized: "macOS did not change the default app. In Finder, select a .md file and choose Get Info. Pick MarkdownViewer under Open with, then click Change All.")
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
                        .disabled(!app.isInstalled || app.isWorking)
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
