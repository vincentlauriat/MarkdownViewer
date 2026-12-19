import Foundation
import os

private let log = Logger(subsystem: "com.vincent.MarkdownViewer", category: "FileWatcher")

@MainActor
final class FileWatcher {
    private var source: DispatchSourceFileSystemObject?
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
        source?.cancel()
        debounceTask?.cancel()
    }

    func stop() {
        debounceTask?.cancel()
        debounceTask = nil
        source?.cancel()
        source = nil
        needsRebind = false
    }

    private func start() {
        stop()
        let file = open(url.path, O_EVTONLY)
        // While a file is missing, observe its directory only until it returns.
        let waiting = file < 0 && errno == ENOENT
        let fd = waiting ? open(url.deletingLastPathComponent().path, O_EVTONLY) : file
        guard fd >= 0 else {
            log.error("Cannot monitor document (errno \(errno))")
            return
        }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .delete, .rename, .extend],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            guard let self else { return }
            guard let event = self.source?.data else { return }
            if waiting {
                guard FileManager.default.fileExists(atPath: self.url.path) else { return }
                self.handle(event: .rename)
            } else {
                self.handle(event: event)
            }
        }
        source.setCancelHandler {
            close(fd)
        }
        self.source = source
        source.resume()
        if waiting && FileManager.default.fileExists(atPath: url.path) {
            handle(event: .rename)
        }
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
