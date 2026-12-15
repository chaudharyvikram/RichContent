import UIKit

/// Splits Markdown into editor blocks that remember their exact source.
///
/// Block structure is found line by line (CommonMark plus tables, task lists,
/// footnotes, front matter and `$$` math); inline Markdown goes through
/// Apple's parser. Anything the editor can't model (HTML blocks, definitions,
/// front matter, quotes holding lists …) becomes a raw Markdown block, so
/// every character of the source belongs to a block or to the space between
/// two blocks.
@MainActor
struct EditorMarkdownParser {

    struct Parsed {
        var block: EditorBlock
        var start: String.Index
        var end: String.Index
        var base = 0
        var startsMidLine = false
        var body: String?
        var marker: MarkdownBlockSource.Marker?
        var list: MarkdownBlockSource.List?
        var tableLines: [String] = []
    }

    /// A source line as seen by one container (list item indentation removed).
    private struct Line {
        var index: Int
        var text: String
        /// Column `text` starts at, for tab stops.
        var column: Int
        var isBlank: Bool { text.allSatisfy { $0 == " " || $0 == "\t" } }
    }

    private let source: String
    private var ranges: [(start: String.Index, end: String.Index)] = []
    private var definitions: [String: String]

    static func blocks(_ source: String, definitions: [String: String] = [:]) -> [EditorBlock] {
        var parser = EditorMarkdownParser(source: source, definitions: definitions)
        return parser.parse()
    }

    private init(source: String, definitions: [String: String]) {
        self.source = source
        self.definitions = definitions
    }

    private mutating func parse() -> [EditorBlock] {
        var lines: [Line] = []
        var newline: String?
        var start = source.startIndex
        if source.unicodeScalars.first == "\u{FEFF}" { start = source.unicodeScalars.index(after: start) }
        let scalars = source.unicodeScalars
        var i = start
        func addLine(to end: String.Index) {
            lines.append(Line(index: ranges.count, text: String(source[start..<end]), column: 0))
            ranges.append((start, end))
        }
        while i < scalars.endIndex {
            let scalar = scalars[i]
            guard scalar == "\n" || scalar == "\r" else { i = scalars.index(after: i); continue }
            addLine(to: i)
            let first = i
            i = scalars.index(after: i)
            if scalar == "\r", i < scalars.endIndex, scalars[i] == "\n" { i = scalars.index(after: i) }
            if newline == nil { newline = String(scalars[first..<i]) }
            start = i
        }
        addLine(to: scalars.endIndex)

        collectDefinitions(lines)
        var parsed: [Parsed] = []
        var rest = lines[...]
        if let end = frontMatterEnd(lines) {
            parsed.append(raw(lines[0...end], level: 1, base: 0))
            rest = lines[(end + 1)...]
        }
        parsed += blocks(in: Array(rest), base: 0, level: 1)

        // Every character must be in a block or be space between blocks. If
        // not, show the whole text as raw Markdown rather than lose any of it.
        var cursor = source.startIndex
        let covered = parsed.allSatisfy { p in
            defer { cursor = p.end }
            return p.start >= cursor && p.end >= p.start && isSeparator(source[cursor..<p.start])
        } && isSeparator(source[cursor...])
        if !covered, let last = lines.lastIndex(where: { !$0.isBlank }) { parsed = [raw(lines[0...last], level: 1, base: 0)] }

        guard let first = parsed.first, let last = parsed.last else { return [] }
        let document = MarkdownDocument(newline: newline ?? "\n", prefix: String(source[..<first.start]),
                                        tail: String(source[last.end...]), definitions: definitions)
        return parsed.enumerated().map { i, p in
            var block = p.block
            let previous = i > 0 ? parsed[i - 1] : nil
            let next = i + 1 < parsed.count ? parsed[i + 1] : nil
            block.info.source = MarkdownBlockSource(
                document: document, index: i, slice: String(source[p.start..<p.end]),
                before: previous.map { String(source[$0.end..<p.start]) }, after: next.map { String(source[p.end..<$0.start]) },
                parsed: p, followsListItem: previous?.block.info.type.hasMarker ?? false,
                precedesListItem: next?.block.info.type.hasMarker ?? false)
            return block
        }
    }

    private func isSeparator(_ text: Substring) -> Bool {
        text.unicodeScalars.allSatisfy { " \t\r\n>\\\u{FEFF}".unicodeScalars.contains($0) }
    }

