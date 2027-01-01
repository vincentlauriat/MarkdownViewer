import Foundation

/// A heading extracted from raw markdown text.
///
/// `id` is the 0-based position of the heading in document order. It must stay in
/// lock-step with the `md-heading-N` ids that `web/render.js` assigns after
/// rendering: the outline menu is built in Swift but the scroll is performed in JS
/// purely by index number.
struct OutlineHeading: Identifiable, Sendable {
    let id: Int
    let level: Int
    let title: String
}

/// Lightweight markdown heading parser, deliberately aligned with what markdown-it
/// renders as a *top-level* `<h1>`–`<h6>` (see `assignHeadingIds` in `render.js`):
/// frontmatter, fenced code, indented code and headings nested inside blockquotes
/// or list items are excluded on both sides so the indices never desync.
enum MarkdownOutline {
    // MARK: - Menu

    /// A menu with thousands of items freezes the window each time SwiftUI rebuilds it.
    static let menuLimit = 200

    /// The headings the outline menu shows: every heading of the top levels that fit
    /// in `limit`, then the first headings of the next level, in document order.
    static func menuEntries(_ headings: [OutlineHeading], limit: Int = menuLimit)
        -> (shown: [OutlineHeading], hidden: Int) {
        let limit = max(0, limit)
        guard headings.count > limit else { return (headings, 0) }
        let levels = Set(headings.map(\.level)).sorted()
        // The deepest level whose headings, with those above, all fit.
        var deepest: Int?
        for level in levels {
            guard headings.filter({ $0.level <= level }).count <= limit else { break }
            deepest = level
        }
        let next = levels.first { level in deepest.map { level > $0 } ?? true }
        var room = limit - headings.filter { heading in deepest.map { heading.level <= $0 } ?? false }.count
        let shown = headings.filter { heading in
            if let deepest, heading.level <= deepest { return true }
            guard heading.level == next, room > 0 else { return false }
            room -= 1
            return true
        }
        return (shown, headings.count - shown.count)
    }

    // MARK: - Frontmatter

    static func stripFrontmatter(_ text: String) -> String {
        guard let range = WebPipeline.frontmatterRange(text) else { return text }
        return (text as NSString).substring(from: range.upperBound)
    }

    // MARK: - Headings

    static func headings(in text: String) -> [OutlineHeading] {
        headings(inBody: stripFrontmatter(text))
    }

    static func headings(inBody body: String) -> [OutlineHeading] {
        let lines = body
            .components(separatedBy: "\n")
            .map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }

        var headings: [OutlineHeading] = []
        var openFence: (marker: Character, length: Int)?
        // The lines below the text of a footnote belong to it, up to a blank line or another
        // block. Its next paragraphs are indented, and take the lines below them too.
        var inFootnote = false, inItsText = false
        var i = 0

