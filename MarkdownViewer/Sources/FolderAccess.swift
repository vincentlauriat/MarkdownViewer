#if os(macOS) && APP_STORE
import AppKit
import SwiftUI

/// The sandbox of the App Store version opens the document and nothing beside it.
/// The user grants its folder once; bookmarks keep that choice.
@MainActor
final class FolderAccess: ObservableObject {
    static let shared = FolderAccess()
    private static let key = "grantedFolders"
    private static let limit = 100

    /// Changes after each grant: open windows look at their folder again.
    @Published private(set) var revision = 0

    private init() {
        let saved = UserDefaults.standard.array(forKey: Self.key) as? [Data] ?? []
        let current = saved.map { data -> Data in
            var stale = false
            // A folder on an absent disk stays in the list for its return.
            guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI, .withoutMounting],
                                     relativeTo: nil, bookmarkDataIsStale: &stale),
                  url.startAccessingSecurityScopedResource() else { return data }
            return stale ? (try? Self.bookmark(url)) ?? data : data
        }
        if current != saved { UserDefaults.standard.set(current, forKey: Self.key) }
    }

    static func isDenied(_ document: URL?) -> Bool {
        guard let folder = document?.deletingLastPathComponent() else { return false }
        let fd = open(folder.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd < 0 else { close(fd); return false }
        return errno == EPERM || errno == EACCES
    }

    func request(for document: URL) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.directoryURL = document.deletingLastPathComponent()
        panel.message = String(localized: "Choose the folder that contains “\(document.lastPathComponent)” to show its images and open its links.")
        panel.prompt = String(localized: "Allow")
        var chosen: URL?
        while chosen == nil {
            guard panel.runModal() == .OK, let folder = panel.url else { return }
            if !Self.isDenied(document) { chosen = folder; break }
            // Another folder would not help this document.
            panel.directoryURL = document.deletingLastPathComponent()
            panel.message = String(localized: "That folder does not contain “\(document.lastPathComponent)”. Choose “\(document.deletingLastPathComponent().lastPathComponent)”.")
        }
        guard let folder = chosen else { return }
        if let data = try? Self.bookmark(folder) {
            let saved = UserDefaults.standard.array(forKey: Self.key) as? [Data] ?? []
            UserDefaults.standard.set(Array((saved + [data]).suffix(Self.limit)), forKey: Self.key)
        }
        revision += 1
    }

    private static func bookmark(_ url: URL) throws -> Data {
        try url.bookmarkData(options: [.withSecurityScope],
                             includingResourceValuesForKeys: nil, relativeTo: nil)
    }
}

struct FolderAccessBar: View {
    let document: URL

    var body: some View {
        HStack {
            Image(systemName: "folder.badge.questionmark")
            Text("macOS blocks the images and links in this document's folder.").font(.caption)
            Spacer()
            Button("Allow Folder…") { FolderAccess.shared.request(for: document) }
        }
        .padding(8)
        .background(.bar)
    }
}
#endif
