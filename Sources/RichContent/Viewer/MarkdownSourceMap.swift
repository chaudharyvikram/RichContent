import UIKit

extension NSAttributedString.Key {
    /// Int, 1-based line in the Markdown source where the block of this
    /// paragraph starts. Set on rendered Markdown only.
    public static let richSourceLine = NSAttributedString.Key("RichContent.sourceLine")
    /// `RichTaskItem` on the checkbox character of a task list item.
    static let richTaskItem = NSAttributedString.Key("RichContent.taskItem")
}

/// A checkbox in rendered Markdown.
final class RichTaskItem: NSObject {
    /// 0-based index among the document's task items, or `nil` when the item
    /// is not one a line-based Markdown editor counts (see `MarkdownTaskScanner`).
    let index: Int?
    var isChecked: Bool

    init(index: Int?, isChecked: Bool) {
        self.index = index
        self.isChecked = isChecked
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? RichTaskItem else { return false }
        return other.index == index && other.isChecked == isChecked
    }

    override var hash: Int { (index ?? -1) &* 2 &+ (isChecked ? 1 : 0) }
}

/// Finds task list items (`- [ ]`, `- [x]`) line by line, with the same
/// rules apps use to write a toggle back into the Markdown: a `-` bullet at
/// any indent, outside fenced code, quotes, headings, pipe tables and raw
/// HTML lines. Numbered, `*` / `+` and quoted tasks are not counted, so
/// "task 3" here is the third line such an app would change.
enum MarkdownTaskScanner {

    struct Task: Equatable {
        /// 1-based source line.
        let line: Int
        let isChecked: Bool
    }

    static func tasks(in markdown: String) -> [Task] {
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var tasks: [Task] = []
        var inFence = false
        var i = 0
        while i < lines.count {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") { inFence.toggle(); i += 1; continue }
            if inFence || trimmed.isEmpty || isRawHTML(trimmed)
                || trimmed == "---" || trimmed == "***"
                || isHeading(trimmed) || trimmed.hasPrefix(">") {
                i += 1
                continue
            }
            if let next = pipeTableEnd(lines, start: i) { i = next; continue }
            if let checked = taskMark(trimmed) {
                tasks.append(Task(line: i + 1, isChecked: checked))
            }
            i += 1
        }
        return tasks
    }

    /// Source line → task index.
    static func indexByLine(in markdown: String) -> [Int: Int] {
        var map: [Int: Int] = [:]
        for (index, task) in tasks(in: markdown).enumerated() { map[task.line] = index }
        return map
    }

    private static let taskLine = try! NSRegularExpression(pattern: #"^-\s+\[\s*([xX]?)\s*\]\s+(.+)$"#)

    /// Checked state when `trimmed` is a `- [ ]` / `- [x]` line.
    static func taskMark(_ trimmed: String) -> Bool? {
        guard trimmed.hasPrefix("-"),
              let match = taskLine.firstMatch(in: trimmed, range: NSRange(location: 0, length: (trimmed as NSString).length))
        else { return nil }
        return match.range(at: 1).length > 0
    }

    private static func isRawHTML(_ text: String) -> Bool {
        text.range(of: #"^<\/?[A-Za-z][^>]*>"#, options: .regularExpression) != nil
    }

    private static func isHeading(_ text: String) -> Bool {
        let hashes = text.prefix { $0 == "#" }.count
        return (1...6).contains(hashes) && !text.dropFirst(hashes).trimmingCharacters(in: .whitespaces).isEmpty
    }

    // MARK: Pipe tables

    /// Index after a pipe table starting at `start`, if one does.
    private static func pipeTableEnd(_ lines: [String], start: Int) -> Int? {
        guard start + 1 < lines.count else { return nil }
        let header = lines[start].trimmingCharacters(in: .whitespaces)
        let separator = lines[start + 1].trimmingCharacters(in: .whitespaces)
        guard header.contains("|"), !cells(header).isEmpty, !isAlignmentRow(header),
              isAlignmentRow(separator) else { return nil }
        var next = start + 2
        while next < lines.count {
            let row = lines[next].trimmingCharacters(in: .whitespaces)
            guard !row.isEmpty, row.contains("|"), !cells(row).isEmpty, !isAlignmentRow(row) else { break }
            next += 1
        }
        return next
    }

    private static func cells(_ row: String) -> [String] {
        var s = row.trimmingCharacters(in: .whitespaces)
        if s.first == "|" { s = String(s.dropFirst()).trimmingCharacters(in: .whitespaces) }
        if s.last == "|" { s = String(s.dropLast()).trimmingCharacters(in: .whitespaces) }
        guard !s.isEmpty else { return [] }
        return s.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func isAlignmentRow(_ row: String) -> Bool {
        let parts = cells(row)
        return !parts.isEmpty && parts.allSatisfy {
            $0.range(of: #"^:?-{3,}:?$"#, options: .regularExpression) != nil
        }
    }
}

/// Where a rendered Markdown part sits in the document the host passed in.
struct MarkdownSourceInfo {
    /// Part line (index 0 = line 1) → 1-based document line.
    var lineMap: [Int]
    /// Document line → task index.
    var taskIndexByLine: [Int: Int]

    func documentLine(_ partLine: Int) -> Int {
        guard partLine >= 1, partLine <= lineMap.count else { return partLine }
        return lineMap[partLine - 1]
    }

    /// Info for each Markdown part of `parts`, mapped back into `document`.
    /// Parts are the document's pieces in order (images and HTML blocks taken
    /// out, common indent removed), so each part line is found in order.
    static func infos(document: String, parts: [RichContent]) -> [Int: MarkdownSourceInfo] {
        let documentLines = document.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
        let tasks = MarkdownTaskScanner.indexByLine(in: document)
        var result: [Int: MarkdownSourceInfo] = [:]
        var cursor = 0
        for (index, part) in parts.enumerated() {
            guard case .markdown(let text) = part else { continue }
            var map: [Int] = []
            for line in text.components(separatedBy: "\n") {
                let needle = line.trimmingCharacters(in: .whitespaces)
                if !needle.isEmpty {
                    var probe = cursor
                    while probe < documentLines.count, !documentLines[probe].contains(needle) { probe += 1 }
                    if probe < documentLines.count { cursor = probe }
                }
                map.append(min(cursor, max(documentLines.count - 1, 0)) + 1)
                if !needle.isEmpty, cursor < documentLines.count { cursor += 1 }
            }
            // A blank line maps to the line after the previous one.
            result[index] = MarkdownSourceInfo(lineMap: map, taskIndexByLine: tasks)
        }
        return result
    }

    /// The Markdown document behind `content`, when it is one.
    static func document(of content: RichContent) -> String? {
        switch content {
        case .markdown(let string): return string
        case .auto(let string):
            let unescaped = JSONEscapedHTML.unescapeIfNeeded(string)
            return RichContentDetector.detect(unescaped) == .html ? nil : unescaped
        default: return nil
        }
    }
}
