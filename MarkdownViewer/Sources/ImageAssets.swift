#if os(macOS)
import AppKit
import UniformTypeIdentifiers

/// Images pasted or dropped in the editor. They are kept in an `assets` folder next
/// to the document, because the preview only reads files below its folder.
@MainActor
enum ImageAssets {
    enum Failure: LocalizedError {
        case unsavedDocument, unreadable

        var errorDescription: String? {
            switch self {
            case .unsavedDocument: String(localized: "Save the document first: images are placed in a folder next to it.")
            case .unreadable: String(localized: "This image cannot be read.")
            }
        }
    }

    nonisolated static let extensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "avif"]

    static func files(on pasteboard: NSPasteboard) -> [URL] {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        // Several files with one that is not an image: leave them all to the system.
        return urls.allSatisfy { extensions.contains($0.pathExtension.lowercased()) } ? urls : []
    }

    /// Markdown for the images of the pasteboard, after copying them if needed.
    static func markdown(from pasteboard: NSPasteboard, document: URL?, now: Date = Date()) throws -> String {
        guard let document else { throw Failure.unsavedDocument }
        let files = files(on: pasteboard)
        if !files.isEmpty {
            return try files.map { try reference(to: $0, document: document) }.joined(separator: "\n")
        }
        let png = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff)
            .flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }
        guard let png else { throw Failure.unreadable }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyyMMdd-HHmmss"
        let url = try freeURL("image-\(format.string(from: now)).png", document: document)
        try png.write(to: url, options: .withoutOverwriting)
        return link("assets/" + url.lastPathComponent, label: "")
    }

    private static func reference(to file: URL, document: URL) throws -> String {
        let folder = document.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.pathComponents
        let parts = file.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        let label = file.deletingPathExtension().lastPathComponent
        if parts.starts(with: folder) {
            return link(parts.dropFirst(folder.count).joined(separator: "/"), label: label)
        }
        let copy = try freeURL(file.lastPathComponent, document: document)
        try FileManager.default.copyItem(at: file, to: copy)
        return link("assets/" + copy.lastPathComponent, label: label)
    }

    /// Never replaces an image that is already there.
    private static func freeURL(_ name: String, document: URL) throws -> URL {
        let folder = document.deletingLastPathComponent().appendingPathComponent("assets", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let base = (name as NSString).deletingPathExtension, type = (name as NSString).pathExtension
        var url = folder.appendingPathComponent(name)
        var number = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(base)-\(number).\(type)")
            number += 1
        }
        return url
    }

    private static func link(_ path: String, label: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "():")  // they end the address, or look like a scheme
        let address = path.addingPercentEncoding(withAllowedCharacters: allowed) ?? path
        let text = label.replacingOccurrences(of: #"([\\\[\]])"#, with: #"\\$1"#, options: .regularExpression)
        return "![\(text)](\(address))"
    }
}

/// The source editor, which also accepts images.
final class MarkdownTextView: NSTextView {
    var documentURL: URL?
    /// True for typed text only: a paste and Replace change the text without insertText.
    private(set) var isTyping = false

    override func insertText(_ string: Any, replacementRange: NSRange) {
        let before = isTyping
        isTyping = true
        defer { isTyping = before }
        super.insertText(string, replacementRange: replacementRange)
    }

    private static let imageTypes: [NSPasteboard.PasteboardType] = [.fileURL, .png, .tiff]

    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
        let types = super.readablePasteboardTypes
        return types + Self.imageTypes.filter { !types.contains($0) }
    }

    /// Text wins over a picture of that text, except for image files: their text is only a name.
    override func preferredPasteboardType(from available: [NSPasteboard.PasteboardType],
                                          restrictedToTypesFrom allowed: [NSPasteboard.PasteboardType]?)
        -> NSPasteboard.PasteboardType? {
        if available.contains(.fileURL), allowed?.contains(.fileURL) != false,
           !ImageAssets.files(on: .general).isEmpty { return .fileURL }
        if available.contains(.string), allowed?.contains(.string) != false { return .string }
        return super.preferredPasteboardType(from: available, restrictedToTypesFrom: allowed)
    }

    override func readSelection(from pasteboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        let files = !ImageAssets.files(on: pasteboard).isEmpty
        let hasText = pasteboard.availableType(from: [.string]) != nil
        guard files || (!hasText && pasteboard.availableType(from: [.png, .tiff]) != nil) else {
            return super.readSelection(from: pasteboard, type: type)
        }
        do {
            let text = try ImageAssets.markdown(from: pasteboard, document: documentURL)
            insertText(text, replacementRange: selectedRange())
            return true
        } catch {
            // Not from inside the paste or the drop, which must end first.
            Task { @MainActor [window] in
                let alert = NSAlert(error: error)
                if let window { alert.beginSheetModal(for: window) } else { alert.runModal() }
            }
            return false
        }
    }
}
#endif
