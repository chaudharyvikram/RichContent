import UIKit

/// What all blocks of one loaded Markdown string share.
final class MarkdownDocument: NSObject {
    /// Line ending of the source, used for text the editor writes.
    let newline: String
    /// Blank lines (or a byte order mark) before the first block.
    let prefix: String
    /// Everything after the last block: the trailing newline, blank lines, or nothing.
    let tail: String
    /// Link reference definitions by normalized label, as written.
    let definitions: [String: String]

    init(newline: String, prefix: String, tail: String, definitions: [String: String]) {
        self.newline = newline
        self.prefix = prefix
        self.tail = tail
        self.definitions = definitions
    }
}

/// The exact Markdown one block was imported from, carried by the block's
/// paragraph (`.richMarkdownSource`) through editing, moving and undo. Export
/// writes `slice` back while the block still equals `snapshot`, so nothing has
/// to be invalidated when the block is edited.
///
/// `prefix + slice₀ + after₀ + slice₁ + after₁ … + tail` is the loaded string.
final class MarkdownBlockSource: NSObject {

    struct Marker {
        /// `-`, `*`, `+`, `.` or `)`.
        var symbol: Character
        var number: Int?
        /// Spaces between the marker and the text.
        var padding: String
        /// Column the item's content starts at; its children line up with it.
        var contentColumn: Int
    }

    /// One Markdown list: its numbers, in order.
    final class List {
        var numbers: [Int] = []
        var start: Int { numbers.first ?? 1 }
        /// "1. 1. 1." lists keep repeating their number.
        var step: Int { numbers.count > 1 && numbers[0] == numbers[1] ? 0 : 1 }
    }

    let document: MarkdownDocument
    let index: Int
    /// Whole source lines without the last line ending; only blocks around an
    /// image inside a paragraph start or end in the middle of a line.
    let slice: String
    /// Source between this block and the previous / next one (`nil` at the ends).
    let before: String?
    let after: String?
    /// The block as imported.
    let snapshot: EditorBlock
    /// Column the block's container (list item) starts its content at.
    let base: Int
    let startsMidLine: Bool
    /// Inline Markdown without markers and indentation, for text blocks.
    let body: String?
    let marker: Marker?
    let list: List?
    /// The previous / next block is an item of a list too.
    let followsListItem: Bool
    let precedesListItem: Bool
    /// Source lines of a table: header, delimiter row, rows.
    let tableLines: [String]

    init(document: MarkdownDocument, index: Int, slice: String, before: String?, after: String?, parsed: EditorMarkdownParser.Parsed,
         followsListItem: Bool, precedesListItem: Bool) {
        self.document = document
        self.index = index
        self.slice = slice
        self.before = before
        self.after = after
        self.snapshot = parsed.block
        self.base = parsed.base
        self.startsMidLine = parsed.startsMidLine
        self.body = parsed.body
        self.marker = parsed.marker
        self.list = parsed.list
        self.followsListItem = followsListItem
        self.precedesListItem = precedesListItem
        self.tableLines = parsed.tableLines
    }

    /// Leading whitespace of the first line.
    var lead: String { startsMidLine ? "" : String(slice.prefix { $0 == " " || $0 == "\t" }) }

    func isFollowed(by next: MarkdownBlockSource) -> Bool { document === next.document && next.index == index + 1 }

    /// Is `block` still what was loaded? Nesting is compared separately.
    func matches(_ block: EditorBlock) -> Bool {
        var info = block.info
        info.source = nil
        info.level = snapshot.info.level
        return info == snapshot.info && block.hiddenChildren == nil && hasSameContent(as: block)
    }

    func hasSameContent(as block: EditorBlock) -> Bool {
        MarkdownContent.isEqual(block.content, snapshot.content)
            && block.image?.source == snapshot.image?.source && block.image?.alt == snapshot.image?.alt
            && MarkdownContent.isEqual(block.table, snapshot.table)
    }
}

/// Comparing block content.
enum MarkdownContent {

    static func isEqual(_ a: NSAttributedString, _ b: NSAttributedString) -> Bool {
        // `NSString` compares code units; Swift strings would treat composed
        // and decomposed characters as the same text.
        guard (a.string as NSString).isEqual(to: b.string) else { return false }
        return a.isEqual(to: b) || units(a) == units(b)
    }

