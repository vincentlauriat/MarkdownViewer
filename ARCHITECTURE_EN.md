# Architecture — MarkdownViewer

## Overview

```
┌─────────────────────────────────────────────────┐
│                   macOS Finder                  │
│            (double-click on file.md)            │
└─────────────────────┬───────────────────────────┘
                      │ Launch Services
                      ▼
┌─────────────────────────────────────────────────┐
│      MarkdownViewer.app  (SwiftUI + AppKit)     │
│                                                 │
│  ┌─────────────────────────────────────────┐    │
│  │            DocumentGroup                │    │
│  │   (multi-window, Open Recent, save)     │    │
│  └─────────────────┬───────────────────────┘    │
│                    │                            │
│  ┌─────────────────▼───────────────────────┐    │
│  │      MarkdownDocument: FileDocument     │    │
│  │   readableContentTypes = [.markdown]    │    │
│  └─────────────────┬───────────────────────┘    │
│                    │                            │
│  ┌─────────────────▼───────────────────────┐    │
│  │       ContentView ⊕ FindBar overlay     │    │
│  └─────────────────┬───────────────────────┘    │
│                    │                            │
│  ┌─────────────────▼───────────────────────┐    │
│  │     WebView (NSViewRepresentable)       │    │
│  │  ┌───────────────────────────────────┐  │    │
│  │  │ Coordinator                       │  │    │
│  │  │  ├─ FileWatcher (DispatchSource)  │  │    │
│  │  │  ├─ Theme observer (KVO)          │  │    │
│  │  │  └─ Notification observers        │  │    │
│  │  └───────────────────────────────────┘  │    │
│  │              ┌─────────┐                │    │
│  │              │WKWebView│                │    │
│  │              └────┬────┘                │    │
│  └───────────────────┼──────────────────────┘   │
└──────────────────────┼──────────────────────────┘
                       │ evaluateJavaScript
                       ▼
┌─────────────────────────────────────────────────┐
│   Web bundle (Resources/web/, file://)          │
│   ├── index.html                                │
│   ├── render.js                                 │
│   └── vendor/                                   │
│       ├── markdown-it · markdown-it-task-lists  │
│       ├── markdown-it-footnote                  │
│       ├── markdown-it-footnote                  │
│       ├── highlight.js + GitHub themes          │
│       ├── katex + fonts                        │
│       ├── mermaid                               │
│       ├── dompurify                             │
│       └── github-markdown.css                   │
└─────────────────────────────────────────────────┘
```

## Tech stack

| Layer | Choice | Rationale |
|---|---|---|
| Language | Swift 5.9+ | Native macOS, future iOS / iPadOS |
| UI | SwiftUI | Cross-platform across Apple devices, multi-window for free |
| Document model | `DocumentGroup` + `FileDocument` | Native file association, Open Recent menu, iCloud Drive support |
| Render host | `WKWebView` via `NSViewRepresentable` | Lets us reuse the rich JS Markdown ecosystem |
| Markdown parser | `markdown-it` (JS) | CommonMark + GFM, plugin-friendly (tables, task lists) |
| Code highlighting | `highlight.js` (JS) | Lightweight (~100 KB), ships GitHub light/dark themes |
| Math | `KaTeX` (JS) | Server-grade quality, fast |
| Diagrams | `Mermaid` (JS) | De-facto standard |
| Sanitisation | `DOMPurify` (JS) | Defence in depth on top of `markdown-it` `html: false` |
| Style | `github-markdown-css` | Familiar look, light + dark variants |
| File watching | `DispatchSource.makeFileSystemObjectSource` | Low-level, robust, debounced |
| Project file | `XcodeGen` | YAML source of truth, no `.pbxproj` merge pain |

## Swift modules

