import XCTest
import PhotosUI
@testable import RichContent

/// `allowedInlineFormats`, `allowsColors` and `imagesByLinkOnly`: what the
/// editor offers and inserts, by default and for a Markdown-only app.
@MainActor
final class EditorRestrictionTests: XCTestCase {

    private var editor: RichEditorController!
    private var textView: RichEditorTextView!
    private var pasteboard: UIPasteboard!

    /// The README's "Markdown-only editor".
    private static var markdownOnly: RichEditorConfiguration {
        var config = RichEditorConfiguration()
        config.allowedBlocks.subtract([.toggle, .callout])
        config.allowedInlineFormats.remove(.underline)
        config.allowsColors = false
        config.imagesByLinkOnly = true
        return config
    }

    private static let picture = "data:image/png;base64,iVBORw0KGgo="
    private static let link = "https://example.com/a.png"

    override func setUp() async throws {
        pasteboard = UIPasteboard.withUniqueName()
        use(.standard)
    }

    override func tearDown() async throws {
        UIPasteboard.remove(withName: pasteboard.name)
    }

    private func use(_ configuration: RichEditorConfiguration) {
        editor = RichEditorController(configuration: configuration)
        textView = RichEditorTextView()
        textView.frame = CGRect(x: 0, y: 0, width: 375, height: 700)
        editor.attach(to: textView)
    }

