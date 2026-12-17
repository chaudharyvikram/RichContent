import UIKit

/// TextKit 1 layout manager that draws a vertical bar per quote level for
/// text tagged with `.richQuoteDepth`.
class QuoteBarLayoutManager: NSLayoutManager {
    var barColor: UIColor = .separator
    var barWidth: CGFloat = 2
    var levelIndent: CGFloat = 12
    var checkboxColor: UIColor = .tintColor
    var checkboxBorderColor: UIColor = .secondaryLabel
    var checkmarkColor: UIColor = .systemBackground

    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: CGPoint) {
        super.drawGlyphs(forGlyphRange: glyphsToShow, at: origin)
        guard let storage = textStorage, let container = textContainers.first else { return }
        let characters = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        storage.enumerateAttribute(.richTaskItem, in: characters) { value, range, _ in
            guard let item = value as? RichTaskItem else { return }
            let glyphs = self.glyphRange(forCharacterRange: NSRange(location: range.location, length: 1), actualCharacterRange: nil)
            var rect = self.boundingRect(forGlyphRange: glyphs, in: container).offsetBy(dx: origin.x, dy: origin.y)
            let side = min(rect.width, rect.height)
            rect = CGRect(x: rect.minX, y: rect.midY - side / 2, width: side, height: side)
            self.drawCheckbox(in: rect, checked: item.isChecked)
        }
    }

    private func drawCheckbox(in rect: CGRect, checked: Bool) {
        let line = max(1.5, rect.width / 12)
        let circle = UIBezierPath(ovalIn: rect.insetBy(dx: line / 2, dy: line / 2))
        guard checked else {
            circle.lineWidth = line
            checkboxBorderColor.setStroke()
            circle.stroke()
            return
        }
        checkboxColor.setFill()
        UIBezierPath(ovalIn: rect).fill()
        let check = UIBezierPath()
        check.move(to: CGPoint(x: rect.minX + rect.width * 0.29, y: rect.minY + rect.height * 0.52))
        check.addLine(to: CGPoint(x: rect.minX + rect.width * 0.44, y: rect.minY + rect.height * 0.67))
        check.addLine(to: CGPoint(x: rect.minX + rect.width * 0.72, y: rect.minY + rect.height * 0.36))
        check.lineWidth = max(1.5, rect.width / 9)
        check.lineCapStyle = .round
        check.lineJoinStyle = .round
        checkmarkColor.setStroke()
        check.stroke()
    }

    /// Find matches to paint (UIKit has no temporary attributes).
    var findHighlights: [NSRange: UIColor] = [:]

    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: CGPoint) {
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
        guard let storage = textStorage, let container = textContainers.first else { return }

        for (range, color) in findHighlights where NSMaxRange(range) <= storage.length {
            let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            guard NSIntersectionRange(glyphs, glyphsToShow).length > 0 else { continue }
            color.setFill()
            enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                                    in: container) { rect, _ in
                UIBezierPath(roundedRect: rect.offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: -1, dy: 0),
                             cornerRadius: 3).fill()
            }
        }

        let characters = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        barColor.setFill()

        storage.enumerateAttribute(.richQuoteDepth, in: characters) { value, range, _ in
            guard let depth = value as? Int, depth > 0 else { return }
            let glyphs = self.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            var minY = CGFloat.greatestFiniteMagnitude
            var maxY: CGFloat = 0
            self.enumerateLineFragments(forGlyphRange: glyphs) { rect, _, _, _, _ in
                minY = min(minY, rect.minY)
                maxY = max(maxY, rect.maxY)
            }
            guard minY < maxY else { return }
            for level in 0..<depth {
                let x = origin.x + container.lineFragmentPadding + CGFloat(level) * self.levelIndent
                UIRectFill(CGRect(x: x, y: origin.y + minY, width: self.barWidth, height: maxY - minY))
            }
        }
    }
}

/// TextKit 1 stack shared by the viewer and the editor.
///
/// IMPORTANT: the caller must keep a strong reference to the returned
/// storage. In TextKit 1 the storage owns the layout manager, the layout
/// manager owns the container, and the text view only retains the
/// container, so nothing else keeps the storage alive. Without it the
/// storage is freed: `attributedText` becomes nil and text never shows.
enum TextKitStack {
    static func make<L: NSLayoutManager>(_ layoutManager: L) -> (NSTextStorage, L, NSTextContainer) {
        let storage = NSTextStorage()
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        layoutManager.addTextContainer(container)
        return (storage, layoutManager, container)
    }
}

/// Read-only, selectable, self-sizing text view for rendered rich content.
/// Use directly from UIKit, or via `RichContentView` in SwiftUI.
public final class RichContentTextView: UITextView {

    /// Strong reference: keeps the TextKit 1 stack alive (see `TextKitStack`).
    private let richTextStorage: NSTextStorage
    private let quoteLayoutManager: QuoteBarLayoutManager

    public var richStyle: RichContentStyle {
        didSet { applyStyle() }
    }

    /// Called when a link is tapped. `nil` opens it with the system.
    public var onOpenURL: ((URL) -> Void)?

    /// Called when the reader taps a task checkbox (needs
    /// `richStyle.showsTaskCheckboxes`), with the item's 0-based index among
    /// the document's `- [ ]` / `- [x]` lines and the new checked value.
    /// Update the Markdown and set the content again: the viewer only
    /// flips the box on screen. `nil` (default): checkboxes can't be tapped.
    public var onToggleTask: ((_ index: Int, _ isChecked: Bool) -> Void)? {
        didSet { invalidateViewerAccessibility() }
    }

