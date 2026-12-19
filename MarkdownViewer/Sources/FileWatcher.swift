import Foundation
import os

private let log = Logger(subsystem: "com.vincent.MarkdownViewer", category: "FileWatcher")

@MainActor
final class FileWatcher {
    private var sources: [DispatchSourceFileSystemObject] = []
    /// The file is missing: its parent folders are watched instead.
    private var waiting = false
    private var debounceTask: Task<Void, Never>?
    private var needsRebind = false
    let url: URL
    private let onChange: () -> Void

    init(url: URL, onChange: @escaping () -> Void) {
        self.url = url
        self.onChange = onChange
        start()
    }

    deinit {
        sources.forEach { $0.cancel() }
        debounceTask?.cancel()
    }

    func stop() {
        debounceTask?.cancel()
        debounceTask = nil
        sources.forEach { $0.cancel() }
        sources = []
        needsRebind = false
        waiting = false
    }

    private func start() {
        let wasWaiting = waiting
        stop()
        let fd = open(url.path, O_EVTONLY)
        if fd >= 0 {
            observe(fd, [.write, .delete, .rename, .extend]) { [weak self] in self?.handle(event: $0) }
            // The file is back: report it, whichever event led here.
            if wasWaiting { handle(event: []) }
            return
        }
        guard Self.isMissing(errno) else {
            log.error("Cannot monitor document (errno \(errno))")
            return
        }
        waiting = true
        // Entries appear in the closest existing folder. Folders above it send
        // it no event when they are renamed or removed, so watch those too.
        var missing = url
        var folder = url
        while folder.pathComponents.count > 1 {
            folder.deleteLastPathComponent()
            let fd = open(folder.path, O_EVTONLY)
            if fd >= 0 {
                observe(fd, sources.isEmpty ? [.write, .delete, .rename, .extend] : [.delete, .rename]) {
                    [weak self] _ in self?.start()
                }
            } else if sources.isEmpty {
                guard Self.isMissing(errno) else { break }
                missing = folder
            }
        }
        // It came back before the sources were active.
        if FileManager.default.fileExists(atPath: missing.path) { start() }
    }

    /// `ENOTDIR`: a file took the place of a parent folder.
    private static func isMissing(_ code: Int32) -> Bool { code == ENOENT || code == ENOTDIR }

    private func observe(_ fd: Int32, _ events: DispatchSource.FileSystemEvent,
                         _ handler: @escaping @MainActor (DispatchSource.FileSystemEvent) -> Void) {
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: events, queue: .main
        )
        source.setEventHandler { [weak source] in
            guard let event = source?.data else { return }
            MainActor.assumeIsolated { handler(event) }
        }
        source.setCancelHandler { close(fd) }
        sources.append(source)
        source.resume()
    }

    private func handle(event: DispatchSource.FileSystemEvent) {
        // Atomic save (vim, VS Code, etc.) supprime / renomme le fichier d'origine.
        // On doit re-souscrire à un nouveau file descriptor sur le même path.
        needsRebind = needsRebind || event.contains(.delete) || event.contains(.rename)

        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000) // 120 ms
            guard !Task.isCancelled, let self else { return }
            if self.needsRebind {
                self.start()
            }
            self.onChange()
        }
    }
}
