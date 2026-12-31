import SwiftUI

#if os(macOS)
import AppKit
typealias PlatformFont = NSFont
typealias PlatformColor = NSColor
#elseif os(iOS)
import UIKit
typealias PlatformFont = UIFont
typealias PlatformColor = UIColor
#endif

/// Mapping unifié des couleurs sémantiques (NSColor vs UIColor diffèrent sur les noms).
private enum Palette {
    static var label: PlatformColor {
        #if os(macOS)
        return .labelColor
        #else
        return .label
        #endif
    }
    static var secondaryLabel: PlatformColor {
        #if os(macOS)
        return .secondaryLabelColor
        #else
        return .secondaryLabel
        #endif
    }
    static var quaternaryLabel: PlatformColor {
        #if os(macOS)
        return .quaternaryLabelColor
        #else
        return .quaternaryLabel
        #endif
    }
    static var link: PlatformColor {
        #if os(macOS)
        return .linkColor
        #else
        return .link
        #endif
    }
    static var accent: PlatformColor {
        #if os(macOS)
        return .controlAccentColor
        #else
        return .tintColor
        #endif
    }
}

/// Wrapper d'un text view natif (NSTextView / UITextView) avec coloration syntaxique
/// Markdown basique. SwiftUI's `TextEditor` ne permet pas le styled text — on passe
/// par AppKit / UIKit selon la plateforme.
#if os(macOS)
struct MarkdownEditor: NSViewRepresentable {
    @Binding var text: String
    var highlightCurrentLine: Bool = true
    var commands: NotificationCenter?
    var syncScroll = false
    var assist = true
    var fileURL: URL?

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = MarkdownTextView.scrollableTextView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.borderType = .noBorder
        scroll.drawsBackground = false

        guard let textView = scroll.documentView as? NSTextView else { return scroll }
        textView.delegate = context.coordinator
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isRichText = false
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.smartInsertDeleteEnabled = false
        textView.font = MarkdownEditor.baseFont
        textView.textContainerInset = NSSize(width: 16, height: 16)
        textView.drawsBackground = false
        textView.postsFrameChangedNotifications = true
        textView.string = text
        context.coordinator.textView = textView
        Highlighter.apply(to: textView.textStorage, baseFont: MarkdownEditor.baseFont)