```
MarkdownViewer/Sources/
├── MarkdownViewerApp.swift     — @main, DocumentGroup(newDocument:), menu commands
├── MarkdownDocument.swift      — FileDocument + UTType.markdown (read+write)
├── ContentView.swift           — Mode Picker (toolbar on macOS, bottom bar on iOS) + ZStack(content, FindBar)
│                                 switches Preview / Split / Source via @SceneStorage
├── ViewMode.swift              — enum Preview / Split / Source + cycle helper
├── WebView.swift               — NS/UIViewRepresentable around WKWebView
│                                 (Coordinator owns FileWatcher + observers)
├── MarkdownEditor.swift        — NS/UITextView wrapper with NSTextStorage syntax
│                                 highlighting (regex-based) + native undo/redo,
│                                 shared Highlighter + Palette across macOS/iOS
├── LineNumberRulerView.swift   — NSRulerView subclass attached as the editor's
│                                 verticalRulerView. macOS only (#if os(macOS)).
│                                 Soft-wrap-aware: only paragraph starts get a number.
├── FindBar.swift               — SwiftUI floating find bar (NSSearchField-like)
├── FileWatcher.swift           — DispatchSource-based live reload (macOS only)
├── AppLinks.swift              — every web address the app opens or fetches
└── HelpWindows.swift           — internal Help / What's New / About windows
                                  (macOS only). Help & What's New fetch live
                                  from GitHub raw / API and render through the
                                  same WebView pipeline as documents. About is
                                  a custom replacement for the system panel
                                  that includes a "View on GitHub" button.

MarkdownViewer/Resources/
└── web/
    ├── index.html            — host page
    ├── render.js             — markdown-it + highlight.js + KaTeX + Mermaid pipeline
    └── vendor/               — pinned third-party libs (downloaded by Scripts/fetch-vendor.sh)

MarkdownViewerQL/                — Quick Look preview extension (macOS, v0.8)
├── Sources/
│   └── PreviewViewController.swift — QLPreviewingController + WKWebView, reuses
│                                     the same bundled web/ pipeline as the app
└── MarkdownViewerQL.entitlements  — app-sandbox + user-selected read-only + network.client
                                     (the only sandboxed target)
```

## Data flow

