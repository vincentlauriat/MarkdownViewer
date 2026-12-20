import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let markdown = UTType(importedAs: "net.daringfireball.markdown")
}

struct MarkdownDocument: FileDocument {
    // String equality folds canonically equivalent Unicode spellings.
    // Keep distinct edits identifiable across asynchronous analysis and undo.
    private(set) var revision = UUID()
    var text: String {
        didSet { revision = UUID() }
    }
    private var hasBOM = false
    private var usesCRLF = false
    private static let bom = Data([0xef, 0xbb, 0xbf])

    static var readableContentTypes: [UTType] { [.markdown, .plainText] }

    init(text: String = "") {
        self.text = text
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try self.init(data: data)
    }

    init(data: Data) throws {
        hasBOM = data.starts(with: Self.bom)
        guard let raw = String(data: data.dropFirst(hasBOM ? 3 : 0), encoding: .utf8) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        // Normalize uniform CRLF files for editing. Leave mixed files untouched.
        usesCRLF = raw.contains { $0 == "\r\n" } && !raw.contains { $0 == "\n" }
        text = usesCRLF ? raw.replacingOccurrences(of: "\r\n", with: "\n") : raw
    }

    var formatDescription: String {
        let endings = usesCRLF ? "CRLF" : (text.contains { $0 == "\r\n" } ? String(localized: "Mixed") : "LF")
        return (hasBOM ? "UTF-8 BOM" : "UTF-8") + " · " + endings
    }

    var encoded: Data {
        let output = usesCRLF ? text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\n", with: "\r\n") : text
        var data = hasBOM ? Self.bom : Data()
        data.append(contentsOf: output.utf8)
        return data
    }

    enum ReloadDecision { case ignore, confirm, reload }

    func reloadDecision(disk: MarkdownDocument, edited: Bool,
                        confirmed: Bool = false) -> ReloadDecision {
        if encoded == disk.encoded { return .ignore }
        if edited && !confirmed { return .confirm }
        return .reload
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: encoded)
    }
}
