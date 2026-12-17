import XCTest
@testable import RichContent

/// 1.2 viewer: task checkboxes, source lines, table grids, Find, scrolling.
@MainActor
final class ViewerDocumentTests: XCTestCase {

    private var style: RichContentStyle {
        var style = RichContentStyle.markdownDocument
        style.font = .systemFont(ofSize: 17)
        return style
    }

    private func render(_ markdown: String, style: RichContentStyle? = nil) -> NSAttributedString {
        RichContentRenderer.attributedString(for: .markdown(markdown), style: style ?? self.style)
    }

    private func tasks(in text: NSAttributedString) -> [(index: Int?, checked: Bool)] {
        var result: [(Int?, Bool)] = []
        text.enumerateAttribute(.richTaskItem, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            if let item = value as? RichTaskItem { result.append((item.index, item.isChecked)) }
        }
        return result
    }

    // MARK: Task indexing (same items a line-based Markdown app counts)

    func testScannerCountsDashTasksInSourceOrder() {
        let markdown = """
        # List
        - [ ] one
        - [x] two
          - [X] nested
        \t- [ ] tab nested
        - plain item
        - [] empty brackets
        - [ x ] spaced
        """
        XCTAssertEqual(MarkdownTaskScanner.tasks(in: markdown), [
            .init(line: 2, isChecked: false), .init(line: 3, isChecked: true),
            .init(line: 4, isChecked: true), .init(line: 5, isChecked: false),
            .init(line: 7, isChecked: false), .init(line: 8, isChecked: true)
        ])
    }

    func testScannerSkipsNumberedStarQuotedFencedAndTableTasks() {
        let markdown = """
        1. [ ] numbered
        * [ ] star
        + [ ] plus
        > - [ ] quoted
        ```
        - [ ] in code
        ```
        | a | b |
        |---|---|
        | - [ ] x | y |
        - [ ] counted
        """
        XCTAssertEqual(MarkdownTaskScanner.tasks(in: markdown).map(\.line), [11])
    }

    func testCheckboxesCarryAppIndexes() {
        let text = render("""
        - [ ] first
        1. [x] numbered
        - [x] second
          - [ ] nested
        > - [ ] quoted

        - [ ] after quote
        """)
        let found = tasks(in: text)
        XCTAssertEqual(found.map(\.index), [0, nil, 1, 2, nil, 3])
        XCTAssertEqual(found.map(\.checked), [false, true, true, false, false, false])
        XCTAssertFalse(text.string.contains("[ ]"))
        XCTAssertFalse(text.string.contains("[x]"))
    }

    func testCheckedItemIsStruckThroughAndMuted() {
        let text = render("- [x] done")
        let location = (text.string as NSString).range(of: "done").location
        XCTAssertNotNil(text.attribute(.strikethroughStyle, at: location, effectiveRange: nil))
        XCTAssertEqual(text.attribute(.foregroundColor, at: location, effectiveRange: nil) as? UIColor, style.secondaryTextColor)
    }

    func testCheckboxesAreOffByDefault() {
        let text = render("- [ ] todo", style: .standard)
        XCTAssertTrue(tasks(in: text).isEmpty)
        XCTAssertTrue(text.string.contains("[ ] todo"))
    }

    func testTaskIndexesSurviveImageSplit() {
        let markdown = "- [ ] a\n\n![x](https://x.com/i.png)\n\n- [ ] b"
        let blocks = RichContentRenderer.render(.markdown(markdown), style: style)
        let indexes = blocks.compactMap { block -> [Int?]? in
            if case .text(let text) = block { return tasks(in: text).map(\.index) }
            return nil
        }
        XCTAssertEqual(indexes, [[0], [1]])
    }

    // MARK: Toggling

    func testToggleCallsHostWithIndexAndNewValue() {
        let view = RichContentTextView(style: style)
        view.setContent(.markdown("- [ ] a\n- [x] b"))
        let location = view.viewerIndex.taskLocations[1]
        XCTAssertFalse(view.toggleTask(at: location), "no callback: not interactive")

        var calls: [(Int, Bool)] = []
        view.onToggleTask = { calls.append(($0, $1)) }
        XCTAssertTrue(view.toggleTask(at: location))
        XCTAssertEqual(calls.map(\.0), [1])
        XCTAssertEqual(calls.map(\.1), [false])
    }

