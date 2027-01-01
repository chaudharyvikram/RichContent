import XCTest
@testable import RichContent

/// Host heading fonts (editor and viewer) and the editor's round checkboxes.
@MainActor
final class HeadingFontAndCheckboxTests: XCTestCase {

    private var editor: RichEditorController!
    private var textView: RichEditorTextView!

    override func setUp() async throws {
        editor = RichEditorController()
        textView = RichEditorTextView()
        textView.frame = CGRect(x: 0, y: 0, width: 375, height: 700)
        editor.attach(to: textView)
    }

    // MARK: Helpers

    /// Georgia has bold and italic faces; none of these is bold itself.
    private var customStyle: RichContentStyle {
        var style = RichContentStyle.standard
        for (index, size) in [30, 25, 21, 19, 18, 16].enumerated() {
            style.setHeadingFont(UIFont(name: "Georgia", size: CGFloat(size))!, level: index + 1, scalesWithDynamicType: false)
        }
        style.usesRoundEditorCheckboxes = true
        return style
    }

    private func use(_ style: RichContentStyle) { editor.attach(textView, style: style) }

    private func font(_ text: String, in s: NSAttributedString) throws -> UIFont {
        let range = (s.string as NSString).range(of: text)
        XCTAssertNotEqual(range.location, NSNotFound, "\(text) not found")
        return try XCTUnwrap(s.attribute(.font, at: range.location, effectiveRange: nil) as? UIFont)
    }

    private func location(_ text: String) -> Int { (textView.textStorage.string as NSString).range(of: text).location }

    private let headings = "# One **bold** *slant* `code`\n\n## Two\n\n### Three\n\n#### Four\n\n##### Five\n\n###### Six\n\nBody text that is longer than the headings are.\n"

    // MARK: Heading fonts

    func testUnsetHeadingFontsKeepTheDefaultLook() throws {
        let base = RichContentStyle.standard.font
        editor.load(.markdown(headings))
        for (text, factor) in [("One", 1.75), ("Two", 1.45), ("Three", 1.2), ("Four", 1.2)] {
            XCTAssertEqual(try font(text, in: textView.textStorage), base.withSize(base.pointSize * factor).adding(.traitBold))
        }
        let viewed = RichContentRenderer.attributedString(for: .markdown(headings))
        for (text, factor) in [("One", 1.45), ("Two", 1.3), ("Three", 1.18), ("Four", 1.08), ("Five", 1.0), ("Six", 0.95)] {
            XCTAssertEqual(try font(text, in: viewed), base.withSize(base.pointSize * factor).adding(.traitBold))
        }
    }

    func testHeadingFontsApplyInEditorAndViewer() throws {
        let style = customStyle
        use(style)
        editor.load(.markdown(headings))
        for s in [textView.textStorage, RichContentRenderer.attributedString(for: .markdown(headings), style: style)] as [NSAttributedString] {
            for (level, text) in ["One", "Two", "Three", "Four", "Five", "Six"].enumerated() {
                XCTAssertEqual(try font(text, in: s), style.headingFonts[level + 1], text)
            }
            XCTAssertEqual(try font("bold", in: s).fontName, "Georgia-Bold")
            XCTAssertEqual(try font("slant", in: s).fontName, "Georgia-Italic")
            XCTAssertEqual(try font("bold", in: s).pointSize, 30)
            XCTAssertTrue(try font("code", in: s).isMonospaced)
            XCTAssertEqual(try font("Body", in: s), style.font)
        }
    }

    func testOnlyTheSetLevelChanges() throws {
        var style = RichContentStyle.standard
        style.setHeadingFont(UIFont(name: "Georgia", size: 30)!, level: 1)
        style.setHeadingFont(UIFont(name: "Georgia", size: 30)!, level: 7)
        XCTAssertEqual(style.headingFonts.count, 1)
        use(style)
        editor.load(.markdown(headings))
        XCTAssertEqual(try font("One", in: textView.textStorage).familyName, "Georgia")
        XCTAssertEqual(try font("Two", in: textView.textStorage),
                       style.font.withSize(style.font.pointSize * 1.45).adding(.traitBold))
    }

