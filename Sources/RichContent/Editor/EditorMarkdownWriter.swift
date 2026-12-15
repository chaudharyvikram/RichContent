import UIKit

/// Writes blocks as Markdown. A block that still is what was loaded is written
/// as its exact source (`MarkdownBlockSource.slice`), and the space between
/// two blocks that are still neighbours is copied too. Everything else is
/// written anew, in the style around it: list markers, indentation and line
/// endings follow the source.
@MainActor
struct EditorMarkdownWriter {

    static func markdown(_ blocks: [EditorBlock]) -> String {
        var writer = EditorMarkdownWriter(blocks: flatten(blocks))
        return writer.write()
    }

    /// Hidden children of collapsed toggles are part of the document.
    private static func flatten(_ blocks: [EditorBlock]) -> [EditorBlock] {
        blocks.flatMap { [$0] + flatten($0.hiddenChildren ?? []) }
    }

    /// A block already written.
    private struct Written {
        var block: EditorBlock
        var source: MarkdownBlockSource?
        /// Leading whitespace and marker, for the next item to follow.
        var lead = ""
        var symbol: Character?
        var padding = " "
        var number: Int?
        /// Column nested blocks start at.
        var childColumn: Int
    }

    private let blocks: [EditorBlock]
    private let document: MarkdownDocument?
    private var out = ""
    private var previous: Written?
    /// The last block at each level that can still get siblings or children.
    private var open: [(level: Int, written: Written)] = []
    /// Lists of the source that had an item written already.
    private var startedLists = Set<ObjectIdentifier>()
    /// Sources written already; a second block with one is a copy or a split-off part.
    private var writtenSources = Set<ObjectIdentifier>()

    private init(blocks: [EditorBlock]) {
        self.blocks = blocks
        document = blocks.lazy.compactMap { $0.info.source?.document }.first
    }

    private mutating func write() -> String {
        for (i, block) in blocks.enumerated() { write(block, at: i) }
        guard previous != nil else { return "" }
        return out + (document?.tail ?? "")
    }

    private mutating func write(_ block: EditorBlock, at index: Int) {
        let level = block.info.level
        while let last = open.last, last.level > level { open.removeLast() }
        let sibling = open.last?.level == level ? open.removeLast().written : nil
        let column = open.last?.written.childColumn ?? 0
        let source = block.info.source

        let number = block.info.type == .numberedList ? self.number(of: block, after: sibling) : nil
        if let source, let list = source.list { startedLists.insert(ObjectIdentifier(list)) }

        var written = Written(block: block, source: source, number: number, childColumn: column)
        var text: String
        var startsMidLine = false
        if let source, let kept = keep(block, source, column: column, sibling: sibling, number: number, &written) {
            text = kept
            startsMidLine = source.startsMidLine
        } else if let new = writeNew(block, source, column: column, sibling: sibling, next: nextSibling(index), number: number, &written) {
            text = new
            if let newline = document?.newline, newline != "\n" { text = text.replacingOccurrences(of: "\n", with: newline) }
        } else {
            // Nothing to write (an empty paragraph), but blocks can be nested in it.
            open.append((level, written))
            return
        }

        if let previous {
            let separator = self.separator(previous, written)
            if let source, source.startsMidLine, separator == source.before {
                // The space before it includes any indentation.
                out += separator + text.drop { $0 == " " || $0 == "\t" }
            } else {
                out += separator + (startsMidLine ? String(repeating: " ", count: column) : "") + text
            }
        } else {
            out = (document?.prefix ?? "") + text
        }
        previous = written
        if let source { writtenSources.insert(ObjectIdentifier(source)) }
        open.append((level, written))
    }

    /// Where a block may start: from `column`, less than 4 columns further
    /// (that is code), and not so far that it lands inside the item before it.
    private func columns(from column: Int, after sibling: Written?) -> Range<Int> {
        let limit = sibling.flatMap { $0.block.info.type.hasMarker ? $0.childColumn : nil } ?? .max
        return column..<max(min(column + 4, limit), column + 1)
    }