    // MARK: - Document-level syntax

    /// `---` … `---` (YAML) or `+++` … `+++` (TOML) at the very top.
    private func frontMatterEnd(_ lines: [Line]) -> Int? {
        func trimmed(_ i: Int) -> String { lines[i].text.trimmingCharacters(in: .whitespaces) }
        guard lines.count > 2, lines[0].text.hasPrefix("---") || lines[0].text.hasPrefix("+++"), trimmed(0).count == 3 else { return nil }
        let fence = trimmed(0)
        guard let end = (1..<lines.count).first(where: { trimmed($0) == fence || (fence == "---" && trimmed($0) == "...") }) else { return nil }
        // Two dividers with text between them aren't front matter.
        guard let content = (1..<end).map(trimmed).first(where: { !$0.isEmpty && !$0.hasPrefix("#") }),
              !lines[1].isBlank,
              MarkdownRegex.match(fence == "---" ? #"^(?:"[^"]+"|'[^']+'|[^\s:#][^:]*):(?:\s|$)"# : #"^(?:\[|[^=]+=)"#, content) != nil
        else { return nil }
        return end
    }

    private mutating func collectDefinitions(_ lines: [Line]) {
        var fence: String?
        for (i, line) in lines.enumerated() where line.text.contains("[") || line.text.contains("```") || line.text.contains("~~~") {
            let text = line.text.trimmingCharacters(in: CharacterSet(charactersIn: " \t>"))
            if let open = fence { if text.hasPrefix(open) { fence = nil }; continue }
            if text.hasPrefix("```") || text.hasPrefix("~~~") { fence = String(text.prefix(3)); continue }
            let next = i + 1 < lines.count ? lines[i + 1].text : nil
            guard let (label, count) = linkDefinition(text, next: next) else { continue }
            let key = EditorMarkdownInline.normalizedLabel(label)
            if definitions[key] == nil { definitions[key] = count == 2 ? text + "\n" + (next ?? "") : text }
        }
    }

    /// `[label]: url "title"`, and how many lines it takes.
    private func linkDefinition(_ text: String, next: String?) -> (label: String, lines: Int)? {
        guard text.contains("]:"), let m = MarkdownRegex.match(#"^ {0,3}\[(?!\^)((?:[^\[\]\\]|\\.)+)\]:[ \t]*(.*?)[ \t]*$"#, text),
              !m[1].allSatisfy(\.isWhitespace) else { return nil }
        let title = #"(?:"(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*'|\((?:[^()\\]|\\.)*\))"#
        let target = #"(?:<[^<>]*>|[^\s<]\S*)"#
        if m[2].isEmpty {
            guard let next, MarkdownRegex.match("^[ \\t]*\(target)(?:[ \\t]+\(title))?[ \\t]*$", next) != nil else { return nil }
            return (m[1], 2)
        }
        guard MarkdownRegex.match("^\(target)(?:[ \\t]+\(title))?$", m[2]) != nil else { return nil }
        if MarkdownRegex.match("^\(target)$", m[2]) != nil, let next, MarkdownRegex.match("^[ \\t]*\(title)[ \\t]*$", next) != nil { return (m[1], 2) }
        return (m[1], 1)
    }

    // MARK: - Blocks

    private func blocks(in lines: [Line], base: Int, level: Int) -> [Parsed] {
        var result: [Parsed] = []
        var list: (kind: Character, list: MarkdownBlockSource.List)?
        var i = 0

        while i < lines.count {
            let line = lines[i]
            if line.isBlank { i += 1; continue }
            let text = line.text
            let indent = Self.indent(line)
            let next = i + 1 < lines.count ? lines[i + 1] : nil

            if indent < 4, let marker = listMarker(line), !isThematicBreak(text) {
                let item = itemLines(lines, from: i, marker: marker)
                if list == nil || list!.kind != marker.symbol { list = (marker.symbol, MarkdownBlockSource.List()) }
                if let number = marker.number { list!.list.numbers.append(number) }
                result += listItem(lines[i..<item.end], content: item.content, marker: marker, list: list!.list, base: base, level: level)
                i = item.end
                continue
            }
            list = nil

            // Indented code.
            if indent >= 4 {
                var end = i + 1
                while end < lines.count, lines[end].isBlank || Self.indent(lines[end]) >= 4 { end += 1 }
                while lines[end - 1].isBlank { end -= 1 }
                let code = lines[i..<end].map { strip($0, 4).text }
                result.append(parsed(codeBlock(code, language: nil, level: level), lines[i..<end], base: base))
                i = end
                continue
            }

            // Fenced code.
            if let fence = fence(text) {
                var end = i + 1
                var closed = false
                while end < lines.count, !closed {
                    closed = Self.indent(lines[end]) < 4 && MarkdownRegex.match("^ {0,3}([`~]{3,})[ \\t]*$", lines[end].text)
                        .map { $0[1].first == fence.mark.first && Set($0[1]).count == 1 && $0[1].count >= fence.mark.count } ?? false
                    end += 1
                }
                let code = lines[(i + 1)..<(closed ? end - 1 : end)].map { strip($0, indent).text }
                var last = end
                if !closed { while last > i + 1, lines[last - 1].isBlank { last -= 1 } }
                let content = closed ? code : Array(code.prefix(last - i - 1))
                result.append(parsed(codeBlock(content, language: fence.info.isEmpty ? nil : fence.info, level: level), lines[i..<last], base: base))
                i = end
                continue
            }

            if let heading = MarkdownRegex.match(#"^ {0,3}(#{1,6})(?:[ \t]+(.*?))?(?:[ \t]+#+)?[ \t]*$"#, text) {
                let body = heading[2].allSatisfy({ $0 == "#" }) ? "" : heading[2]
                result.append(self.heading(body, number: heading[1].count, lines[i...i], base: base, level: level))
                i += 1
                continue
            }

            if isThematicBreak(text) {
                result.append(parsed(EditorBlock(.divider, level: level), lines[i...i], base: base))
                i += 1
                continue
            }

            if let end = htmlBlockEnd(lines, from: i, interrupting: false) ?? mathBlockEnd(lines, from: i) ?? definitionsEnd(lines, from: i) {
                result.append(raw(lines[i..<end], level: level, base: base))
                i = end
                continue
            }

            if text.drop(while: { $0 == " " }).hasPrefix(">") {
                let end = quoteEnd(lines, from: i)
                result += quote(lines[i..<end], base: base, level: level)
                i = end
                continue
            }

            if let next, let columns = tableColumns(text, next.text) {
                var end = i + 2
                while end < lines.count, !lines[end].isBlank, !startsBlock(lines[end], interrupting: false) { end += 1 }
                result.append(table(Array(lines[i..<end]), alignments: columns, base: base, level: level))
                i = end
                continue
            }

            // Paragraph, or a heading underlined with === / ---.
            var end = i + 1
            var underline: Int?
            while end < lines.count, !lines[end].isBlank {
                if Self.indent(lines[end]) < 4 {
                    if let m = MarkdownRegex.match(#"^ {0,3}(=+|-+)[ \t]*$"#, lines[end].text) {
                        underline = m[1].hasPrefix("=") ? 1 : 2
                        break
                    }
                    if startsBlock(lines[end], interrupting: true) { break }
                    if end + 1 < lines.count, tableColumns(lines[end].text, lines[end + 1].text) != nil { break }
                }
                end += 1
            }
            let body = Self.body(lines[i..<end])
            if let underline {
                result.append(heading(body, number: underline, lines[i...end], base: base, level: level))
                i = end + 1
            } else {
                result += paragraph(body, lines[i..<end], base: base, level: level) ?? [raw(lines[i..<end], level: level, base: base)]
                i = end
            }
        }
        return result
    }

    /// Text of a paragraph: its lines without indentation. Spaces at line
    /// ends stay, they can be hard breaks.
    private static func body(_ lines: ArraySlice<Line>) -> String {
        lines.map { String($0.text.drop { $0 == " " || $0 == "\t" }) }.joined(separator: "\n")
    }

    private func parsed(_ block: EditorBlock, _ lines: ArraySlice<Line>, base: Int, body: String? = nil) -> Parsed {
        Parsed(block: block, start: ranges[lines.first!.index].start, end: ranges[lines.last!.index].end, base: base, body: body)
    }

    private func raw(_ lines: ArraySlice<Line>, level: Int, base: Int) -> Parsed {
        var block = codeBlock(lines.map(\.text), language: nil, level: level)
        block.info.isRawMarkdown = true
        return parsed(block, lines, base: base)
    }

    private func codeBlock(_ lines: [String], language: String?, level: Int) -> EditorBlock {
        var block = EditorBlock(.codeBlock, level: level, text: Self.singleParagraph(lines.joined(separator: "\n")))
        block.info.language = language
        return block
    }

    /// A block is one paragraph of the text storage: no other paragraph separators.
    private static func singleParagraph(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map { "\n\r\u{2029}\u{85}".unicodeScalars.contains($0) ? "\u{2028}" : $0 }))
    }