    func testFaceWithoutVariantsKeepsTheFont() throws {
        let zapfino = try XCTUnwrap(UIFont(name: "Zapfino", size: 20))
        var style = RichContentStyle.standard
        style.setHeadingFont(zapfino, level: 1, scalesWithDynamicType: false)
        use(style)
        editor.load(.markdown(headings))
        let viewed = RichContentRenderer.attributedString(for: .markdown(headings), style: style)
        for s in [textView.textStorage, viewed] as [NSAttributedString] {
            for text in ["One", "bold", "slant"] { XCTAssertEqual(try font(text, in: s), zapfino, text) }
        }
        XCTAssertEqual(editor.markdown, headings)
    }

    /// Bold and italic words are as wide as the heading font around them.
    func testExpandedAndCondensedHeadingsKeepTheirWidth() throws {
        func width(_ font: UIFont) -> CGFloat { ("today" as NSString).size(withAttributes: [.font: font]).width }
        let source = "# Plan **bold** *slant* ***both***\n\nBody text that is longer, with *italic*.\n"
        for fontWidth in [UIFont.Width.expanded, .condensed] {
            for weight in [UIFont.Weight.heavy, .regular] {
                let heading = UIFont.systemFont(ofSize: 33, weight: weight, width: fontWidth)
                let bold = weight == .heavy ? heading : UIFont.systemFont(ofSize: 33, weight: .bold, width: fontWidth)
                var style = RichContentStyle.standard
                style.setHeadingFont(heading, level: 1, scalesWithDynamicType: false)
                use(style)
                editor.load(.markdown(source))
                let viewed = RichContentRenderer.attributedString(for: .markdown(source), style: style)
                for s in [textView.textStorage, viewed] as [NSAttributedString] {
                    func slant(_ text: String) -> Any? {
                        s.attribute(.obliqueness, at: (s.string as NSString).range(of: text).location, effectiveRange: nil)
                    }
                    XCTAssertEqual(width(try font("bold", in: s)), width(bold), accuracy: 0.5)
                    XCTAssertEqual(width(try font("slant", in: s)), width(heading), accuracy: 0.5)
                    XCTAssertEqual(width(try font("both", in: s)), width(bold), accuracy: 0.5)
                    XCTAssertTrue(try font("bold", in: s).isBold)
                    XCTAssertNil(slant("Plan"))
                    XCTAssertNil(slant("bold"))
                    XCTAssertNotNil(slant("slant"))
                    XCTAssertNotNil(slant("both"))
                    XCTAssertNil(slant("italic"))   // body text has real italics
                }
                XCTAssertEqual(editor.markdown, source)

                // Slanted words are still italic when rendered text is imported.
                let blocks = EditorImporter.blocks(from: .nsAttributed(viewed), style: style)
                XCTAssertEqual(blocks.first?.info.type, .heading1)
                XCTAssertTrue(RichEditorSerializer.markdown(blocks: [blocks[0]]).contains("*slant*"))
            }
        }
    }

    /// iOS answers some weights between the named ones with an upright font.
    func testItalicShowsAtWeightsBetweenTheNamedOnes() throws {
        let named: [UIFont.Weight] = [.regular, .medium, .semibold, .bold, .heavy, .black]
        let between = zip(named, named.dropFirst()).map { UIFont.Weight(rawValue: ($0.rawValue + $1.rawValue) / 2) }
        let source = "# Pack *light* ***both***\n\nBody text that is longer than the heading.\n"
        func width(_ font: UIFont) -> CGFloat { ("light" as NSString).size(withAttributes: [.font: font]).width }
        for fontWidth in [UIFont.Width.expanded, .standard, .condensed, .compressed] {
            for weight in named + between {
                let name = "width \(fontWidth.rawValue), weight \(weight.rawValue)"
                let heading = UIFont.systemFont(ofSize: 22, weight: weight, width: fontWidth)
                var style = RichContentStyle.standard
                style.setHeadingFont(heading, level: 1, scalesWithDynamicType: false)
                use(style)
                editor.load(.markdown(source))
                let viewed = RichContentRenderer.attributedString(for: .markdown(source), style: style)
                for s in [textView.textStorage, viewed] as [NSAttributedString] {
                    for text in ["light", "both"] {
                        let slant = s.attribute(.obliqueness, at: (s.string as NSString).range(of: text).location, effectiveRange: nil)
                        // Real italics or a slant, never both.
                        XCTAssertNotEqual(try font(text, in: s).isItalic, slant != nil, "\(text), \(name)")
                    }
                    XCTAssertTrue(try font("both", in: s).isBold, name)
                    // At normal width iOS may pick real italics of a nearby weight.
                    if fontWidth != .standard {
                        XCTAssertEqual(width(try font("light", in: s)), width(heading), accuracy: 0.5, name)
                        let bold = heading.isBold ? heading : UIFont.systemFont(ofSize: 22, weight: .bold, width: fontWidth)
                        XCTAssertEqual(width(try font("both", in: s).withSize(22)), width(bold), accuracy: 0.5, name)
                    }
                }
                XCTAssertEqual(editor.markdown, source)
                let blocks = EditorImporter.blocks(from: .nsAttributed(viewed), style: style)
                XCTAssertTrue(RichEditorSerializer.markdown(blocks: [blocks[0]]).contains("*light*"), name)
            }
        }
    }