    static func isEqual(_ a: EditorTable?, _ b: EditorTable?) -> Bool {
        guard let a, let b else { return a == nil && b == nil }
        return a.hasHeaderRow == b.hasHeaderRow && a.alignments == b.alignments && a.rows.count == b.rows.count
            && zip(a.rows, b.rows).allSatisfy(isEqual)
    }

    static func isEqual(_ a: [[EditorBlock]], _ b: [[EditorBlock]]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { x, y in
            x.count == y.count && zip(x, y).allSatisfy {
                $0.info == $1.info && isEqual($0.content, $1.content) && $0.image == $1.image && $0.hiddenChildren == nil && $1.hiddenChildren == nil
            }
        }
    }

    struct Unit: Equatable {
        var character: Character
        var inline: InlineInfo
    }

    static func units(_ s: NSAttributedString) -> [Unit] {
        var result: [Unit] = []
        s.enumerateAttributes(in: NSRange(location: 0, length: s.length)) { attrs, r, _ in
            let inline = InlineInfo(attrs)
            for character in (s.string as NSString).substring(with: r) {
                var unit = Unit(character: character, inline: inline)
                if character != "\u{2028}" { unit.inline.lineBreak = nil }
                result.append(unit)
            }
        }
        return result
    }

    static func attributed(_ units: [Unit]) -> NSAttributedString {
        let out = NSMutableAttributedString()
        for unit in units {
            out.append(NSAttributedString(string: String(unit.character), attributes: unit.inline.attributes))
        }
        return out
    }

    /// Does `parsed` (read back from exported Markdown) mean the same as
    /// `original`? Ignores what Markdown can't say: colors, formatting of
    /// spaces, spaces around lines, and URLs that link themselves.
    static func means(_ original: NSAttributedString, _ parsed: NSAttributedString) -> Bool {
        let a = normalized(units(original)), b = normalized(units(parsed))
        guard a.count == b.count else { return false }
        return zip(a, b).allSatisfy { x, y in
            var y = y
            if x.inline.link == nil, y.inline.link != nil, y.isAutolink { y.inline.link = nil }
            return x.character == y.character && x.inline == y.inline
        }
    }

    private struct Meaning { var character: Character; var inline: InlineInfo; var isAutolink = false }

    private static func normalized(_ input: [Unit]) -> [Meaning] {
        var out: [Meaning] = []
        for unit in input {
            var m = Meaning(character: unit.character, inline: unit.inline)
            m.inline.color = nil
            m.inline.highlight = nil
            if m.inline.link != nil { m.inline.underline = false }
            if m.character == "\u{2028}" {
                let soft = m.inline.lineBreak == InlineInfo.softBreak
                m.inline = InlineInfo()
                m.inline.lineBreak = soft ? InlineInfo.softBreak : nil
                while out.last?.character == " " || out.last?.character == "\t" { out.removeLast() }
            } else if m.character == " " || m.character == "\t" {
                if out.isEmpty || out.last?.character == "\u{2028}" { continue }
                let link = m.inline.link, code = m.inline.code
                m.inline = InlineInfo()
                m.inline.link = link
                m.inline.code = code
            }
            out.append(m)
        }
        while let last = out.last, last.character == " " || last.character == "\t" || last.character == "\u{2028}" { out.removeLast() }

        var i = 0
        while i < out.count {
            var j = i + 1
            while j < out.count, out[j].inline.link == out[i].inline.link { j += 1 }
            if let link = out[i].inline.link, isAutolink(String(out[i..<j].map(\.character)), link) {
                for k in i..<j { out[k].isAutolink = true }
            }
            i = j
        }
        return out
    }

    static func isAutolink(_ text: String, _ url: URL) -> Bool {
        let target = url.absoluteString
        return target == text || target == "http://" + text || target == "mailto:" + text
    }
}

// MARK: - Inline Markdown

/// Inline Markdown (one paragraph, list item, heading or table cell) read with
/// Apple's parser.
@MainActor
enum EditorMarkdownInline {

    enum Item {
        case text(NSAttributedString)
        case image(EditorImage)
    }