        let ruler = LineNumberRulerView(textView: textView, scrollView: scroll)
        ruler.highlightCurrentLine = highlightCurrentLine
        scroll.verticalRulerView = ruler
        scroll.hasVerticalRuler = true
        scroll.rulersVisible = true
        context.coordinator.ruler = ruler
        context.coordinator.configure(self)
        context.coordinator.observe(scroll)

        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.updateBinding($text)
        context.coordinator.configure(self)
        guard let textView = scroll.documentView as? NSTextView else { return }
        if let ruler = context.coordinator.ruler,
           ruler.highlightCurrentLine != highlightCurrentLine
        {
            ruler.highlightCurrentLine = highlightCurrentLine
        }
        if !textView.string.utf8.elementsEqual(text.utf8) {
            let selectedRanges = textView.selectedRanges
            textView.string = text
            let length = text.utf16.count
            textView.selectedRanges = selectedRanges.map {
                let range = $0.rangeValue
                let start = min(range.location, length)
                return NSValue(range: NSRange(location: start, length: min(range.length, length - start)))
            }
            Highlighter.apply(to: textView.textStorage, baseFont: MarkdownEditor.baseFont)
            context.coordinator.ruler?.needsDisplay = true
            context.coordinator.textReplaced()
        }
    }

    static let baseFont = PlatformFont.monospacedSystemFont(ofSize: 13, weight: .regular)

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        @Binding var text: String
        weak var textView: NSTextView?
        weak var ruler: LineNumberRulerView?
        private var commands: NotificationCenter?
        private var syncScroll = false
        private var assist = true
        private var tokens: [(NotificationCenter, NSObjectProtocol)] = []
        private var lines: LineIndex?
        private var applying = false
        private var following = false

        init(text: Binding<String>) { self._text = text }

        deinit { tokens.forEach { $0.0.removeObserver($0.1) } }

        func updateBinding(_ binding: Binding<String>) { _text = binding }

        func configure(_ editor: MarkdownEditor) {
            commands = editor.commands
            syncScroll = editor.syncScroll
            assist = editor.assist
            (textView as? MarkdownTextView)?.documentURL = editor.fileURL
        }

        func textReplaced() { lines = nil }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            lines = nil
            text = view.string
            Highlighter.apply(to: view.textStorage, baseFont: MarkdownEditor.baseFont)
        }

        // MARK: Typing help

        func textView(_ view: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
            guard assist, !applying, (view as? MarkdownTextView)?.isTyping == true,
                  let typed = replacementString, typed.utf16.count == 1,
                  range == view.selectedRange(), !view.hasMarkedText(), view.selectedRanges.count == 1,
                  view.undoManager?.isUndoing != true, view.undoManager?.isRedoing != true,
                  let edit = EditorAssist.typed(typed, in: view.string as NSString, selection: range) else { return true }
            apply(edit, to: view)
            return false
        }

        func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard assist, selector == #selector(NSResponder.insertNewline(_:)), !view.hasMarkedText(),
                  view.selectedRanges.count == 1,
                  let edit = EditorAssist.newline(in: view.string as NSString, selection: view.selectedRange())
            else { return false }
            apply(edit, to: view)
            return true
        }

        private func apply(_ edit: TextEdit, to view: NSTextView) {
            applying = true
            defer { applying = false }
            // Through insertText: undo, the binding and the colors follow as for typed text.
            if edit.range.length > 0 || !edit.text.isEmpty { view.insertText(edit.text, replacementRange: edit.range) }
            view.setSelectedRange(edit.selection)
            view.scrollRangeToVisible(edit.selection)
        }

        // MARK: Commands and synchronized scrolling

        func observe(_ scroll: NSScrollView) {
            scroll.contentView.postsBoundsChangedNotifications = true
            // Synchronous (no queue): the move made by follow() is recognized while it happens.
            tokens.append((.default, NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: nil
            ) { [weak self] _ in MainActor.assumeIsolated { self?.didScroll() } }))
            guard let commands else { return }
            func on(_ name: Notification.Name, _ action: @escaping @MainActor (Notification) -> Void) {
                tokens.append((commands, commands.addObserver(forName: name, object: nil, queue: .main) { note in
                    MainActor.assumeIsolated { action(note) }
                }))
            }
            on(.formatText) { [weak self] note in
                guard let view = self?.textView, view.window?.firstResponder === view, !view.hasMarkedText(),
                      let command = note.object as? FormatCommand else { return }
                self?.apply(EditorAssist.format(command, in: view.string as NSString, selection: view.selectedRange()), to: view)
            }
            on(.editorFind) { [weak self] note in
                guard let view = self?.textView, let request = note.object as? EditorFind else { return }
                let action: NSTextFinder.Action = switch request {
                case .find: .showFindInterface
                case .replace: .showReplaceInterface
                case .next: .nextMatch
                case .previous: .previousMatch
                }
                // The text finder reads its action from the tag of the sender.
                let sender = NSMenuItem()
                sender.tag = action.rawValue
                if action == .showFindInterface || action == .showReplaceInterface { view.window?.makeFirstResponder(view) }
                view.performTextFinderAction(sender)
            }
            on(.previewScrolled) { [weak self] note in
                guard let position = note.object as? ScrollPosition else { return }
                self?.follow(position)
            }
        }

        private func lineIndex(_ view: NSTextView) -> LineIndex {
            if let lines { return lines }
            let index = LineIndex(view.string)
            lines = index
            return index
        }

        private func didScroll() {
            guard syncScroll, !following, let view = textView, let clip = view.enclosingScrollView?.contentView,
                  let layout = view.layoutManager, let container = view.textContainer else { return }
            let y = clip.bounds.minY
            let line = layout.sourceLine(at: y - view.textContainerOrigin.y, in: container, lines: lineIndex(view))
            commands?.post(name: .editorScrolled,
                           object: ScrollPosition(line: line, atEnd: y > 0 && clip.bounds.maxY >= view.frame.maxY - 1))
        }

        private func follow(_ position: ScrollPosition) {
            guard syncScroll, let view = textView, let scroll = view.enclosingScrollView,
                  let layout = view.layoutManager, let container = view.textContainer else { return }
            following = true
            defer { following = false }
            var y = layout.y(ofSourceLine: position.line, in: container, lines: lineIndex(view)) + view.textContainerOrigin.y
            let bottom = max(0, view.frame.maxY - scroll.contentView.bounds.height)
            y = position.atEnd ? bottom : min(max(0, y), bottom)
            scroll.contentView.scroll(to: NSPoint(x: scroll.contentView.bounds.minX, y: y))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }
}
#elseif os(iOS)
final class MarkdownTextView: UITextView, UITextPasteDelegate {
    private(set) var isPasting = false