### Opening a file
1. Finder → Launch Services → `MarkdownViewer.app`
2. `DocumentGroup` instantiates a `MarkdownDocument` (reads UTF-8)
3. `ContentView` renders `WebView(markdown: document.text)` plus the optional `FindBar` overlay
4. `WebView.makeNSView` builds a `WKWebView` and calls `loadFileURL(index.html, allowingReadAccessTo: web/)`
5. On `webView(_:didFinish:)`, the Coordinator injects `window.renderMarkdown(<json string>)`
6. `render.js` parses Markdown, highlights code via `highlight.js`, renders math via KaTeX, replaces ` ```mermaid ` blocks with Mermaid diagrams

### Live reload
1. Coordinator picks up `webView.window?.representedURL` (set by `DocumentGroup` once the window is attached)
2. `FileWatcher` opens an `O_EVTONLY` file descriptor and a `DispatchSource` with mask `[.write, .delete, .rename, .extend]`. While the file is missing, it watches its parent folders instead and reports the file when it returns. In both states it also watches every symbolic link met on the way to the file, one hop at a time (links that lead to other links included, up to 32 hops): pointing any of them elsewhere sends no event to the file or folder it led to. While the file is missing, it also watches the last folder reached by following those links, since a link can lead away from the document's own folders, and the folders above it and above each link, which send them no event when they are renamed or removed. While the file is open, it watches the folders above the file, above its path and above each link for the same reason: renaming or replacing one leads the path to another file without telling the open one
3. On any event the change is debounced for 120 ms, then the file is re-read and `renderMarkdown(...)` re-injected
4. On `.delete` / `.rename` (atomic save: vim, VS Code), the watcher closes the old fd and opens a new one against the same path before reloading
5. Measured latency: ≈130 ms between disk change and re-render

### Dark mode
- KVO observes `NSApp.effectiveAppearance`
- On change, `webView.evaluateJavaScript("window.setTheme('dark' | 'light')")`
- `setTheme()` toggles `body[data-theme]`, switches the active `highlight.js` stylesheet, and re-initialises Mermaid with the matching theme

### Find
1. `Cmd+F` (menu command) posts `.toggleFindBar` → `ContentView` shows the overlay with `@FocusState`
2. Typing posts `.findRequest(query, forward: true)` on every keystroke
3. `Cmd+G` / `Cmd+Shift+G` post `.findNext` / `.findPrevious` (re-uses the last query)
4. Coordinator filters by `webView.window?.isKeyWindow` so inactive windows stay quiet, then calls `WKWebView.find(_:configuration:)` (native, macOS 12+)

### Editor mode (v0.2)
1. `DocumentGroup(newDocument: MarkdownDocument())` enables full editing — `Cmd+S`, dirty indicator (dot in close button), and auto-save on window resign-key are inherited from `NSDocument` plumbing
2. `ContentView` exposes a 3-way `Picker` (Preview / Split / Source) bound to `@SceneStorage("viewMode")` so the choice persists per window
3. **Source** mode mounts `MarkdownEditor` (NSTextView wrapper) bound to `$document.text`; edits propagate via the SwiftUI binding
4. **Split** mode wraps both panes in `HSplitView` — the divider is draggable, each pane has `minWidth: 240`
5. **Preview** mode keeps the original `WebView` — typing in the editor re-renders the preview in the next SwiftUI pass
6. Syntax highlighting in the editor is implemented via `NSTextStorage` attribute spans, recomputed on every `textDidChange` via a small set of regex (headings, bold, italic, inline code, fenced code, links, blockquotes, list markers)
7. Native undo/redo comes for free with `NSTextView.allowsUndo = true`
8. `Cmd+/` posts `.toggleViewMode` which cycles Preview → Split → Source → Preview

### Line numbers gutter (v0.5, macOS only)
1. `MarkdownEditor.makeNSView` instantiates `LineNumberRulerView(textView:scrollView:)`, attaches it as `scroll.verticalRulerView` and sets `hasVerticalRuler = true`, `rulersVisible = true`. AppKit takes over scroll synchronisation, line-wrapping awareness and clipping for free — same plumbing Xcode's gutter uses.
2. Width is recomputed on every `NSText.didChangeNotification` from `ceil(log10(lineCount + 1))` digits + horizontal padding (minimum 28 pt). When it changes by more than 0.5 pt the ruler calls `invalidateHashMarks()` so AppKit re-lays it out without flicker.
3. Three observers keep the ruler in sync: `NSText.didChangeNotification` (text edits), `boundsDidChangeNotification` on the clip view (scroll), `frameDidChangeNotification` on the text view (window resize).
4. `drawHashMarksAndLabels(in:)` walks the visible glyph range with `layoutManager.enumerateLineFragments(forGlyphRange:)`. A fragment receives a number only when the character at its location is at the document start or right after a `\n` — soft-wrap continuations are skipped (Xcode / VS Code convention).
5. Two edge cases are explicitly handled: an empty document still draws `"1"` at the top, and a document ending with `\n` numbers the trailing empty line via `layoutManager.extraLineFragmentRect`.
6. The Coordinator keeps a `weak ruler` so `updateNSView` can call `ruler?.needsDisplay = true` when the document text is replaced from outside (live-reload).

### Auto-update via Sparkle 2 (v0.6, macOS only)
1. `MarkdownViewerApp` instantiates an `SPUStandardUpdaterController(startingUpdater: true, …)`. Sparkle starts polling on launch and on a 24-hour schedule (`SUEnableAutomaticChecks` + `SUScheduledCheckInterval: 86400` in `Info.plist`). Since v0.6.2, Sparkle **never downloads silently**: `automaticallyDownloadsUpdates = false` (plus `SUAutomaticallyUpdate: false` as a plist safeguard) — the user always sees a prompt before anything is downloaded or installed. This was introduced after a silent background install against our custom-layout DMG failed and killed the running app.
2. Sparkle reads `SUFeedURL` from `Info.plist` (= `https://raw.githubusercontent.com/vincentlauriat/MarkdownViewer/main/appcast.xml`) and downloads the appcast.
3. Each item in the appcast is signed with an EdDSA signature (`sparkle:edSignature` attribute on `<enclosure>`). Sparkle verifies the signature against the public key embedded in `Info.plist` (`SUPublicEDKey`) before accepting any update — this is in addition to the Apple Developer ID + notarization checks.
4. If the appcast lists a higher `<sparkle:version>` than the running app's **`CFBundleVersion`** (an integer build number, bumped on every release — *not* the marketing version; since v0.7 `release.sh` reads the real build number via PlistBuddy, after a comparison bug where `0.7.0` was deemed older than build `1`), Sparkle's UI offers **Install and Relaunch** / **Remind Me Later** / **Skip This Version**. On install, Sparkle downloads the DMG, mounts it, validates the signature, swaps the running `.app`, and relaunches the new version — entirely automatic, no user drag-and-drop.
5. The **MarkdownViewer → Check for Updates…** menu item calls `updaterController.checkForUpdates(nil)` which forces a non-silent check (shows a result even when the app is up to date).
6. The pipeline producing published DMGs is `Scripts/release.sh <version>`. After Apple notarization + stapling, it auto-fetches Sparkle 2's `sign_update` tool (cached in `.sparkle-tools/`, gitignored), uses the EdDSA private key from the macOS keychain (account "MarkdownViewer", set up once via `generate_keys`) to sign the DMG, then writes / overwrites the repo-root `appcast.xml` with the new entry. The script prints the two suggested commands (`gh release create` + `git add appcast.xml && commit && push`) — it never pushes on its own.
7. **The EdDSA key pair must never be regenerated.** The public key is baked into every shipped `Info.plist`; regenerating the pair silently breaks auto-update for every existing install (they reject the new signature). This happened once: the original key (v0.6 → v0.8.0) was overwritten without a backup, forcing an assumed rotation with v0.8.1 — users on ≤ v0.8.0 had to download that one release manually. The active public key is `9PD2SBwLL4XoycyAGzaE+gO7ctuxSfuFMMajiZdXhXQ=`; `release.sh` carries a "DO NOT REGENERATE" warning block, and the private key should be exported once (`generate_keys -x`) to an offline backup.