    /// iOS returns light and medium system fonts unchanged when asked for bold.
    func testBoldShowsInLightAndMediumSystemFonts() throws {
        let source = "# Title\n\nPlain **bold** *slant* ***both*** words in the body.\n"
        for weight in [UIFont.Weight.ultraLight, .thin, .light, .regular, .medium] {
            let name = "weight \(weight.rawValue)"
            var style = RichContentStyle.standard
            style.setFont(.systemFont(ofSize: 17, weight: weight))
            use(style)
            editor.load(.markdown(source))
            let html = "<p>Plain <b>bold</b> <i>slant</i> <b><i>both</i></b></p>"
            for s in [textView.textStorage, RichContentRenderer.attributedString(for: .markdown(source), style: style),
                      RichContentRenderer.attributedString(for: .html(html), style: style)] as [NSAttributedString] {
                let (plain, bold) = (try font("Plain", in: s), try font("bold", in: s))
                let (slant, both) = (try font("slant", in: s), try font("both", in: s))
                XCTAssertEqual([plain.isBold, plain.isItalic], [false, false], name)
                XCTAssertEqual([bold.isBold, bold.isItalic], [true, false], name)
                XCTAssertEqual([slant.isBold, slant.isItalic], [false, true], name)
                XCTAssertEqual([both.isBold, both.isItalic], [true, true], name)
                for f in [bold, slant, both] { XCTAssertEqual(f.pointSize, plain.pointSize, name) }
                if s.string.contains("Title") { XCTAssertTrue(try font("Title", in: s).isBold, name) }
            }
            XCTAssertEqual(editor.markdown, source)

            // Bold words in a heading font of that weight.
            let heading = UIFont.systemFont(ofSize: 24, weight: weight)
            XCTAssertFalse(heading.headingVariant([]).font.isBold, name)
            XCTAssertTrue(heading.headingVariant(.traitBold).font.isBold, name)
            XCTAssertTrue(heading.headingVariant([.traitBold, .traitItalic]).font.isBold, name)
        }
        // Regular text keeps the bold iOS chooses for it.
        XCTAssertEqual(UIFont.systemFont(ofSize: 17).adding(.traitBold).fontName, ".SFUI-Semibold")
    }

    func testFontsWithoutItalicsAreNotSlanted() throws {
        let rounded = try XCTUnwrap(UIFont.systemFont(ofSize: 22, weight: .bold).fontDescriptor.withDesign(.rounded))
        let fonts = [UIFont(name: "HelveticaNeue-CondensedBold", size: 22), UIFont(name: "Zapfino", size: 22),
                     UIFont(descriptor: rounded, size: 22)]
        for heading in fonts {
            let heading = try XCTUnwrap(heading)
            let variant = heading.headingVariant(.traitItalic)
            XCTAssertEqual(variant.font, heading, "\(heading.familyName)")
            XCTAssertFalse(variant.slants, "\(heading.familyName)")
        }
    }

    func testRemovingItalicRemovesTheSlant() {
        var style = RichContentStyle.standard
        style.setHeadingFont(.systemFont(ofSize: 33, weight: .heavy, width: .expanded), level: 1)
        use(style)
        editor.load(.markdown("# Plan for *today*\n"))
        textView.selectedRange = NSRange(location: location("today"), length: 5)
        editor.toggle(.italic)
        XCTAssertNil(textView.textStorage.attribute(.obliqueness, at: location("today"), effectiveRange: nil))
        XCTAssertEqual(editor.markdown, "# Plan for today\n")
        editor.toggle(.italic)
        XCTAssertNotNil(textView.textStorage.attribute(.obliqueness, at: location("today"), effectiveRange: nil))
        XCTAssertEqual(editor.markdown, "# Plan for *today*\n")
    }