    func testCheckboxTargetIsAtLeast44Points() {
        let view = RichContentTextView(style: style)
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 400)
        view.setContent(.markdown("- [ ] a"))
        view.layoutIfNeeded()
        let rect = view.glyphRect(NSRange(location: view.viewerIndex.taskLocations[0], length: 1))
        XCTAssertLessThan(rect.width, 44)
        XCTAssertNotNil(view.taskItem(at: CGPoint(x: rect.midX + 21, y: rect.midY + 21)))
        XCTAssertNil(view.taskItem(at: CGPoint(x: rect.midX + 30, y: rect.midY + 30)))
    }

    func testVoiceOverReadsCheckboxes() {
        let view = RichContentTextView(style: style)
        view.setContent(.markdown("Intro\n\n- [x] Buy milk"))
        view.onToggleTask = { _, _ in }
        XCTAssertFalse(view.isAccessibilityElement)
        let elements = view.accessibilityElements as? [UIAccessibilityElement] ?? []
        let task = elements.first { $0.accessibilityLabel == "Buy milk" }
        XCTAssertEqual(task?.accessibilityValue, "Checkbox, checked")
        XCTAssertTrue(task?.accessibilityTraits.contains(.button) ?? false)
        XCTAssertEqual(elements.first?.accessibilityLabel, "Intro")
    }

    func testPlainTextKeepsTextViewAccessibility() {
        let view = RichContentTextView(style: style)
        view.setContent(.markdown("Just text"))
        XCTAssertFalse(view.usesViewerAccessibility)
    }

    // MARK: Source lines

    func testBlocksCarryTheirSourceLines() {
        let view = RichContentTextView(style: style)
        view.setContent(.markdown("""
        # Title

        Para one
        still para

        - a
        - b

        ```
        code
        ```

        > quote
        """))
        XCTAssertEqual(view.sourceLines, [1, 3, 6, 7, 9, 13])
        XCTAssertEqual(view.viewerIndex.anchor(forLine: 4)?.line, 3, "a line inside a block maps to the block")
        XCTAssertEqual(view.viewerIndex.anchor(forLine: 10)?.line, 9)
        XCTAssertEqual(view.viewerIndex.anchor(forLine: 99)?.line, 13)
    }

    func testSourceLinesAfterAnImageCountFromTheDocument() {
        let blocks = RichContentRenderer.render(.markdown("# A\n\n![x](https://x.com/i.png)\n\nAfter"), style: style)
        guard case .text(let last) = blocks.last else { return XCTFail("expected text last") }
        XCTAssertEqual(last.attribute(.richSourceLine, at: 0, effectiveRange: nil) as? Int, 5)
    }

    func testScrollToSourceLineAndReadTopLine() {
        let view = RichContentTextView(style: style)
        view.isScrollEnabled = true
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 200)
        let markdown = (1...40).map { "Paragraph \($0)" }.joined(separator: "\n\n")
        view.setContent(.markdown(markdown))
        view.layoutIfNeeded()
        XCTAssertEqual(view.topVisibleSourceLine, 1)

        view.scrollToSourceLine(21, animated: false)
        XCTAssertGreaterThan(view.contentOffset.y, 0)
        XCTAssertEqual(view.topVisibleSourceLine, 21)
        view.scrollToSourceLine(22, animated: false) // blank line → block above
        XCTAssertEqual(view.topVisibleSourceLine, 21)
    }

    func testNewContentKeepsPositionOrFollowsEnd() {
        let view = RichContentTextView(style: style)
        view.isScrollEnabled = true
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 200)
        let markdown = (1...40).map { "Paragraph \($0)" }.joined(separator: "\n\n")
        view.setContent(.markdown(markdown))
        view.layoutIfNeeded()

        view.scrollToSourceLine(21, animated: false)
        let offset = view.contentOffset.y
        view.keepsEndVisible = true
        view.setContent(.markdown(markdown + "\n\nMore"))
        XCTAssertEqual(view.contentOffset.y, offset, accuracy: 0.5, "not near the end: position kept")

        RichContentTextView.scrollToEnd(view)
        view.setContent(.markdown(markdown + "\n\nMore\n\nAnd more\n\nAnd even more"))
        XCTAssertTrue(RichContentTextView.isNearEnd(view))
        XCTAssertGreaterThan(view.contentOffset.y, offset)
    }

    // MARK: Tables

    private func table(in text: NSAttributedString) -> RichTable? {
        var found: RichTable?
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            if let attachment = value as? RichTableGridAttachment { found = attachment.table }
        }
        return found
    }

    func testTableAlignmentParsing() {
        let grid = table(in: render("""
        | Left | Center | Right | Plain |
        |:-----|:------:|------:|-------|
        | 1 | 2 | 3 | 4 |
        """))
        XCTAssertEqual(grid?.alignments, [.left, .center, .right, .left])
        XCTAssertEqual(grid?.rows.count, 2)
        XCTAssertEqual(grid?.cell(1, 2).string, "3")
        let headerFont = grid?.displayText(0, 0).attribute(.font, at: 0, effectiveRange: nil) as? UIFont
        XCTAssertTrue(headerFont?.fontDescriptor.symbolicTraits.contains(.traitBold) ?? false)
    }

    func testTableKeepsInlineStylesAndSourceLine() {
        let text = render("Intro\n\n| A | B |\n|---|---|\n| **bold** | [link](https://x.com) |")
        let grid = table(in: text)
        XCTAssertEqual(grid?.cell(1, 0).string, "bold")
        XCTAssertNotNil(grid?.cell(1, 1).attribute(.link, at: 0, effectiveRange: nil))
        let location = (text.string as NSString).range(of: "\u{FFFC}").location
        XCTAssertEqual(text.attribute(.richSourceLine, at: location, effectiveRange: nil) as? Int, 3)
    }

    func testWideTableScrollsInsteadOfWideningThePage() {
        let header = (1...12).map { "Column \($0)" }.joined(separator: " | ")
        let separator = (1...12).map { _ in "---" }.joined(separator: "|")
        let grid = table(in: render("| \(header) |\n|\(separator)|\n| \((1...12).map(String.init).joined(separator: " | ")) |"))
        let layout = grid?.layout(width: 300)
        XCTAssertGreaterThan(layout?.size.width ?? 0, 300)

        let view = RichContentTextView(style: style)
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 600)
        view.setContent(.markdown("| \(header) |\n|\(separator)|\n| a | b |"))
        view.layoutIfNeeded()
        let tableView = view.tableViews.values.first
        XCTAssertNotNil(tableView)
        XCTAssertLessThanOrEqual(tableView?.frame.maxX ?? .infinity, 320)
        XCTAssertGreaterThan(tableView?.frame.height ?? 0, 0)
    }

    func testNarrowTableFillsTheWidth() {
        let grid = table(in: render("| a | b |\n|---|---|\n| 1 | 2 |"))
        XCTAssertEqual(grid?.layout(width: 300).size.width ?? 0, 300, accuracy: 1)
    }

    func testTablesStayTextByDefault() {
        let text = render("| a | b |\n|---|---|\n| 1 | 2 |", style: .standard)
        XCTAssertNil(table(in: text))
        XCTAssertTrue(text.string.contains("a\tb"))
    }

    // MARK: Find

    func testFindSearchesTextAndTableCellsInOrder() {
        let view = RichContentTextView(style: style)
        view.setContent(.markdown("Apple first\n\n| Fruit |\n|---|\n| apple pie |\n\nLast apple"))
        let results = RichFindSearcher.search("apple", options: [.caseInsensitive], in: [view])
        XCTAssertEqual(results.count, 3)
        XCTAssertNil(results[0].tableLocation)
        XCTAssertNotNil(results[1].tableLocation)
        XCTAssertEqual(results[1].row, 1)
        XCTAssertNil(results[2].tableLocation)
    }

    func testFindIsOptIn() {
        let view = RichContentTextView(style: style)
        XCTAssertNil(view.richFindInteraction)
        view.isFindEnabled = true
        XCTAssertNotNil(view.richFindInteraction)
        XCTAssertTrue(view.interactions.contains { $0 === view.richFindInteraction })
        view.isFindEnabled = false
        XCTAssertNil(view.richFindInteraction)
    }

    func testFindDecoratesTextAndCells() {
        let view = RichContentTextView(style: style)
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 600)
        view.setContent(.markdown("Apple\n\n| Fruit |\n|---|\n| apple |"))
        view.layoutIfNeeded()
        let searcher = view.findSearcher
        let results = RichFindSearcher.search("apple", options: [.caseInsensitive], in: [view])
        results.forEach { searcher.decorate(foundTextRange: $0, document: nil, usingStyle: .found) }
        let cell = view.tableViews.values.first?.label(row: 1, column: 0)?.attributedText
        XCTAssertNotNil(cell?.attribute(.backgroundColor, at: 0, effectiveRange: nil))
        searcher.clearAllDecoratedFoundText()
        XCTAssertNil(view.tableViews.values.first?.label(row: 1, column: 0)?.attributedText?
            .attribute(.backgroundColor, at: 0, effectiveRange: nil))
    }
}