### Content zoom and current-line highlight (v0.7, macOS only)
1. **Zoom** — `ContentView` holds `@SceneStorage("zoomRatio")` (Double, default 1.0). `Cmd+` / `Cmd-` / `Cmd0` post `.zoomIn` / `.zoomOut` / `.zoomReset`; the SwiftUI receivers clamp the value to `[0.5, 3.0]` with a 0.1 step and write it back to scene storage. `WebView` declares `var zoom: Double = 1.0`; `updateNSView` applies `webView.pageZoom = CGFloat(zoom)` only when the value changed (avoids redundant relayout). On iOS the prop exists but is ignored — `WKWebView.pageZoom` is macOS-only.
2. **Current-line highlight** — `LineNumberRulerView` adds a `currentLineNumber: Int` and a `var highlightCurrentLine: Bool = true`. A new observer on `NSTextView.didChangeSelectionNotification` recomputes the line by counting `\n`s before `selectedRange().location`; the ruler short-circuits the redraw when the line number hasn't changed. `drawNumber(_:atTextContainerY:textView:attrs:)` uses a semibold + `controlAccentColor` style for the matching number, falling back to the default tertiary gray otherwise.
3. **Plumbing** — `MarkdownEditor` exposes `var highlightCurrentLine: Bool = true` and pushes it to the ruler in `makeNSView` (initial) and `updateNSView` (when the binding flips). `ContentView` keeps `@SceneStorage("highlightCurrentLine")` and toggles it via `.toggleCurrentLineHighlight`, posted from a *View* menu item.