    /// UIKit inserts the pasted or dropped text here, some time after `paste` has returned.
    func textPasteConfigurationSupporting(_ support: any UITextPasteConfigurationSupporting,
                                          performPasteOf pasted: NSAttributedString, to range: UITextRange) -> UITextRange {
        isPasting = true
        defer { isPasting = false }
        let start = offset(from: beginningOfDocument, to: range.start)
        replace(range, withText: pasted.string)
        guard let from = position(from: beginningOfDocument, offset: start),
              let to = position(from: from, offset: pasted.length),
              let result = textRange(from: from, to: to) else { return range }
        return result
    }
}

struct MarkdownEditor: UIViewRepresentable {
    @Binding var text: String
    var highlightCurrentLine: Bool = true  // ignoré sur iOS (pas de ruler view)
    var commands: NotificationCenter?
    var syncScroll = false
    var assist = true
    var fileURL: URL?

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeUIView(context: Context) -> UITextView {
        let textView = MarkdownTextView()
        textView.pasteDelegate = textView
        textView.delegate = context.coordinator
        textView.font = MarkdownEditor.baseFont
        textView.autocorrectionType = .no
        textView.autocapitalizationType = .none
        textView.smartDashesType = .no
        textView.smartQuotesType = .no
        textView.smartInsertDeleteType = .no
        textView.spellCheckingType = .no
        textView.dataDetectorTypes = []
        textView.alwaysBounceVertical = true
        textView.textContainerInset = UIEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        textView.backgroundColor = .clear
        textView.text = text
        if let storage = textView.layoutManager.textStorage {
            Highlighter.apply(to: storage, baseFont: MarkdownEditor.baseFont)
        }
        textView.isFindInteractionEnabled = true
        context.coordinator.configure(self)
        context.coordinator.observe(textView)
        return textView
    }

    func updateUIView(_ textView: UITextView, context: Context) {
        context.coordinator.updateBinding($text)
        context.coordinator.configure(self)
        if !(textView.text ?? "").utf8.elementsEqual(text.utf8) {
            let range = textView.selectedRange
            textView.text = text
            textView.selectedRange = range
            context.coordinator.textReplaced()
            if let storage = textView.layoutManager.textStorage {
                Highlighter.apply(to: storage, baseFont: MarkdownEditor.baseFont)
            }
        }
    }

    static let baseFont = PlatformFont.monospacedSystemFont(ofSize: 14, weight: .regular)

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        @Binding var text: String
        private var commands: NotificationCenter?
        private var syncScroll = false
        private var assist = true
        private var tokens: [(NotificationCenter, NSObjectProtocol)] = []
        private var lines: LineIndex?
        private var following = false

        init(text: Binding<String>) { self._text = text }

        deinit { tokens.forEach { $0.0.removeObserver($0.1) } }

        func updateBinding(_ binding: Binding<String>) { _text = binding }

        func configure(_ editor: MarkdownEditor) {
            commands = editor.commands
            syncScroll = editor.syncScroll
            assist = editor.assist
        }

        func textReplaced() { lines = nil }

        func textViewDidChange(_ textView: UITextView) {
            lines = nil
            text = textView.text
            if let storage = textView.layoutManager.textStorage {
                Highlighter.apply(to: storage, baseFont: MarkdownEditor.baseFont)
            }
        }

        // MARK: Typing help

        func textView(_ view: UITextView, shouldChangeTextIn range: NSRange, replacementText typed: String) -> Bool {
            // Replace, in the find bar, has the keyboard: only typed text is completed.
            guard assist, view.isFirstResponder, (view as? MarkdownTextView)?.isPasting != true,
                  typed.utf16.count == 1, range == view.selectedRange, view.markedTextRange == nil,
                  view.undoManager?.isUndoing != true, view.undoManager?.isRedoing != true else { return true }
            let source = view.text as NSString
            guard let edit = typed == "\n" ? EditorAssist.newline(in: source, selection: range)
                : EditorAssist.typed(typed, in: source, selection: range) else { return true }
            apply(edit, to: view)
            return false
        }

