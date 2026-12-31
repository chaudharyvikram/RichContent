import UIKit

/// Markdown → NSAttributedString with real block layout.
///
/// `AttributedString(markdown:)` parses block structure into
/// `presentationIntent`, but UIKit / SwiftUI text ignore it, so headings,
/// lists, quotes, code blocks and tables would otherwise collapse into one
/// line. This walks the runs and turns each block into styled paragraphs.
enum MarkdownRenderer {

    /// - Parameter source: where `markdown` sits in the host's document
    ///   (line numbers, task indexes). `nil`: `markdown` is the document.
    static func render(markdown: String, style: RichContentStyle, source: MarkdownSourceInfo? = nil) -> NSAttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: true,
            interpretedSyntax: .full,
            failurePolicy: .returnPartiallyParsedIfPossible,
            appliesSourcePositionAttributes: true
        )
        let converted = convertInlineHTML(markdown)
        guard let parsed = try? AttributedString(markdown: converted, options: options) else {
            return PlainTextRenderer.render(markdown, style: style)
        }
        let info = source ?? MarkdownSourceInfo(
            lineMap: Array(1...max(1, markdown.components(separatedBy: "\n").count)),
            taskIndexByLine: MarkdownTaskScanner.indexByLine(in: markdown))
        return render(parsed: parsed, style: style, source: info)
    }

    /// Also used for `AttributedString`s that were built from Markdown.
    static func render(parsed: AttributedString, style: RichContentStyle, source: MarkdownSourceInfo? = nil) -> NSAttributedString {
        var paragraphs: [Paragraph] = []
        var tables: [Int: TableBuilder] = [:]

        for run in parsed.runs {
            let intent = run.presentationIntent
            let key = paragraphKey(intent)
            let cell = tableCellID(intent)
            let sourceLine = run.markdownSourcePosition.map { source?.documentLine($0.startLine) ?? $0.startLine }
            let grid = style.showsTableGrids ? tableComponent(intent) : nil

            if let grid {
                if tables[grid.identity] == nil {
                    let builder = TableBuilder(alignments: grid.alignments)
                    tables[grid.identity] = builder
                    var paragraph = Paragraph(intent: intent, key: grid.identity, cellID: nil)
                    paragraph.table = builder
                    paragraph.sourceLine = sourceLine
                    paragraphs.append(paragraph)
                }
                tables[grid.identity]?.append(styledRun(run, in: parsed, style: style),
                                               row: tableRowID(intent), column: tableColumn(intent))
                continue
            }

            if paragraphs.isEmpty || paragraphs[paragraphs.count - 1].key != key {
                var paragraph = Paragraph(intent: intent, key: key, cellID: cell)
                paragraph.sourceLine = sourceLine
                paragraph.taskIndexByLine = source?.taskIndexByLine
                paragraphs.append(paragraph)
            } else if cell != nil, paragraphs[paragraphs.count - 1].cellID != cell {
                paragraphs[paragraphs.count - 1].text.append(NSAttributedString(string: "\t"))
                paragraphs[paragraphs.count - 1].cellID = cell
            }

            paragraphs[paragraphs.count - 1].text.append(styledRun(run, in: parsed, style: style))
        }

        return assemble(paragraphs, style: style)
    }

    /// One run with its inline styles (bold, code, links …).
    private static func styledRun(_ run: AttributedString.Runs.Run, in parsed: AttributedString,
                                  style: RichContentStyle) -> NSAttributedString {
        var text = String(parsed[run.range].characters)
        let inline = run.inlinePresentationIntent ?? []
        if inline.contains(.softBreak) {
            text = style.preservesMarkdownLineBreaks ? "\u{2028}" : " "
        } else if inline.contains(.lineBreak) {
            text = "\u{2028}"
        }

        let block = MarkdownBlockInfo(run.presentationIntent)
        var font = block.headerLevel.map { headerFont(level: $0, style: style) } ?? style.font
        if let uiFont = run[AttributeScopes.UIKitAttributes.FontAttribute.self] { font = uiFont }

        var traits: UIFontDescriptor.SymbolicTraits = []
        if inline.contains(.stronglyEmphasized) || block.isTableHeader { traits.insert(.traitBold) }
        if inline.contains(.emphasized) { traits.insert(.traitItalic) }

        var attrs: [NSAttributedString.Key: Any] = [
            .foregroundColor: run[AttributeScopes.UIKitAttributes.ForegroundColorAttribute.self] ?? style.textColor
        ]
        if inline.contains(.code) || block.isCode {
            font = style.codeFont.withSize(font.pointSize * 0.92)
            attrs[.backgroundColor] = style.codeBackgroundColor
        }
        let hasCustomHeadingFont = block.headerLevel.map { style.headingFonts[$0] != nil } ?? false
        if hasCustomHeadingFont {
            let variant = font.headingVariant(traits)
            attrs[.font] = variant.font
            if variant.slants { attrs[.obliqueness] = UIFont.slant }
        } else {
            attrs[.font] = font.adding(traits)
        }
        if inline.contains(.strikethrough) {
            attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
        }
        if let link = run.link { attrs[.link] = link }
        return NSAttributedString(string: text, attributes: attrs)
    }

    // MARK: - Inline HTML inside Markdown

    /// Apple's parser shows inline HTML as literal text, so common inline tags
    /// are rewritten as Markdown first. Code spans and fenced code are left
    /// alone, and autolinks like `<https://…>` are kept.
    static func convertInlineHTML(_ markdown: String) -> String {
        guard markdown.contains("<") else { return markdown }
        var inFence = false
        return markdown.components(separatedBy: "\n").map { line -> String in
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                inFence.toggle()
                return line
            }
            guard !inFence, line.contains("<") else { return line }
            return line.components(separatedBy: "`").enumerated().map { index, part in
                index % 2 == 0 ? rewriteInlineTags(part) : part
            }.joined(separator: "`")
        }.joined(separator: "\n")
    }

    private static func rewriteInlineTags(_ text: String) -> String {
        var s = text
        for (regex, template) in inlineTagRewrites {
            s = regex.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: template)
        }
        return s
    }

    private static let inlineTagRewrites: [(NSRegularExpression, String)] = [
        (#"<br\s*/?>"#, "\u{2028}"),
        (#"<(b|strong)\b[^>]*>(.*?)</\1\s*>"#, "**$2**"),
        (#"<(i|em)\b[^>]*>(.*?)</\1\s*>"#, "*$2*"),
        (#"<(s|strike|del)\b[^>]*>(.*?)</\1\s*>"#, "~~$2~~"),
        (#"<code\b[^>]*>(.*?)</code\s*>"#, "`$1`"),
        (#"<a\b[^>]*\bhref\s*=\s*["']([^"']+)["'][^>]*>(.*?)</a\s*>"#, "[$2]($1)"),
        (#"</?(span|font|u|small|mark|sup|sub)\b[^>]*>"#, "")
    ].map { (try! NSRegularExpression(pattern: $0.0, options: [.caseInsensitive]), $0.1) }

    // MARK: - Paragraph assembly

    private struct Paragraph {
        var text = NSMutableAttributedString()
        var intent: PresentationIntent?
        var key: Int?
        var cellID: Int?
        var sourceLine: Int?
        var taskIndexByLine: [Int: Int]?
        var table: TableBuilder?

        init(intent: PresentationIntent?, key: Int?, cellID: Int?) {
            self.intent = intent
            self.key = key
            self.cellID = cellID
        }
    }

    private static func assemble(_ paragraphs: [Paragraph], style: RichContentStyle) -> NSAttributedString {
        let result = NSMutableAttributedString()
        var lastListItemID: Int?

        for paragraph in paragraphs {
            let piece = paragraph.text
            let block = MarkdownBlockInfo(paragraph.intent)
            if let builder = paragraph.table {
                piece.setAttributedString(NSAttributedString(attachment: RichTableGridAttachment(table: builder.build(style: style))))
                piece.addAttribute(.font, value: style.font, range: NSRange(location: 0, length: piece.length))
            }

            // Trailing newlines inside a block (code blocks end with one).
            while piece.string.hasSuffix("\n") {
                piece.deleteCharacters(in: NSRange(location: piece.length - 1, length: 1))
            }
            guard piece.length > 0 else { continue }

            // List marker on the first paragraph of each item.
            var taskMarkerWidth: CGFloat?
            if let item = block.listItem, item.id != lastListItemID, style.showsTaskCheckboxes, item.ordinal >= 0,
               let checked = takeTaskMark(piece) {
                let index = paragraph.sourceLine.flatMap { paragraph.taskIndexByLine?[$0] }
                let box = checkbox(index: index, checked: checked, style: style)
                taskMarkerWidth = box.width
                piece.insert(box.marker, at: 0)
                if checked {
                    let rest = NSRange(location: box.marker.length, length: piece.length - box.marker.length)
                    piece.addAttributes([.strikethroughStyle: NSUnderlineStyle.single.rawValue,
                                         .strikethroughColor: style.tableBorderColor], range: rest)
                    piece.enumerateAttribute(.foregroundColor, in: rest) { value, r, _ in
                        if (value as? UIColor) == style.textColor || value == nil {
                            piece.addAttribute(.foregroundColor, value: style.secondaryTextColor, range: r)
                        }
                    }
                }
            } else if let item = block.listItem, item.id != lastListItemID {
                let marker = block.ordered
                    ? "\(item.ordinal).\t"
                    : ["•", "◦", "▪︎"][max(block.listDepth - 1, 0) % 3] + "\t"
                piece.insert(NSAttributedString(string: marker, attributes: [
                    .font: style.font,
                    .foregroundColor: style.secondaryTextColor
                ]), at: 0)
            }
            lastListItemID = block.listItem?.id

            let full = NSRange(location: 0, length: piece.length)
            let p = TextKitHelpers.paragraphStyle(
                style,
                spacing: block.listItem != nil ? style.paragraphSpacing / 2 : style.paragraphSpacing
            )
            if block.headerLevel != nil {
                p.paragraphSpacingBefore = style.paragraphSpacing / 2
            }
            if block.listDepth > 0 {
                let base = CGFloat(block.listDepth - 1) * style.listIndent
                let indent = max(style.listIndent, taskMarkerWidth.map { ceil($0 + style.font.pointSize * 0.6) } ?? 0)
                p.firstLineHeadIndent = base
                p.headIndent = base + indent
                p.tabStops = [NSTextTab(textAlignment: .natural, location: base + indent)]
                p.defaultTabInterval = style.listIndent
            } else if block.isTable && paragraph.table == nil {
                p.tabStops = []
                p.defaultTabInterval = 110
            }
            piece.addAttribute(.paragraphStyle, value: p, range: full)
            if let line = paragraph.sourceLine { piece.addAttribute(.richSourceLine, value: line, range: full) }
            if let level = block.headerLevel { piece.addAttribute(.richHeading, value: level, range: full) }

            TextKitHelpers.applyQuote(piece, range: full, depth: block.quoteDepth, style: style)
            TextKitHelpers.appendParagraph(piece, to: result)
        }
        return result
    }

    // MARK: - Task items

    private static let taskMark = try! NSRegularExpression(pattern: #"^\[\s*([xX]?)\s*\][ \t]+(?=\S)"#)

    /// Removes a leading `[ ]` / `[x]` and returns its checked state.
    static func takeTaskMark(_ piece: NSMutableAttributedString) -> Bool? {
        guard let match = taskMark.firstMatch(in: piece.string, range: NSRange(location: 0, length: piece.length))
        else { return nil }
        let checked = match.range(at: 1).length > 0
        piece.deleteCharacters(in: match.range)
        return checked
    }

    /// Checkbox attachment and tab. Drawn by `QuoteBarLayoutManager`.
    private static func checkbox(index: Int?, checked: Bool, style: RichContentStyle) -> (marker: NSAttributedString, width: CGFloat) {
        let side = RoundCheckbox.side(for: style.font)
        let attachment = NSTextAttachment()
        attachment.image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { _ in }
        attachment.bounds = CGRect(x: 0, y: (style.font.capHeight - side) / 2, width: side, height: side)
        let marker = NSMutableAttributedString(attachment: attachment)
        marker.append(NSAttributedString(string: "\t"))
        marker.addAttributes([.font: style.font, .foregroundColor: style.textColor],
                             range: NSRange(location: 0, length: marker.length))
        marker.addAttribute(.richTaskItem, value: RichTaskItem(index: index, isChecked: checked),
                            range: NSRange(location: 0, length: 1))
        return (marker, side)
    }

    // MARK: - Tables as grids

    final class TableBuilder {
        let alignments: [NSTextAlignment]
        private var rows: [[NSMutableAttributedString]] = []
        private var rowIDs: [Int] = []

        init(alignments: [NSTextAlignment]) { self.alignments = alignments }

        func append(_ text: NSAttributedString, row rowID: Int?, column: Int) {
            let id = rowID ?? -1
            if rowIDs.last != id { rowIDs.append(id); rows.append([]) }
            while rows[rows.count - 1].count <= column { rows[rows.count - 1].append(NSMutableAttributedString()) }
            rows[rows.count - 1][column].append(text)
        }

        func build(style: RichContentStyle) -> RichTable {
            RichTable(alignments: alignments, rows: rows, style: style)
        }
    }

    private static func tableComponent(_ intent: PresentationIntent?) -> (identity: Int, alignments: [NSTextAlignment])? {
        for component in intent?.components ?? [] {
            if case .table(let columns) = component.kind {
                return (component.identity, columns.map { column -> NSTextAlignment in
                    switch column.alignment {
                    case .center: return .center
                    case .right: return .right
                    default: return .left
                    }
                })
            }
        }
        return nil
    }

    private static func tableRowID(_ intent: PresentationIntent?) -> Int? {
        intent?.components.first { component in
            switch component.kind {
            case .tableRow, .tableHeaderRow: return true
            default: return false
            }
        }?.identity
    }

    private static func tableColumn(_ intent: PresentationIntent?) -> Int {
        for component in intent?.components ?? [] {
            if case .tableCell(let column) = component.kind { return column }
        }
        return 0
    }

    private static func headerFont(level: Int, style: RichContentStyle) -> UIFont {
        if let custom = style.headingFonts[level] { return custom }
        let scale: [CGFloat] = [1.45, 1.3, 1.18, 1.08, 1.0, 0.95]
        let factor = scale[max(0, min(scale.count - 1, level - 1))]
        return style.font.withSize(style.font.pointSize * factor).adding(.traitBold)
    }

    /// Paragraph identity: the table row for table content (cells join with
    /// tabs), otherwise the innermost block.
    private static func paragraphKey(_ intent: PresentationIntent?) -> Int? {
        guard let intent else { return nil }
        for component in intent.components {
            switch component.kind {
            case .tableRow, .tableHeaderRow: return component.identity
            default: continue
            }
        }
        return intent.components.first?.identity
    }

    private static func tableCellID(_ intent: PresentationIntent?) -> Int? {
        intent?.components.first { component in
            if case .tableCell = component.kind { return true }
            return false
        }?.identity
    }
}

/// Flattened description of a run's block nesting.
private struct MarkdownBlockInfo {
    var headerLevel: Int?
    var quoteDepth = 0
    var listDepth = 0
    var ordered = false
    var isCode = false
    var isTable = false
    var isTableHeader = false
    var listItem: (id: Int, ordinal: Int)?

    init(_ intent: PresentationIntent?) {
        guard let components = intent?.components else { return }
        var resolvedListKind = false
        // `components` runs from innermost to outermost.
        for component in components {
            switch component.kind {
            case .header(let level):
                headerLevel = level
            case .blockQuote:
                quoteDepth += 1
            case .listItem(let ordinal):
                if listItem == nil { listItem = (component.identity, ordinal) }
            case .orderedList:
                listDepth += 1
                if listItem != nil && !resolvedListKind { ordered = true; resolvedListKind = true }
            case .unorderedList:
                listDepth += 1
                if listItem != nil && !resolvedListKind { resolvedListKind = true }
            case .codeBlock:
                isCode = true
            case .tableHeaderRow:
                isTable = true
                isTableHeader = true
            case .table, .tableRow, .tableCell:
                isTable = true
            default:
                break
            }
        }
    }
}
