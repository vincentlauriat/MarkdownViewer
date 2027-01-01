import Foundation

/// One change to the source, computed without any view. Ranges are in UTF-16 units.
struct TextEdit: Equatable {
    var range: NSRange
    var text: String
    /// Selection once the change is made.
    var selection: NSRange
}

enum FormatCommand: String {
    case bold, italic, link
}

/// Typing help of the Markdown editor: lists that continue, pairs and formatting.
enum EditorAssist {
    // MARK: - Return

    private static let marker = try? NSRegularExpression(
        pattern: #"^([ \t]*(?:>[ \t]?)*[ \t]*)(?:([-*+])|(\d{1,9})([.)]))?([ \t]+)?(\[[ xX]\][ \t]+)?"#)

    /// Continues the list or quote of the current line, or ends it when the item is empty.
    static func newline(in text: NSString, selection: NSRange) -> TextEdit? {
        let line = text.lineRange(for: NSRange(location: selection.location, length: 0))
        let content = text.substring(with: line).trimmingCharacters(in: .newlines) as NSString
        guard let match = marker?.firstMatch(in: content as String, range: NSRange(location: 0, length: content.length))
        else { return nil }
        func part(_ index: Int) -> String {
            let range = match.range(at: index)
            return range.location == NSNotFound ? "" : content.substring(with: range)
        }
        let bullet = part(2), number = part(3)
        let isList = !bullet.isEmpty || !number.isEmpty
        let isQuote = part(1).contains(">")
        // "-text", "*emphasis*" and "2.5" are not lists.
        if isList && part(5).isEmpty { return nil }
        guard isList || isQuote, selection.location >= line.location + match.range.length,
              !isInsideFence(text, before: line.location) else { return nil }

        if match.range.length == content.length, selection.length == 0 {
            // Return on an empty item leaves the list, but stays in the quote around it.
            let kept = isList && isQuote ? part(1) : ""
            let range = NSRange(location: line.location, length: content.length)
            return TextEdit(range: range, text: kept,
                            selection: NSRange(location: line.location + kept.utf16.count, length: 0))
        }
        var next = "\n" + part(1)
        if !bullet.isEmpty { next += bullet + part(5) }
        if let value = Int(number) { next += "\(value + 1)" + part(4) + part(5) }
        if isList && !part(6).isEmpty { next += "[ ] " }
        return TextEdit(range: selection, text: next,
                        selection: NSRange(location: selection.location + next.utf16.count, length: 0))
    }

    private static func isInsideFence(_ text: NSString, before location: Int) -> Bool {
        var open: (mark: Character, length: Int)?
        text.enumerateSubstrings(in: NSRange(location: 0, length: location), options: .byLines) { line, _, _, _ in
            let rest = (line ?? "").drop { $0 == " " || $0 == "\t" }
            guard let mark = rest.first, mark == "`" || mark == "~" else { return }
            let length = rest.prefix { $0 == mark }.count
            guard length >= 3 else { return }
            if let fence = open {
                if fence.mark == mark, length >= fence.length,
                   rest.dropFirst(length).allSatisfy(\.isWhitespace) { open = nil }
            } else if mark == "~" || !rest.dropFirst(length).contains("`") {
                open = (mark, length)
            }
        }
        return open != nil
    }

    // MARK: - Pairs

    /// Typing a mark over a selection surrounds it. Without one, brackets and
    /// backquotes come in pairs, and typing the closing one moves past it.
    static func typed(_ input: String, in text: NSString, selection: NSRange) -> TextEdit? {
        let pairs = ["(": ")", "[": "]", "`": "`", "*": "*", "_": "_", "~": "~", "\"": "\""]
        if selection.length > 0 {
            guard let close = pairs[input], !text.substring(with: selection).contains("\n") else { return nil }
            return TextEdit(range: selection, text: input + text.substring(with: selection) + close,
                            selection: NSRange(location: selection.location + 1, length: selection.length))
        }
        let at = selection.location
        let line = text.lineRange(for: NSRange(location: at, length: 0))
        let content = text.substring(with: line)
        let next = at < text.length ? text.substring(with: NSRange(location: at, length: 1)) : ""
        let previous = at > line.location ? text.substring(with: NSRange(location: at - 1, length: 1)) : ""
        func count(_ mark: Character) -> Int { content.filter { $0 == mark }.count }

        // Move past a closing mark that already has its partner on the line.
        let balanced = input == ")" ? count("(") == count(")")
            : input == "]" ? count("[") == count("]")
            : input == "`" && count("`").isMultiple(of: 2)
        if balanced, next == input {
            return TextEdit(range: NSRange(location: at, length: 0), text: "",
                            selection: NSRange(location: at + 1, length: 0))
        }
        guard ["(", "[", "`"].contains(input), let close = pairs[input], previous != "\\",
              next.isEmpty || next.allSatisfy(\.isWhitespace) || [")", "]"].contains(next) else { return nil }
        if input == "`" {
            // Not after a word or another backquote: that one closes, or starts a fence.
            guard count("`").isMultiple(of: 2), previous != "`",
                  previous.allSatisfy({ !$0.isLetter && !$0.isNumber }) else { return nil }
        }
        return TextEdit(range: selection, text: input + close, selection: NSRange(location: at + 1, length: 0))
    }

    // MARK: - Commands

    static func format(_ command: FormatCommand, in text: NSString, selection: NSRange) -> TextEdit {
        let selected = text.substring(with: selection)
        switch command {
        case .link:
            let isAddress = selected.range(of: #"^(?:https?://|mailto:)\S+$"#, options: .regularExpression) != nil
            let result = isAddress ? "[](\(selected))" : "[\(selected)]()"
            // The caret goes to the part still to be written.
            let caret = isAddress || selected.isEmpty ? 1 : result.utf16.count - 1
            return TextEdit(range: selection, text: result,
                            selection: NSRange(location: selection.location + caret, length: 0))
        case .bold, .italic:
            let size = command == .bold ? 2 : 1
            // Marks around the selection: 1 is italic, 2 bold, 3 both.
            var before = 0, after = 0
            let star = UInt16(UInt8(ascii: "*"))
            while before < 3, selection.location - before > 0,
                  text.character(at: selection.location - before - 1) == star { before += 1 }
            while after < 3, selection.upperBound + after < text.length,
                  text.character(at: selection.upperBound + after) == star { after += 1 }
            let around = min(before, after)
            if around == size || around == 3 {
                return TextEdit(range: NSRange(location: selection.location - size, length: selection.length + size * 2),
                                text: selected, selection: NSRange(location: selection.location - size, length: selection.length))
            }
            let mark = String(repeating: "*", count: size)
            return TextEdit(range: selection, text: mark + selected + mark,
                            selection: NSRange(location: selection.location + size, length: selection.length))
        }
    }
}

/// Start of each line, to go from a scroll position to a line without reading the text again.
struct LineIndex {
    private(set) var starts: [Int] = [0]

    init(_ text: String) {
        var offset = 0
        for unit in text.utf16 {
            offset += 1
            if unit == 10 { starts.append(offset) }
        }
    }

    /// 0-based line that contains this UTF-16 offset.
    func line(at offset: Int) -> Int {
        var low = 0, high = starts.count
        while high - low > 1 {
            let middle = (low + high) / 2
            if starts[middle] <= offset { low = middle } else { high = middle }
        }
        return low
    }
}