    /// Turns on the system Find panel (⌘F, `presentFindNavigator()`). It
    /// searches the text and the cells of table grids.
    public var isFindEnabled: Bool = false {
        didSet { if isFindEnabled != oldValue { updateFindInteraction() } }
    }

    /// When new content is set while the end is in view (within 72 pt of the
    /// bottom), scroll to the new end, e.g. a live preview next to an editor.
    /// Off, or when the reader is further up, the scroll position is kept.
    public var keepsEndVisible: Bool = false

    // Viewer state (see RichContentTextView+Viewer.swift)
    var viewerFindInteraction: UIFindInteraction?
    lazy var findSearcher = RichFindSearcher(owner: self)
    /// Text views searched together (SwiftUI blocks of one document).
    var findViews: () -> [RichContentTextView] = { [] }
    var tableViews: [ObjectIdentifier: RichTableView] = [:]
    var cachedViewerIndex: ViewerIndex?
    var cachedAccessibilityElements: [Any]?
    lazy var taskTapRecognizer: UITapGestureRecognizer = {
        UITapGestureRecognizer(target: self, action: #selector(handleTaskTap(_:)))
    }()

    public init(style: RichContentStyle = .standard) {
        let (storage, layoutManager, container) = TextKitStack.make(QuoteBarLayoutManager())
        self.richTextStorage = storage
        self.quoteLayoutManager = layoutManager
        self.richStyle = style
        super.init(frame: .zero, textContainer: container)

        isEditable = false
        isSelectable = true
        isScrollEnabled = false
        backgroundColor = .clear
        textContainerInset = .zero
        dataDetectorTypes = []
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setContentHuggingPriority(.defaultHigh, for: .vertical)
        delegate = self
        addGestureRecognizer(taskTapRecognizer)
        findViews = { [weak self] in self.map { [$0] } ?? [] }
        applyStyle()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// Shows any `RichContent` that renders natively (HTML is imported natively).
    public func setContent(_ content: RichContent) {
        replaceText(RichContentRenderer.attributedString(for: content, style: richStyle))
    }

    // MARK: Viewer overrides (see RichContentTextView+Viewer.swift)

    /// Hosts may still set text directly (1.1 style).
    public override var attributedText: NSAttributedString! {
        didSet { contentDidChange() }
    }

    public override var text: String! {
        didSet { contentDidChange() }
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        layoutTableViews()
    }

    public override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard recognizer === taskTapRecognizer else { return super.gestureRecognizerShouldBegin(recognizer) }
        guard let hit = taskItem(at: recognizer.location(in: self)) else { return false }
        return canToggle(hit.item)
    }

    public override var isAccessibilityElement: Bool {
        get { usesViewerAccessibility ? false : super.isAccessibilityElement }
        set { super.isAccessibilityElement = newValue }
    }

    public override var accessibilityElements: [Any]? {
        get { usesViewerAccessibility ? viewerAccessibilityElements() : super.accessibilityElements }
        set { super.accessibilityElements = newValue }
    }

    public override func find(_ sender: Any?) {
        if viewerFindInteraction != nil { presentFindNavigator() } else { super.find(sender) }
    }

    public override func findNext(_ sender: Any?) {
        if let interaction = viewerFindInteraction { interaction.findNext() } else { super.findNext(sender) }
    }

    public override func findPrevious(_ sender: Any?) {
        if let interaction = viewerFindInteraction { interaction.findPrevious() } else { super.findPrevious(sender) }
    }

    public override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if viewerFindInteraction != nil,
           action == #selector(find(_:)) || action == #selector(findNext(_:)) || action == #selector(findPrevious(_:)) {
            return true
        }
        return super.canPerformAction(action, withSender: sender)
    }

    func setFindHighlight(_ color: UIColor?, range: NSRange) {
        quoteLayoutManager.findHighlights[range] = color
        quoteLayoutManager.invalidateDisplay(forCharacterRange: range)
    }

    func clearFindHighlights() {
        guard !quoteLayoutManager.findHighlights.isEmpty else { return }
        quoteLayoutManager.findHighlights.removeAll()
        quoteLayoutManager.invalidateDisplay(forCharacterRange: NSRange(location: 0, length: textStorage.length))
    }

    private func applyStyle() {
        quoteLayoutManager.barColor = richStyle.quoteBarColor
        quoteLayoutManager.barWidth = richStyle.quoteBarWidth
        quoteLayoutManager.levelIndent = richStyle.quoteIndent
        quoteLayoutManager.checkboxColor = richStyle.checkboxColor
        quoteLayoutManager.checkboxBorderColor = richStyle.secondaryTextColor
        linkTextAttributes = [.foregroundColor: richStyle.linkColor]
        setNeedsDisplay()
    }
}

extension RichContentTextView: UITextViewDelegate {

    @available(iOS 17.0, *)
    public func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
        guard case .link(let url) = textItem.content, let handler = onOpenURL else { return defaultAction }
        return UIAction { _ in handler(url) }
    }

    // iOS 16
    public func textView(_ textView: UITextView, shouldInteractWith URL: URL, in characterRange: NSRange, interaction: UITextItemInteraction) -> Bool {
        guard interaction == .invokeDefaultAction, let handler = onOpenURL else { return true }
        handler(URL)
        return false
    }
}