        private func apply(_ edit: TextEdit, to view: UITextView) {
            if edit.range.length > 0 || !edit.text.isEmpty {
                guard let start = view.position(from: view.beginningOfDocument, offset: edit.range.location),
                      let end = view.position(from: start, offset: edit.range.length),
                      let range = view.textRange(from: start, to: end) else { return }
                view.replace(range, withText: edit.text)
                textViewDidChange(view)
            }
            view.selectedRange = edit.selection
        }

        // MARK: Commands and synchronized scrolling

        func observe(_ view: UITextView) {
            guard let commands else { return }
            func on(_ name: Notification.Name, _ action: @escaping @MainActor (Notification) -> Void) {
                tokens.append((commands, commands.addObserver(forName: name, object: nil, queue: .main) { note in
                    MainActor.assumeIsolated { action(note) }
                }))
            }
            on(.formatText) { [weak self, weak view] note in
                guard let view, view.isFirstResponder, view.markedTextRange == nil,
                      let command = note.object as? FormatCommand else { return }
                self?.apply(EditorAssist.format(command, in: view.text as NSString, selection: view.selectedRange), to: view)
            }
            on(.editorFind) { [weak view] note in
                guard let find = view?.findInteraction, let request = note.object as? EditorFind else { return }
                switch request {
                // Without its bar, the system has nothing to search again.
                case .next where !find.isFindNavigatorVisible, .previous where !find.isFindNavigatorVisible, .find:
                    find.presentFindNavigator(showingReplace: false)
                case .replace: find.presentFindNavigator(showingReplace: true)
                case .next: find.findNext()
                case .previous: find.findPrevious()
                }
            }
            on(.previewScrolled) { [weak self, weak view] note in
                guard let view, let position = note.object as? ScrollPosition else { return }
                self?.follow(position, in: view)
            }
        }

        private func lineIndex(_ view: UITextView) -> LineIndex {
            if let lines { return lines }
            let index = LineIndex(view.text)
            lines = index
            return index
        }

        private func bottom(_ view: UITextView) -> CGFloat {
            max(0, view.contentSize.height + view.adjustedContentInset.bottom - view.bounds.height)
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard syncScroll, !following, let view = scrollView as? UITextView else { return }
            let y = view.contentOffset.y
            let line = view.layoutManager.sourceLine(at: y - view.textContainerInset.top, in: view.textContainer,
                                                     lines: lineIndex(view))
            commands?.post(name: .editorScrolled, object: ScrollPosition(line: line, atEnd: y > 0 && y >= bottom(view) - 1))
        }

        private func follow(_ position: ScrollPosition, in view: UITextView) {
            guard syncScroll else { return }
            following = true
            defer { following = false }
            let y = view.layoutManager.y(ofSourceLine: position.line, in: view.textContainer, lines: lineIndex(view))
                + view.textContainerInset.top
            let end = bottom(view)
            view.setContentOffset(CGPoint(x: view.contentOffset.x, y: position.atEnd ? end : min(max(0, y), end)),
                                  animated: false)
        }
    }
}
#endif

/// Where a pane of the Split mode is: the source line at its top, 0-based, with a fraction.
struct ScrollPosition: Equatable {
    var line: Double
    var atEnd = false
}

extension NSLayoutManager {
    func sourceLine(at y: CGFloat, in container: NSTextContainer, lines: LineIndex) -> Double {
        guard y > 0, numberOfGlyphs > 0 else { return 0 }
        let glyph = glyphIndex(for: CGPoint(x: 0, y: y), in: container)
        let line = lines.line(at: characterIndexForGlyph(at: glyph))
        let rect = lineRect(line, in: container, lines: lines)
        guard rect.height > 0 else { return Double(line) }
        return Double(line) + Double(min(max((y - rect.minY) / rect.height, 0), 1))
    }

    func y(ofSourceLine position: Double, in container: NSTextContainer, lines: LineIndex) -> CGFloat {
        let line = min(max(0, Int(position)), lines.starts.count - 1)
        let rect = lineRect(line, in: container, lines: lines)
        return rect.minY + rect.height * CGFloat(min(max(position - Double(line), 0), 1))
    }

    /// Every row of a wrapped line.
    private func lineRect(_ line: Int, in container: NSTextContainer, lines: LineIndex) -> CGRect {
        let length = textStorage?.length ?? 0
        let start = lines.starts[line]
        guard start < length else { return extraLineFragmentRect }
        let end = line + 1 < lines.starts.count ? min(lines.starts[line + 1], length) : length
        let glyphs = glyphRange(forCharacterRange: NSRange(location: start, length: max(end - start, 1)), actualCharacterRange: nil)
        let first = lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
        let last = lineFragmentRect(forGlyphAt: max(glyphs.upperBound - 1, glyphs.location), effectiveRange: nil)
        return first.union(last)
    }
}

