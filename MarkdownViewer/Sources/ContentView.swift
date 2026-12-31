import SwiftUI

struct ContentView: View {
    @Binding var document: MarkdownDocument
    let fileURL: URL?
    #if os(macOS)
    @Environment(\.openDocument) private var openDocument
    #else
    private struct LinkedFile: Identifiable {
        let id: URL
        let text: String
    }
    @State private var linkedFile: LinkedFile?
    #endif
    @AppStorage("remoteImagePolicy") private var imagePolicy = ImagePolicy.ask
    @AppStorage("allowHTTPLinks") private var allowHTTP = false
    @AppStorage("syncScroll") private var syncScroll = true
    @AppStorage("typingAssist") private var typingAssist = true
    @State private var loadOnce = false
    @State private var remoteImages = false
    @State private var simplified = false
    @State private var blockedLink = false
    @State private var commands = NotificationCenter()
    #if os(macOS)
    @StateObject private var draft = DraftWriter()
    @State private var watcher: FileWatcher?
    @State private var conflict: DocumentConflict?
    @State private var reloadError: String?
    @State private var diskStatus = DiskStatus.available
    @State private var statusCheck: Task<Void, Never>?
    #endif
    #if os(macOS) && APP_STORE
    @State private var folderDenied = false
    #endif
    @SceneStorage("viewMode") private var viewMode: ViewMode = .preview
    @SceneStorage("showFrontmatter") private var showFrontmatter: Bool = false
    @SceneStorage("zoomRatio") private var zoomRatio: Double = 1.0
    @SceneStorage("highlightCurrentLine") private var highlightCurrentLine: Bool = true
    @SceneStorage("renderTheme") private var renderThemeRaw: String = RenderTheme.auto.rawValue
    @State private var findQuery: String = ""
    @AppStorage("readingStyle") private var reading = StoredReading()
    @SceneStorage("readerFocus") private var focusMode = false
    @State private var showSettings = false
    @State private var showFind: Bool = false

    private static let zoomStep: Double = 0.1
    private static let zoomMin: Double = 0.5
    private static let zoomMax: Double = 3.0

    @State private var analyzed: (revision: UUID, result: DocumentAnalysis)?
    private var analysis: DocumentAnalysis? {
        analyzed?.revision == document.revision ? analyzed?.result : nil
    }
    private var hasFrontmatter: Bool { analysis?.hasFrontmatter ?? false }
    private var outlineHeadings: [OutlineHeading] { analysis?.headings ?? [] }

    private var renderTheme: RenderTheme {
        RenderTheme(rawValue: renderThemeRaw) ?? .auto
    }

    #if os(iOS)
    @State private var splitFrames: SplitFrames?
    @Environment(\.dynamicTypeSize) private var typeSize
    #endif

    private var availableModes: [ViewMode] {
        #if os(iOS)
        if splitFrames == nil { return [.preview, .code] }
        #endif
        return ViewMode.allCases
    }

    // A compact window temporarily shows the editor without losing the Split preference.
    private var effectiveMode: ViewMode {
        availableModes.contains(viewMode) ? viewMode : .code
    }