    func testHeadingFontFollowsDynamicType() {
        let font = UIFont(name: "Georgia", size: 28)!
        var style = RichContentStyle.standard
        style.setHeadingFont(font, level: 1)
        style.setHeadingFont(font, level: 2, relativeTo: .body)
        style.setHeadingFont(font, level: 3, scalesWithDynamicType: false)
        XCTAssertEqual(style.headingFonts[1], UIFontMetrics(forTextStyle: .title1).scaledFont(for: font))
        XCTAssertEqual(style.headingFonts[2], UIFontMetrics(forTextStyle: .body).scaledFont(for: font))
        XCTAssertEqual(style.headingFonts[3], font)
    }

    func testChangingTheStyleRestylesHeadings() throws {
        editor.load(.markdown(headings))
        editor.updateStyle(customStyle)
        XCTAssertEqual(try font("Four", in: textView.textStorage), customStyle.headingFonts[4])
        XCTAssertEqual(editor.markdown, headings)
    }

    func testLongWordInALargeHeadingWraps() {
        var style = customStyle
        // About what a 34 pt heading becomes at the largest accessibility size.
        style.setHeadingFont(UIFont(name: "Georgia", size: 80)!, level: 1, scalesWithDynamicType: false)
        use(style)
        let source = "# Donaudampfschifffahrtsgesellschaft\n\nText\n"
        editor.load(.markdown(source))
        let viewer = RichContentTextView()
        viewer.richStyle = style
        viewer.frame = textView.frame
        viewer.attributedText = RichContentRenderer.attributedString(for: .markdown(source), style: style)
        for view in [textView, viewer] as [UITextView] {
            view.layoutIfNeeded()
            let layout = view.layoutManager
            layout.ensureLayout(for: view.textContainer)
            var lines = 0
            let word = layout.glyphRange(forCharacterRange: (view.textStorage.string as NSString)
                .range(of: "Donaudampfschifffahrtsgesellschaft"), actualCharacterRange: nil)
            layout.enumerateLineFragments(forGlyphRange: word) { rect, used, container, _, _ in
                lines += 1
                XCTAssertLessThanOrEqual(used.maxX, container.size.width + 0.5)
                XCTAssertGreaterThanOrEqual(used.height, 80)
            }
            XCTAssertGreaterThan(lines, 1)
        }
    }

    // MARK: Import, copy and paste

    func testImporterKnowsHeadingsInCustomFonts() throws {
        let style = customStyle
        let viewed = RichContentRenderer.attributedString(for: .markdown(headings), style: style)
        // As rendered (marked), and with only fonts left to go by.
        let bare = NSMutableAttributedString(attributedString: viewed)
        bare.removeAttribute(.richHeading, range: NSRange(location: 0, length: bare.length))
        for s in [viewed, bare] {
            let blocks = EditorImporter.blocks(from: .nsAttributed(s), style: style)
            XCTAssertEqual(blocks.map(\.info.type), [.heading1, .heading2, .heading3, .heading3, .heading3, .heading3, .paragraph])
            XCTAssertEqual(blocks.map(\.info.headingLevel), [nil, nil, nil, 4, 5, 6, nil])
            XCTAssertEqual(RichEditorSerializer.markdown(blocks: [blocks[0]]).trimmingCharacters(in: .newlines),
                           "# One **bold** *slant* `code`")
        }
    }

    func testBoldItalicHeadingFontIsNotReadAsFormatting() {
        var style = RichContentStyle.standard
        style.setHeadingFont(UIFont(name: "Georgia-BoldItalic", size: 24)!, level: 2, scalesWithDynamicType: false)
        let viewed = RichContentRenderer.attributedString(for: .markdown("## Two\n\nBody text here"), style: style)
        let blocks = EditorImporter.blocks(from: .nsAttributed(viewed), style: style)
        XCTAssertEqual(RichEditorSerializer.markdown(blocks: [blocks[0]]).trimmingCharacters(in: .newlines), "## Two")
    }