    private static func singleParagraph(_ text: NSAttributedString) -> NSAttributedString {
        guard text.string.unicodeScalars.contains(where: { "\n\r\u{2029}\u{85}".unicodeScalars.contains($0) }) else { return text }
        let out = NSMutableAttributedString()
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attrs, r, _ in
            out.append(NSAttributedString(string: singleParagraph((text.string as NSString).substring(with: r)), attributes: attrs))
        }
        return out
    }

    private func heading(_ body: String, number: Int, _ lines: ArraySlice<Line>, base: Int, level: Int) -> Parsed {
        guard let content = EditorMarkdownInline.parseText(body, definitions: definitions) else { return raw(lines, level: level, base: base) }
        var block = EditorBlock(number == 1 ? .heading1 : number == 2 ? .heading2 : .heading3, level: level, content: Self.singleParagraph(content))
        if number > 3 { block.info.headingLevel = number }
        return parsed(block, lines, base: base, body: body)
    }

    /// A paragraph, or text and image blocks when it holds images. `first` is
    /// the block its text starts in. `nil` when it can't be modelled.
    private func paragraph(_ body: String, _ lines: ArraySlice<Line>, base: Int, level: Int, first: Parsed? = nil) -> [Parsed]? {
        guard let items = EditorMarkdownInline.parse(body, definitions: definitions) else { return nil }
        let head = first ?? parsed(EditorBlock(.paragraph, level: level), lines, base: base)
        let childLevel = first == nil ? level : level + 1
        let childBase = first?.marker?.contentColumn ?? base
        let literals = EditorMarkdownInline.imageLiterals(in: body)

        if literals.isEmpty {
            var result = head
            if case .text(let text)? = items.first { result.block.content = Self.singleParagraph(text) }
            result.body = body
            return [result]
        }
        if items.count == 1, first == nil, case .image(let image) = items[0] {
            var result = head
            result.block = EditorBlock(.image, level: level)
            result.block.image = image
            return [result]
        }

        // Text and images: cut the source at the images.
        var images = items.compactMap { item -> EditorImage? in if case .image(let image) = item { return image }; return nil }
        var texts: [NSAttributedString] = [NSAttributedString()]
        for item in items {
            switch item {
            case .text(let text): texts[texts.count - 1] = text
            case .image: texts.append(NSAttributedString())
            }
        }
        var result: [Parsed] = []
        var rest = body[...]
        // Search after the marker, so positions stay in step with `body`.
        var cursor = head.start
        for (i, expected) in texts.enumerated() {
            let literal = i < literals.count ? literals[i] : nil
            let split = literal.flatMap { rest.range(of: $0) }
            let found = literal.flatMap { source.range(of: $0, range: cursor..<head.end) }
            if literal != nil, split == nil || found == nil { return nil }
            let segmentEnd = found?.lowerBound ?? head.end
            var segment = Self.trim(String(rest[..<(split?.lowerBound ?? rest.endIndex)]), start: i > 0)
            if i == 0, first != nil {
                // "- " before an image: keep the marker as an empty item.
                segment = Self.trim(segment, start: true)
            }
            guard let text = EditorMarkdownInline.parseText(segment, definitions: definitions), MarkdownContent.means(expected, text) else { return nil }
            if !segment.isEmpty || (i == 0 && first != nil) {
                var piece = i == 0 ? head : Parsed(block: EditorBlock(.paragraph, level: childLevel), start: cursor, end: cursor, base: childBase, startsMidLine: true)
                let range = trimmedRange(cursor..<segmentEnd, start: i > 0)
                piece.start = range.lowerBound
                piece.end = range.upperBound
                piece.block.content = Self.singleParagraph(text)
                piece.body = segment
                result.append(piece)
            }
            if let split, let found {
                var block = EditorBlock(.image, level: childLevel)
                block.image = images.removeFirst()
                let startsLine = result.isEmpty
                result.append(Parsed(block: block, start: startsLine ? head.start : found.lowerBound, end: found.upperBound,
                                     base: childBase, startsMidLine: !startsLine))
                rest = rest[split.upperBound...]
                cursor = found.upperBound
            }
        }
        return result
    }

    private static func isSpace(_ c: Character) -> Bool { c == " " || c == "\t" || c == "\n" || c == "\r" || c == "\r\n" }

    /// Text next to an image without the space (and hard break) between them.
    private static func trim(_ text: String, start: Bool) -> String {
        var s = Substring(text)
        if start { s = s.drop(while: isSpace) }
        let all = s
        while let last = s.last, isSpace(last) { s.removeLast() }
        if all[s.endIndex...].contains(where: \.isNewline), s.last == "\\" { s.removeLast() }
        return String(s)
    }

    private func trimmedRange(_ range: Range<String.Index>, start: Bool) -> Range<String.Index> {
        let text = String(source[range])
        var lower = range.lowerBound
        if start { while lower < range.upperBound, Self.isSpace(source[lower]) { lower = source.index(after: lower) } }
        let length = Self.trim(text, start: start).unicodeScalars.count
        return lower..<source.unicodeScalars.index(lower, offsetBy: length)
    }

    // MARK: - Lists

    private struct ListMarker {
        var symbol: Character
        var number: Int?
        var padding: String
        /// Columns from the start of the line to the item's content.
        var contentOffset: Int
        var content: String
    }

    private func listMarker(_ line: Line) -> ListMarker? {
        guard let m = MarkdownRegex.match(#"^( {0,3})(?:([-+*])|([0-9]{1,9})([.)]))([ \t]+|$)(.*)$"#, line.text) else { return nil }
        let markerWidth = m[1].count + (m[2].isEmpty ? m[3].count + 1 : 1)
        let symbol = Character(m[2].isEmpty ? m[4] : m[2])
        let padding = Self.columns(m[5], from: line.column + markerWidth)
        if m[6].isEmpty {
            return ListMarker(symbol: symbol, number: Int(m[3]), padding: " ", contentOffset: markerWidth + 1, content: "")
        }
        // Five or more columns: one space, then indented code.
        if padding >= 5 {
            return ListMarker(symbol: symbol, number: Int(m[3]), padding: " ", contentOffset: markerWidth + 1,
                              content: String(repeating: " ", count: padding - 1) + m[6])
        }
        return ListMarker(symbol: symbol, number: Int(m[3]), padding: m[5], contentOffset: markerWidth + padding, content: m[6])
    }

    /// The lines of the item starting at `start`, with its indentation removed.
    private func itemLines(_ lines: [Line], from start: Int, marker: ListMarker) -> (end: Int, content: [Line]) {
        var content = [Line(index: lines[start].index, text: marker.content, column: lines[start].column + marker.contentOffset)]
        var end = start + 1
        var i = start + 1
        var fence = self.fence(marker.content)?.mark
        while i < lines.count {
            let line = lines[i]
            if line.isBlank {
                if marker.content.isEmpty, i == start + 1 { break }
                content.append(strip(line, marker.contentOffset))
                i += 1
                continue
            }
            if Self.indent(line) >= marker.contentOffset {
                let inner = strip(line, marker.contentOffset)
                let trimmed = inner.text.trimmingCharacters(in: .whitespaces)
                if let open = fence {
                    if trimmed.hasPrefix(open), Set(trimmed).count == 1 { fence = nil }
                } else {
                    fence = self.fence(trimmed)?.mark
                }
                content.append(inner)
            } else {
                // A paragraph's following lines needn't be indented.
                let previous = lines[i - 1]
                let previousText = i - 1 == start ? marker.content : previous.text
                guard fence == nil, !previous.isBlank, !previousText.isEmpty, !startsBlock(line, interrupting: true), listMarker(line) == nil,
                      !isThematicBreak(previousText), MarkdownRegex.match(#"^\s*(#{1,6}(\s|$)|```|~~~)"#, previousText) == nil else { break }
                content.append(line)
            }
            i += 1
            end = i
        }
        return (end, Array(content.prefix(end - start)))
    }

    private func listItem(_ lines: ArraySlice<Line>, content: [Line], marker: ListMarker, list: MarkdownBlockSource.List,
                          base: Int, level: Int) -> [Parsed] {
        var block = EditorBlock(marker.number == nil ? .bulletList : .numberedList, level: level)
        if marker.number != nil, list.start != 1 { block.info.listStart = list.start }
        var head = parsed(block, lines.prefix(1), base: base, body: "")
        let contentColumn = lines.first!.column + marker.contentOffset
        head.marker = .init(symbol: marker.symbol, number: marker.number, padding: marker.padding, contentColumn: contentColumn)
        head.list = list

        guard let first = content.first, !first.isBlank else {
            return [head] + blocks(in: Array(content.dropFirst()), base: contentColumn, level: level + 1)
        }
        // The item's first paragraph is its text; what follows is nested.
        guard Self.indent(first) < 4, !startsBlock(first, interrupting: false) else { return [raw(lines, level: level, base: base)] }
        var end = 1
        while end < content.count, !content[end].isBlank,
              Self.indent(content[end]) >= 4 || (!startsBlock(content[end], interrupting: true)
                                                 && MarkdownRegex.match(#"^ {0,3}(=+|-+)[ \t]*$"#, content[end].text) == nil) { end += 1 }
        if end < content.count, MarkdownRegex.match(#"^ {0,3}(=+|-+)[ \t]*$"#, content[end].text) != nil { return [raw(lines, level: level, base: base)] }
        if content.count > 1, tableColumns(first.text, content[1].text) != nil { return [raw(lines, level: level, base: base)] }

        var body = Self.body(content[0..<end])
        if marker.number == nil, let task = MarkdownRegex.match(#"^\[([ xX])\](?:[ \t]+|$)"#, body) {
            head.block.info.type = .todo
            head.block.info.checked = task[1] != " "
            body = String(body.dropFirst(task[0].count))
        }
        head.end = ranges[content[end - 1].index].end
        guard let text = paragraph(body, content[0..<end], base: base, level: level, first: head) else { return [raw(lines, level: level, base: base)] }
        return text + blocks(in: Array(content[end...]), base: contentColumn, level: level + 1)
    }

    // MARK: - Quotes

    private func quoteEnd(_ lines: [Line], from start: Int) -> Int {
        var end = start + 1
        while end < lines.count, !lines[end].isBlank {
            let text = lines[end].text.drop { $0 == " " }
            if Self.indent(lines[end]) < 4, text.hasPrefix(">") { end += 1; continue }
            let previous = lines[end - 1].text.trimmingCharacters(in: CharacterSet(charactersIn: " \t>"))
            guard !previous.isEmpty, !startsBlock(lines[end], interrupting: true) else { break }
            end += 1
        }
        return end
    }

    /// One quote block per paragraph. Quotes holding anything else stay raw.
    private func quote(_ lines: ArraySlice<Line>, base: Int, level: Int) -> [Parsed] {
        let inner = lines.map { line -> Line in
            guard let m = MarkdownRegex.match(#"^( {0,3}> ?)(.*)$"#, line.text) else { return line }
            return Line(index: line.index, text: m[2], column: line.column + m[1].count)
        }
        var content = blocks(in: inner, base: 0, level: level)
        guard content.allSatisfy({ $0.block.info.type == .paragraph && !$0.startsMidLine }) else { return [raw(lines, level: level, base: base)] }
        if content.isEmpty { content = [parsed(EditorBlock(.paragraph, level: level), lines, base: base, body: "")] }
        for i in content.indices {
            content[i].block.info.type = .quote
            content[i].base = base
        }
        content[0].start = ranges[lines.first!.index].start
        content[content.count - 1].end = ranges[lines.last!.index].end
        return content
    }

    // MARK: - Tables

    /// Column alignments when `delimiter` makes `header` a table header.
    private func tableColumns(_ header: String, _ delimiter: String) -> [EditorTable.Alignment]? {
        guard header.contains("|"), delimiter.contains("|"), delimiter.contains("-"),
              delimiter.allSatisfy({ "|:- \t".contains($0) }) else { return nil }
        let cells = Self.cells(delimiter)
        guard !cells.isEmpty, cells.count == Self.cells(header).count else { return nil }
        var alignments: [EditorTable.Alignment] = []
        for cell in cells {
            guard MarkdownRegex.match("^:?-+:?$", cell) != nil else { return nil }
            switch (cell.hasPrefix(":"), cell.hasSuffix(":")) {
            case (true, true): alignments.append(.center)
            case (true, false): alignments.append(.left)
            case (false, true): alignments.append(.right)
            default: alignments.append(.none)
            }
        }
        return alignments
    }

    /// Cells of a table row, trimmed, with `\|` read as `|`.
    private static func cells(_ row: String) -> [String] {
        var cells: [String] = []
        var cell = ""
        var escaped = false
        for c in row.trimmingCharacters(in: .whitespaces) {
            if escaped {
                cell += c == "|" ? "|" : "\\" + String(c)
                escaped = false
            } else if c == "\\" {
                escaped = true
            } else if c == "|" {
                cells.append(cell)
                cell = ""
            } else {
                cell.append(c)
            }
        }
        if escaped { cell += "\\" }
        if !cell.isEmpty { cells.append(cell) }
        if cells.first?.isEmpty == true, row.trimmingCharacters(in: .whitespaces).hasPrefix("|") { cells.removeFirst() }
        return cells.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private func table(_ lines: [Line], alignments: [EditorTable.Alignment], base: Int, level: Int) -> Parsed {
        var rows: [[[EditorBlock]]] = []
        for (i, line) in lines.enumerated() where i != 1 {
            let cells = Self.cells(line.text)
            guard cells.count <= alignments.count else { return raw(lines[...], level: level, base: base) }
            var row: [[EditorBlock]] = []
            for cell in cells {
                guard let text = EditorMarkdownInline.parseText(cell, definitions: definitions) else { return raw(lines[...], level: level, base: base) }
                row.append(text.length == 0 ? [] : [EditorBlock(.paragraph, content: Self.singleParagraph(text))])
            }
            rows.append(row + Array(repeating: [], count: alignments.count - row.count))
        }
        var block = EditorBlock(.table, level: level)
        block.table = EditorTable(rows: rows, hasHeaderRow: true, alignments: alignments)
        var result = parsed(block, lines[...], base: base)
        result.tableLines = lines.map(\.text)
        return result
    }

    // MARK: - Raw blocks

    private func mathBlockEnd(_ lines: [Line], from start: Int) -> Int? {
        let text = lines[start].text.trimmingCharacters(in: .whitespaces)
        guard text.hasPrefix("$$") else { return nil }
        if text.count > 3, text.hasSuffix("$$") { return start + 1 }
        guard !text.dropFirst(2).contains("$$") else { return nil }
        return (start + 1..<lines.count).first { lines[$0].text.trimmingCharacters(in: .whitespaces).hasSuffix("$$") }.map { $0 + 1 }
    }

    /// Consecutive link and footnote definitions.
    private func definitionsEnd(_ lines: [Line], from start: Int) -> Int? {
        var i = start
        while i < lines.count {
            let line = lines[i]
            if MarkdownRegex.match(#"^ {0,3}\[\^[^\]\s]+\]:"#, line.text) != nil {
                i += 1
                // The note goes on over plain lines and indented paragraphs.
                while i < lines.count {
                    if lines[i].isBlank {
                        guard let next = (i..<lines.count).first(where: { !lines[$0].isBlank }), Self.indent(lines[next]) >= 2 else { break }
                        i = next
                    } else if Self.indent(lines[i]) < 2, startsBlock(lines[i], interrupting: true) || isDefinition(lines, i) {
                        break
                    }
                    i += 1
                }
            } else if let definition = linkDefinition(line.text, next: i + 1 < lines.count ? lines[i + 1].text : nil) {
                i += definition.lines
            } else {
                break
            }
        }
        return i > start ? i : nil
    }

    private func isDefinition(_ lines: [Line], _ i: Int) -> Bool {
        MarkdownRegex.match(#"^ {0,3}\[\^[^\]\s]+\]:"#, lines[i].text) != nil
            || linkDefinition(lines[i].text, next: i + 1 < lines.count ? lines[i + 1].text : nil) != nil
    }

    private static let htmlBlockTags = "address|article|aside|base|basefont|blockquote|body|caption|center|col|colgroup|dd|details|dialog|dir|div|dl|dt|fieldset|figcaption|figure|footer|form|frame|frameset|h1|h2|h3|h4|h5|h6|head|header|hr|html|iframe|legend|li|link|main|menu|menuitem|nav|noframes|ol|optgroup|option|p|param|search|section|summary|table|tbody|td|tfoot|th|thead|title|tr|track|ul"

    private func htmlBlockEnd(_ lines: [Line], from start: Int, interrupting: Bool) -> Int? {
        let text = lines[start].text.trimmingCharacters(in: .whitespaces)
        guard text.hasPrefix("<") else { return nil }
        func end(_ pattern: String) -> Int {
            ((start..<lines.count).first { MarkdownRegex.match(pattern, lines[$0].text) != nil }.map { $0 + 1 }) ?? lastLine(lines)
        }
        if MarkdownRegex.match(#"(?i)^<(script|pre|style|textarea)(\s|>|$)"#, text) != nil { return end(#"(?i)</(script|pre|style|textarea)>"#) }
        if text.hasPrefix("<!--") { return end("-->") }
        if text.hasPrefix("<?") { return end(#"\?>"#) }
        if text.hasPrefix("<![CDATA[") { return end(#"\]\]>"#) }
        if MarkdownRegex.match("^<![A-Za-z]", text) != nil { return end(">") }
        let blank = (start..<lines.count).first { lines[$0].isBlank } ?? lines.count
        if MarkdownRegex.match("(?i)^</?(\(Self.htmlBlockTags))(\\s|/?>|$)", text) != nil { return blank }
        if !interrupting, MarkdownRegex.match(
            #"^(?:<[A-Za-z][A-Za-z0-9-]*(?:\s+[A-Za-z_:][\w.:-]*(?:\s*=\s*(?:[^\s"'=<>`]+|'[^']*'|"[^"]*"))?)*\s*/?>|</[A-Za-z][A-Za-z0-9-]*\s*>)\s*$"#, text) != nil,
           MarkdownRegex.match(#"(?i)^<br\s*/?>$"#, text) == nil { return blank }
        return nil
    }

    private func lastLine(_ lines: [Line]) -> Int { (lines.lastIndex { !$0.isBlank } ?? lines.count - 1) + 1 }

    // MARK: - Line syntax

    private func isThematicBreak(_ text: String) -> Bool {
        MarkdownRegex.match(#"^ {0,3}([-*_])(?:[ \t]*\1){2,}[ \t]*$"#, text) != nil
    }

    private func fence(_ text: String) -> (mark: String, info: String)? {
        guard text.contains("```") || text.contains("~~~"),
              let m = MarkdownRegex.match(#"^ {0,3}(`{3,}|~{3,})[ \t]*(.*?)[ \t]*$"#, text), m[1].first != "`" || !m[2].contains("`") else { return nil }
        return (m[1], m[2])
    }

    /// Can `line` start a block other than a paragraph? `interrupting`: in the
    /// middle of a paragraph, where fewer can.
    private func startsBlock(_ line: Line, interrupting: Bool) -> Bool {
        guard Self.indent(line) < 4 else { return false }
        let text = line.text
        guard let first = text.first(where: { $0 != " " }), "#>`~<-+*_0123456789$[".contains(first) else { return false }
        if first == ">" || fence(text) != nil || isThematicBreak(text) { return true }
        if MarkdownRegex.match(#"^ {0,3}#{1,6}(?:[ \t]|$)"#, text) != nil { return true }
        if let marker = listMarker(line) { return !interrupting || (!marker.content.isEmpty && (marker.number ?? 1) == 1) }
        if htmlBlockEnd([line], from: 0, interrupting: interrupting) != nil { return true }
        return !interrupting && (text.trimmingCharacters(in: .whitespaces).hasPrefix("$$") || isDefinition([line], 0))
    }

    // MARK: - Columns

    private static func indent(_ line: Line) -> Int {
        columns(String(line.text.prefix { $0 == " " || $0 == "\t" }), from: line.column)
    }

    /// Width of whitespace starting at column `start`, with tab stops every 4.
    static func columns(_ whitespace: String, from start: Int = 0) -> Int {
        var column = start
        for c in whitespace { column += c == "\t" ? 4 - column % 4 : 1 }
        return column - start
    }

    /// `line` without up to `count` columns of indentation.
    private func strip(_ line: Line, _ count: Int) -> Line {
        let (text, removed) = Self.strip(line.text, count, from: line.column)
        return Line(index: line.index, text: text, column: line.column + removed)
    }

    static func strip(_ text: String, _ count: Int, from start: Int = 0) -> (text: String, removed: Int) {
        var column = start
        var rest = Substring(text)
        while column - start < count, let c = rest.first, c == " " || c == "\t" {
            let width = c == "\t" ? 4 - column % 4 : 1
            rest.removeFirst()
            if column - start + width > count {
                // Part of a tab is left over.
                let extra = column - start + width - count
                return (String(repeating: " ", count: extra) + rest, count)
            }
            column += width
        }
        return (String(rest), column - start)
    }
}
