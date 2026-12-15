import XCTest
@testable import RichContent

/// Markdown in the editor: what isn't edited stays byte for byte the same.
@MainActor
final class LosslessMarkdownTests: XCTestCase {

    private var editor: RichEditorController!
    private var textView: RichEditorTextView!

    override func setUp() async throws {
        editor = RichEditorController()
        textView = RichEditorTextView()
        textView.frame = CGRect(x: 0, y: 0, width: 375, height: 700)
        editor.attach(to: textView)
    }

    // MARK: Helpers

    /// Compares UTF-8: Swift's `==` treats composed and decomposed text as equal.
    private func assertSame(_ a: String, _ b: String, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a, b, message, file: file, line: line)
        XCTAssertEqual(Array(a.utf8), Array(b.utf8), "bytes differ. " + message, file: file, line: line)
    }

    private func load(_ markdown: String) { editor.load(.markdown(markdown)) }

    private func range(_ text: String) -> NSRange {
        let r = (textView.textStorage.string as NSString).range(of: text)
        XCTAssertNotEqual(r.location, NSNotFound, "\(text) isn't in the editor")
        return r
    }
    private func caret(before text: String) { textView.selectedRange = NSRange(location: range(text).location, length: 0) }
    private func caret(after text: String) { textView.selectedRange = NSRange(location: NSMaxRange(range(text)), length: 0) }

    /// Types like the keyboard.
    private func type(_ string: String) {
        for character in string {
            let text = String(character), r = textView.selectedRange
            guard editor.textView(textView, shouldChangeTextIn: r, replacementText: text) else { continue }
            textView.textStorage.replaceCharacters(in: r, with: NSAttributedString(string: text, attributes: textView.typingAttributes))
            textView.selectedRange = NSRange(location: r.location + (text as NSString).length, length: 0)
            editor.textViewDidChange(textView)
        }
    }

    /// Loads `source`, types "!" after `text`, and expects only that to change.
    private func assertTyping(after text: String, in source: String, gives expected: String, file: StaticString = #filePath, line: UInt = #line) {
        load(source)
        caret(after: text)
        type("!")
        assertSame(editor.markdown, expected, source, file: file, line: line)
    }

    // MARK: No edits

    static let samples: [(name: String, source: String)] = [
        ("front matter", "---\nstatus: draft\nowner: Maya\n---\n\n# Title\n\nText\n"),
        ("tasks", "- [ ] one\n- [x] two\n  - [ ] child\n"),
        ("star bullets", "* a\n* b\n"),
        ("setext heading", "Title\n=====\n\nBody\n"),
        ("h4-h6", "#### Four\n\n###### Six\n"),
        ("code fence", "```swift\nfunc a() {\n    b()\n}\n```\n"),
        ("table", "| A | B |\n|:--|--:|\n| 1 | 2 |\n"),
        ("underscore emphasis", "_it_ and __bold__\n"),
        ("html comment", "before\n\n<!-- note -->\n\nafter\n"),
        ("footnote", "Text[^1]\n\n[^1]: Note\n"),
        ("reference link", "[a][r]\n\n[r]: https://example.com\n"),
        ("soft wrap", "line one\nline two\n"),
        ("hard break", "line one  \nline two\n"),
        ("blockquote", "> a\n> b\n"),
        ("numbered from 3", "3. c\n4. d\n"),
        ("blank lines", "a\n\n\n\nb\n"),
        ("symbols", "snake_case_name and 2 * 3 * 4\n")
    ]

    static let moreSamples: [String] = [
        "", "\n", "\n\n  \n", "a", "\n\na", "\u{FEFF}# BOM\n", "a\n\n\n", "a  ", "a\\\nb", "# \n", "#\n\n##  Two  ##\n",
        "- a\n- ", "- a\n-", "-\n", "- [ ] \n- [x]\n", "- [ ] a\n\n- [ ] b\n", "1) a\n2) b\n", "1. a\n1. b\n1. c\n", "0. a\n",
        "-   wide\n    more\n\n    para\n", "- a\n\n  ```js\n  x\n\n  y\n  ```\n- b\n", "\t- tab\n", "- a\n\t- tab child\n\t\t- deeper\n",
        "- - a\n  - b\n", "- # heading\n- b\n", "- lazy\ncontinued\n- b\n", "+ a\n\n\n+ b\n",
        "> a\n>\n> b\n", ">\n> a\n>\n", "> - list\n> - quote\n", "> > nested\n", "> a\nlazy\n", "> # h\n> text\n", "> [!NOTE]\n> Callout\n",
        "~~~\ntilde\n~~~\n", "```\nunclosed\n\n", "```\n\n\ntrailing blank\n\n\n```\n", "    indented\n\n    code\n\ntext\n", "```go\n\tx\n```\n",
        "````md\n```\nx\n```\n````\n", "***\n\n- - -\n\n___\n", "Title\n---\nBody\n", "Two\nlines\n===\n", "a\n# b\nc\n",
        "<div>\n<b>x</b>\n\n</div>\n", "<details>\n<summary>S</summary>\n\nBody\n\n</details>\n", "a <span style=\"x\">b</span> <sub>c</sub> <br> d\n",
        "<!-- multi\n\nline -->\ntext\n", "<u>under</u> and <kbd>K</kbd>\n", "<img src=\"a.png\">\n",
        "| a |\n|---|\n", "a | b\n--- | ---\n1 | 2\n\n", "| a | b |\n|---|---|\n| 1 |\n", "| a | b |\n|---|---|\n| 1 | 2 | 3 |\n", "| `x\\|y` | ![i](u) |\n|---|---|\n",
        "![alt](a.png \"title\")\n", "text ![alt](a.png) more\n", "Caption\n![alt](a.png)\nafter  \n![b](b.png)\n", "- item ![x](y.png) tail\n- ![z](w.png)\n",
        "[![badge](b.svg)](https://x.com) [![c](d.svg)](https://y.com)\n", "# ![logo](l.png) Title\n", "![ref][r]\n\n[r]: a.png\n",
        "[r]:\n  https://x.com\n  \"T\"\n\n[a]: <b c>\n[^n]: x\n\n    more\n\nend\n", "[[wiki link]] #tag ==mark== %%c%%\n", "^[inline note] and ^[q](inflect: true)\n",
        "$$\na_b \\\\\n\nc*d*\n$$\n", "Inline $a_b$ and $c_d$\n", "\\*not italic\\* &amp; &copy; https://a.com/b_c <https://d.com>\n",
        "+++\ntitle = \"x\"\n+++\n\ntext\n", "---\n---\n", "---\n\nnot front matter\n\n---\n", "---\n- a\n---\n",
        "old\rmac\r\rlines\r", "mixed\r\nline\nendings\r\n\r\nb\n", "nel\u{85}ls\u{2028}ps\u{2029}ff\u{0C}x\n", "e\u{301} \u{E9} 👩‍👩‍👧 \u{202E}rtl\n",
        "a\n1. one\n", "a\n- b\n", "a\n2. not a list\n", "Term\n: Definition\n", "a\n\n   b\n", "1. a\n   1. b\n      1. c\n\n         para\n", "- a\n\n\n      code\n"
    ]

    /// Every kind of block, with the spacing people really write.
    static let mixedDocument = """
    ---
    title: "Plan: v2"
    tags: [a, b]
    ---

    # Plan

    Intro with _emphasis_, __strong__, `code` and a [link](https://example.com "Title").
    Wrapped line with snake_case_name.


    Section
    -------

    * first
    * second with **bold**
        * nested four spaces

          child paragraph
    * [ ] open task
    * [X] done task

    5. five
    6. six

       ```sh
       echo "hi"
       ```
    7. seven

    | Left | Right |  Mid |
    |:-----|------:|:----:|
    | 1    |     2 |  3   |
    | `a`  | x_y_z |      |

    #### Deep heading ####
    Directly below.

    > quoted _text_
    > second line
    >
    > second paragraph

    <!-- keep me -->

    ![Photo](photo.png)

    Text[^1] and [ref][Site].

    ***

    [^1]: A note
    [site]: https://example.com/site

    <div align="center">
      <b>html</b>
    </div>

    Last  line  

    """

    private func assertRoundTrips(_ source: String, _ name: String = "", file: StaticString = #filePath, line: UInt = #line) {
        assertSame(RichEditorSerializer.markdown(blocks: EditorImporter.markdownBlocks(source)), source.allSatisfy(\.isWhitespace) ? "" : source,
                   "blocks: " + name, file: file, line: line)
        load(source)
        assertSame(editor.markdown, source, "attached editor: " + name, file: file, line: line)
        assertSame(RichEditorController(content: .markdown(source)).markdown, source, "detached editor: " + name, file: file, line: line)
    }

    func testSamplesRoundTrip() {
        for (name, source) in Self.samples { assertRoundTrips(source, name) }
    }

    func testMoreSyntaxRoundTrips() {
        for source in Self.moreSamples { assertRoundTrips(source, source.debugDescription) }
    }

    func testMixedDocumentRoundTrips() {
        assertRoundTrips(Self.mixedDocument)
        assertRoundTrips(Array(repeating: Self.mixedDocument, count: 5).joined(separator: "\n"))
    }

    func testCRLFRoundTrips() {
        for source in Self.samples.map(\.source) + Self.moreSamples + [Self.mixedDocument] where !source.contains("\r") {
            assertRoundTrips(source.replacingOccurrences(of: "\n", with: "\r\n"))
        }
    }

    func testLineSeparatorsAroundImages() {
        let source = "a\u{2028}![i](u)\u{2028} b\n"
        assertRoundTrips(source)
        XCTAssertFalse(EditorImporter.markdownBlocks(source).contains(where: \.info.isRawMarkdown))
    }

    func testEveryLoadReportsTheExactText() {
        var seen: [String] = []
        editor.onChange = { seen.append($0.markdown) }
        load("* a\n* ")
        XCTAssertEqual(Set(seen), ["* a\n* "])
    }

    func testDetachAndStyleChangeKeepTheText() {
        load(Self.mixedDocument)
        var style = RichContentStyle.standard
        style.font = .systemFont(ofSize: 21)
        editor.updateStyle(style)
        assertSame(editor.markdown, Self.mixedDocument)
        editor.detach(textView)
        assertSame(editor.markdown, Self.mixedDocument)
        let copy = RichEditorController()
        copy.setDocument(editor.attributedText)
        assertSame(copy.markdown, Self.mixedDocument)
    }

    // MARK: One block edited

    func testTypingChangesOnlyThatBlock() {
        let cases: [(after: String, old: String, new: String)] = [
            ("title: \"Plan: v2\"", "title: \"Plan: v2\"", "title: \"Plan: v2\"!"),
            ("Plan\n", "", ""),
            ("snake_case_name.", "snake_case_name.", "snake_case_name.!"),
            ("Section", "Section\n-------", "## Section!"),
            ("first", "* first", "* first!"),
            ("second with bold", "second with **bold**", "second with **bold!**"),
            ("nested four spaces", "    * nested four spaces", "    * nested four spaces!"),
            ("child paragraph", "child paragraph", "child paragraph!"),
            ("open task", "* [ ] open task", "* [ ] open task!"),
            ("done task", "* [X] done task", "* [x] done task!"),
            ("six", "6. six", "6. six!"),
            ("echo \"hi\"", "echo \"hi\"", "echo \"hi\"!"),
            ("Deep heading", "#### Deep heading ####", "#### Deep heading!"),
            ("Directly below.", "Directly below.", "Directly below.!"),
            ("second line", "> second line\n", "> second line!\n"),
            ("second paragraph", "> second paragraph", "> second paragraph!"),
            ("<!-- keep me -->", "<!-- keep me -->", "<!-- keep me -->!"),
            ("Text[^1] and ref.", "Text[^1] and [ref][Site].", "Text[^1] and [ref][Site].!"),
            ("[^1]: A note", "[^1]: A note", "[^1]: A note!"),
            ("Last  line", "Last  line  ", "Last  line!")
        ]
        for newline in ["\n", "\r\n"] {
            let source = Self.mixedDocument.replacingOccurrences(of: "\n", with: newline)
            for (after, old, new) in cases where !old.isEmpty {
                let old = old.replacingOccurrences(of: "\n", with: newline), new = new.replacingOccurrences(of: "\n", with: newline)
                XCTAssertEqual(source.components(separatedBy: old).count, 2, old)
                assertTyping(after: after, in: source, gives: source.replacingOccurrences(of: old, with: new))
            }
        }
    }

    /// Edits each block of each sample: everything around it stays.
    func testEditingAnyBlockKeepsEverythingElse() {
        for source in Self.samples.map(\.source) + Self.moreSamples + [Self.mixedDocument] {
            let blocks = EditorImporter.markdownBlocks(source)
            for i in blocks.indices where !blocks[i].info.type.isAttachment { assertOnlyChanges(i, in: blocks, source) }
        }
    }

    /// Adds text to block `i`: all source before and after it must stay.
    private func assertOnlyChanges(_ i: Int, in blocks: [EditorBlock], _ source: String) {
        var edited = blocks
        let text = NSMutableAttributedString(attributedString: blocks[i].content)
        text.append(NSAttributedString(string: "Zq"))
        edited[i].content = text
        let out = RichEditorSerializer.markdown(blocks: edited)
        let origin = blocks[i].info.source!
        let before = origin.document.prefix + blocks[..<i].map { $0.info.source!.slice + ($0.info.source!.after ?? "") }.joined()
        let after = blocks[(i + 1)...].map { ($0.info.source!.before ?? "") + $0.info.source!.slice }.joined() + origin.document.tail
        XCTAssertTrue(out.utf8.starts(with: before.utf8), "\(source.debugDescription) block \(i): \(out.debugDescription)")
        XCTAssertTrue(out.utf8.reversed().starts(with: after.utf8.reversed()), "\(source.debugDescription) block \(i): \(out.debugDescription)")
        XCTAssertTrue(out.contains("Zq"), out)
    }

    /// An edited block says the same as before when it is read again.
    func testEditedBlocksKeepTheirMeaning() {
        for source in Self.samples.map(\.source) + Self.moreSamples + [Self.mixedDocument] {
            let blocks = EditorImporter.markdownBlocks(source)
            for i in blocks.indices where !blocks[i].info.type.isAttachment && !blocks[i].info.isRawMarkdown && blocks[i].content.length > 0 {
                var edited = blocks
                let text = NSMutableAttributedString(attributedString: blocks[i].content)
                text.append(NSAttributedString(string: " Zq"))
                edited[i].content = text
                let again = EditorImporter.markdownBlocks(RichEditorSerializer.markdown(blocks: edited))
                func describe(_ blocks: [EditorBlock]) -> [String] {
                    EditorFormatTests.describe(blocks).map { $0.replacingOccurrences(of: " *⏎ *", with: "⏎", options: .regularExpression) }
                }
                XCTAssertEqual(describe(again), describe(edited), source.debugDescription)
                guard again.count == edited.count else { continue }
                XCTAssertEqual(again[i].info.headingLevel, edited[i].info.headingLevel)
                XCTAssertTrue(MarkdownContent.means(edited[i].content, again[i].content), "\(source.debugDescription) block \(i)")
            }
        }
    }

    func testEditedBlockKeepsItsStyle() {
        assertTyping(after: "Six", in: "#### Four\n\n###### Six\n", gives: "#### Four\n\n###### Six!\n")
        assertTyping(after: "Four", in: "##### Four\n", gives: "##### Four!\n")
        assertTyping(after: "line one", in: "line one\nline two\n", gives: "line one!\nline two\n")
        assertTyping(after: "line one", in: "line one  \nline two\n", gives: "line one!  \nline two\n")
        assertTyping(after: "c", in: "3. c\n4. d\n", gives: "3. c!\n4. d\n")
        assertTyping(after: "d", in: "3. c\n4. d\n", gives: "3. c\n4. d!\n")
        assertTyping(after: " * 4", in: "snake_case_name and 2 * 3 * 4\n", gives: "snake_case_name and 2 * 3 * 4!\n")
        assertTyping(after: "bold", in: "_it_ and __bold__ x\n", gives: "_it_ and __bold!__ x\n")
        assertTyping(after: "[^1]", in: "Text[^1]\n\n[^1]: Note\n", gives: "Text[^1]!\n\n[^1]: Note\n")
        assertTyping(after: " b", in: "[a][r] b\n\n[r]: https://example.com\n", gives: "[a][r] b!\n\n[r]: https://example.com\n")
        assertTyping(after: "unden", in: "<u>un</u>den H<sub>2</sub>O\n", gives: "<u>un</u>den! H<sub>2</sub>O\n")
        assertTyping(after: "[[wiki]]", in: "[[wiki]] https://a.com/b_c\n", gives: "[[wiki]]! https://a.com/b_c\n")
        assertTyping(after: "tilde", in: "~~~ py\ntilde\n~~~\n", gives: "~~~ py\ntilde!\n~~~\n")
        assertTyping(after: "Caption", in: "Caption\n![a](b.png) more\n", gives: "Caption!\n![a](b.png) more\n")
        assertTyping(after: "more", in: "Caption\n![a](b.png) more\n", gives: "Caption\n![a](b.png) more!\n")
    }

    func testTypedSyntaxIsEscapedOnlyWhenNeeded() {
        func written(_ text: String) -> String { RichEditorSerializer.markdown(blocks: [EditorBlock(.paragraph, text: text)]) }
        for text in ["a_b_c 2 * 3", "[note] (x)", "a < b > c", "x[0] = y", "AT&T & co", "C:\\dir", "#tag", "5 * 4", "~ 10", "https://a.com/x_y_z", "1.5 m"] {
            assertSame(written(text), text)
        }
        XCTAssertEqual(written("*a* b_c"), "\\*a\\* b_c")
        XCTAssertEqual(written("- a"), "\\- a")
        XCTAssertEqual(written("1. a"), "1\\. a")
        XCTAssertEqual(written("# a"), "\\# a")
        XCTAssertEqual(written("[a](b)"), "\\[a](b)")
        XCTAssertEqual(written("&amp;"), "\\&amp;")
        for text in ["***", "---", "a\u{2028}---", "a\u{2028}===", "a | b\u{2028}--- | ---", "[r]: https://x.com", "<div>", "```", "`a", "~~x~~", "\\*", "> q",
                     "a\u{2028}- b", "a\u{2028}\u{2028}b", "<b>x</b>", "$$x$$", "!" + "[a](b)", "[^1]: n", "+ a"] {
            let out = written(text)
            XCTAssertEqual(EditorFormatTests.describe(EditorImporter.markdownBlocks(out)), ["paragraph@1: " + text.replacingOccurrences(of: "\u{2028}", with: "⏎")], out)
        }
    }

    func testTableEditKeepsAlignmentAndOtherRows() throws {
        let source = "| Left | Right |\n|:-----|------:|\n| 1    |     2 |\n| 3    | x_y   |\n"
        var blocks = EditorImporter.markdownBlocks(source)
        blocks[0].table!.rows[1][1] = [EditorBlock(.paragraph, text: "a|b")]
        XCTAssertEqual(RichEditorSerializer.markdown(blocks: blocks), "| Left | Right |\n|:-----|------:|\n| 1 | a\\|b |\n| 3    | x_y   |\n")
        blocks[0].table!.insertColumn(at: 1)
        XCTAssertEqual(RichEditorSerializer.markdown(blocks: blocks), "| Left |  | Right |\n| :-- | --- | --: |\n| 1 |  | a\\|b |\n| 3 |  | x_y |\n")
        blocks = EditorImporter.markdownBlocks(source)
        blocks[0].table!.insertRow(at: 2)
        XCTAssertEqual(RichEditorSerializer.markdown(blocks: blocks), "| Left | Right |\n|:-----|------:|\n| 1    |     2 |\n|  |  |\n| 3    | x_y   |\n")
    }

    func testTableEditThroughTheEditor() throws {
        let source = "before_x\n\n| A | B |\n|:--|--:|\n| 1 | 2 |\n\nafter\n"
        load(source)
        textView.layoutIfNeeded()
        let view = try XCTUnwrap(textView.tableViews.values.first)
        assertSame(editor.markdown, source)
        let cell = view.cells[1][0]
        cell.setBlocks([EditorBlock(.paragraph, text: "9")])
        assertSame(editor.markdown, source.replacingOccurrences(of: "| 1 |", with: "| 9 |"))
    }

    // MARK: Raw blocks

    func testUnmodelledSyntaxIsRawMarkdown() {
        func raw(_ source: String) -> [String] { EditorImporter.markdownBlocks(source).filter(\.info.isRawMarkdown).map(\.text) }
        XCTAssertEqual(raw("---\na: b\n---\n\nx\n"), ["---\u{2028}a: b\u{2028}---"])
        XCTAssertEqual(raw("x\n\n<!-- note -->\n"), ["<!-- note -->"])
        XCTAssertEqual(raw("<div>\nx\n</div>\n\ny\n"), ["<div>\u{2028}x\u{2028}</div>"])
        XCTAssertEqual(raw("Text[^1]\n\n[^1]: Note\n"), ["[^1]: Note"])
        XCTAssertEqual(raw("[a][r]\n\n[r]: https://example.com\n"), ["[r]: https://example.com"])
        XCTAssertEqual(raw("> - a\n"), ["> - a"])
        XCTAssertEqual(raw("plain\n\n- a\n\n1. b\n\n> q\n\n    code\n"), [])
    }

    func testRawMarkdownCopiesAndPastesAsRaw() {
        let source = "---\na: b_c\n---\n\n#### Four\n\n3. x\n"
        let html = RichEditorController(content: .markdown(source)).html
        let blocks = EditorHTMLParser.blocks(fromHTML: html)
        XCTAssertTrue(blocks[0].info.isRawMarkdown)
        XCTAssertNil(blocks[0].info.source)
        XCTAssertEqual(RichEditorSerializer.markdown(blocks: blocks), source.trimmingCharacters(in: .newlines))
    }

    func testRawMarkdownWithALanguageBecomesCode() {
        load("<!-- a -->\n")
        XCTAssertEqual(editor.blockType, .codeBlock)
        editor.setCodeLanguage("html")
        assertSame(editor.markdown, "```html\n<!-- a -->\n```\n")
    }

    // MARK: Operations

    private static let list = "Intro_x\n\n\n* one_a\n* two_b\n* three_c\n\n\nOutro_y\n"

    func testUndoAndRedoRestoreTheExactText() {
        for source in [Self.list, Self.mixedDocument.replacingOccurrences(of: "\n", with: "\r\n")] {
            load(source)
            let word = source == Self.list ? "two_b" : "second with "
            let edits: [() -> Void] = [
                { self.editor.setBlock(.heading2) }, { self.editor.duplicateBlock() }, { self.editor.moveBlockUp() }, { self.editor.moveBlockDown() },
                { self.editor.indent() }, { self.editor.deleteBlock() }, { self.editor.handleReturn(self.textView.selectedRange) },
                { self.editor.insertDivider() }, { self.textView.selectedRange = self.range(word); self.editor.toggle(.bold) }
            ]
            for (i, edit) in edits.enumerated() {
                caret(after: word)
                edit()
                let changed = editor.markdown
                XCTAssertNotEqual(changed, source, "edit \(i)")
                editor.undo()
                assertSame(editor.markdown, source, "undo \(i)")
                editor.redo()
                assertSame(editor.markdown, changed, "redo \(i)")
                editor.undo()
                assertSame(editor.markdown, source, "undo again \(i)")
            }
        }
    }

    func testTypingAndDeletingRestoresTheExactText() {
        load("a  \n_b_ c\n\n\n* d\n")
        caret(after: "b")
        type("x")
        XCTAssertNotEqual(editor.markdown, "a  \n_b_ c\n\n\n* d\n")
        let r = NSRange(location: textView.selectedRange.location - 1, length: 1)
        XCTAssertTrue(editor.textView(textView, shouldChangeTextIn: r, replacementText: ""))
        textView.textStorage.replaceCharacters(in: r, with: "")
        editor.textViewDidChange(textView)
        assertSame(editor.markdown, "a  \n_b_ c\n\n\n* d\n")
    }

    func testMove() {
        load(Self.list)
        caret(after: "two_b")
        editor.moveBlockUp()
        assertSame(editor.markdown, "Intro_x\n\n\n* two_b\n* one_a\n* three_c\n\n\nOutro_y\n")
        editor.moveBlockDown()
        assertSame(editor.markdown, Self.list)
        editor.moveBlockDown()
        assertSame(editor.markdown, "Intro_x\n\n\n* one_a\n* three_c\n* two_b\n\n\nOutro_y\n")
        // The last block has no line ending of its own.
        load("_a_\n\n__b__")
        editor.moveBlock(at: 1, toBefore: 0)
        assertSame(editor.markdown, "__b__\n\n_a_")
    }

    func testMoveBetweenNestingLevels() {
        load("1. a\n   * b_x\n\n     para\n2. c\n")
        editor.moveBlock(at: 1, toBefore: 4)
        assertSame(editor.markdown, "1. a\n2. c\n* b_x\n\n     para\n")
    }

    func testDuplicate() {
        load(Self.list)
        caret(after: "two_b")
        editor.duplicateBlock()
        assertSame(editor.markdown, "Intro_x\n\n\n* one_a\n* two_b\n* two_b\n* three_c\n\n\nOutro_y\n")
        // The copy is its own block: editing it leaves the first one alone.
        type("!")
        assertSame(editor.markdown, "Intro_x\n\n\n* one_a\n* two_b\n* two_b!\n* three_c\n\n\nOutro_y\n")
        load("3. c_x\n4. d\n")
        caret(after: "c_x")
        editor.duplicateBlock()
        assertSame(editor.markdown, "3. c_x\n4. c_x\n4. d\n")
    }

    func testIndentAndOutdent() {
        load(Self.list)
        caret(after: "two_b")
        editor.indent()
        assertSame(editor.markdown, Self.list.replacingOccurrences(of: "* two_b", with: "  * two_b"))
        editor.outdent()
        assertSame(editor.markdown, Self.list)
        load("10. a\n11. __b__\n    - c\n")
        caret(after: "b")
        editor.indent()
        XCTAssertEqual(EditorFormatTests.describe(EditorImporter.markdownBlocks(editor.markdown)),
                       ["numberedList@1: a", "numberedList@2: b", "bulletList@3: c"], editor.markdown)
        XCTAssertTrue(editor.markdown.contains("__b__"), editor.markdown)
    }

    func testToggleTaskChangesOneCharacter() {
        let source = "+ [ ] a_b __c__  \n  more\n+ [X] d\n\t+ [ ] zz\n"
        load(source)
        caret(after: "a_b")
        editor.toggleChecked()
        assertSame(editor.markdown, source.replacingOccurrences(of: "[ ] a", with: "[x] a"))
        editor.toggleChecked()
        assertSame(editor.markdown, source)
        caret(after: "d")
        editor.toggleChecked()
        assertSame(editor.markdown, source.replacingOccurrences(of: "[X]", with: "[ ]"))
        editor.toggleChecked()
        assertSame(editor.markdown, source)
        caret(after: "zz")
        editor.toggleChecked()
        assertSame(editor.markdown, source.replacingOccurrences(of: "[ ] zz", with: "[x] zz"))
    }

    func testCopyAndPaste() {
        load(Self.list)
        textView.selectedRange = range("two_b")
        // Tests can't read the pasteboard: take the HTML copying puts there.
        let copied = RichEditorSerializer.html(from: textView.textStorage.attributedSubstring(from: textView.selectedRange))
        caret(after: "Outro_y")
        editor.handleReturn(textView.selectedRange)
        editor.insertBlocks(EditorHTMLParser.blocks(fromHTML: copied))
        let pasted = "Intro_x\n\n\n* one_a\n* two_b\n* three_c\n\n\nOutro_y\n\n- two_b\n"
        assertSame(editor.markdown, pasted)
        XCTAssertNil(editor.documentBlocks.last?.info.source, "a copy has no source to go stale")
        type("!")
        assertSame(editor.markdown, "Intro_x\n\n\n* one_a\n* two_b\n* three_c\n\n\nOutro_y\n\n- two_b!\n")
    }

    func testPasteIntoABlockLeavesTheOthers() {
        load(Self.list)
        caret(after: "one")
        editor.insertBlocks([EditorBlock(.paragraph, text: "X"), EditorBlock(.paragraph, text: "Y")])
        assertSame(editor.markdown, "Intro_x\n\n\n* oneX\n\nY\n\n* _a\n* two_b\n* three_c\n\n\nOutro_y\n")
    }

    func testReturnInsertsOneItem() {
        load(Self.list)
        caret(after: "two_b")
        type("\nnew")
        assertSame(editor.markdown, "Intro_x\n\n\n* one_a\n* two_b\n* new\n* three_c\n\n\nOutro_y\n")
        load("3) c\n4) d\n\nend\n")
        caret(after: "d")
        type("\nnew")
        assertSame(editor.markdown, "3) c\n4) d\n5) new\n\nend\n")
        load("a\r\n\r\n\r\nb\r\n")
        caret(after: "a")
        type("\nnew")
        assertSame(editor.markdown, "a\r\n\r\nnew\r\n\r\n\r\nb\r\n")
    }

    func testDelete() {
        load(Self.list)
        caret(after: "two_b")
        editor.deleteBlock()
        assertSame(editor.markdown, "Intro_x\n\n\n* one_a\n* three_c\n\n\nOutro_y\n")
        load("# T\ntight\n\nend\n")
        caret(after: "tight")
        editor.deleteBlock()
        assertSame(editor.markdown, "# T\n\nend\n")
    }

    /// The first number is where the list starts, so it stays with the list.
    func testListKeepsItsStartNumber() {
        load("3. c\n4. d\n5. e\n")
        caret(after: "c")
        editor.deleteBlock()
        assertSame(editor.markdown, "3. d\n5. e\n")
        load("1. a\n2. b\n3. c\n")
        caret(after: "b")
        editor.moveBlockUp()
        assertSame(editor.markdown, "1. b\n2. a\n3. c\n")
        XCTAssertEqual(editor.plainText, "1. b\n2. a\n3. c")
        load("3. c\n4. d\n")
        XCTAssertEqual(editor.plainText, "3. c\n4. d")
    }

    func testTurnIntoKeepsTheText() {
        load("a_b  \n\n\n_x_ [l](u \"t\")\n\n\nc_d\n")
        caret(after: "x")
        editor.setBlock(.bulletList)
        assertSame(editor.markdown, "a_b  \n\n\n- _x_ [l](u \"t\")\n\n\nc_d\n")
        // A heading's tight neighbour mustn't become one paragraph with it.
        load("# T\ntext\n")
        caret(after: "T")
        editor.setBlock(.paragraph)
        assertSame(editor.markdown, "T\n\ntext\n")
    }

    // MARK: Random input

    /// Repeatable random numbers.
    private struct Generator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return (state ^ (state >> 29)) &* 0x9E3779B97F4A7C15
        }
    }

    func testRandomSourcesRoundTrip() {
        var random = Generator(state: 7)
        let pieces = ["a", "b_c", "*", "**", "_", "`", "```", "~~~", "- ", "* ", "1. ", "7) ", "[ ] ", "[x] ", "> ", "# ", "#### ", "---", "===", "|", "|--|", ":-", "<b>", "</b>",
                      "<div>", "<!--", "-->", "[r]", "[r]: u", "![i](u)", "[l](u)", "[^1]", "[^1]: ", "$$", "\\", " ", "  ", "    ", "\t", "\n", "\n", "\n", "\n\n", "\r\n", "\r", "\u{2028}", "&amp;", "é", "👍🏽", "+++", ":", "\""]
        for _ in 0..<3000 {
            let source = (0..<Int.random(in: 1...24, using: &random)).map { _ in pieces.randomElement(using: &random)! }.joined()
            let editor = RichEditorController(content: .markdown(source))
            guard Array(editor.markdown.utf8) == Array(source.utf8) else { return assertSame(editor.markdown, source, source.debugDescription) }
            let blocks = EditorImporter.markdownBlocks(source)
            guard let i = blocks.indices.randomElement(using: &random), !blocks[i].info.type.isAttachment else { continue }
            assertOnlyChanges(i, in: blocks, source)
        }
    }

    func testRandomOperations() {
        var random = Generator(state: 11)
        for round in 0..<150 {
            let sources = [Self.list, Self.mixedDocument, Self.mixedDocument.replacingOccurrences(of: "\n", with: "\r\n"), "- [ ] a_1\n  - [x] b_2\n    1. c_3\n    2. d_4\n- e_5\n\n  f_6\n\n7. g_7\n8. h_8\n"]
            let source = sources[round % sources.count]
            load(source)
            let slices = EditorDocument.blocks(from: editor.attributedText).map { $0.info.source! }
            var undoable = 0
            var steps: [String] = []
            for _ in 0..<6 {
                let before = editor.markdown
                let blocks = editor.documentBlocks
                guard let i = blocks.indices.randomElement(using: &random) else { break }
                textView.selectedRange = NSRange(location: editor.paragraphList[i].location, length: 0)
                let operations: [(String, () -> Void)] = [
                    ("up", editor.moveBlockUp), ("down", editor.moveBlockDown), ("duplicate", editor.duplicateBlock), ("delete", editor.deleteBlock),
                    ("indent", editor.indent), ("outdent", editor.outdent), ("check", editor.toggleChecked), ("bullet", { self.editor.setBlock(.bulletList) })
                ]
                let (name, operation) = operations.randomElement(using: &random)!
                let document = editor.attributedText
                operation()
                steps.append("\(name) \(i)")
                if !document.isEqual(to: editor.attributedText) { undoable += 1 }
                // Blocks that are still as loaded are written as their source.
                let after = editor.markdown
                for block in editor.documentBlocks {
                    guard let origin = block.info.source, origin.matches(block), block.info.level == 1, origin.snapshot.info.level == 1, origin.marker?.number == nil else { continue }
                    XCTAssertTrue(after.contains(origin.slice), "\(steps) lost \(origin.slice.debugDescription) from\n\(before)\nto\n\(after)")
                }
            }
            XCTAssertFalse(slices.isEmpty)
            let last = editor.markdown
            let again = EditorImporter.markdownBlocks(last)
            // Nesting under plain text can't be written in Markdown.
            if round % 4 == 0 || round % 4 == 3, !steps.contains(where: { $0.hasPrefix("indent") }) {
                let blocks = editor.documentBlocks.filter { $0.content.length > 0 || $0.info.type.hasMarker }
                XCTAssertEqual(EditorFormatTests.describe(again), EditorFormatTests.describe(blocks), "\(steps) \(last.debugDescription)")
            }
            for _ in 0..<undoable { editor.undo() }
            assertSame(editor.markdown, source, "undo \(steps)")
            for _ in 0..<undoable { editor.redo() }
            assertSame(editor.markdown, last, "redo \(steps)")
        }
    }

    // MARK: Other formats

    func testOtherContentIsUnaffected() {
        XCTAssertNil(EditorImporter.blocks(from: .auto("# a\n\n- b")).first?.info.source)
        XCTAssertEqual(RichEditorController(content: .html("<h4>x</h4><ol start=\"3\"><li>y</li></ol>")).html, "<h3>x</h3><ol><li>y</li></ol>")
        XCTAssertEqual(RichEditorController(content: .plain("a\n\nb")).markdown, "a\n\nb")
    }

    func testLargeDocumentIsFastEnough() {
        let source = Array(repeating: Self.mixedDocument, count: 100).joined(separator: "\n")
        let start = Date()
        let blocks = EditorImporter.markdownBlocks(source)
        let loaded = Date()
        assertSame(RichEditorSerializer.markdown(blocks: blocks), source)
        print("TIMING \(source.utf8.count) bytes, \(blocks.count) blocks: load \(loaded.timeIntervalSince(start)), write \(Date().timeIntervalSince(loaded))")
        XCTAssertLessThan(Date().timeIntervalSince(start), 20)
    }
}
