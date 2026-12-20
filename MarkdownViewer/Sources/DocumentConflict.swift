#if os(macOS)
import SwiftUI

struct DocumentConflict: Identifiable {
    let id = UUID()
    let url: URL
    let local: MarkdownDocument
    let disk: MarkdownDocument

    func matches(url: URL, local: MarkdownDocument, disk: MarkdownDocument) -> Bool {
        self.url == url && self.local.encoded == local.encoded && self.disk.encoded == disk.encoded
    }
}

struct ConflictComparison: View {
    let conflict: DocumentConflict
    let keep: () -> Void
    let reload: () -> Void
    @State private var confirming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Two versions of \(conflict.url.lastPathComponent)").font(.headline)
            Text("Keep your edits to save a separate copy with Save As. Reloading discards your edits.")
            HSplitView {
                column("Your edits", conflict.local)
                column("On disk", conflict.disk)
            }
            HStack {
                Button("Reload from Disk…") { confirming = true }
                    .confirmationDialog("Discard your edits and reload?", isPresented: $confirming) {
                        Button("Discard Edits and Reload", role: .destructive, action: reload)
                    }
                Spacer()
                Button("Keep My Edits", action: keep).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(minWidth: 620, idealWidth: 840, minHeight: 360, idealHeight: 520)
    }

    private func column(_ title: LocalizedStringKey, _ document: MarkdownDocument) -> some View {
        VStack(alignment: .leading) {
            Text(title).bold()
            Text(document.formatDescription).font(.caption).foregroundStyle(.secondary)
            ScrollView([.vertical, .horizontal]) {
                Text(verbatim: document.text)
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(nsColor: .textBackgroundColor))
        }
        .padding(.horizontal, 6)
        .frame(minWidth: 230)
    }
}
#endif