/// Coloration syntaxique très basique du Markdown via regex sur le NSTextStorage.
/// Recoloriage complet à chaque édition — acceptable pour des docs courants
/// (<10k caractères). À optimiser plus tard avec un range incrémental si besoin.
enum Highlighter {
    static func apply(to storage: NSTextStorage?, baseFont: PlatformFont) {
        guard let storage else { return }
        let str = storage.string as NSString
        let full = NSRange(location: 0, length: str.length)

        storage.beginEditing()
        defer { storage.endEditing() }

        // Reset
        storage.setAttributes([
            .font: baseFont,
            .foregroundColor: Palette.label
        ], range: full)

        let str_ = str as String
        let bg = Palette.quaternaryLabel
        let codeFg = PlatformColor.systemPink
        let accent = Palette.accent
        let secondary = Palette.secondaryLabel

        // Blocs de code ```...```
        regex("```[\\s\\S]*?```").enumerateMatches(in: str_, range: full) { m, _, _ in
            guard let r = m?.range else { return }
            storage.addAttributes([
                .foregroundColor: codeFg,
                .backgroundColor: bg
            ], range: r)
        }

        // Titres # à ######
        regex("^(#{1,6})\\s+.+$", [.anchorsMatchLines]).enumerateMatches(in: str_, range: full) { m, _, _ in
            guard let r = m?.range else { return }
            let hashCount = countLeadingHashes(in: str.substring(with: r))
            let size: CGFloat = max(13, 22 - CGFloat(hashCount) * 1.2)
            storage.addAttributes([
                .font: PlatformFont.boldSystemFont(ofSize: size),
                .foregroundColor: accent
            ], range: r)
        }

        // Gras **texte**
        regex("\\*\\*[^*\\n]+\\*\\*").enumerateMatches(in: str_, range: full) { m, _, _ in
            guard let r = m?.range else { return }
            storage.addAttribute(.font, value: PlatformFont.boldSystemFont(ofSize: baseFont.pointSize), range: r)
        }

        // Italique *texte*
        regex("(?<!\\*)\\*[^*\\n]+\\*(?!\\*)").enumerateMatches(in: str_, range: full) { m, _, _ in
            guard let r = m?.range else { return }
            #if os(macOS)
            let italic = NSFontManager.shared.convert(baseFont, toHaveTrait: .italicFontMask)
            #elseif os(iOS)
            let italic = PlatformFont.italicSystemFont(ofSize: baseFont.pointSize)
            #endif
            storage.addAttribute(.font, value: italic, range: r)
        }

        // Code inline `code`
        regex("`[^`\\n]+`").enumerateMatches(in: str_, range: full) { m, _, _ in
            guard let r = m?.range else { return }
            storage.addAttributes([
                .foregroundColor: codeFg,
                .backgroundColor: bg
            ], range: r)
        }

        // Liens [texte](url)
        regex("\\[[^\\]]+\\]\\([^)\\n]+\\)").enumerateMatches(in: str_, range: full) { m, _, _ in
            guard let r = m?.range else { return }
            storage.addAttribute(.foregroundColor, value: Palette.link, range: r)
        }

        // Citations > ...
        regex("^>\\s.*$", [.anchorsMatchLines]).enumerateMatches(in: str_, range: full) { m, _, _ in
            guard let r = m?.range else { return }
            storage.addAttribute(.foregroundColor, value: secondary, range: r)
        }

        // Marqueurs de listes
        regex("^\\s*([-*+]|\\d+\\.)\\s", [.anchorsMatchLines]).enumerateMatches(in: str_, range: full) { m, _, _ in
            guard let r = m?.range else { return }
            storage.addAttribute(.foregroundColor, value: accent, range: r)
        }
    }

    private static func regex(_ pattern: String, _ options: NSRegularExpression.Options = []) -> NSRegularExpression {
        // swiftlint:disable:next force_try
        try! NSRegularExpression(pattern: pattern, options: options)
    }

    private static func countLeadingHashes(in s: String) -> Int {
        var n = 0
        for c in s { if c == "#" { n += 1 } else { break } }
        return n
    }
}
