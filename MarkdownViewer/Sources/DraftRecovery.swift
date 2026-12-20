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
            let path = DraftStore.lockFile(folder).path
            if fd >= 0 {
                // The folder may have been deleted and recreated since.
                if FileManager.default.fileExists(atPath: path) { return }
                close(fd)
            }
            fd = open(path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
            // Another copy only holds it for the instant of its own check.
            if fd >= 0 { flock(fd, LOCK_EX) }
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
        return flock(fd, LOCK_SH | LOCK_NB) != 0 && errno == EWOULDBLOCK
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
                  // One unreadable or vanished session must not hide the drafts of the others.
                  let kind = try? folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  kind.isDirectory == true, kind.isSymbolicLink != true,
                  !Self.isLive(folder) else { continue }
            let contents = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            for url in contents {
                guard url.pathExtension == "draft",
                      UUID(uuidString: url.deletingPathExtension().lastPathComponent) != nil,
                      (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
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
    func offerRecovery(automatic: Bool, ask: (Snapshot?) -> Choice = Self.ask) {
        do {
            let files = try pending()
            if files.isEmpty && !automatic {
                let alert = NSAlert()
                alert.messageText = String(localized: "No drafts to recover")
                alert.runModal()
            }
            for file in files {
                do {
                    let draft: Snapshot?
                    do { draft = try read(file) } catch is DecodingError {
                        draft = nil  // damaged
                    } catch CocoaError.fileReadNoSuchFile {
                        continue
                    } catch {
                        // It may be readable next time: keep it, and never offer to delete it.
                        if !automatic { NSApp.presentError(error) }
                        continue
                    }
                    switch ask(draft) {
                    case .save:
                        guard let draft else { continue }
                        let panel = NSSavePanel()
                        panel.nameFieldStringValue = String(localized: "Recovered \(draft.name)")
                        if panel.runModal() == .OK, let url = panel.url {
                            try recover(file, to: url)
                        }
                    case .delete:
                        try FileManager.default.removeItem(at: file)
                    case .later: continue
                    }
                } catch { NSApp.presentError(error) }
            }
        } catch { NSApp.presentError(error) }
    }

    enum Choice { case save, later, delete }

    /// `nil` means the draft is damaged: it can only be kept or deleted.
    @MainActor
    private static func ask(_ draft: Snapshot?) -> Choice {
        let alert = NSAlert()
        var choices: [Choice] = [.later, .delete]
        if let draft {
            alert.messageText = String(localized: "Recover \(draft.name)?")
            alert.informativeText = String(localized: "Save a separate copy, or choose Later to be asked again next time. The original will stay unchanged.")
            alert.addButton(withTitle: String(localized: "Save a Copy…"))
            choices.insert(.save, at: 0)
        } else {
            alert.messageText = String(localized: "A recovery draft cannot be read")
            alert.informativeText = String(localized: "Delete it, or choose Later to be asked again next time.")
        }
        alert.addButton(withTitle: String(localized: "Later"))
        alert.addButton(withTitle: String(localized: "Delete Draft")).hasDestructiveAction = true
        let index = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        return choices.indices.contains(index) ? choices[index] : .later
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
        latest = (document, url?.lastPathComponent ?? String(localized: "Untitled") + ".md")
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