### Internal Help / What's New / About windows (v0.6, macOS only)
1. **Help** (`⌘?`) — `HelpWindowView` fetches `https://raw.githubusercontent.com/vincentlauriat/MarkdownViewer/main/README.md` via URLSession, then feeds the markdown to the same `WebView` pipeline used for documents. A footer button opens the GitHub README page in Safari.
2. **What's New** — `WhatsNewWindowView` queries `https://api.github.com/repos/vincentlauriat/MarkdownViewer/releases/latest` (since v0.8: single release object instead of the full list), and renders one `# title` + date + body markdown block the same way. The footer's "View all releases on GitHub" link gives access to the full history.
3. **About** — `AboutWindowView` replaces the standard SwiftUI About panel via `CommandGroup(replacing: .appInfo)`. Shows the app icon (96×96), name, version + build (read from `CFBundleShortVersionString` and `CFBundleVersion`), description, **View on GitHub** button, and copyright. `windowResizability(.contentSize)` keeps the window non-resizable, mimicking the system About panel.
4. All three windows are exposed through SwiftUI `Window` scenes with stable `id`s (`"about"`, `"help"`, `"whats-new"`); the menu items use `@Environment(\.openWindow)` to open them.
5. **Pitfall avoided**: a `View` extension that wrapped `self` in its body caused infinite recursion (`KERN_PROTECTION_FAILURE` stack overflow). Always use a sibling subview (here `FooterBar`), not an extension that re-emits the calling view.