    private var layout: some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                #if os(macOS)
                if let fileURL, let message = diskStatus.message(for: fileURL.lastPathComponent) {
                    DiskStatusBar(message: message) {
                        NSDocumentController.shared.document(for: fileURL)?.saveAs(nil)
                    }
                }
                #endif
                #if os(macOS)
                if !focusMode { DefaultAppBar() }
                #endif
                #if os(macOS) && APP_STORE
                if folderDenied, let fileURL, effectiveMode != .code { FolderAccessBar(document: fileURL) }
                #endif
                if simplified && effectiveMode != .code { simplifiedBar }
                if remoteImages && imagePolicy == .ask && !loadOnce && effectiveMode != .code {
                    HStack {
                        Image(systemName: "hand.raised")
                        Text("Remote images blocked").font(.caption)
                        Spacer()
                        Button("Load in This Window") { loadOnce = true }
                    }
                    .padding(8)
                    .background(.bar)
                }
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(backgroundColor)
                    .overlay(alignment: .top) { findBar }
                    #if os(iOS)
                    .onGeometryChange(for: SplitFrames?.self) { proxy in
                        SplitFrames.measure(proxy, largeText: typeSize.isAccessibilitySize)
                    } action: { splitFrames = $0 }
                    #endif
                #if os(iOS)
                if !focusMode {
                    Divider()
                    modeBar
                }
                #else
                if viewMode != .code && !focusMode && reading.value.showStats {
                    Divider()
                    statsBar
                }
                #endif
            }
            #if os(macOS)
            .frame(minWidth: 320, minHeight: 320)
            #endif
        }
        .animation(.easeInOut(duration: 0.15), value: showFind)
        .toolbar { toolbarContent }
        .onReceive(commands.publisher(for: .toggleFocusMode)) { _ in focusMode.toggle() }
        .sheet(isPresented: $showSettings) {
            NavigationStack {
                ReadingSettings()
                    .toolbar { Button("Done") { showSettings = false } }
            }
            #if os(macOS)
            .frame(width: 520, height: 570)
            #endif
        }
        .task(id: document.revision) { [source = document.text, revision = document.revision] in
            if analyzed != nil { try? await Task.sleep(nanoseconds: 160_000_000) }
            guard !Task.isCancelled, let result = try? await DocumentAnalysis.analyze(source),
                  !Task.isCancelled else { return }
            guard document.revision == revision else { return }
            analyzed = (revision, result)
        }
    }

    /// Over the document only: the bars above keep their buttons reachable.
    @ViewBuilder
    private var findBar: some View {
        if showFind && effectiveMode != .code {
            FindBar(
                query: $findQuery,
                onClose: {
                    showFind = false
                    findQuery = ""
                },
                onSubmit: { forward in
                    post(.findRequest, userInfo: ["query": findQuery, "forward": forward])
                }
            )
            .frame(maxWidth: 420)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    private var simplifiedBar: some View {
        HStack {
            Image(systemName: "exclamationmark.triangle")
            Text("The preview stopped unexpectedly. Showing plain text.").font(.caption)
            Spacer()
            Button("Try Again") { commands.post(name: .retryPreview, object: nil) }
        }
        .padding(8)
        .background(.bar)
    }

    private var linkedContent: some View {
        layout
        .onReceive(commands.publisher(for: .remoteImagesDetected)) { note in
            remoteImages = note.object as? Bool ?? false
        }
        .onReceive(commands.publisher(for: .previewSimplified)) { simplified = $0.object as? Bool ?? false }
        .onReceive(commands.publisher(for: .linkBlocked)) { _ in blockedLink = true }
        #if os(macOS) && APP_STORE
        .onReceive(commands.publisher(for: .localFileBlocked)) { _ in folderDenied = FolderAccess.isDenied(fileURL) }
        .onReceive(FolderAccess.shared.$revision.dropFirst()) { _ in
            guard folderDenied, !FolderAccess.isDenied(fileURL) else { return }
            folderDenied = false
            commands.post(name: .refreshPreview, object: nil)
        }
        #endif
        .onReceive(commands.publisher(for: .openRelativeDocument)) { note in
            guard let url = note.object as? URL else { return }
            Task {
                do {
                    #if os(macOS)
                    try await openDocument(at: url)
                    #else
                    let text = try await Task.detached {
                        try MarkdownDocument(data: Data(contentsOf: url)).text
                    }.value
                    linkedFile = LinkedFile(id: url, text: text)
                    #endif
                } catch {
                    #if os(macOS) && APP_STORE
                    folderDenied = FolderAccess.isDenied(fileURL)
                    if folderDenied { return }
                    #endif
                    blockedLink = true
                }
            }
        }
        #if os(iOS)
        .sheet(item: $linkedFile) { file in
            NavigationStack {
                WebView(markdown: file.text, theme: renderTheme, fileURL: file.id)
                    .navigationTitle(file.id.lastPathComponent)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("Done") { linkedFile = nil } }
            }
        }
        #endif
        .onChange(of: imagePolicy) { _ in loadOnce = false }
        .onChange(of: fileURL) { _ in
            loadOnce = false
            #if os(macOS) && APP_STORE
            folderDenied = false
            #endif
        }
        .alert("Link unavailable", isPresented: $blockedLink) { Button("OK") {} } message: { Text("Check the link and privacy settings. Local Markdown links must stay inside the document folder.") }
    }

    private var watchedContent: some View {
        linkedContent
        .focusedSceneValue(\.documentCommands, commands)
        #if os(macOS)
        .onAppear { watch(fileURL) }
        .alert("Cannot save recovery draft", isPresented: $draft.failed) {
            Button("OK") {}
        } message: { Text("Save your changes manually to avoid losing edits.") }
        .onChange(of: fileURL) { url in
            watch(url)
            // Save As writes the new file before it is watched: compare once now.
            if let url { reload(url, manual: false) }
            NotificationCenter.default.post(name: .documentMoved, object: nil)
        }
        .onDisappear { watcher?.stop(); watcher = nil; statusCheck?.cancel() }
        .onReceive(commands.publisher(for: .diskChanged)) { note in
            guard let url = note.object as? URL, url == fileURL else { return }
            checkDisk(url)
            reload(url, manual: false)
        }
        .onReceive(commands.publisher(for: .reloadActiveDocument)) { _ in
            guard let fileURL else { return }
            checkDisk(fileURL)
            reload(fileURL, manual: true)
        }
        .sheet(item: $conflict) { snapshot in
            ConflictComparison(conflict: snapshot, keep: { conflict = nil }) {
                guard fileURL == snapshot.url else { conflict = nil; return }
                reload(snapshot.url, manual: true, approval: snapshot)
            }
        }
        .alert("Cannot reload document", isPresented: Binding(
            get: { reloadError != nil }, set: { if !$0 { reloadError = nil } }
        )) { Button("OK") {} } message: { Text(reloadError ?? "") }
        #endif
    }

    var body: some View {
        watchedContent
        .onReceive(commands.publisher(for: .toggleFindBar)) { _ in
            if effectiveMode == .code { findInSource(replace: false); return }
            if showFind { showFind = false; findQuery = "" } else { showFind = true }
        }
        .onReceive(commands.publisher(for: .findAndReplace)) { _ in
            if effectiveMode != .preview { findInSource(replace: true) }
        }
        #if os(macOS)
        .onReceive(commands.publisher(for: .findNext)) { _ in
            if effectiveMode == .code { commands.post(name: .editorFind, object: NSTextFinder.Action.nextMatch) }
        }
        .onReceive(commands.publisher(for: .findPrevious)) { _ in
            if effectiveMode == .code { commands.post(name: .editorFind, object: NSTextFinder.Action.previousMatch) }
        }
        #endif
        .onReceive(commands.publisher(for: .toggleViewMode)) { _ in
            // Cycle uniquement parmi les modes disponibles pour la plateforme
            let modes = availableModes
            guard let i = modes.firstIndex(of: effectiveMode) else { viewMode = modes[0]; return }
            viewMode = modes[(i + 1) % modes.count]
        }
        .onReceive(commands.publisher(for: .zoomIn)) { _ in
            zoomRatio = min(Self.zoomMax, zoomRatio + Self.zoomStep)
        }
        .onReceive(commands.publisher(for: .zoomOut)) { _ in
            zoomRatio = max(Self.zoomMin, zoomRatio - Self.zoomStep)
        }
        .onReceive(commands.publisher(for: .zoomReset)) { _ in
            zoomRatio = 1.0
        }
        .onReceive(commands.publisher(for: .toggleCurrentLineHighlight)) { _ in
            highlightCurrentLine.toggle()
        }
    }

    private var editorText: Binding<String> {
        #if os(macOS)
        let binding = $document
        return Binding(get: { binding.wrappedValue.text }, set: { [draft, fileURL] text in
            var next = binding.wrappedValue
            next.text = text
            binding.wrappedValue = next
            draft.edit(next, url: fileURL)
        })
        #else
        return $document.text
        #endif
    }

    private var preview: WebView {
        WebView(markdown: document.text, zoom: zoomRatio, theme: renderTheme, commands: commands,
                showFrontmatter: showFrontmatter, fileURL: fileURL,
                imagePolicy: imagePolicy == .ask && loadOnce ? .allow : imagePolicy,
                allowHTTP: allowHTTP, reading: reading,
                syncScroll: syncScroll && effectiveMode == .split)
    }

    private var editor: MarkdownEditor {
        MarkdownEditor(text: editorText, highlightCurrentLine: highlightCurrentLine, commands: commands,
                       syncScroll: syncScroll && effectiveMode == .split, assist: typingAssist, fileURL: fileURL)
    }

    @ViewBuilder
    private var content: some View {
        switch viewMode {
        case .preview:
            preview
        case .code:
            editor
        case .split:
            #if os(macOS)
            HSplitView {
                editor
                    .frame(minWidth: 240)
                preview
                    .frame(minWidth: 240)
            }
            #else
            AdaptiveSplitView(editor: editor, preview: preview)
            #endif
        }
    }

    /// Word count and reading time for the document body (frontmatter excluded, so
    /// YAML keys don't inflate the count).
    private var statsBar: some View {
        HStack {
            statsLabels
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(.bar)
    }

    private var statsLabels: some View {
        let wordCount = analysis?.words ?? 0
        let minutes = max(1, Int((Double(wordCount) / 200.0).rounded()))
        return HStack(spacing: 12) {
            Label("\(wordCount) words", systemImage: "text.word.spacing")
            Label("\(minutes) min read", systemImage: "clock")
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .opacity(analysis == nil ? 0 : 1)
        .accessibilityHidden(analysis == nil)
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private var modePicker: some View {
        Picker("View Mode", selection: Binding(get: { effectiveMode }, set: { viewMode = $0 })) {
            ForEach(availableModes) { mode in
                Image(systemName: mode.systemImage)
                    .accessibilityLabel(mode.label)
                    .help(mode.label)
                    .tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .frame(width: CGFloat(availableModes.count) * 50)
    }

    #if os(iOS)
    /// Not in the navigation bar: the document's Rename menu takes the taps in the
    /// title area, and a leading item disappears when the device rotates.
    private var modeBar: some View {
        HStack(spacing: 0) {
            if effectiveMode != .code && reading.value.showStats { statsLabels }
            Spacer(minLength: 12)
            modePicker.layoutPriority(1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(.bar)
    }
    #endif

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if focusMode {
            ToolbarItem(placement: .primaryAction) {
                Button { focusMode = false } label: {
                    Label("Exit Focus", systemImage: "arrow.down.right.and.arrow.up.left")
                }
                .keyboardShortcut(.escape, modifiers: [])
            }
        } else {
            standardToolbar
        }
    }

    @ToolbarContentBuilder
    private var standardToolbar: some ToolbarContent {
        #if os(macOS)
        ToolbarItem(placement: .principal) { modePicker }
        #endif
        if analyzed?.result.headings.isEmpty == false {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    let entries = MarkdownOutline.menuEntries(outlineHeadings)
                    ForEach(entries.shown) { heading in
                        Button(outlineLabel(for: heading)) {
                            post(.scrollToHeadingRequest, userInfo: ["index": heading.id])
                        }
                    }
                    if entries.hidden > 0 {
                        Divider()
                        Text("\(entries.hidden) more headings")
                    }
                } label: {
                    Image(systemName: "list.bullet.indent")
                }
                .help("Document outline")
                // No WebView exists in the Code hierarchy — the notification would
                // land nowhere.
                .disabled(effectiveMode == .code || analysis == nil)
            }
        }
        ToolbarItem(placement: .primaryAction) {
            Menu {
                Picker("Theme", selection: $renderThemeRaw) {
                    ForEach(RenderTheme.allCases) { theme in
                        Text(theme.label).tag(theme.rawValue)
                    }
                }
                .pickerStyle(.inline)
                Divider()
                Button("Reading & Privacy…") { showSettings = true }
                Button("Focus Mode") { focusMode = true }
            } label: {
                Image(systemName: renderTheme == .auto ? "paintpalette" : "paintpalette.fill")
            }
            .help("Appearance, reading and privacy")
            .disabled(effectiveMode == .code)
        }
        ToolbarItem(placement: .primaryAction) {
            Button {
                showFrontmatter.toggle()
            } label: {
                Image(systemName: showFrontmatter ? "tag.fill" : "tag")
            }
            .help(showFrontmatter ? "Hide YAML frontmatter" : "Show YAML frontmatter")
            .disabled(!hasFrontmatter)
            .keyboardShortcut("y", modifiers: [.command, .shift])
        }
        #if os(iOS)
        // Find and print otherwise need a hardware keyboard (⌘F, ⌘P).
        ToolbarItem(placement: .primaryAction) {
            Menu {
                Button { effectiveMode == .code ? findInSource(replace: false) : (showFind = true) } label: { Label("Find…", systemImage: "magnifyingglass") }
                Button { post(.printActiveDocument) } label: { Label("Print…", systemImage: "printer") }
                    .disabled(effectiveMode == .code)
                Button { post(.exportPDFActiveDocument) } label: { Label("Export as PDF…", systemImage: "arrow.down.doc") }
                    .disabled(effectiveMode == .code)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .accessibilityLabel(Text("More actions"))
        }
        #endif
        #if os(macOS)
        ToolbarItem(placement: .primaryAction) {
            Button {
                post(.exportPDFActiveDocument)
            } label: {
                Image(systemName: "arrow.down.doc")
            }
            .help("Export as PDF…")
            // No WebView exists in the Code hierarchy — nothing to export from.
            .disabled(effectiveMode == .code)
        }
        #endif
    }

    /// Indented by heading level; an empty ATX title (`### ###`) would otherwise
    /// render as an invisible menu row.
    private func outlineLabel(for heading: OutlineHeading) -> String {
        let indent = String(repeating: "    ", count: max(0, heading.level - 1))
        return indent + (heading.title.isEmpty ? "—" : heading.title)
    }

    private var backgroundColor: Color {
        #if os(macOS)
        Color(nsColor: .textBackgroundColor)
        #else
        Color(uiColor: .systemBackground)
        #endif
    }

    /// The editor uses the find bar of the system, which also replaces.
    private func findInSource(replace: Bool) {
        #if os(macOS)
        commands.post(name: .editorFind,
                      object: replace ? NSTextFinder.Action.showReplaceInterface : .showFindInterface)
        #else
        commands.post(name: .editorFind, object: replace)
        #endif
    }

    private func post(_ name: Notification.Name, userInfo: [AnyHashable: Any]? = nil) {
        commands.post(name: name, object: nil, userInfo: userInfo)
    }

    #if os(macOS)
    private func watch(_ url: URL?) {
        watcher?.stop()
        watcher = nil
        conflict = nil
        checkDisk(url)
        guard let url else { return }
        // Capture the command center only, never the view that owns the watcher.
        let center = commands
        watcher = FileWatcher(url: url) {
            center.post(name: .diskChanged, object: url)
        }
    }

    private func checkDisk(_ url: URL?) {
        statusCheck?.cancel()
        let status = DiskStatus(url)
        guard status == .missing else { diskStatus = status; return }
        // macOS can take over a second to report that a missing file only moved.
        statusCheck = Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if !Task.isCancelled { diskStatus = DiskStatus(url) }
        }
    }

    private func reload(_ url: URL, manual: Bool, approval: DocumentConflict? = nil) {
        guard let native = NSDocumentController.shared.document(for: url),
              native.fileURL == url, let type = native.fileType else {
            if manual { reloadError = String(localized: "The file is no longer available at its original location.") }
            return
        }
        if !manual {
            // The old path of a moved or deleted file has nothing to load. The
            // watcher reports it again if it comes back.
            guard let modified = try? FileManager.default
                .attributesOfItem(atPath: url.path)[.modificationDate] as? Date else { return }
            // NSDocument records the date of its own saves. Text typed since then
            // is newer than the file, not in conflict with it. A whole-second date may
            // come from a volume too coarse to tell two writes apart: compare bytes.
            if conflict == nil, native.isDocumentEdited, modified == native.fileModificationDate,
               modified.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1) != 0 { return }
        }
        do {
            let disk = try MarkdownDocument(data: Data(contentsOf: url))
            // A second external write invalidates the previously reviewed pair.
            let confirmed = approval?.matches(url: url, local: document, disk: disk) == true
            switch document.reloadDecision(disk: disk, edited: native.isDocumentEdited || conflict != nil,
                                           confirmed: confirmed) {
            case .ignore:
                draft.clear()
                conflict = nil
            case .confirm:
                conflict = DocumentConflict(url: url, local: document, disk: disk)
            case .reload:
                // Let DocumentGroup replace the model without marking it as a user edit.
                try native.revert(toContentsOf: url, ofType: type)
                draft.clear()
                conflict = nil
            }
        } catch {
            conflict = nil
            reloadError = error.localizedDescription
        }
    }
    #endif
}