    private func nextSibling(_ index: Int) -> EditorBlock? {
        let level = blocks[index].info.level
        return blocks[(index + 1)...].first { $0.info.level <= level }.flatMap { $0.info.level == level ? $0 : nil }
    }

    // MARK: - Numbers

    /// A numbered item keeps its own number unless it was moved, or it is now
    /// first and would change where the list starts.
    private func number(of block: EditorBlock, after sibling: Written?) -> Int {
        let own = block.info.source?.marker?.number
        let list = block.info.source?.list
        guard let sibling, sibling.block.info.type == .numberedList, let last = sibling.number else {
            if let own, let list, startedLists.contains(ObjectIdentifier(list)) { return own }
            return block.info.listStart ?? 1
        }
        if let own, let source = block.info.source {
            guard let before = sibling.source, before.document === source.document, before.index >= source.index else { return own }
        }
        return last + (sibling.source?.list?.step ?? list?.step ?? 1)
    }

    // MARK: - Unchanged blocks

    private func keep(_ block: EditorBlock, _ source: MarkdownBlockSource, column: Int, sibling: Written?, number: Int?,
                      _ written: inout Written) -> String? {
        var text = source.slice
        if !source.matches(block) {
            // Checking a task changes one character.
            var unchecked = block
            unchecked.info.checked = source.snapshot.info.checked
            guard block.info.type == .todo, source.matches(unchecked),
                  let box = text.range(of: #"^\s*[-+*]\s+\[[ xX]\]"#, options: .regularExpression) else { return nil }
            let mark = text.index(box.upperBound, offsetBy: -2)
            text.replaceSubrange(mark...mark, with: block.info.checked ? "x" : " ")
        }

        let lead = MarkdownLayout.columns(source.lead)
        let isInPlace = previous?.source?.isFollowed(by: source) ?? (source.index == 0)
        let range = columns(from: column, after: sibling)
        let fits = source.base == column && (isInPlace || source.startsMidLine || lead < range.upperBound || block.info.type == .codeBlock)
            || (block.info.type != .codeBlock && !source.startsMidLine && range.contains(lead))
        let base = source.startsMidLine || range.contains(column + lead - source.base) || block.info.type == .codeBlock ? source.base : lead
        if !fits { text = MarkdownLayout.reindent(text, from: base, to: column, skipsFirst: source.startsMidLine) }
        written.lead = fits ? source.lead : String(repeating: " ", count: max(column + lead - base, 0))

        if let marker = source.marker {
            written.symbol = marker.symbol
            written.padding = marker.padding
            written.childColumn = marker.contentColumn + (fits ? 0 : column - base)
            if let number, let own = marker.number, own != number, let digits = text.range(of: "[0-9]+", options: .regularExpression) {
                let change = String(number).count - text[digits].count
                text.replaceSubrange(digits, with: String(number))
                written.childColumn += change
            }
        }
        return text
    }

    // MARK: - Space between blocks

    private func separator(_ a: Written, _ b: Written) -> String {
        let newline = document?.newline ?? "\n"
        let aType = a.block.info.type, bType = b.block.info.type

        if let source = a.source, let next = b.source, source.isFollowed(by: next), let after = source.after {
            // Still neighbours, with the same kinds of blocks and nesting.
            if aType == source.snapshot.info.type, bType == next.snapshot.info.type,
               a.block.info.isRawMarkdown == source.snapshot.info.isRawMarkdown, b.block.info.isRawMarkdown == next.snapshot.info.isRawMarkdown,
               a.block.info.level == source.snapshot.info.level, b.block.info.level == next.snapshot.info.level { return after }
            if works(after, a, b) { return after }
        }
        if aType.hasMarker && bType.hasMarker {
            // As far apart as the list's other items.
            let candidates = [a.source.flatMap { $0.followsListItem ? $0.before : nil }, b.source.flatMap { $0.followsListItem ? $0.before : nil },
                              a.source.flatMap { $0.precedesListItem ? $0.after : nil }, b.source.flatMap { $0.precedesListItem ? $0.after : nil }]
            return candidates.compactMap(Self.upToLine).first { works($0, a, b) } ?? (isTight(a, b) ? newline : newline + newline)
        }
        if let next = b.source {
            // The space before a block goes to the first part of a split one.
            let before = writtenSources.contains(ObjectIdentifier(next)) ? nil : next.before
            let candidates = [before, a.source?.after].compactMap(Self.upToLine).filter { works($0, a, b) }
            if let widest = candidates.max(by: { $0.filter(\.isNewline).count < $1.filter(\.isNewline).count }) { return widest }
        }
        return newline + newline
    }

    /// `separator` without the indentation of the line after it.
    private static func upToLine(_ separator: String?) -> String? {
        separator.map { s in s.lastIndex(where: \.isNewline).map { String(s[...$0]) } ?? s }
    }

    private func works(_ separator: String, _ a: Written, _ b: Written) -> Bool {
        guard separator.allSatisfy(\.isWhitespace) else { return false }
        let newlines = separator.filter(\.isNewline).count
        // Two spaces before a single line ending are a hard break.
        return newlines > 1 || (newlines == 1 && separator.first?.isNewline == true && isTight(a, b))
    }

    /// Can `b` start on the line right after `a` without joining it?
    private func isTight(_ a: Written, _ b: Written) -> Bool {
        let first = a.block.info, second = b.block.info
        if first.isRawMarkdown || second.isRawMarkdown { return false }
        let startsList = second.type.hasMarker && (second.type != .numberedList || b.number == 1) && !second.type.isAttachment
        switch first.type {
        case .bulletList, .numberedList, .todo, .toggle:
            return second.type.hasMarker && (second.level <= first.level || startsList)
        case .heading1, .heading2, .heading3, .codeBlock, .divider:
            return true
        case .paragraph, .image:
            return second.type.isHeading || second.type == .codeBlock || (startsList && b.block.content.length > 0)
        default:
            return false
        }
    }

    // MARK: - Edited and new blocks

    private func writeNew(_ block: EditorBlock, _ source: MarkdownBlockSource?, column: Int, sibling: Written?, next: EditorBlock?,
                          number: Int?, _ written: inout Written) -> String? {
        // Own indentation where it still fits, then the previous item's.
        let range = columns(from: column, after: sibling)
        func fits(_ lead: String) -> Bool { range.contains(MarkdownLayout.columns(lead)) }
        var lead = String(repeating: " ", count: column)
        if let source, !source.startsMidLine, source.snapshot.info.type != .codeBlock, fits(source.lead) { lead = source.lead }
        else if block.info.type.hasMarker, let sibling, sibling.block.info.type.hasMarker, fits(sibling.lead) { lead = sibling.lead }
        written.lead = lead

        func layout(_ head: String, _ text: String, continuation: String) -> String {
            let lines = text.components(separatedBy: "\n")
            return ([lead + head + lines[0]] + lines.dropFirst().map { $0.isEmpty && continuation.allSatisfy(\.isWhitespace) ? "" : continuation + $0 })
                .joined(separator: "\n")
        }

        let inline = MarkdownInlineWriter(block: block, source: source)
        switch block.info.type {
        case .bulletList, .numberedList, .todo, .toggle:
            let numbered = block.info.type == .numberedList
            func follows(_ symbol: Character) -> Bool { numbered == (symbol == "." || symbol == ")") }
            let nextMarker = next?.info.source?.marker
            let symbol = [source?.marker?.symbol, sibling?.symbol, nextMarker?.symbol].compactMap { $0 }.first(where: follows) ?? (numbered ? "." : "-")
            let padding = source?.marker?.padding ?? sibling.flatMap { $0.symbol.map(follows) == true ? $0.padding : nil } ?? " "
            let marker = (number.map { String($0) } ?? "") + String(symbol) + padding
            let contentColumn = MarkdownLayout.columns(lead + marker)
            written.symbol = symbol
            written.padding = padding
            written.childColumn = contentColumn
            let box = block.info.type == .todo ? (block.info.checked ? "[x] " : "[ ] ") : ""
            let text = inline.text { (numbered ? "1. " : "- ") + box + $0.replacingOccurrences(of: "\n", with: numbered ? "\n   " : "\n  ") }
            return layout(marker + box, text, continuation: String(repeating: " ", count: contentColumn))

        case .heading1, .heading2, .heading3:
            let mark = String(repeating: "#", count: block.info.headingLevel ?? block.info.type.headingLevel ?? 2) + " "
            // Only underlined headings can go over several lines.
            let underline = block.info.type == .heading1 ? "\n===" : "\n---"
            if block.text.contains(EditorStyling.lineBreak), block.info.type != .heading3,
               source?.snapshot.text.contains(EditorStyling.lineBreak) ?? false {
                return layout("", inline.text { $0 + underline } + underline, continuation: lead)
            }
            return lead + mark + inline.text(singleLine: true) { mark + $0 }

        case .quote:
            return layout("> ", inline.text { "> " + $0.replacingOccurrences(of: "\n", with: "\n> ") }, continuation: lead + "> ")

        case .callout:
            let emoji = block.info.emoji ?? "💡"
            return layout("> " + emoji + " ", inline.text { $0 }, continuation: lead + "> ")

        case .codeBlock:
            let lines = block.text.components(separatedBy: EditorStyling.lineBreak)
            if block.info.isRawMarkdown {
                guard lines.contains(where: { !$0.allSatisfy(\.isWhitespace) }) else { return nil }
                return lines.map { $0.isEmpty ? "" : lead + $0 }.joined(separator: "\n")
            }
            var fence = "```"
            while lines.contains(where: { $0.contains(fence) }) { fence += "`" }
            var opening = fence + (block.info.language ?? "")
            // The fence as it was, unless the code now contains it.
            if let source, source.snapshot.info.type == .codeBlock, !source.snapshot.info.isRawMarkdown, source.snapshot.info.language == block.info.language,
               let own = MarkdownRegex.match(#"^\s*((`{3,}|~{3,})[^\r\n]*)"#, source.slice), !lines.contains(where: { $0.contains(own[2]) }) {
                opening = own[1]
                fence = own[2]
            }
            return ([opening] + lines + [fence]).map { $0.isEmpty ? "" : lead + $0 }.joined(separator: "\n")

        case .divider:
            return lead + "---"

        case .image:
            guard let image = block.image, !image.source.isEmpty else { return nil }
            let url = image.source.replacingOccurrences(of: " ", with: "%20").replacingOccurrences(of: ")", with: "%29")
            return lead + "![\(MarkdownInlineWriter.escaped(image.alt))](\(url))"

        case .table:
            guard let table = block.table else { return nil }
            return Self.table(table, source).map { lead + $0 }.joined(separator: "\n")

        case .paragraph:
            let text = inline.text { $0 }
            return text.isEmpty ? nil : layout("", text, continuation: String(repeating: " ", count: column))
        }
    }

    /// GitHub-style pipe table. Markdown tables need a header row, so a table
    /// without one gets an empty header. Rows that weren't edited keep their
    /// source; line breaks in cells are `<br>`.
    private static func table(_ table: EditorTable, _ source: MarkdownBlockSource?) -> [String] {
        func cell(_ blocks: [EditorBlock]) -> String {
            let content = blocks.map { block -> EditorBlock in
                var block = block
                let units = MarkdownContent.units(block.content).map { unit -> MarkdownContent.Unit in
                    var unit = unit
                    if unit.character == "\u{2028}" { unit.inline.lineBreak = InlineInfo.htmlBreak }
                    return unit
                }
                if block.text.contains(EditorStyling.lineBreak) { block.content = MarkdownContent.attributed(units) }
                return block
            }
            return EditorMarkdownWriter.markdown(content)
                .replacingOccurrences(of: "\n\n", with: "<br>")
                .replacingOccurrences(of: "\n", with: "<br>")
                .replacingOccurrences(of: "|", with: "\\|")
        }
        func line(_ cells: [String]) -> String { "| " + cells.joined(separator: " | ") + " |" }
        let columns = max(table.columnCount, 1)
        var rows: [String?] = table.rows.map { _ in nil }
        var separator = line(table.alignments.prefix(columns).map {
            switch $0 {
            case .none: return "---"
            case .left: return ":--"
            case .center: return ":-:"
            case .right: return "--:"
            }
        })

        if let source, let old = source.snapshot.table, old.columnCount == table.columnCount, table.hasHeaderRow, source.tableLines.count == old.rowCount + 1 {
            let lines = [source.tableLines[0]] + source.tableLines.dropFirst(2)
            func take(_ new: Int, _ row: Int) -> Bool {
                guard rows[new] == nil, MarkdownContent.isEqual(table.rows[new], old.rows[row]) else { return false }
                rows[new] = lines[row].trimmingCharacters(in: .whitespaces)
                return true
            }
            // Same rows from the top, then from the bottom.
            let common = min(old.rowCount, table.rowCount)
            if old.rowCount == table.rowCount {
                for i in 0..<common { _ = take(i, i) }
            } else {
                var top = 0
                while top < common, take(top, top) { top += 1 }
                var bottom = 1
                while bottom <= common - top, take(table.rowCount - bottom, old.rowCount - bottom) { bottom += 1 }
            }
            if old.alignments == table.alignments { separator = source.tableLines[1].trimmingCharacters(in: .whitespaces) }
        }
        let lines = table.rows.enumerated().map { rows[$0.offset] ?? line($0.element.map(cell)) }
        if table.hasHeaderRow { return [lines[0], separator] + lines.dropFirst() }
        return [line(Array(repeating: " ", count: columns)), separator] + lines
    }
}

/// Columns and indentation of source lines.
enum MarkdownLayout {

