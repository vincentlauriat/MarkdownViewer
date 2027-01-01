<div align="center">

# MarkdownViewer

**A native macOS app to open `.md` files instantly from Finder.**

Double‑click a Markdown file. See it rendered. Edit it in your favourite editor — it reloads on the fly.

[![Platform](https://img.shields.io/badge/platform-macOS%2013%2B-blue.svg)](https://www.apple.com/macos)
[![Release](https://img.shields.io/github/v/release/vincentlauriat/MarkdownViewer?color=brightgreen)](https://github.com/vincentlauriat/MarkdownViewer/releases/latest)
[![Dependency audit](https://github.com/vincentlauriat/MarkdownViewer/actions/workflows/audit.yml/badge.svg)](https://github.com/vincentlauriat/MarkdownViewer/actions/workflows/audit.yml)
[![Swift](https://img.shields.io/badge/Swift-5.9-orange.svg)](https://swift.org)
[![SwiftUI](https://img.shields.io/badge/SwiftUI-Document%20Group-purple.svg)](https://developer.apple.com/swiftui)
[![License](https://img.shields.io/badge/license-MIT-green.svg)](#license)

</div>

---
<img width="1376" height="768" alt="image" src="https://github.com/user-attachments/assets/2467ea41-1514-40d6-bab5-8affd9bacebe" />

## Why

Pre‑installed Markdown previewers on macOS are either non‑existent (TextEdit shows raw text) or heavy (Electron‑based apps take seconds to launch). MarkdownViewer is built around a single goal: **open a `.md` in under 300 ms** while still rendering tables, syntax‑highlighted code, math and Mermaid diagrams the way GitHub does.

It is a true native macOS document app — multi‑window, multi‑file, dark‑mode aware, with the standard `Open Recent` menu and `Cmd+P` print dialog.

## Features

| | |
| --- | --- |
| 📄 **Native document app** | `DocumentGroup` + `FileDocument` — multi‑window, Open Recent, file association out of the box |
| ⚡ **Fast cold start** | Single SwiftUI scene, bundled web assets, no remote fetch on launch |
| 🔄 **Live reload** | Edit in VS Code / vim / any editor — preview updates in ≈130 ms (handles atomic saves) |
| 🌗 **Dark mode** | Follows the system theme automatically, syncs with `effectiveAppearance` |
| 🎨 **GitHub‑flavoured rendering** | `markdown-it` + GFM tables + task lists |
| 🌈 **Syntax highlighting** | `highlight.js` with GitHub light/dark themes |
| 🧮 **Math** | Inline `$E=mc^2$` and display `$$ … $$` via KaTeX, matrices included; `$5 and $10` stays text |
| 📊 **Diagrams** | Mermaid flowcharts, sequence, class and Gantt diagrams, file trees…; one broken diagram leaves the others intact |
| ☑️ **Task lists** | Render `- [x]` / `- [ ]` natively |
| 💬 **Notes and alerts** | Footnotes (`[^1]`) and GitHub alerts (`> [!NOTE]`, `[!TIP]`, `[!WARNING]`…) |
| 🔗 **Wiki links** | `[[Note]]`, `[[Note\|label]]`, `[[#Heading]]` and `![[image.png]]`, relative to the document |
| 🔍 **Find** | `Cmd+F` opens a native search bar, `Cmd+G` / `Cmd+Shift+G` to navigate |
| 🗂️ **Document outline** | Toolbar menu lists the document's headings (indented by level) — pick one to jump straight to it |
| 🖨️ **Print / Export PDF** | `Cmd+P` uses the native print dialog (the standard "Save as PDF" works), or *File → Export as PDF…* / the toolbar button to save a PDF directly without the print dialog. Paper is always dark text on white, whatever the window's theme |
| 📊 **Word count & reading time** | A status bar under the preview shows the document's word count and estimated reading time |
| 💾 **Save As…** | Always-visible *File → Save As…* item to save the current document to a new location (the native alternate hidden behind ⌥ still works too) |
| ✏️ **Editor mode** | Toggle Preview / Split / Source via the toolbar, or the bottom bar on iPhone and iPad (`Cmd+/` cycles), syntax-highlighted `NSTextView`, native Cmd+S / dirty indicator / undo / redo |
| ↕️ **Synchronized Split** | Source and preview scroll together, in both directions. Can be turned off in Settings or from *View* |
| ⌨️ **Typing help** | Lists and quotes continue on Return, brackets close, `⌘B` / `⌘I` / `⇧⌘K` for bold, italic and link. *Find and Replace* in the source with `⌥⌘F` |
| 🖼️ **Paste images** | On the Mac, paste or drop an image in the source: it is saved in `assets/` next to the document and linked |
| 📐 **Line numbers gutter** | Native `NSRulerView` gutter on Source and Split modes — width grows with the document, soft-wrapped continuations are not numbered (Xcode / VS Code convention) |
| 🎯 **Current-line highlight** | The cursor's line number is rendered in bold + accent color in the gutter, follows the caret in real time. Toggle from *View* if you prefer it off |
| 📌 **Default app** | Offers to become the default app for Markdown files when it is not, from a bar you can dismiss for good or from Settings |
| 🔎 **Content zoom** | `⌘+` / `⌘-` / `⌘0` zoom the rendered preview (50 % → 300 %). Persisted per window, so each document keeps its own zoom level |
| 🎨 **Theme picker** | Auto (system) / GitHub Light / GitHub Dark / Sepia — from the palette menu in the toolbar, persisted per window |
| 🏷️ **Frontmatter toggle** | Auto-detects YAML frontmatter (Obsidian / Tolaria / Jekyll) and lets you hide it (`⇧⌘Y`) for a cleaner read |
| 👁️ **Quick Look** | Select a `.md` in Finder and press **Space** — full rendering (code, math, diagrams, dark mode) without opening the app |
| 🚀 **One-click auto-update** | Sparkle 2 + Apple-notarized DMGs + EdDSA signature — *Check for Updates…* prompts before downloading, then swaps and relaunches the new version automatically |
| 📖 **In-app Help & What's New** | Help (`⌘?`) and *What's New…* fetch the live README and release notes from GitHub and render them through the same Markdown pipeline as documents |
| 🔒 **Safe by default** | `markdown-it` HTML disabled, DOMPurify on top, all rendering offline (`file://`) |
| 🛟 **Crash recovery** | After an interruption, choose which documents to reopen and save local drafts as separate copies |
| ⚖️ **Conflict comparison** | When a file changes on disk while you have unsaved edits, compare both versions side by side before choosing |
| 🗑️ **Deleted file warning** | A bar warns when the open file was deleted or moved to the Trash, and offers *Save As…* |
| 📖 **Reading settings** | Typeface, text size, page width, line spacing, code wrapping and a focus mode |
| 🌍 **English and French** | Menus, settings and messages follow the system language |
| 🛡️ **Private previews** | Remote images are blocked until you allow them, for one window or always. Quick Look stays offline |

## Install

Grab the latest pre-built `.dmg` from the [GitHub Releases page](https://github.com/vincentlauriat/MarkdownViewer/releases/latest), mount it, and drag `MarkdownViewer.app` to `/Applications`.

Releases from **v0.5.1** onwards are signed with an Apple Developer ID, built with the Hardened Runtime, and notarized + stapled by Apple — they launch by double-click without any Gatekeeper warning, even offline.

Once installed, **Sparkle** (added in v0.6.0) takes over: every future release is downloaded, signed-checked, swapped and relaunched automatically when you click *Install and Relaunch* in the *Check for Updates…* dialog. No more drag-and-drop into `/Applications`.

## Quick start (build from source)

**Requirements:** macOS 13 (Ventura) or later, Xcode 15+ and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
brew install xcodegen
git clone https://github.com/vincentlauriat/MarkdownViewer.git
cd MarkdownViewer
./Scripts/build.sh run
```

That single script downloads vendored JS/CSS, generates the Xcode project, builds in Debug and launches the app on a sample document.

## Set as default `.md` handler

After the first build, the app is automatically registered with `LaunchServices`. To make it the default for every Markdown file:

1. In Finder, right‑click any `.md` file → **Get Info**
2. Expand **Open with** → choose **MarkdownViewer**
3. Click **Change All…**

From now on, double‑clicking any `.md` opens it in MarkdownViewer in a new window.

<img width="1376" height="768" alt="image" src="https://github.com/user-attachments/assets/6fcb6453-2e02-428d-abe1-22e97903c876" />

## Architecture

```
┌──────────────────────────────────────────────────┐
│                   macOS Finder                   │
│            (double‑click on file.md)             │
└──────────────────────┬───────────────────────────┘
                       │ Launch Services
                       ▼
┌──────────────────────────────────────────────────┐
│      MarkdownViewer.app  (SwiftUI + AppKit)      │
│                                                  │
│  ┌──────────────────────────────────────────┐    │
│  │            DocumentGroup                 │    │
│  │   (multi-window, Open Recent, save)      │    │
│  └──────────────────┬───────────────────────┘    │
│                     │                            │
│  ┌──────────────────▼───────────────────────┐    │
│  │      MarkdownDocument: FileDocument      │    │
│  │   readableContentTypes = [.markdown]     │    │
│  └──────────────────┬───────────────────────┘    │
│                     │                            │
│  ┌──────────────────▼───────────────────────┐    │
│  │       ContentView ⊕ FindBar overlay      │    │
│  └──────────────────┬───────────────────────┘    │
│                     │                            │
│  ┌──────────────────▼───────────────────────┐    │
│  │     WebView (NSViewRepresentable)        │    │
│  │  ┌────────────────────────────────────┐  │    │
│  │  │ Coordinator                        │  │    │
│  │  │  ├─ FileWatcher (DispatchSource)   │  │    │
│  │  │  ├─ Theme observer (KVO)           │  │    │
│  │  │  └─ Notification observers         │  │    │
│  │  └────────────────────────────────────┘  │    │
│  │              ┌─────────┐                 │    │
│  │              │WKWebView│                 │    │
│  │              └────┬────┘                 │    │
│  └───────────────────┼──────────────────────┘    │
└──────────────────────┼───────────────────────────┘
                       │ evaluateJavaScript
                       ▼
┌──────────────────────────────────────────────────┐
│   Resources/web/  (bundled, file://)             │
│   ├── index.html                                 │
│   ├── render.js                                  │
│   └── vendor/                                    │
│       ├── markdown-it · markdown-it-task-lists   │
│       ├── markdown-it-footnote                   │
│       ├── markdown-it-footnote                   │
│       ├── highlight.js + GitHub themes           │
│       ├── katex + fonts                          │
│       ├── mermaid                                │
│       ├── dompurify                              │
│       └── github-markdown.css                    │
└──────────────────────────────────────────────────┘
```

### Tech stack

| Layer | Choice | Reason |
| --- | --- | --- |
| Language | Swift 5.9 | Native macOS, future iOS/iPadOS |
| UI | SwiftUI | Cross‑platform Apple, multi‑window for free |
| Document model | `DocumentGroup` + `FileDocument` | Native file association, multi‑window, Open Recent, iCloud Drive |
| Rendering host | `WKWebView` via `NSViewRepresentable` | Lets us reuse the rich JS Markdown ecosystem |
| Markdown parser | [markdown-it](https://github.com/markdown-it/markdown-it) 14 | CommonMark + GFM, plugin‑friendly |
| Code highlight | [highlight.js](https://highlightjs.org) 11 | Tiny, ships GitHub themes |
| Math | [KaTeX](https://katex.org) 0.19 | Server‑grade quality, fast |
| Diagrams | [Mermaid](https://mermaid.js.org) 11 | De‑facto standard |
| Sanitisation | [DOMPurify](https://github.com/cure53/DOMPurify) 3 | Defence in depth on top of `html: false` |
| Style | [github-markdown-css](https://github.com/sindresorhus/github-markdown-css) 5 | Familiar look, light + dark variants |
| File watching | `DispatchSource.makeFileSystemObjectSource` | Low‑level, robust, debounced |
| Project file | [XcodeGen](https://github.com/yonaskolb/XcodeGen) | YAML source of truth, no merge pain on `.pbxproj` |

## Project layout

```
MarkdownViewer/
├── project.yml                    # XcodeGen spec (source of truth, macOS + iOS + Quick Look targets)
├── appcast.xml                    # Sparkle 2 update feed (regenerated by release.sh)
├── MarkdownViewer/
│   ├── Sources/
│   │   ├── MarkdownViewerApp.swift     # @main, DocumentGroup, menu commands, Sparkle updater
│   │   ├── MarkdownDocument.swift      # FileDocument + UTType.markdown
│   │   ├── ContentView.swift           # Toolbar + WebView / MarkdownEditor + FindBar overlay
│   │   ├── ViewMode.swift              # enum Preview / Split / Source
│   │   ├── WebView.swift               # NS/UIViewRepresentable around WKWebView
│   │   ├── MarkdownEditor.swift        # NS/UITextView wrapper + NSTextStorage highlighter
│   │   ├── LineNumberRulerView.swift   # NSRulerView gutter + current-line highlight (macOS)
│   │   ├── FindBar.swift               # SwiftUI floating find bar
│   │   ├── FileWatcher.swift           # DispatchSource-based live reload (macOS)
│   │   ├── DiskStatus.swift            # Deleted / trashed file bar (macOS)
│   │   ├── DocumentConflict.swift      # Side-by-side conflict comparison (macOS)
│   │   ├── DraftRecovery.swift         # Local drafts, one locked folder per session (macOS)
│   │   ├── CrashRecovery.swift         # Session marker + relaunch watchdog (macOS)
│   │   ├── PreviewPDF.swift            # Direct PDF export (macOS)
│   │   ├── PreviewImages.swift         # Local and consented remote images
│   │   ├── ReadingPreferences.swift    # Reading and privacy settings
│   │   ├── AppLinks.swift              # Every web address the app opens or fetches
│   │   ├── HelpWindows.swift           # In-app Help / What's New / About windows (macOS)
│   │   └── Shared/                     # WebPipeline + PreviewPolicy, shared with Quick Look
│   └── Resources/
│       ├── web/                        # index.html + render.js + vendor/
│       ├── Localizable.xcstrings       # French translation (English is the source)
│       └── Assets.xcassets/            # AppIcon (macOS .icns + iOS marketing 1024)
├── MarkdownViewerQL/
│   ├── Sources/PreviewViewController.swift   # Quick Look extension (same web pipeline)
│   └── MarkdownViewerQL.entitlements         # Sandbox + read-only files + WebKit loading
├── MarkdownViewerTests/                # Unit tests and real document window tests
├── .github/workflows/audit.yml         # Known vulnerabilities in the bundled libraries
├── Scripts/
│   ├── fetch-vendor.sh                 # Downloads pinned JS/CSS from jsDelivr
│   ├── build.sh                        # End-to-end: fetch → xcodegen → xcodebuild
│   ├── ci.sh                           # CI steps: build + tests (macOS or iOS Simulator)
│   ├── ci-remote.sh                    # Runs them on another Mac, posts the result on GitHub
│   ├── make-icon.swift                 # Generates the AppIcon PNGs from a single Swift draw
│   ├── make-dmg-background.swift       # Generates the DMG installer background image
│   ├── dmg-settings.py                 # DMG layout, built with a hash-pinned dmgbuild
│   └── release.sh                      # Release pipeline: Developer ID signing → notarization
│                                       # → stapling → DMG layout → Sparkle EdDSA → appcast.xml
├── release/                            # DMGs + release notes (local artifacts, gitignored)
├── docs/index.html                     # GitHub Pages landing page
├── sample.md                           # Stress-test document covering every feature
└── sample-long.md                      # 541-line stress doc for the line-numbers gutter
```

## Development

```bash
# Regenerate the Xcode project after editing project.yml
xcodegen generate

# Build only
xcodebuild -project MarkdownViewer.xcodeproj -scheme MarkdownViewer -configuration Debug build

# Run the unit tests
xcodebuild -project MarkdownViewer.xcodeproj -scheme MarkdownViewer -configuration Debug test

# Inspect runtime logs (the app uses os.Logger with a custom subsystem)
log show --predicate 'subsystem == "com.vincent.MarkdownViewer"' --info --last 1m
```

### Continuous integration

The macOS and iOS tests run on the maintainer's own Mac, not on GitHub: `./Scripts/ci-remote.sh [commit]` tests a pushed commit there over SSH and posts the result on the commit (`CI / macOS` and `CI / iOS Simulator`). The Mac is set once with `git config ci.host user@host`. It is deliberately not registered as a GitHub runner: this repository is public, and a pull request could then run its code on it. A pull request from a fork is therefore tested only after the maintainer has read it. On your own Mac, `./Scripts/ci.sh macos` and `./Scripts/ci.sh ios` run the same steps. GitHub Actions keeps the dependency audit.

Debug builds are signed ad‑hoc (`CODE_SIGN_IDENTITY=-`), which is enough for local development. Published releases go through `Scripts/release.sh`, which re-signs everything with a Developer ID certificate + Hardened Runtime, notarizes and staples the DMG, then signs it with the Sparkle EdDSA key and regenerates `appcast.xml`.

## Reading and privacy

Use the palette menu → **Reading & Privacy** or Settings on macOS to adjust type,
spacing, page width, code wrapping and the status bar. **Focus Mode** hides the
secondary controls. Exit with Escape or the toolbar button.

The bundled preview starts without remote images. Enable HTTPS images for the
current window from the banner or choose a persistent policy in settings. Loading
an image contacts its server. The loader rejects redirects and limits each file
to 10 MiB. HTTP links require a separate opt-in. Local Markdown links and raster
images must resolve inside the document directory and be readable by the app.
Quick Look uses the offline renderer. Sparkle and the Help window use separate
network connections. Very large documents (over 5 million UTF-16 code units)
use a plain-text fallback.

**iPhone and iPad** — The Preview / Split / Source switch is in the bar at the
bottom of the document, above the keyboard while typing. In the navigation bar
the system's Rename menu took its taps.

**iPhone Duo and iPad** — Split is available when the content area can fit both
panes. Strips reserved along a screen edge are not treated as folds. A vertical division separates source and preview. A horizontal division
places the editor below the preview on supported systems. When space runs out
the editor stays visible and the preferred split returns when space permits.
The iOS tests resize a real SwiftUI view and check the editor, selection and
rendered HTML. Physical hinge transitions still need a separate hands-on check.

**Build integrity** — Run `Scripts/verify-vendor.sh` to check the installed files,
or `Scripts/fetch-vendor.sh --check-only` to verify a fresh download in a temporary
directory. After reviewing an update, regenerate the web inventory with
`python3 Scripts/web-sbom.py > Scripts/web-sbom.json`, then
`python3 Scripts/audit-dependencies.py` to check for known vulnerabilities. The inventory covers the
bundled web dependencies, not all transitive dependencies of the app.

## Document recovery (macOS)

When the disk version differs from your unsaved edits, compare both sources side by side.
Choose **Keep My Edits** and **Save As…** to keep a separate copy, or confirm that
you want to discard your changes and reload.

During editing the app schedules local snapshots at 400 ms intervals. The latest
keystrokes may be missing after an abrupt exit. Drafts are stored as unencrypted
files in a private session directory under `~/Library/Application Support/MarkdownViewer/Drafts/`.
Closing a document normally clears its snapshot. A clean quit clears the current session.
After an interruption, save recovered drafts to new files and select the documents to reopen.
Deferred drafts are offered again at the next launch, and remain available under
**File → Recover Drafts…** until saved or deleted. Drafts of another running copy are left alone.

A bar above the document warns when its file was deleted or moved to the Trash, and offers **Save As…**.

## Roadmap

See the [approved roadmap (French)](ROADMAP.md) for v0.11 through v1.0, including adaptive reading and editing on iPhone Duo, and longer-term ideas.

- [x] **Viewer (v0.1)** — file association, rendering, live reload, find, print, M↓ icon
- [x] **Editor (v0.2)** — Preview / Split / Source toggle, native `Cmd+S`, dirty indicator, undo / redo, syntax-highlighted source
- [x] **Frontmatter toggle (v0.2.x)** — detect & hide YAML metadata (Obsidian / Tolaria style)
- [x] **iPadOS / iOS scaffold (v0.3)** — second target with `UIViewRepresentable` wrappers, shared sources via `#if os(macOS|iOS)`, asset catalog extended with iOS marketing icon. Runtime smoke-test still pending an App Store distribution decision.
- [x] **In-app updater (v0.4)** — GitHub Releases polling, semver-numeric compare, `Check for Updates…` menu, `Scripts/release.sh` to package signed DMGs
- [x] **Line numbers gutter (v0.5)** — `NSRulerView` subclass on the source editor, soft-wrap-aware, dynamic width
- [x] **Notarized releases (v0.5.1)** — Developer ID + Hardened Runtime + Apple notarization + stapler ticket
- [x] **Sparkle 2 auto-update + in-app Help / What's New / About (v0.6)** — one-click install-and-relaunch, internal windows for README and release notes, custom About with View on GitHub button
- [x] **Content zoom + current-line highlight (v0.7)** — `⌘+` / `⌘-` / `⌘0` zooms the preview (per-window), the gutter highlights the cursor's line in bold + accent color
- [x] **Quick Look extension (v0.8)** — preview in Finder with the spacebar, same rendering pipeline as the app
- [x] **Crash workaround (v0.8.1)** — pins the window to sRGB 8-bit to dodge a macOS QuartzCore/Metal half-float shader bug on Apple Silicon (reported to Apple)
- [x] **Theme picker (v0.9)** — Auto / GitHub Light / GitHub Dark / Sepia, persisted per window
- [x] **Crash recovery + visible Save As (v0.9.1)** — detached watchdog relaunches the app and reopens documents after a rare rendering crash; always-visible *File → Save As…*
- [x] **Outline, direct PDF export, word count (v0.10)** — document outline menu, *File → Export as PDF…*, status bar
- [x] **Document safety, private previews, reading settings (v0.11)** — conflict comparison, recoverable drafts, deleted file warning, blocked remote images, focus mode, working Quick Look extension
- [x] **Reliable previews (v0.12)** — plain text when a document blocks the preview, Mermaid 11, one broken diagram no longer hides the others, weekly dependency audit
- [x] **Default app (v0.13)** — offers to open your Markdown files with MarkdownViewer when another app does
- [x] **French (v0.14)** — menus, settings and messages in French on Mac, iPhone and iPad
- [ ] **Floating table of contents** — for long docs

## Contributing

This is a personal project but contributions are welcome. The codebase is small (~3,500 lines of Swift) and built around a single design principle: **delegate to native macOS APIs whenever possible, drop down to JavaScript only for what `WKWebView` already renders for free.**

Open an issue first if you plan to add a major feature.

## License

MIT — see [LICENSE](LICENSE).