    func testBoldBodyTextIsNotAHeadingWhenTheHeadingFontLooksTheSame() {
        var style = RichContentStyle.standard
        style.headingFonts[4] = style.font.adding(.traitBold)
        let s = NSAttributedString(string: "Just bold", attributes: [.font: style.font.adding(.traitBold)])
        XCTAssertEqual(EditorImporter.blocks(from: .nsAttributed(s), style: style).map(\.info.type), [.paragraph])
    }

    func testCopyAndPasteKeepsHeadings() {
        use(customStyle)
        editor.load(.markdown(headings))
        let html = RichEditorSerializer.html(from: textView.textStorage)
        let pasteboard = UIPasteboard.withUniqueName()
        defer { UIPasteboard.remove(withName: pasteboard.name) }
        pasteboard.setData(Data(html.utf8), forPasteboardType: "public.html")
        editor.clear()
        XCTAssertTrue(editor.handlePaste(from: pasteboard))
        XCTAssertEqual(editor.markdown.trimmingCharacters(in: .newlines), headings.trimmingCharacters(in: .newlines))
    }

    // MARK: Markdown is untouched

    func testMarkdownStaysByteForByteWithBothSettings() {
        use(customStyle)
        for sample in LosslessMarkdownTests.samples {
            editor.load(.markdown(sample.source))
            XCTAssertEqual(Array(editor.markdown.utf8), Array(sample.source.utf8), sample.name)
        }
    }

    func testTickingChangesOnlyTheMark() {
        use(customStyle)
        let source = "Title\n=====\n\n* [ ] one\n* [x]  two\n\n#### Four ####\n"
        editor.load(.markdown(source))
        editor.toggleChecked(paragraphAt: location("one"))
        XCTAssertEqual(editor.markdown, source.replacingOccurrences(of: "[ ] one", with: "[x] one"))
        editor.toggleChecked(paragraphAt: location("one"))
        XCTAssertEqual(editor.markdown, source)
    }

    // MARK: Round checkboxes

    private func hit(_ x: CGFloat, _ y: CGFloat) -> Int? {
        textView.markerHit(at: CGPoint(x: x + textView.textContainerInset.left, y: y + textView.textContainerInset.top))?.location
    }

    func testSquareStaysByDefault() {
        editor.load(.markdown("- [ ] one\n"))
        XCTAssertNil(textView.editorLayoutManager.roundCheckboxRect(ofParagraphAt: 0))
        XCTAssertEqual(EditorStyling.Metrics(.standard).todoMarkerWidth, 26)
    }

    /// The tick in dark mode: black by default, the host's color when set.
    func testCheckmarkColor() throws {
        XCTAssertEqual(RichContentStyle.standard.checkboxCheckmarkColor, .systemBackground)
        for (color, isWhite) in [(nil, false), (UIColor.white, true)] as [(UIColor?, Bool)] {
            var style = RichContentStyle.markdownDocument
            style.usesRoundEditorCheckboxes = true
            style.checkboxColor = .systemGreen
            if let color { style.checkboxCheckmarkColor = color }
            use(style)
            editor.load(.markdown("- [x] one\n"))
            let viewer = RichContentTextView()
            viewer.richStyle = style
            viewer.frame = textView.frame
            viewer.attributedText = RichContentRenderer.attributedString(for: .markdown("- [x] one\n"), style: style)
            let editorBox = try XCTUnwrap(textView.editorLayoutManager.roundCheckboxRect(ofParagraphAt: 0))
                .offsetBy(dx: textView.textContainerInset.left, dy: textView.textContainerInset.top)
            let viewerBox = viewer.glyphRect(NSRange(location: 0, length: 1))
            for (view, box) in [(textView, editorBox), (viewer, viewerBox)] as [(UIView, CGRect)] {
                let pixels = try grayPixels(of: view, in: box.insetBy(dx: box.width * 0.2, dy: box.height * 0.2))
                XCTAssertEqual(pixels.white > 5, isWhite, "\(type(of: view)) \(pixels)")
                XCTAssertEqual(pixels.black > 5, !isWhite, "\(type(of: view)) \(pixels)")
            }
        }
    }