    static func columns(_ text: String) -> Int {
        var column = 0
        for c in text { column += c == "\t" ? 4 - column % 4 : 1 }
        return column
    }

    /// Moves lines written inside a container at column `from` to column `to`.
    static func reindent(_ text: String, from: Int, to: Int, skipsFirst: Bool) -> String {
        var out = ""
        var rest = text[...]
        var isFirst = true
        while !rest.isEmpty {
            let end = rest.firstIndex(where: \.isNewline).map { rest.index(after: $0) } ?? rest.endIndex
            let line = String(rest[..<end])
            rest = rest[end...]
            if (isFirst && skipsFirst) || line.allSatisfy(\.isWhitespace) {
                out += line
            } else {
                var column = 0
                var content = line[...]
                while column < from, let c = content.first, c == " " || c == "\t" {
                    column += c == "\t" ? 4 - column % 4 : 1
                    content.removeFirst()
                }
                out += String(repeating: " ", count: to + max(column - from, 0)) + content
            }
            isFirst = false
        }
        return out
    }
}

// MARK: - Inline

/// Writes a block's text as inline Markdown. Tries the plainest form first and
/// reads every attempt back, so only characters that would change the meaning
/// get escaped (`snake_case_name`, `[^1]` and `2 * 3` stay as typed).
@MainActor
struct MarkdownInlineWriter {

