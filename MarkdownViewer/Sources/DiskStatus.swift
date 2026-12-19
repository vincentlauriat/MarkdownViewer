#if os(macOS)
import SwiftUI

/// Where the file behind a document window stands.
enum DiskStatus: Equatable {
    case available, missing, trashed

    init(_ url: URL?) {
        guard let url else { self = .available; return }
        // Every volume and iCloud Drive names its Trash this way. Reading the
        // folder itself can be denied, so only look at the path.
        if url.pathComponents.contains(where: { $0 == ".Trash" || $0 == ".Trashes" }) {
            self = .trashed
        } else {
            self = FileManager.default.fileExists(atPath: url.path) ? .available : .missing
        }
    }

    func message(for name: String) -> String? {
        switch self {
        case .available: return nil
        case .missing: return "“\(name)” is no longer on disk. Save a copy to keep this text."
        case .trashed: return "“\(name)” is in the Trash. Changes are still saved there."
        }
    }
}

struct DiskStatusBar: View {
    let message: String
    let saveAs: () -> Void

    var body: some View {
        HStack {
            Image(systemName: "exclamationmark.triangle")
            Text(message).font(.caption)
            Spacer()
            Button("Save As…", action: saveAs)
        }
        .padding(8)
        .background(.bar)
    }
}
#endif