    /// White and black pixels `view` draws inside `rect` in dark mode.
    private func grayPixels(of view: UIView, in rect: CGRect) throws -> (white: Int, black: Int) {
        let window = UIWindow(frame: view.frame)
        window.overrideUserInterfaceStyle = .dark
        window.addSubview(view)
        window.isHidden = false
        view.layoutIfNeeded()
        defer { view.removeFromSuperview(); window.isHidden = true }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(size: rect.size, format: format).image { context in
            UIColor.gray.setFill()
            context.fill(CGRect(origin: .zero, size: rect.size))
            context.cgContext.translateBy(x: -rect.minX, y: -rect.minY)
            view.layer.render(in: context.cgContext)
        }
        let cgImage = try XCTUnwrap(image.cgImage)
        let (w, h) = (cgImage.width, cgImage.height)
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let context = try XCTUnwrap(CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
        var result = (white: 0, black: 0)
        for i in stride(from: 0, to: bytes.count, by: 4) {
            let rgb = bytes[i..<(i + 3)]
            if rgb.allSatisfy({ $0 > 235 }) { result.white += 1 }
            if rgb.allSatisfy({ $0 < 20 }) { result.black += 1 }
        }
        return result
    }

    func testRoundCheckboxTargetIs44PointsWide() throws {
        use(customStyle)
        editor.load(.markdown("Intro\n\n- [ ] one\n\nAfter\n"))
        let start = location("one")
        let box = try XCTUnwrap(textView.editorLayoutManager.roundCheckboxRect(ofParagraphAt: start))
        for (dx, dy) in [(0, 0), (-21.5, 0), (21.5, 0), (0, -21.5), (0, 21.5), (-21.5, -21.5), (21.5, 21.5)] as [(CGFloat, CGFloat)] {
            XCTAssertEqual(hit(box.midX + dx, box.midY + dy), start, "\(dx), \(dy)")
        }
        XCTAssertNil(hit(box.midX + 30, box.midY))
        XCTAssertNil(hit(box.midX, box.midY + 40))
    }

    func testNearestCheckboxWinsBetweenRows() throws {
        use(customStyle)
        editor.load(.markdown("- [ ] one\n- [ ] two\n- [ ] three\n"))
        for text in ["one", "two", "three"] {
            let box = try XCTUnwrap(textView.editorLayoutManager.roundCheckboxRect(ofParagraphAt: location(text)))
            for dy in [-8, 0, 8] as [CGFloat] { XCTAssertEqual(hit(box.midX, box.midY + dy), location(text)) }
        }
    }

    func testToggleArrowNextToACheckboxStaysTappable() throws {
        use(customStyle)
        editor.load(.html("<ul data-type=\"todo\"><li data-checked=\"false\">task</li></ul><details open><summary>more</summary><p>child</p></details>"))
        let arrow = try XCTUnwrap(textView.editorLayoutManager.markerRect(ofParagraphAt: location("more")))
        XCTAssertEqual(hit(arrow.midX, arrow.midY), location("more"))
    }

    func testRoundCheckboxDoesNotReachTheTextAtLargeSizes() throws {
        for size in [12, 17, 28, 53] as [CGFloat] {
            var style = customStyle
            style.font = .systemFont(ofSize: size)
            use(style)
            editor.load(.markdown("- [ ] one\n"))
            let box = try XCTUnwrap(textView.editorLayoutManager.roundCheckboxRect(ofParagraphAt: 0))
            XCTAssertEqual(box.width, ceil(size * 1.2))
            XCTAssertGreaterThanOrEqual(box.minX, 0)
            XCTAssertLessThan(box.maxX, EditorStyling.Metrics(style).textIndent(BlockInfo(type: .todo)))
        }
    }

    func testCheckedTextLookAndSpokenState() throws {
        use(customStyle)
        editor.load(.markdown("- [ ] one\n- [x] two\n"))
        let attributes = textView.textStorage.attributes(at: location("two"), effectiveRange: nil)
        XCTAssertEqual(attributes[.strikethroughStyle] as? Int, NSUnderlineStyle.single.rawValue)
        XCTAssertEqual(attributes[.foregroundColor] as? UIColor, editor.style.secondaryTextColor)

        textView.selectedRange = NSRange(location: location("two"), length: 0)
        editor.textViewDidChangeSelection(textView)
        XCTAssertEqual(textView.accessibilityHint, "To-do, checked")
        XCTAssertEqual(textView.accessibilityCustomActions?.first?.name, "Uncheck")
        textView.selectedRange = NSRange(location: 0, length: 0)
        editor.textViewDidChangeSelection(textView)
        XCTAssertEqual(textView.accessibilityHint, "To-do, not checked")
    }
}