    private enum Escaping { case none, needed, all }

    private let content: NSAttributedString
    private let type: RichBlockType
    private let headingLevel: Int?
    private let source: MarkdownBlockSource?
    private let isUnchanged: Bool

    init(block: EditorBlock, source: MarkdownBlockSource?) {
        content = block.content
        type = block.info.type
        headingLevel = block.info.headingLevel
        // Only text blocks have inline source to go by.
        self.source = source?.body == nil ? nil : source
        isUnchanged = source.map { $0.body != nil && MarkdownContent.isEqual(block.content, $0.snapshot.content) } ?? false
    }

    /// `standalone` wraps a candidate in the block's syntax, for reading it back.
    func text(singleLine: Bool = false, standalone: (String) -> String) -> String {
        var units = Self.trimmedLines(MarkdownContent.units(content))
        guard !units.isEmpty else { return "" }
        if singleLine {
            for i in units.indices where units[i].character == "\u{2028}" {
                if units[i].inline.lineBreak == InlineInfo.softBreak { units[i].character = " " }
                units[i].inline.lineBreak = InlineInfo.htmlBreak
            }
        }
        let plain = String(units.map(\.character))
        if units.allSatisfy({ $0.inline == InlineInfo() }), plain.first!.isLetter, EditorMarkdownInline.isPlain(plain), !plain.contains("\u{2028}"),
           !plain.contains("#"), !plain.contains("|") { return plain }

        let expected = MarkdownContent.attributed(units)
        let definitions = source?.document.definitions ?? [:]
        func reads(_ candidate: String) -> Bool {
            guard !singleLine || !candidate.contains("\n") else { return false }
            let blocks = EditorMarkdownParser.blocks(standalone(candidate), definitions: definitions)
            guard blocks.count == 1, !blocks[0].info.isRawMarkdown else { return false }
            let readType: RichBlockType = type == .toggle ? .bulletList : type == .callout ? .paragraph : type
            return blocks[0].info.type == readType && blocks[0].info.headingLevel == headingLevel && MarkdownContent.means(expected, blocks[0].content)
        }

        let body = source?.body ?? ""
        if isUnchanged {
            let own = body.trimmingCharacters(in: .whitespaces)
            if reads(own) { return own }
        }
        let links = sourceLinks(body, definitions)
        var style = Style()
        if body.contains("_"), !body.contains("*") { style.italic = "_"; style.bold = "__" }
        else if body.contains("__"), !body.contains("**") { style.bold = "__" }
        else if body.contains("**"), body.range(of: #"(?<![_\w])_[^_\s]"#, options: .regularExpression) != nil { style.italic = "_" }
        var other = Style()
        other.italic = "_"
        var html = Style()
        (html.italic, html.bold, html.strike) = ("<em>", "<strong>", "<del>")

        let attempts: [(Escaping, Style, [String: String]?)] = [
            (.none, style, links), (.needed, style, links), (.none, Style(), nil), (.needed, Style(), nil), (.all, Style(), nil),
            (.needed, other, nil), (.all, other, nil), (.needed, html, nil), (.all, html, nil)
        ]
        for (escaping, style, links) in attempts {
            let candidate = render(units, escaping, style, links)
            if reads(candidate) { return candidate }
        }
        return render(units, .all, Style(), nil)
    }

    /// Markdown drops spaces around lines and breaks at the ends.
    private static func trimmedLines(_ input: [MarkdownContent.Unit]) -> [MarkdownContent.Unit] {
        func isSpace(_ u: MarkdownContent.Unit?) -> Bool { u.map { ($0.character == " " || $0.character == "\t") && !$0.inline.code } ?? false }
        var out: [MarkdownContent.Unit] = []
        for unit in input {
            if unit.character == "\u{2028}" { while isSpace(out.last) { out.removeLast() } }
            if isSpace(unit) || unit.character == "\u{2028}", out.isEmpty { continue }
            if isSpace(unit), out.last?.character == "\u{2028}" { continue }
            var unit = unit
            unit.inline.color = nil
            unit.inline.highlight = nil
            if unit.inline.link != nil { unit.inline.underline = false }
            out.append(unit)
        }
        while let last = out.last, isSpace(last) || last.character == "\u{2028}" { out.removeLast() }
        return out
    }

    // MARK: Delimiters

    private struct Style {
        var bold = "**", italic = "*", strike = "~~"
        func close(_ open: String) -> String { open.hasPrefix("<") ? "</" + open.dropFirst() : open }
    }

    private enum Format: Equatable {
        case link(URL), underline, bold, italic, strike
    }

    private static func formats(_ inline: InlineInfo) -> [Format] {
        var formats: [Format] = []
        if let link = inline.link { formats.append(.link(link)) }
        if inline.underline { formats.append(.underline) }
        if inline.bold { formats.append(.bold) }
        if inline.italic { formats.append(.italic) }
        if inline.strike { formats.append(.strike) }
        return formats
    }

    /// `links`: see `sourceLinks`. With `nil`, every link is written `[text](url)`.
    private func render(_ input: [MarkdownContent.Unit], _ escaping: Escaping, _ style: Style, _ links: [String: String]?) -> String {
        var units = input
        // `** bold**` isn't bold: formats start and end at visible characters.
        for key in [\InlineInfo.bold, \InlineInfo.italic, \InlineInfo.strike, \InlineInfo.underline] {
            var i = 0
            while i < units.count {
                guard units[i].inline[keyPath: key] else { i += 1; continue }
                var end = i
                while end < units.count, units[end].inline[keyPath: key] { end += 1 }
                var a = i, b = end
                while a < b, units[a].character.isWhitespace { units[a].inline[keyPath: key] = false; a += 1 }
                while b > a, units[b - 1].character.isWhitespace { units[b - 1].inline[keyPath: key] = false; b -= 1 }
                i = end
            }
        }

        var out = ""
        var stack: [Format] = []
        func close(to count: Int) {
            while stack.count > count {
                switch stack.removeLast() {
                case .link(let url): out += "](" + Self.destination(url) + ")"
                case .underline: out += "</u>"
                case .bold: out += style.close(style.bold)
                case .italic: out += style.close(style.italic)
                case .strike: out += style.close(style.strike)
                }
            }
        }
        func extent(_ format: Format, from start: Int) -> Int {
            var end = start
            while end < units.count, Self.formats(units[end].inline).contains(format) { end += 1 }
            return end
        }

        var i = 0
        while i < units.count {
            let wanted = Self.formats(units[i].inline)
            if let first = stack.firstIndex(where: { !wanted.contains($0) }) { close(to: first) }
            let opening = wanted.filter { !stack.contains($0) }.map { ($0, extent($0, from: i)) }
            // Longest outside, so formats nest.
            let sorted = opening.enumerated().sorted { ($1.element.1, $0.offset) < ($0.element.1, $1.offset) }.map(\.element)
            var skipped = false
            for (format, end) in sorted {
                if case .link(let url) = format {
                    let text = String(units[i..<end].map(\.character))
                    if let links, let own = links[text + "\n" + url.absoluteString] ?? (MarkdownContent.isAutolink(text, url) ? text : nil) {
                        out += own
                        i = end
                        skipped = true
                        break
                    }
                    out += "["
                } else {
                    out += format == .underline ? "<u>" : format == .bold ? style.bold : format == .italic ? style.italic : style.strike
                }
                stack.append(format)
            }
            if skipped { continue }

            // One run: up to where the formats change.
            var end = i + 1
            while end < units.count, units[end].inline == units[i].inline, units[end].character != "\u{2028}", units[i].character != "\u{2028}" { end += 1 }
            let text = String(units[i..<end].map(\.character))
            if text == "\u{2028}" {
                switch units[i].inline.lineBreak {
                case InlineInfo.softBreak: out += "\n"
                case InlineInfo.spacesBreak: out += "  \n"
                case InlineInfo.htmlBreak: out += "<br>"
                default: out += "\\\n"
                }
            } else if units[i].inline.code {
                out += Self.codeSpan(text)
            } else {
                let atLineStart = out.isEmpty || out.hasSuffix("\n")
                out += Self.escape(text, escaping, atLineStart: atLineStart)
            }
            i = end
        }
        close(to: 0)
        return out
    }

    private static func destination(_ url: URL) -> String {
        url.absoluteString.replacingOccurrences(of: ")", with: "%29").replacingOccurrences(of: " ", with: "%20")
    }

    private static func codeSpan(_ text: String) -> String {
        var fence = "`"
        while text.contains(fence) { fence += "`" }
        let pad = text.hasPrefix("`") || text.hasSuffix("`") || (text.hasPrefix(" ") && text.hasSuffix(" ") && !text.allSatisfy { $0 == " " }) ? " " : ""
        return fence + pad + text + pad + fence
    }

    /// How the source wrote its links, by text and URL: reference links,
    /// titles and `<autolinks>` survive edits elsewhere in the block.
    private func sourceLinks(_ body: String, _ definitions: [String: String]) -> [String: String] {
        var links: [String: String] = [:]
        guard body.contains("[") || body.contains("<") else { return links }
        let pattern = #"\[(?:[^\[\]\\]|\\.)*\](?:\((?:[^()\\]|\\.|\([^()]*\))*\)|\[[^\[\]]*\])?|<[A-Za-z][^\s<>]*>"#
        var rest = body[...]
        while let r = rest.range(of: pattern, options: .regularExpression) {
            let literal = String(rest[r])
            rest = rest[r.upperBound...]
            guard let text = EditorMarkdownInline.parseText(literal, definitions: definitions), text.length > 0,
                  let url = InlineInfo(text.attributes(at: 0, effectiveRange: nil)).link else { continue }
            links[text.string + "\n" + url.absoluteString] = literal
        }
        return links
    }

    // MARK: Escaping

    static func escaped(_ text: String) -> String { escape(text, .all, atLineStart: false) }

    private static func escape(_ text: String, _ escaping: Escaping, atLineStart: Bool) -> String {
        guard escaping != .none else { return text }
        let c = Array(text)
        var out = ""
        for i in c.indices {
            if needsEscape(c, i, escaping) { out.append("\\") }
            out.append(c[i])
        }
        if atLineStart, let m = MarkdownRegex.match(#"^(#{1,6}(?:\s|$)|[-+](?:\s|$)|>|-{2,}|={1,}\s*$|\||:?-|\$\$)"#, out), !m.isEmpty { return "\\" + out }
        // A number is escaped at its dot: "1\. ".
        if atLineStart, let m = MarkdownRegex.match(#"^([0-9]{1,9})[.)](?:\s|$)"#, out) { return m[1] + "\\" + out.dropFirst(m[1].count) }
        if out.hasSuffix("#"), out.count > 1 { out.insert("\\", at: out.index(before: out.endIndex)) }
        return out
    }

    private static func needsEscape(_ c: [Character], _ i: Int, _ escaping: Escaping) -> Bool {
        let before = i > 0 ? c[i - 1] : nil, after = i + 1 < c.count ? c[i + 1] : nil
        if c[i] == "&" { return MarkdownRegex.match(#"^&(?:#[0-9]+|#[xX][0-9a-fA-F]+|[A-Za-z][A-Za-z0-9]*);"#, String(c[i..<min(i + 40, c.count)])) != nil }
        guard "\\*_`[]<~".contains(c[i]) else { return false }
        if escaping == .all { return true }
        let isSpaced = (before?.isWhitespace ?? false) && (after?.isWhitespace ?? false)
        switch c[i] {
        case "\\": return after.map { $0.isASCII && ($0.isPunctuation || $0.isSymbol) } ?? true
        case "*", "~": return !isSpaced
        case "_": return !isSpaced && !((before.map { $0.isLetter || $0.isNumber } ?? false) && (after.map { $0.isLetter || $0.isNumber } ?? false))
        case "<": return after.map { $0.isLetter || "/!?".contains($0) } ?? true
        case "]": return false
        default: return true
        }
    }
}