        while i < lines.count {
            let line = lines[i]

            if let fence = openFence {
                if closesFence(line, marker: fence.marker, minLength: fence.length) { openFence = nil }
                i += 1
                continue
            }
            if isIndentedCode(line) {
                if inFootnote { inItsText = isText(line.trimmingCharacters(in: .whitespaces)) }
                i += 1
                continue
            }
            if line.allSatisfy(\.isWhitespace) {
                inItsText = false
                i += 1
                continue
            }
            if isRule(line) { inItsText = false }
            if !inItsText { inFootnote = false }
            if let fence = opensFence(line) {
                inFootnote = false
                inItsText = false
                openFence = fence
                i += 1
                continue
            }
            // Several lines of formula cannot interrupt a footnote.
            if let end = mathBlockEnd(lines, from: i), end == i || !inItsText {
                inFootnote = false
                inItsText = false
                i = end + 1
                continue
            }
            if let atx = atxHeading(line) {
                inFootnote = false
                inItsText = false
                headings.append(OutlineHeading(id: headings.count, level: atx.level, title: atx.title))
                i += 1
                continue
            }
            if let text = footnoteText(line) {
                inFootnote = true
                inItsText = isText(text)
                i += 1
                continue
            }
            if !inItsText,
               i + 1 < lines.count,
               canStartSetext(line),
               let level = setextLevel(lines[i + 1])
            {
                headings.append(
                    OutlineHeading(
                        id: headings.count,
                        level: level,
                        title: line.trimmingCharacters(in: .whitespaces)
                    )
                )
                i += 2
                continue
            }
            i += 1
        }
        return headings
    }

    // MARK: - Line classification

    /// Everything past the leading spaces. Lines indented 4+ are filtered out
    /// beforehand by `isIndentedCode`, so this only ever drops 0–3 spaces.
    private static func withoutIndent(_ line: String) -> Substring {
        line.drop(while: { $0 == " " })
    }

    /// A tab or 4+ leading spaces starts an indented code block — a `#` there is
    /// literal text, not a heading.
    private static func isIndentedCode(_ line: String) -> Bool {
        var spaces = 0
        for ch in line {
            if ch == "\t" { return true }
            guard ch == " " else { return false }
            spaces += 1
            if spaces >= 4 { return true }
        }
        return false
    }

    /// Last line of a `$$` block, by the same rule as `render.js`: no blank line
    /// inside, and nothing after the closing mark.
    private static func mathBlockEnd(_ lines: [String], from start: Int) -> Int? {
        let first = withoutIndent(lines[start])
        guard first.hasPrefix("$$") else { return nil }
        var text = first.dropFirst(2)
        var i = start
        while true {
            if let close = text.range(of: "$$") {
                func isBlank(_ part: Substring) -> Bool { part.allSatisfy(\.isWhitespace) }
                guard isBlank(text[close.upperBound...]) else { return nil }
                return i == start && isBlank(text[..<close.lowerBound]) ? nil : i
            }
            i += 1
            guard i < lines.count, !lines[i].allSatisfy(\.isWhitespace) else { return nil }
            text = lines[i][...]
        }
    }

    private static func opensFence(_ line: String) -> (marker: Character, length: Int)? {
        let rest = withoutIndent(line)
        guard let marker = rest.first, marker == "`" || marker == "~" else { return nil }
        let run = rest.prefix(while: { $0 == marker })
        guard run.count >= 3 else { return nil }
        // CommonMark: a backtick fence's info string may not contain a backtick.
        if marker == "`", rest.dropFirst(run.count).contains("`") { return nil }
        return (marker, run.count)
    }

    private static func closesFence(_ line: String, marker: Character, minLength: Int) -> Bool {
        let rest = withoutIndent(line)
        let run = rest.prefix(while: { $0 == marker })
        guard run.count >= minLength else { return false }
        return rest.dropFirst(run.count).allSatisfy { $0 == " " || $0 == "\t" }
    }

    private static func atxHeading(_ line: String) -> (level: Int, title: String)? {
        let rest = withoutIndent(line)
        let hashes = rest.prefix(while: { $0 == "#" })
        guard (1 ... 6).contains(hashes.count) else { return nil }
        let after = rest.dropFirst(hashes.count)
        // `#hashtag` / `#5` are not headings: a space (or end of line) must follow.
        guard after.isEmpty || after.first == " " || after.first == "\t" else { return nil }
        return (hashes.count, trimmingClosingSequence(String(after)))
    }

    /// CommonMark allows an optional closing run of `#` (`### Title ###`).
    private static func trimmingClosingSequence(_ raw: String) -> String {
        let title = raw.trimmingCharacters(in: .whitespaces)
        let trailing = title.reversed().prefix(while: { $0 == "#" }).count
        guard trailing > 0 else { return title }
        let head = title.dropLast(trailing)
        guard head.isEmpty || head.last == " " || head.last == "\t" else { return title }
        return String(head).trimmingCharacters(in: .whitespaces)
    }

    /// What follows `[^1]:`, or nil when the line is not a footnote.
    private static func footnoteText(_ line: String) -> String? {
        let rest = withoutIndent(line)
        guard rest.hasPrefix("[^"), let close = rest.firstIndex(of: "]"), rest[close...].hasPrefix("]:"),
              close > rest.index(rest.startIndex, offsetBy: 2), !rest[..<close].contains(where: \.isWhitespace) else { return nil }
        return rest[close...].dropFirst(2).trimmingCharacters(in: .whitespaces)
    }

    /// Text that goes on with the line below, unlike a heading or a rule.
    private static func isText(_ line: String) -> Bool {
        !line.isEmpty && !isRule(line) && setextLevel(line) == nil && atxHeading(line) == nil && opensFence(line) == nil
    }

    /// `---`, `* * *` or `___`
    private static func isRule(_ line: String) -> Bool {
        guard let first = withoutIndent(line).first, "-*_".contains(first) else { return false }
        let marks = line.filter { !$0.isWhitespace }
        return marks.count >= 3 && marks.allSatisfy { $0 == first }
    }

    /// A setext heading's text line: non-blank, and not something that would make
    /// markdown-it treat the following `---` / `===` as anything else.
    private static func canStartSetext(_ line: String) -> Bool {
        let rest = withoutIndent(line)
        guard !rest.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        guard setextLevel(line) == nil, !isRule(line) else { return false }
        guard let first = rest.first, first != ">" else { return false }
        if first == "-" || first == "*" || first == "+" {
            let next = rest.dropFirst().first
            if next == nil || next == " " || next == "\t" { return false }
        }
        let digits = rest.prefix(while: { $0.isNumber })
        if !digits.isEmpty {
            let afterDigits = rest.dropFirst(digits.count)
            if let delimiter = afterDigits.first, delimiter == "." || delimiter == ")" {
                let next = afterDigits.dropFirst().first
                if next == nil || next == " " || next == "\t" { return false }
            }
        }
        return true
    }

    /// A line made only of `=` (level 1) or only of `-` (level 2).
    private static func setextLevel(_ line: String) -> Int? {
        // An underline indented 4+ is a lazy paragraph continuation for markdown-it,
        // not a setext underline — counting it here would desync every later index.
        guard !isIndentedCode(line) else { return nil }
        var core = withoutIndent(line)
        while let last = core.last, last == " " || last == "\t" { core = core.dropLast() }
        guard let marker = core.first, marker == "=" || marker == "-" else { return nil }
        guard core.allSatisfy({ $0 == marker }) else { return nil }
        return marker == "=" ? 1 : 2
    }
}

/// Keep the outline and statistics in one snapshot for a single source revision.
struct DocumentAnalysis: Sendable {
    let headings: [OutlineHeading]
    let words: Int
    let hasFrontmatter: Bool

    static func analyze(_ text: String) async throws -> Self {
        try Task.checkCancellation()
        let range = WebPipeline.frontmatterRange(text)
        let body = range.map { (text as NSString).substring(from: $0.upperBound) } ?? text
        var words = 0
        var inWord = false
        for character in body {
            if character.isWhitespace {
                inWord = false
            } else if !inWord {
                words += 1
                inWord = true
            }
        }
        try Task.checkCancellation()
        let headings = MarkdownOutline.headings(inBody: body)
        try Task.checkCancellation()
        return Self(headings: headings, words: words, hasFrontmatter: range != nil)
    }
}