    /// `nil` when the parser would lose part of the source (linked images,
    /// reference images, `^[…](…)` attributes): keep such text as raw Markdown.
    static func parse(_ body: String, definitions: [String: String]) -> [Item]? {
        let body = body.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
        guard !body.isEmpty else { return [] }
        if isPlain(body) { return [.text(NSAttributedString(string: body))] }
        if body.contains("^["), body.range(of: #"\^\[[^\]]*\]\("#, options: .regularExpression) != nil { return nil }

        // "x " keeps the first line from being read as a block of its own.
        var source = "x " + body
        if body.contains("["), !definitions.isEmpty {
            let text = normalizedLabel(body)
            for (label, definition) in definitions where text.contains("[\(label)]") { source += "\n\n" + definition }
        }
        let options = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: false, interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)
        guard let parsed = try? AttributedString(markdown: source, options: options) else { return nil }

        let runs = parsed.runs.map { run in
            (text: String(parsed[run.range].characters), intent: run.inlinePresentationIntent ?? [], link: run.link, image: run.imageURL,
             block: run.presentationIntent?.components.first)
        }
        guard let block = runs.first?.block, case .paragraph = block.kind,
              runs.allSatisfy({ $0.block?.identity == block.identity }) else { return nil }

        let breaks = lineBreaks(in: body)
        let breakCount = runs.reduce(0) { count, run in
            run.intent.contains(.lineBreak) ? count + run.text.count : run.intent.contains(.softBreak) ? count + 1 : count
        }
        var breakIndex = 0
        var items: [Item] = []
        var text = NSMutableAttributedString()
        var imageCount = 0
        /// Open inline HTML tags that map to a format.
        var tags: [(name: String, href: URL?)] = []

        func append(_ string: String, _ inline: InlineInfo) {
            text.append(NSAttributedString(string: string, attributes: inline.attributes))
        }

        for (i, run) in runs.enumerated() {
            var inline = InlineInfo()
            inline.bold = run.intent.contains(.stronglyEmphasized)
            inline.italic = run.intent.contains(.emphasized)
            inline.code = run.intent.contains(.code)
            inline.strike = run.intent.contains(.strikethrough)
            inline.link = run.link
            for tag in tags {
                switch tag.name {
                case "b", "strong": inline.bold = true
                case "i", "em": inline.italic = true
                case "s", "strike", "del": inline.strike = true
                case "u": inline.underline = true
                case "code": inline.code = true
                default: inline.link = tag.href ?? inline.link
                }
            }

            if let url = run.image {
                imageCount += 1
                items.append(.text(text))
                text = NSMutableAttributedString()
                items.append(.image(EditorImage(source: url.absoluteString, alt: run.text == "\u{FFFC}" ? "" : run.text)))
                continue
            }
            if run.intent.contains(.softBreak) || run.intent.contains(.lineBreak) {
                let soft = run.intent.contains(.softBreak)
                for _ in 0..<(soft ? 1 : run.text.count) {
                    inline.lineBreak = breakCount == breaks.count ? breaks[breakIndex] : (soft ? InlineInfo.softBreak : nil)
                    breakIndex += 1
                    append(EditorStyling.lineBreak, inline)
                }
                continue
            }
            if run.intent.contains(.inlineHTML), let tag = htmlTag(run.text) {
                if tag.name == "br" {
                    inline.lineBreak = InlineInfo.htmlBreak
                    append(EditorStyling.lineBreak, inline)
                    continue
                }
                if tag.closes, let open = tags.lastIndex(where: { $0.name == tag.name }) { tags.remove(at: open); continue }
                if !tag.closes, formatTags.contains(tag.name), (tag.name == "a") == (tag.href != nil),
                   runs[(i + 1)...].contains(where: { $0.intent.contains(.inlineHTML) && htmlTag($0.text).map { $0.closes && $0.name == tag.name } ?? false }) {
                    tags.append((tag.name, tag.href))
                    continue
                }
            }
            append(run.text, inline)
        }
        items.append(.text(text))

        // Take the "x " off again.
        guard case .text(let first)? = items.first, first.string.hasPrefix("x") else { return nil }
        let rest = NSMutableAttributedString(attributedString: first)
        rest.deleteCharacters(in: NSRange(location: 0, length: min(2, first.length)))
        items[0] = .text(rest)
        guard imageLiterals(in: body).count == imageCount else { return nil }
        return items.filter { if case .text(let t) = $0 { return t.length > 0 }; return true }
    }

