import SwiftUI

struct FindBar: View {
    @Binding var query: String
    let onClose: () -> Void
    let onSubmit: (Bool) -> Void  // forward = true ⇒ next, false ⇒ previous
    @FocusState private var focused: Bool

    #if os(macOS)
    private static let separatorColor = Color(nsColor: .separatorColor)
    #else
    private static let separatorColor = Color(uiColor: .separator)
    #endif

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)

            TextField("Find in document", text: $query)
                .textFieldStyle(.plain)
                .focused($focused)
                .onSubmit { onSubmit(true) }
                .frame(minWidth: 200)

            Divider().frame(height: 16)

            Button(action: { onSubmit(false) }) {
                Image(systemName: "chevron.up")
            }
            .buttonStyle(.borderless)
            .help("Previous (⇧⌘G)")
            .keyboardShortcut("g", modifiers: [.command, .shift])

            Button(action: { onSubmit(true) }) {
                Image(systemName: "chevron.down")
            }
            .buttonStyle(.borderless)
            .help("Next (⌘G)")
            .keyboardShortcut("g", modifiers: .command)

            Button(action: onClose) {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("Close (Esc)")
            .keyboardShortcut(.escape, modifiers: [])
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Self.separatorColor, lineWidth: 0.5)
        )
        .padding(12)
        .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
        .onAppear { focused = true }
        .onChange(of: query) { new in
            if !new.isEmpty { onSubmit(true) }
        }
    }
}

/// Request to the find bar of the source editor, the one of the system, which also replaces.
enum EditorFind {
    case find, replace, next, previous
}

/// Sends each search command to the source or to the preview. In Split, Find Next
/// and Find Previous go to the pane searched last.
struct SearchCommands: ViewModifier {
    let commands: NotificationCenter
    let mode: ViewMode
    @Binding var showFind: Bool
    @Binding var query: String
    @State private var inSource = false

    func body(content: Content) -> some View {
        content
            .onReceive(commands.publisher(for: .toggleFindBar)) { _ in
                if mode == .code { searchSource(.find) } else if showFind { closeBar() } else { showFind = true }
            }
            .onReceive(commands.publisher(for: .findAndReplace)) { _ in
                if mode != .preview { searchSource(.replace) }
            }
            .onReceive(commands.publisher(for: .findNext)) { _ in step(forward: true) }
            .onReceive(commands.publisher(for: .findPrevious)) { _ in step(forward: false) }
            .onChange(of: showFind) { shown in if shown { inSource = false } }
    }

    private func searchSource(_ request: EditorFind) {
        inSource = true
        closeBar()  // one search at a time
        commands.post(name: .editorFind, object: request)
    }

    private func closeBar() {
        showFind = false
        query = ""
    }

    private func step(forward: Bool) {
        if mode == .code || (mode == .split && inSource) {
            commands.post(name: .editorFind, object: forward ? EditorFind.next : .previous)
        } else {
            commands.post(name: .findRequest, object: nil, userInfo: ["forward": forward])
        }
    }
}
