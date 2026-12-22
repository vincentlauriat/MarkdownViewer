#if os(macOS)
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
    /// Nothing reports the return of a file in a folder that cannot be opened: look for it.
    private var poll: Task<Void, Never>?
    let url: URL
    private let onChange: () -> Void

    init(url: URL, onChange: @escaping () -> Void) {
        self.url = url.standardizedFileURL
        self.onChange = onChange
        start()
    }

    deinit {
        sources.forEach { $0.cancel() }
        debounceTask?.cancel()
        poll?.cancel()
    }

    func stop() {
        poll?.cancel()
        poll = nil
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
        let resolved = Self.resolve(url)
        let fd = open(url.path, O_EVTONLY)
        if fd >= 0 {
            observe(url, fd, [.write, .delete, .rename, .extend]) { [weak self] in self?.handle(event: $0) }
            // A link pointed elsewhere sends nothing to the file it led to.
            watchLinks(resolved.links) { [weak self] in self?.handle(event: .delete) }
            // Renaming or replacing a folder above the file, its path or a link leads the
            // path to another file, and the open file is told nothing.
            var watched: Set<FileID> = []
            if let id = FileID(fd) { watched.insert(id) }
            watchFolders(above: [resolved.end, url] + resolved.links, skipping: &watched) { [weak self] in
                self?.handle(event: .delete)
            }
            // The file is back: report it, whichever event led here.
            if wasWaiting { handle(event: []) }
            return
        }
        guard Self.isMissing(errno) else {
            log.error("Cannot monitor document (errno \(errno))")
            return
        }
        waiting = true
        // A link can be pointed elsewhere without any event in the folder it led to.
        watchLinks(resolved.links) { [weak self] in self?.start() }
        // A link can lead away from the document's own folders: the missing item
        // then appears in the last folder reached by following the links.
        let reached = resolved.end
        var lexical = url.deletingLastPathComponent()
        while lexical.pathComponents.count > 1, !FileManager.default.fileExists(atPath: lexical.path) {
            lexical.deleteLastPathComponent()
        }
        if !Self.isSameItem(reached, lexical) {
            let fd = open(reached.path, O_EVTONLY)
            if fd >= 0 {
                observe(reached, fd, [.write, .delete, .rename, .extend], expecting: url) { [weak self] _ in self?.start() }
            }
        }
        // Entries appear in the closest existing folder. Folders above it send
        // it no event when they are renamed or removed, so watch those too.
        var missing = url
        var folder = missing
        var found = false
        var unreadable = false
        var watched: Set<FileID> = []
        while folder.pathComponents.count > 1 {
            folder.deleteLastPathComponent()
            let fd = open(folder.path, O_EVTONLY)
            if fd >= 0 {
                if let id = FileID(fd) { watched.insert(id) }
                let closest = !found
                found = true
                observe(folder, fd, closest ? [.write, .delete, .rename, .extend] : [.delete, .rename],
                        expecting: closest ? missing : nil) { [weak self] _ in self?.start() }
            } else if !found, Self.isMissing(errno) {
                missing = folder
            } else if !found {
                unreadable = true
            }
        }
        // Folders above `reached` and above each link send them no event when they are
        // renamed or removed: watch them too.
        if let id = FileID(path: reached.path) { watched.insert(id) }
        watchFolders(above: [reached] + resolved.links, skipping: &watched) { [weak self] in self?.start() }
        guard unreadable else { return }
        poll = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard !Task.isCancelled, let self else { return }
                if FileManager.default.fileExists(atPath: self.url.path) { self.start(); return }
            }
        }
    }

    /// Watches every link met on the way to the document, including links that lead to other links.
    private func watchLinks(_ links: [URL], _ handler: @escaping @MainActor () -> Void) {
        for link in links {
            let fd = open(link.path, O_EVTONLY | O_SYMLINK)
            if fd >= 0 { observe(link, fd, [.delete, .rename], link: true) { _ in handler() } }
        }
    }

    /// Each open document holds a descriptor for every folder above it, and apps start with
    /// a limit of 256: raise it so that many windows on deep paths still reload.
    nonisolated static func raiseDescriptorLimit(to wanted: rlim_t = 4096) {
        var limit = rlimit()
        guard getrlimit(RLIMIT_NOFILE, &limit) == 0, limit.rlim_cur < wanted else { return }
        limit.rlim_cur = min(wanted, limit.rlim_max)
        if setrlimit(RLIMIT_NOFILE, &limit) != 0 { log.error("Cannot raise the open file limit (errno \(errno))") }
    }

    /// Watches the folders above each item for being renamed or removed, once per folder on disk.
    private func watchFolders(above items: [URL], skipping watched: inout Set<FileID>,
                              _ handler: @escaping @MainActor () -> Void) {
        for item in items {
            var above = item
            while above.pathComponents.count > 1 {
                above.deleteLastPathComponent()
                guard let id = FileID(path: above.path), watched.insert(id).inserted else { continue }
                let fd = open(above.path, O_EVTONLY)
                if fd >= 0 { observe(above, fd, [.delete, .rename]) { _ in handler() } }
            }
        }
    }

    /// Follows `url` one hop at a time, up to the first missing item: the links met on the way,
    /// and the last item reached.
    nonisolated static func resolve(_ url: URL) -> (links: [URL], end: URL) {
        var found: [URL] = []
        var current = URL(fileURLWithPath: "/")
        var remaining = Array(url.standardizedFileURL.pathComponents.dropFirst())
        var hops = 0
        while !remaining.isEmpty {
            let part = remaining.removeFirst()
            if part == "." || part.isEmpty { continue }
            if part == ".." {
                if current.path != "/" { current.deleteLastPathComponent() }
                continue
            }
            let next = current.appendingPathComponent(part)
            var info = stat()
            guard lstat(next.path, &info) == 0 else { break }
            guard info.st_mode & S_IFMT == S_IFLNK else { current = next; continue }
            hops += 1
            // The system gives up on loops at MAXSYMLINKS (32) hops.
            guard hops <= 32, let target = try? FileManager.default.destinationOfSymbolicLink(atPath: next.path)
            else { break }
            // A loop or a repeated link is watched once.
            if !found.contains(next) { found.append(next) }
            if target.hasPrefix("/") { current = URL(fileURLWithPath: "/") }
            remaining = target.split(separator: "/").map(String.init) + remaining
        }
        return (found, current)
    }

    nonisolated private static func isSameItem(_ first: URL, _ second: URL) -> Bool {
        var a = stat(), b = stat()
        return stat(first.path, &a) == 0 && stat(second.path, &b) == 0 && a.st_dev == b.st_dev && a.st_ino == b.st_ino
    }

    /// Identifies an item on disk, whatever the path used to reach it.
    private struct FileID: Hashable {
        let device: dev_t
        let inode: ino_t

        init?(_ fd: Int32) {
            var info = stat()
            guard fstat(fd, &info) == 0 else { return nil }
            device = info.st_dev
            inode = info.st_ino
        }

        init?(path: String) {
            var info = stat()
            guard stat(path, &info) == 0 else { return nil }
            device = info.st_dev
            inode = info.st_ino
        }
    }

    /// `ENOTDIR`: a file took the place of a parent folder.
    private static func isMissing(_ code: Int32) -> Bool { code == ENOENT || code == ENOTDIR }

    private func observe(_ item: URL, _ fd: Int32, _ events: DispatchSource.FileSystemEvent,
                         expecting missing: URL? = nil, link: Bool = false,
                         _ handler: @escaping @MainActor (DispatchSource.FileSystemEvent) -> Void) {
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: events, queue: .main
        )
        source.setEventHandler { [weak source] in
            guard let event = source?.data else { return }
            MainActor.assumeIsolated { handler(event) }
        }
        // Events only flow from here on. Catch what changed since `open`.
        source.setRegistrationHandler { [weak source] in
            guard let source, !source.isCancelled else { return }
            let replaced = !Self.isSameItem(fd, item, link: link)
            let returned = missing.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
            if replaced || returned { MainActor.assumeIsolated { handler(.delete) } }
        }
        source.setCancelHandler { close(fd) }
        sources.append(source)
        source.resume()
    }

    nonisolated private static func isSameItem(_ fd: Int32, _ item: URL, link: Bool) -> Bool {
        var opened = stat(), current = stat()
        return fstat(fd, &opened) == 0 && (link ? lstat(item.path, &current) : stat(item.path, &current)) == 0
            && opened.st_dev == current.st_dev && opened.st_ino == current.st_ino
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
#endif