    /// Text only; `nil` when there are images too.
    static func parseText(_ body: String, definitions: [String: String]) -> NSAttributedString? {
        guard let items = parse(body, definitions: definitions), items.count <= 1 else { return nil }
        guard let item = items.first else { return NSAttributedString() }
        if case .text(let text) = item { return text }
        return nil
    }

    private static let formatTags: Set<String> = ["b", "strong", "i", "em", "s", "strike", "del", "u", "code", "a"]

    /// `<b>`, `</b>`, `<br/>`, `<a href="…">`. Tags with other attributes say
    /// more than the editor can keep and stay as text.
    private static func htmlTag(_ text: String) -> (name: String, closes: Bool, href: URL?)? {
        guard let m = MarkdownRegex.match(#"^<(/?)([A-Za-z][A-Za-z0-9]*)\s*(?:href\s*=\s*["']([^"']*)["'])?\s*/?>$"#, text) else { return nil }
        return (m[2].lowercased(), !m[1].isEmpty, m[3].isEmpty ? nil : URL(string: m[3]))
    }

    /// How each line of `body` but the last ends.
    private static func lineBreaks(in body: String) -> [String?] {
        body.components(separatedBy: "\n").dropLast().map { line in
            line.hasSuffix("\\") ? nil : line.hasSuffix("  ") ? InlineInfo.spacesBreak : InlineInfo.softBreak
        }
    }

    /// Nothing in here can be Markdown syntax, so it needs no parsing.
    static func isPlain(_ text: String) -> Bool {
        !text.unicodeScalars.contains { special.contains($0) } && !text.contains("www.")
    }
    private static let special = CharacterSet(charactersIn: "\\*_`[]<&~!@:\n\r\0")

    static func normalizedLabel(_ label: String) -> String {
        label.lowercased().split { $0.isWhitespace }.joined(separator: " ")
    }

    /// `![alt](url)` constructs of `body`, as written, outside code spans.
    static func imageLiterals(in body: String) -> [String] {
        guard body.contains("![") else { return [] }
        let c = Array(body)
        var found: [String] = []
        var i = 0
        while i < c.count {
            if c[i] == "\\" { i += 2; continue }
            if c[i] == "`" {
                var end = i
                while end < c.count, c[end] == "`" { end += 1 }
                let length = end - i
                var j = end
                var close: Int?
                while j < c.count {
                    guard c[j] == "`" else { j += 1; continue }
                    var k = j
                    while k < c.count, c[k] == "`" { k += 1 }
                    if k - j == length { close = k; break }
                    j = k
                }
                i = close ?? end
                continue
            }
            guard c[i] == "!", i + 1 < c.count, c[i + 1] == "[" else { i += 1; continue }
            var depth = 0
            var j = i + 1
            while j < c.count {
                if c[j] == "\\" { j += 2; continue }
                if c[j] == "[" { depth += 1 } else if c[j] == "]" { depth -= 1; if depth == 0 { break } }
                j += 1
            }
            guard j + 1 < c.count, c[j + 1] == "(" else { i += 2; continue }
            var k = j + 2
            var parens = 1
            var quote: Character?
            while k < c.count, c[k] != "\n" {
                if c[k] == "\\" { k += 2; continue }
                if let q = quote {
                    if c[k] == q { quote = nil }
                } else if c[k] == "<" { quote = ">" }
                else if c[k] == "\"" || c[k] == "'", c[k - 1] == " " { quote = c[k] }
                else if c[k] == "(" { parens += 1 }
                else if c[k] == ")" { parens -= 1; if parens == 0 { break } }
                k += 1
            }
            guard k < c.count, c[k] == ")" else { i += 2; continue }
            found.append(String(c[i...k]))
            i = k + 1
        }
        return found
    }
}

/// Small cached-regex helper: whole match and groups, missing groups empty.
enum MarkdownRegex {
    private static let cache = NSCache<NSString, NSRegularExpression>()

    static func match(_ pattern: String, _ text: String) -> [String]? {
        let regex: NSRegularExpression
        if let cached = cache.object(forKey: pattern as NSString) { regex = cached } else {
            regex = try! NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators])
            cache.setObject(regex, forKey: pattern as NSString)
        }
        let ns = text as NSString
        guard let m = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0)) }
    }
}
