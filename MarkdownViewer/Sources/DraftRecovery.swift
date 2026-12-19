#if os(macOS)
import AppKit
import SwiftUI

/// One private directory per launch. A clean quit only clears the current session.
struct DraftStore {
    let root: URL
    let session: UUID
    static let current: DraftStore = {
        let fm = FileManager.default
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let base = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil
            ? support.appendingPathComponent("MarkdownViewer")
            : fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return DraftStore(root: base.appendingPathComponent("Drafts"), session: UUID())
    }()

    /// Held while the session runs; the system releases it if the process dies.
    private final class Lock {
        private var fd: Int32 = -1

        func hold(_ folder: URL) {
            guard fd < 0 else { return }
            fd = open(DraftStore.lockFile(folder).path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
            if fd >= 0 { flock(fd, LOCK_EX | LOCK_NB) }
        }

        deinit { if fd >= 0 { close(fd) } }
    }
    private let lock = Lock()

    init(root: URL, session: UUID) {
        self.root = root
        self.session = session
    }

    private static func lockFile(_ folder: URL) -> URL { folder.appendingPathComponent("session.lock") }

    /// Another copy of the app still owns this folder.
    private static func isLive(_ folder: URL) -> Bool {
        let fd = open(lockFile(folder).path, O_RDWR | O_CLOEXEC)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        return flock(fd, LOCK_EX | LOCK_NB) != 0 && errno == EWOULDBLOCK
    }

    struct Snapshot: Codable {
        let name: String
        let contents: Data
    }

    var directory: URL { root.appendingPathComponent(session.uuidString) }

    func file(_ id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString).appendingPathExtension("draft")
    }

    func write(_ document: MarkdownDocument, name: String, id: UUID) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        lock.hold(directory)
        var container = directory
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try container.setResourceValues(flags)
        let draft = Snapshot(name: name, contents: document.encoded)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try encoder.encode(draft).write(to: file(id), options: .atomic)
    }

    func pending() throws -> [URL] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: root.path) else { return [] }
        var files: [URL] = []
        for folder in try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
            guard let owner = UUID(uuidString: folder.lastPathComponent), owner != session,
                  try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]).isDirectory == true,
                  try folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true,
                  !Self.isLive(folder) else { continue }
            for url in try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
                guard url.pathExtension == "draft",
                      UUID(uuidString: url.deletingPathExtension().lastPathComponent) != nil,
                      try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
                files.append(url)
            }
        }
        return files
    }

    func read(_ url: URL) throws -> Snapshot {
        try PropertyListDecoder().decode(Snapshot.self, from: Data(contentsOf: url))
    }

    func recover(_ url: URL, to destination: URL) throws {
        // Never replace an existing file, even if the save panel approved it.
        try read(url).contents.write(to: destination, options: .withoutOverwriting)
        try FileManager.default.removeItem(at: url)
    }

    @MainActor
    func offerRecovery(automatic: Bool, ask: (Snapshot) -> NSApplication.ModalResponse = Self.ask) {
        do {
            let files = try pending()
            if files.isEmpty && !automatic {
                let alert = NSAlert()
                alert.messageText = "No drafts to recover"
                alert.runModal()
            }
            for file in files {
                do {
                    let draft = try read(file)
                    switch ask(draft) {
                    case .alertFirstButtonReturn:
                        let panel = NSSavePanel()
                        panel.nameFieldStringValue = "Recovered " + draft.name
                        if panel.runModal() == .OK, let url = panel.url {
                            try recover(file, to: url)
                        }
                    case .alertThirdButtonReturn:
                        try FileManager.default.removeItem(at: file)
                    default: continue
                    }
                } catch { NSApp.presentError(error) }
            }
        } catch { NSApp.presentError(error) }
    }

    @MainActor
    private static func ask(_ draft: Snapshot) -> NSApplication.ModalResponse {
        let alert = NSAlert()
        alert.messageText = "Recover \(draft.name)?"
        alert.informativeText = "Save a separate copy, or choose Later to be asked again next time. The original will stay unchanged."
        alert.addButton(withTitle: "Save a Copy…")
        alert.addButton(withTitle: "Later")
        let discard = alert.addButton(withTitle: "Delete Draft")
        discard.hasDestructiveAction = true
        return alert.runModal()
    }
}

/// Throttle rather than debounce so continuous typing still reaches disk.
@MainActor
final class DraftWriter: ObservableObject {
    nonisolated private static let queue = DispatchQueue(label: "MarkdownViewer.drafts", qos: .utility)
    private let id = UUID()
    private let store: DraftStore
    private var latest: (MarkdownDocument, String)?
    private var timer: Task<Void, Never>?
    @Published var failed = false

    init(store: DraftStore = .current) { self.store = store }

    deinit {
        timer?.cancel()
        Self.queue.async { [store, id] in
            try? FileManager.default.removeItem(at: store.file(id))
        }
    }

    func edit(_ document: MarkdownDocument, url: URL?) {
        latest = (document, url?.lastPathComponent ?? "Untitled.md")
        guard timer == nil else { return }
        timer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    private func flush() {
        timer = nil
        guard let (document, name) = latest else { return }
        latest = nil
        Self.queue.async { [weak self, store, id] in
            do {
                try store.write(document, name: name, id: id)
            } catch {
                Task { @MainActor in self?.failed = true }
            }
        }
    }

    func clear() {
        timer?.cancel()
        timer = nil
        latest = nil
        Self.queue.async { [store, id] in
            try? FileManager.default.removeItem(at: store.file(id))
        }
    }

    static func finishSession() {
        queue.sync { try? FileManager.default.removeItem(at: DraftStore.current.directory) }
    }
}
#endif