### YAML frontmatter toggle (v0.2.x)
1. `render.js` runs `extractFrontmatter(text)` against `^---\n…\n---\n` at the start of the source. The captured YAML is rendered in a styled `<aside class="frontmatter">` above the main content; the body is parsed by markdown-it as usual.
2. `body.hide-frontmatter` (CSS) hides the aside without removing it from the DOM. `window.setFrontmatterVisible(bool)` toggles the class.
3. `ContentView` exposes a toolbar `Button` (`tag` / `tag.fill`, shortcut `⇧⌘Y`) bound to `@SceneStorage("showFrontmatter")` (default: `false` — hidden, à la Obsidian)
4. The button is `.disabled(!hasFrontmatter)` — Swift parses the first lines for `---` … `---` so the UI stays accurate without a JS round-trip
5. The visibility state is re-applied on every `flush()` from `WebView.Coordinator`, so live-reloading the file does not reset the toggle
6. `highlight.js` is invoked explicitly on the YAML `<code class="language-yaml">` block (markdown-it's `highlight` callback only fires on Markdown-parsed code fences, not on HTML we inject ourselves)

### Quick Look extension (v0.8, macOS only)
1. `MarkdownViewerQL` is an app-extension target (`com.apple.quicklook.preview` extension point) embedded in `MarkdownViewer.app/Contents/PlugIns/` — `embed: true, link: false` in `project.yml`. The sandbox also needs `network.client`, or `WKWebView` loads nothing; the CSP still blocks remote content. `release.sh` refuses an extension without its sandbox.
2. `PreviewViewController: QLPreviewingController` receives the file URL from Quick Look, reads the markdown, loads the **same bundled `web/` folder** (compiled into the extension's own bundle) into a `WKWebView`, and injects `window.renderMarkdown(...)` exactly like the main app — spacebar previews get code highlighting, KaTeX, Mermaid and dark mode for free.
3. `QLSupportedContentTypes: [net.daringfireball.markdown]`. Unlike the main app, the extension **is sandboxed** (`app-sandbox` + `files.user-selected.read-only` + `network.client` entitlements) — required for extension processes.
4. `release.sh` signs the `.appex` with Developer ID before signing the host app. Runtime validation requires a real signing identity: with ad-hoc signing the extension process crashes at XPC registration (nil team ID), so Quick Look only works on Developer ID-signed builds.

### CoreAnimation half-float crash workaround (v0.8.1, macOS only)
1. **Symptom**: system-side `SIGABRT` in QuartzCore while scrolling a document (most visible in Split mode) on Apple Silicon M4 — `Function image_rect_blit_frag_lph was not found in the library`. The missing function is the **half-float / EDR variant** of CoreAnimation's blit shader; reproduced on macOS 26.5.1 (release) and 27.0 (beta). No MarkdownViewer frame in the crashing stack: the defect is in the OS (reported to Apple, see `docs/apple-feedback-coreanimation-crash.md`).
2. **Mitigation layer 1 — opaque WebView**: `drawsBackground=false` was removed, `underPageBackgroundColor` is set per theme, and `index.html` uses solid themed backgrounds (`#ffffff` / `#0d1117`) so compositing uses a plain copy blit instead of alpha blending.
3. **Mitigation layer 2 — sRGB 8-bit pinning** (the one that worked): `pinSRGBColorSpace()` sets `window.colorSpace = .sRGB` and the layer's `contentsFormat = .RGBA8Uint`, routing CoreAnimation to the standard 8-bit shaders that exist. Downside: the window renders without wide-gamut/EDR — irrelevant for a markdown reader.

### Synchronized scrolling in Split
1. `render.js` puts `data-line` (source line, frontmatter included) on every block. Positions between two blocks are interpolated.
2. The editor posts `.editorScrolled` with a `ScrollPosition` (fractional line at the top of the pane). `WebView` calls `scrollToLine`, one call at a time, always with the latest position.
3. The other way, the page sends its line through the `previewScroll` message, only after a gesture of the reader (wheel, touch, keyboard): a render that moves the page does not move the source. The editor ignores the scroll it has just applied, which prevents a loop.
4. A heading chosen in the outline or a search result ends the following (`stopFollowingEditor`): the next render keeps the page where it is, and puts it back once the diagrams are drawn.

### Typing help and images
1. `EditorAssist.swift` computes each change (`TextEdit`) without a view. The macOS and iOS coordinators apply it through the typing path, so native undo works.
2. `ImageAssets.swift` (macOS) stores pasted or dropped images in `assets/`, never replacing one. An image already below the document's folder is linked without a copy.
3. Only typed text is completed: `insertText` on macOS, and on iOS neither a paste (`UITextPasteDelegate`) nor a change made while the find bar has the keyboard.
4. `SearchCommands` (`FindBar.swift`) sends each search command to the source or to the preview; in Split, Find Next goes to the pane searched last.
5. Wiki links are resolved relative to the document, with the same access rules as other local links (`PreviewPolicy.local`): no vault search.

### Print / Export PDF
1. `Cmd+P` (menu command) posts `.printActiveDocument`
2. Coordinator builds an `NSPrintInfo`, asks `webView.printOperation(with:)` for an `NSPrintOperation`, runs it modally against the active window
3. The native macOS print dialog handles "Save as PDF" via the standard PDF dropdown — no extra code required
4. Paper is always light: printing and *Export as PDF…* set `Coordinator.paper`, which applies the GitHub Light theme to the page (and redraws Mermaid diagrams) until the print sheet closes or the export ends, then restores the window's theme

## Things to watch

- **`WKWebView` security**: JavaScript is enabled, `markdown-it` runs with `html: false`, and DOMPurify wraps the output before injection — no untrusted HTML reaches the DOM. Navigation is intercepted in `decidePolicyFor`: external link clicks open via `NSWorkspace.shared.open`, everything else is denied.
- **Math**: `render.js` takes formulas out during Markdown parsing, so that backslashes and underscores reach KaTeX unchanged. `MarkdownOutline.swift` skips `$$` blocks by the same rule. At most 10,000 formulas are rendered, and none is started after 5 s; the others stay as source.
- **Web process stops**: when WebKit's content process crashes, the preview is loaded again. A document that stops it twice is shown as plain text, with a bar to try again, until it is edited (`WebView.Coordinator`).
- **Blocked render**: a render that blocks the page for 15 s is detected from Swift, because the page no longer answers. Releasing the `WKWebView` ends its process; a new one shows plain text. Quick Look gives up after 10 s and uses a native text view.
- **Dependencies**: web libraries are pinned by SHA-256 and Sparkle by exact version. `Scripts/audit-dependencies.py` checks them against osv.dev every week and when they change. It does not see the DOMPurify copy inside Mermaid (3.4.12 in Mermaid 11.17.2): its open advisories need `IN_PLACE`, `SAFE_FOR_TEMPLATES` or XHTML parsing, which Mermaid does not enable and a document cannot turn on. Review this again at each Mermaid update.
- **Local relative images**: must be resolved against the file's parent directory. Currently delegated to `WKWebView` since the app is not sandboxed; if sandbox is enabled later, a security-scoped bookmark on the parent directory is required and `loadFileURL(_:allowingReadAccessTo:)` must be reapplied.
- **Large files**: above ~500 KB the Markdown render starts to feel sluggish. A progressive renderer (chunks, intersection observer) is the right path but is out of scope for v1. Measured on 2026-12-21 (Debug build, Apple silicon, times to the last line shown, upper bounds):
  - 200 KB: about 2 s to open, 0.8 s to show an external edit;
  - 1 MB: 3.5 to 4.5 s, then 2.5 s;
  - 3 MB: 7 to 13 s, then 6 to 14 s;
  - 100 local images: 2 s to open; a 100-page PDF export in 3.3 s.

  The outline menu holds at most 200 entries (`MarkdownOutline.menuEntries`): every heading of the top levels that fit, completed with the first headings of the next level in document order, then "N more headings". With one entry per heading, a 3 MB file froze the window for 2 to 6 s each time SwiftUI rebuilt the menu; capped, the longest freeze is about 0.3 s.
- **Cross-platform**: keep `AppKit` imports out of the model layer. `MarkdownDocument` and `FileWatcher` are already AppKit-free; the iOS port mostly needs a UIKit-flavoured `WebView` wrapper and a redesigned `FindBar` for compact width classes.
- **XcodeGen `resources:`**: there is *no* top-level `resources:` key. Resources go inside `sources:` with `buildPhase: resources`. Misconfiguring this silently produces an `.app` bundle without any `Contents/Resources/`.
- **Swift 6 concurrency + `NotificationCenter`**: the closure passed to `addObserver` does *not* inherit `@MainActor` from the calling context. The `observe(_:action:)` helper types its parameter as `@escaping @MainActor @Sendable (Notification) -> Void` so the inference flows down to call sites without forcing `@MainActor in` everywhere.
- **`actool` thinning on Xcode 26**: produces an `AppIcon.icns` with only 4 sizes. Workaround: a `postCompileScripts` step in `project.yml` rebuilds the `.icns` via `iconutil` after `actool`. See `Scripts/make-icon.swift` for the source generation.
- **Code shared with the QL extension by copy, not by module**: `encodeForJS`, the theme-matching logic and the web-bundle loading are duplicated between `WebView.swift` and `PreviewViewController.swift`, and the whole `web/` folder is compiled into both bundles. Fine at the current size; a shared framework/package becomes worthwhile if a third consumer appears.
- **`sparkle:version` = `CFBundleVersion`**: Sparkle compares build numbers, not marketing versions. Every release must bump `CFBundleVersion` (integer) in `project.yml` across all four targets, or older installs will believe they are up to date.

### Mac App Store target

`MarkdownViewerMAS` builds the same sources with the `APP_STORE` condition: App Sandbox, no Sparkle, no crash watchdog. The sandbox opens the document only, so `FolderAccess` asks for its folder when a local image or link is refused, and keeps security-scoped bookmarks. The DMG target is unchanged. Both share one bundle identifier: build them in separate derived data folders. The App Store copy never shows GitHub, whose pages offer the DMG and Sparkle updates: Help opens the lauriat.fr page, What's New is left out (the App Store shows release notes), and About links to the website. `AppLinks` holds every address; `Scripts/release.sh` repeats the repository in `GITHUB_REPO`.