    private var blocks: [EditorBlock] { editor.documentBlocks }
    private var sources: [String] { blocks.compactMap { $0.image?.source } }
    private var image: UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { $0.fill(CGRect(x: 0, y: 0, width: 4, height: 4)) }
    }

    private func selectAll() { textView.selectedRange = NSRange(location: 0, length: textView.textStorage.length) }
    private func caretAtEnd() { textView.selectedRange = NSRange(location: textView.textStorage.length, length: 0) }

    private func paste(html: String, text: String? = nil) {
        var item: [String: Any] = ["public.html": Data(html.utf8)]
        if let text { item["public.utf8-plain-text"] = text }
        pasteboard.items = [item]
        XCTAssertTrue(editor.handlePaste(from: pasteboard))
    }

    private func type(_ string: String) {
        for character in string {
            let text = String(character)
            let range = textView.selectedRange
            guard editor.textView(textView, shouldChangeTextIn: range, replacementText: text) else { continue }
            textView.textStorage.replaceCharacters(in: range, with: NSAttributedString(string: text, attributes: textView.typingAttributes))
            textView.selectedRange = NSRange(location: range.location + (text as NSString).length, length: 0)
            editor.textViewDidChange(textView)
        }
    }

    // MARK: Defaults

    func testDefaultsAllowEverything() {
        for config in [RichEditorConfiguration.standard, .email] {
            XCTAssertEqual(config.allowedInlineFormats, Set(RichInlineFormat.allCases))
            XCTAssertTrue(config.allowsColors)
            XCTAssertFalse(config.imagesByLinkOnly)
        }
        XCTAssertEqual(RichEditorTool.allCases.filter { !RichEditorConfiguration.standard.offers($0) }, [])
    }

    // MARK: "/" menu

    func testSlashMenu() {
        let all = RichEditorCommand.catalog(.standard)
        XCTAssertEqual(all.filter { $0.section == "Color" }.count, RichColor.allCases.count * 2 - 1)
        XCTAssertEqual(all.filter { $0.section == "Media" }.map(\.action), [.block(.image), .imageFromURL])

        let limited = RichEditorCommand.catalog(Self.markdownOnly)
        XCTAssertFalse(limited.contains { $0.section == "Color" })
        XCTAssertEqual(limited.filter { $0.section == "Media" }.map(\.action), [.imageFromURL])
        XCTAssertEqual(RichEditorCommand.filter(limited, query: "colour").map(\.id), [])

        // Nothing but these commands (and the disallowed blocks) is gone.
        let gone = all.filter { command in !limited.contains(command) }
        XCTAssertTrue(gone.allSatisfy {
            $0.section == "Color" || [.block(.image), .block(.toggle), .block(.callout)].contains($0.action)
        })

        // No images at all: no link command either.
        var none = Self.markdownOnly
        none.allowedBlocks.remove(.image)
        XCTAssertFalse(RichEditorCommand.catalog(none).contains { $0.section == "Media" })
    }

    // MARK: Menus and toolbars

    private func titles(_ element: UIMenuElement) -> [String] {
        [element.title] + ((element as? UIMenu)?.children.flatMap(titles) ?? [])
    }

    func testBlockHandleMenu() {
        editor.load(.plain("a"))
        XCTAssertTrue(titles(EditorMenus.block(editor, info: BlockInfo())).contains("Color"))

        use(Self.markdownOnly)
        editor.load(.plain("a"))
        let limited = titles(EditorMenus.block(editor, info: BlockInfo()))
        XCTAssertFalse(limited.contains("Color"))
        XCTAssertTrue(limited.contains("Turn into"))
    }

    private func visibleButtons(_ view: UIView) -> [String] {
        guard !view.isHidden else { return [] }
        if let button = view as? UIButton { return [button.accessibilityLabel ?? ""] }
        return view.subviews.flatMap(visibleButtons)
    }

    func testSelectionToolbar() {
        let toolbar = EditorSelectionToolbar()
        toolbar.update(editor)
        XCTAssertEqual(visibleButtons(toolbar), ["Turn into", "Bold", "Italic", "Underline", "Strikethrough", "Code", "Link", "Color"])
        let width = toolbar.intrinsicContentSize.width

        // The same bar follows a configuration change, both ways.
        editor.configuration = Self.markdownOnly
        toolbar.update(editor)
        XCTAssertEqual(visibleButtons(toolbar), ["Turn into", "Bold", "Italic", "Strikethrough", "Code", "Link"])
        XCTAssertLessThan(toolbar.intrinsicContentSize.width, width)

        editor.configuration = .standard
        toolbar.update(editor)
        XCTAssertEqual(visibleButtons(toolbar).count, 8)
        XCTAssertEqual(toolbar.intrinsicContentSize.width, width)
    }

    func testFormatBar() {
        let config = Self.markdownOnly
        XCTAssertEqual(RichEditorTool.allCases.filter { !config.offers($0) }, [.underline, .color, .toggle])
        XCTAssertTrue(config.offers(.image), "asks for a link")
    }

    // MARK: Keyboard

    private var keyTitles: [String] { (textView.keyCommands ?? []).map(\.title) }

    func testKeyCommands() {
        let all = keyTitles
        XCTAssertTrue(all.contains("Underline"))
        use(Self.markdownOnly)
        XCTAssertEqual(keyTitles, all.filter { $0 != "Underline" })

        editor.configuration.allowedInlineFormats = []
        let formats = ["Bold", "Italic", "Underline", "Strikethrough", "Inline Code", "Link"]
        XCTAssertEqual(keyTitles, all.filter { !formats.contains($0) })
    }

    func testSystemUnderlineAction() {
        use(Self.markdownOnly)
        textView.allowsEditingTextAttributes = true      // what makes UIKit offer it
        editor.load(.plain("text"))
        selectAll()
        XCTAssertFalse(textView.canPerformAction(#selector(UIResponder.toggleUnderline(_:)), withSender: nil))
    }

    // MARK: Commands

    func testUnderlineCanBeRemovedButNotAdded() {
        editor.load(.markdown("plain"))
        selectAll()
        editor.toggle(.underline)
        XCTAssertEqual(editor.markdown, "<u>plain</u>")

        use(Self.markdownOnly)
        editor.load(.markdown("plain"))
        selectAll()
        editor.toggle(.underline)
        XCTAssertEqual(editor.markdown, "plain")
        editor.toggle(.bold)
        XCTAssertEqual(editor.markdown, "**plain**")

        editor.load(.markdown("<u>old</u>"))
        selectAll()
        editor.toggle(.underline)
        XCTAssertEqual(editor.markdown, "old")
    }

    func testColorsCanBeRemovedButNotAdded() {
        let colored = "<p><span data-color=\"red\">a</span></p>"
        use(Self.markdownOnly)
        editor.load(.plain("a"))
        selectAll()
        editor.setTextColor(.red)
        editor.setHighlight(.yellow)
        editor.setBlockColor(.red)
        editor.setBlockColor(.red, background: true)
        XCTAssertEqual(editor.textColor, .default)
        XCTAssertEqual(editor.highlight, .default)
        XCTAssertFalse(editor.html.contains("data-color"))

        editor.load(.html(colored))
        XCTAssertTrue(editor.html.contains("data-color=\"red\""), "loaded colors stay")
        selectAll()
        editor.setTextColor(.default)
        XCTAssertFalse(editor.html.contains("data-color"))
    }

    func testInlineShortcutsFollowAllowedFormats() {
        type("**a** ")
        XCTAssertEqual(editor.markdown.trimmingCharacters(in: .whitespaces), "**a**")

        use(.standard)
        editor.configuration.allowedInlineFormats = [.italic]
        type("**a** ")
        XCTAssertEqual(textView.textStorage.string, "**a** ")
        type("*b* ")
        XCTAssertEqual(textView.textStorage.string, "**a** b ")
    }

    func testLinksNotAllowed() {
        editor.configuration.allowedInlineFormats.remove(.link)
        pasteboard.string = "https://example.com"
        XCTAssertTrue(editor.handlePaste(from: pasteboard))
        XCTAssertEqual(textView.textStorage.string, "https://example.com")
        selectAll()
        XCTAssertNil(editor.selectedLink)
        editor.setLink(URL(string: "https://example.com"))
        XCTAssertNil(editor.selectedLink)
    }

    // MARK: Paste: formats

    private static let formatted = "<p>a <u>b</u> <b>c</b> <span style=\"color:#E03E3E\" data-color=\"red\">d</span> <mark>e</mark></p>"

    func testPasteKeepsFormatsByDefault() {
        paste(html: Self.formatted)
        XCTAssertEqual(editor.markdown, "a <u>b</u> **c** d e")
        XCTAssertTrue(editor.html.contains("data-color=\"red\""))
        XCTAssertTrue(editor.html.contains("data-highlight=\"yellow\""))
    }

    func testPasteDropsFormatsThatAreOff() {
        use(Self.markdownOnly)
        paste(html: Self.formatted + "<table border=\"1\"><tr><th><u>h</u></th></tr><tr><td><mark>x</mark></td></tr></table>")
        XCTAssertEqual(textView.textStorage.string.prefix(9), "a b c d e")
        XCTAssertTrue(editor.markdown.contains("**c**"))
        XCTAssertTrue(editor.markdown.contains("h"))
        for tag in ["<u>", "data-color", "data-highlight"] { XCTAssertFalse(editor.html.contains(tag), tag) }
    }

    // MARK: Paste: images

    func testPastedPictures() {
        pasteboard.image = image
        XCTAssertTrue(editor.handlePaste(from: pasteboard))
        XCTAssertEqual(sources.count, 1)
        XCTAssertTrue(sources[0].hasPrefix("data:image/"))
        XCTAssertTrue(editor.canPasteImages(from: pasteboard))

        use(Self.markdownOnly)
        editor.load(.markdown("text"))
        XCTAssertTrue(editor.handlePaste(from: pasteboard), "handled, so UIKit doesn't paste it either")
        XCTAssertEqual(editor.markdown, "text")
        XCTAssertFalse(editor.canPasteImages(from: pasteboard))
    }

    func testPictureBesideTextKeepsTheText() {
        use(Self.markdownOnly)
        let png = image.pngData()!
        // One item with both, and two items (the picture first).
        for items in [[["public.png": png, "public.utf8-plain-text": "caption"]],
                      [["public.png": png], ["public.utf8-plain-text": "caption"]]] as [[[String: Any]]] {
            editor.clear()
            pasteboard.items = items
            XCTAssertTrue(editor.canPasteImages(from: pasteboard))
            XCTAssertTrue(editor.handlePaste(from: pasteboard))
            XCTAssertEqual(editor.markdown, "caption")
        }
    }

    private static let mixed = "<p>one</p><img src=\"\(picture)\" alt=\"p\"><p>two</p><img src=\"\(link)\" alt=\"l\">"
        + "<img src=\"cid:1\"><img src=\"blob:https://x.com/1\"><p>three</p>"

    func testPastedHTMLWithPictures() {
        paste(html: Self.mixed)
        XCTAssertEqual(sources, [Self.picture, Self.link, "cid:1", "blob:https://x.com/1"])

        use(Self.markdownOnly)
        paste(html: Self.mixed)
        XCTAssertEqual(sources, [Self.link])
        XCTAssertEqual(blocks.filter { $0.info.type == .paragraph }.map(\.text), ["one", "two", "three"])
    }

    func testPicturesInsideTablesAndTogglesAreLeftOut() {
        var config = Self.markdownOnly
        config.allowedBlocks = Set(RichBlockType.allCases)
        use(config)
        paste(html: "<table border=\"1\"><tr><th>h</th></tr><tr><td>x<img src=\"\(Self.picture)\"><img src=\"\(Self.link)\"></td></tr></table>"
            + "<details><summary>s</summary><p>in</p><img src=\"\(Self.picture)\"></details>")
        XCTAssertFalse(editor.html.contains("data:image"))
        XCTAssertTrue(editor.html.contains(Self.link))
        for text in ["h", "x", "s", "in"] { XCTAssertTrue(editor.plainText.contains(text), text) }
    }

    func testPictureOnlyHTMLFallsBackToItsText() {
        use(Self.markdownOnly)
        let html = "<img src=\"\(Self.picture)\">"
        paste(html: html, text: "caption")
        XCTAssertEqual(editor.markdown, "caption")
        // The editor's own placeholder for a picture isn't text.
        editor.clear()
        paste(html: html, text: "[Image]")
        XCTAssertEqual(editor.markdown, "")
    }

    /// Cut and paste inside the editor, through the HTML that copying writes.
    func testLinkedImageSurvivesCutAndPaste() {
        for config in [RichEditorConfiguration.standard, Self.markdownOnly] {
            for source in [Self.link, "images/a%20b.png"] {
                use(config)
                let markdown = "before\n\n![alt](\(source))\n\nafter"
                editor.load(.markdown(markdown))
                selectAll()
                let copied = textView.textStorage.attributedSubstring(from: textView.selectedRange)
                editor.clear()
                paste(html: RichEditorSerializer.html(from: copied), text: RichEditorSerializer.plainText(from: copied))
                XCTAssertEqual(sources, [source])
                XCTAssertEqual(editor.markdown, markdown)
            }
        }
    }

    // MARK: Inserting images

    func testInsertImage() {
        let url = URL(string: Self.link)!
        editor.insertImage(image)
        editor.insertImage(url: url)
        XCTAssertEqual(sources.count, 2)

        use(Self.markdownOnly)
        editor.imageUploader = { _ in XCTFail("nothing to upload"); return url }
        editor.insertImage(image)
        editor.insertImage(url: URL(string: Self.picture)!)
        XCTAssertEqual(sources, [])
        editor.insertImage(url: url, alt: "a")
        XCTAssertEqual(sources, [Self.link])
        XCTAssertEqual(editor.pendingImageUploads, 0)
    }

    /// Drops go through UIKit, which hands the items to `paste(itemProviders:)`.
    /// The editor takes text only, so a picture never gets in that way.
    func testDroppedPictures() async throws {
        for config in [RichEditorConfiguration.standard, Self.markdownOnly] {
            use(config)
            XCTAssertFalse(textView.canPaste([NSItemProvider(object: image)]))
            let both = [NSItemProvider(object: image), NSItemProvider(object: "caption" as NSString)]
            XCTAssertTrue(textView.canPaste(both))
            textView.paste(itemProviders: both)
            for _ in 0..<50 where textView.textStorage.length == 0 { try await Task.sleep(nanoseconds: 50_000_000) }
            XCTAssertEqual(textView.textStorage.string, "caption")
            XCTAssertEqual(sources, [])
        }
    }

    // MARK: Presented prompts

    private final class Presenter: UIViewController {
        var shown: UIViewController?
        override func present(_ controller: UIViewController, animated: Bool, completion: (() -> Void)? = nil) { shown = controller }
    }

    /// What `command` presents (caught, not shown).
    private func presented(by command: (RichEditorController) -> Void) -> UIViewController? {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 375, height: 700))
        let root = Presenter()
        window.rootViewController = root
        window.addSubview(textView)
        command(editor)
        textView.removeFromSuperview()
        return root.shown
    }

    func testImageCommandAsksForALink() {
        use(Self.markdownOnly)
        XCTAssertTrue(presented { $0.setBlock(.image) } is UIAlertController)
        XCTAssertNil(presented { $0.presentColorPicker(background: false) })
        use(.standard)
        XCTAssertTrue(presented { $0.setBlock(.image) } is PHPickerViewController)
        XCTAssertTrue(presented { $0.presentColorPicker(background: false) } is UIColorPickerViewController)
    }

    // MARK: Existing content

    private static let existing = """
    # Title

    An <u>underlined</u> word, <span style="color:red">red</span> and <mark>marked</mark>.

    <span style="color: red">A red line</span>

    ![linked](https://example.com/a.png)

    ![embedded](data:image/png;base64,iVBORw0KGgo=)

    Inline ![x](images/x.png) picture

    | a | b |
    |---|:-:|
    | <u>c</u> | d |

    last
    """ + "\n"

    func testUneditedFileRoundTrips() {
        for config in [RichEditorConfiguration.standard, Self.markdownOnly] {
            for text in [Self.existing, Self.existing.replacingOccurrences(of: "\n", with: "\r\n")] {
                use(config)
                editor.load(.markdown(text))
                textView.layoutIfNeeded()
                XCTAssertEqual(Data(editor.markdown.utf8), Data(text.utf8))
            }
        }
    }

    func testEditingElsewhereKeepsExistingFormats() {
        use(Self.markdownOnly)
        editor.load(.markdown(Self.existing))
        let last = (textView.textStorage.string as NSString).range(of: "last")
        textView.selectedRange = NSRange(location: NSMaxRange(last), length: 0)
        type("!")
        XCTAssertEqual(editor.markdown, Self.existing.replacingOccurrences(of: "last", with: "last!"))

        // In the same paragraph, too.
        editor.load(.markdown("An <u>underlined</u> word"))
        caretAtEnd()
        type("!")
        XCTAssertEqual(editor.markdown, "An <u>underlined</u> word!")
    }

    // MARK: Tables

    func testCellsFollowTheDocument() throws {
        editor.load(.markdown("| a |\n|---|\n| b |\n"))
        textView.layoutIfNeeded()
        let cell = try XCTUnwrap(textView.tableViews.values.first?.cells.first?.first)
        XCTAssertTrue(cell.configuration.allowsColors)
        editor.configuration = Self.markdownOnly
        XCTAssertFalse(cell.configuration.allowsColors)
        XCTAssertTrue(cell.configuration.imagesByLinkOnly)
        XCTAssertFalse(cell.configuration.allowedInlineFormats.contains(.underline))
        XCTAssertFalse(cell.configuration.allowedBlocks.contains(.table), "cell limits stay")
        XCTAssertFalse((cell.textView?.keyCommands ?? []).contains { $0.title == "Underline" })
    }
}
