import UIKit

/// Positions of source lines, checkboxes and tables in the current text.
struct ViewerIndex {
    /// (1-based source line, character location), in text order.
    var lineAnchors: [(line: Int, location: Int)] = []
    var taskLocations: [Int] = []
    var tables: [(location: Int, attachment: RichTableGridAttachment)] = []
    var headings: Set<Int> = []

    init(_ text: NSAttributedString) {
        let full = NSRange(location: 0, length: text.length)
        text.enumerateAttribute(.richSourceLine, in: full) { value, range, _ in
            guard let line = value as? Int else { return }
            if lineAnchors.last?.line != line { lineAnchors.append((line, range.location)) }
        }
        text.enumerateAttribute(.richTaskItem, in: full) { value, range, _ in
            if value is RichTaskItem { taskLocations.append(range.location) }
        }
        text.enumerateAttribute(.attachment, in: full) { value, range, _ in
            if let table = value as? RichTableGridAttachment { tables.append((range.location, table)) }
        }
        text.enumerateAttribute(.richHeading, in: full) { value, range, _ in
            if value != nil { headings.insert(range.location) }
        }
    }

    /// The block that starts at `line`, or the one that contains it.
    func anchor(forLine line: Int) -> (line: Int, location: Int)? {
        lineAnchors.last { $0.line <= line } ?? lineAnchors.first
    }

    func line(atLocation location: Int) -> Int? {
        (lineAnchors.last { $0.location <= location } ?? lineAnchors.first)?.line
    }
}

extension NSAttributedString.Key {
    /// Marks heading paragraphs (for VoiceOver).
    static let richHeading = NSAttributedString.Key("RichContent.heading")
}

public extension RichContentTextView {

    // MARK: - Source lines

    /// Scrolls so the block that starts at `line` (1-based, in the Markdown
    /// the content was made from) is at the top. A line inside a block
    /// scrolls to that block. Scrolls this view when `isScrollEnabled`,
    /// otherwise the scroll view it sits in.
    func scrollToSourceLine(_ line: Int, animated: Bool = true) {
        guard let anchor = viewerIndex.anchor(forLine: line), let scroll = scrollContainer else { return }
        let rect = lineRect(at: anchor.location)
        let target = scroll === self ? rect : convert(rect, to: scroll)
        let inset = scroll.adjustedContentInset
        let maxY = max(-inset.top, scroll.contentSize.height + inset.bottom - scroll.bounds.height)
        let y = min(max(target.minY - inset.top, -inset.top), maxY)
        scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: y), animated: animated)
    }

    /// Source line of the first block visible at the top of the scroll
    /// view (this view when `isScrollEnabled`, otherwise the one it sits in).
    /// `nil` when the content has no source lines (not Markdown).
    var topVisibleSourceLine: Int? {
        guard !viewerIndex.lineAnchors.isEmpty, let scroll = scrollContainer else { return nil }
        let top = CGPoint(x: 0, y: scroll.contentOffset.y + scroll.adjustedContentInset.top)
        let point = scroll === self ? top : scroll.convert(top, to: self)
        return sourceLine(atY: point.y)
    }

    /// Source lines where blocks start, in order.
    var sourceLines: [Int] { viewerIndex.lineAnchors.map(\.line) }

    // MARK: - Find

    /// Shows the Find panel (needs `isFindEnabled`).
    func presentFindNavigator() {
        guard let interaction = viewerFindInteraction else { return }
        if !isFirstResponder { _ = becomeFirstResponder() }
        interaction.presentFindNavigator(showingReplace: false)
    }

    /// The Find interaction while `isFindEnabled` is on.
    var richFindInteraction: UIFindInteraction? { viewerFindInteraction }
}

extension RichContentTextView {

    var viewerIndex: ViewerIndex {
        if let cachedViewerIndex { return cachedViewerIndex }
        let index = ViewerIndex(textStorage)
        cachedViewerIndex = index
        return index
    }

    /// This view when it scrolls, otherwise the nearest scroll view around it.
    var scrollContainer: UIScrollView? {
        if isScrollEnabled { return self }
        var view = superview
        while let current = view {
            if let scroll = current as? UIScrollView, scroll.isScrollEnabled { return scroll }
            view = current.superview
        }
        return nil
    }

    func sourceLine(atY y: CGFloat) -> Int? {
        let index = viewerIndex
        guard !index.lineAnchors.isEmpty else { return nil }
        let containerY = y - textContainerInset.top
        guard containerY > 0, textStorage.length > 0 else { return index.lineAnchors.first?.line }
        layoutManager.ensureLayout(for: textContainer)
        let glyph = layoutManager.glyphIndex(for: CGPoint(x: 1, y: containerY), in: textContainer)
        let location = layoutManager.characterIndexForGlyph(at: glyph)
        return index.line(atLocation: location)
    }

    /// Line fragment (whole width) holding the character, in view coordinates.
    func lineRect(at location: Int) -> CGRect {
        guard textStorage.length > 0 else { return .zero }
        layoutManager.ensureLayout(for: textContainer)
        let glyph = layoutManager.glyphIndexForCharacter(at: min(location, textStorage.length - 1))
        let rect = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        return rect.offsetBy(dx: textContainerInset.left, dy: textContainerInset.top)
    }

    func glyphRect(_ range: NSRange) -> CGRect {
        layoutManager.ensureLayout(for: textContainer)
        let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        return layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer)
            .offsetBy(dx: textContainerInset.left, dy: textContainerInset.top)
    }

    // MARK: - Content

    /// Sets new text, keeping the scroll position, or the end in view when
    /// `keepsEndVisible` and the reader was at the end.
    func replaceText(_ text: NSAttributedString) {
        let scroll = scrollContainer
        let followEnd = keepsEndVisible && (scroll.map(Self.isNearEnd) ?? false)
        let offset = scroll === self ? contentOffset : nil

        // Same words (a re-render): Find highlights still fit.
        if textStorage.string != text.string { findSearcher.clearAllDecoratedFoundText() }
        textStorage.setAttributedString(text)
        contentDidChange()

        if followEnd, let scroll {
            Self.scrollToEnd(scroll)
            // A SwiftUI scroll view gets its new height after this layout pass.
            DispatchQueue.main.async { [weak scroll] in if let scroll { Self.scrollToEnd(scroll) } }
        } else if let offset {
            layoutIfNeeded()
            let maxY = max(-adjustedContentInset.top, contentSize.height + adjustedContentInset.bottom - bounds.height)
            contentOffset = CGPoint(x: offset.x, y: min(offset.y, maxY))
        }
    }

    /// Rebuilds what depends on the text: line anchors, tables, VoiceOver elements.
    func contentDidChange() {
        cachedViewerIndex = nil
        invalidateViewerAccessibility()
        syncTableViews()
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    static func isNearEnd(_ scroll: UIScrollView) -> Bool {
        let visibleBottom = scroll.contentOffset.y + scroll.bounds.height - scroll.adjustedContentInset.bottom
        return visibleBottom >= scroll.contentSize.height - 72
    }

    static func scrollToEnd(_ scroll: UIScrollView) {
        scroll.layoutIfNeeded()
        let inset = scroll.adjustedContentInset
        let y = max(-inset.top, scroll.contentSize.height + inset.bottom - scroll.bounds.height)
        scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: y), animated: false)
    }

    // MARK: - Tables

    func syncTableViews() {
        let tables = viewerIndex.tables
        let keep = Set(tables.map { ObjectIdentifier($0.attachment) })
        for (key, view) in tableViews where !keep.contains(key) {
            view.removeFromSuperview()
            tableViews[key] = nil
        }
        for entry in tables where tableViews[ObjectIdentifier(entry.attachment)] == nil {
            let view = RichTableView(table: entry.attachment.table)
            addSubview(view)
            tableViews[ObjectIdentifier(entry.attachment)] = view
        }
    }

    func layoutTableViews() {
        let tables = viewerIndex.tables
        guard !tables.isEmpty else { return }
        layoutManager.ensureLayout(for: textContainer)
        for entry in tables {
            guard let view = tableViews[ObjectIdentifier(entry.attachment)], entry.location < textStorage.length else { continue }
            view.frame = tableFrame(at: entry.location)
        }
    }

    func tableFrame(at location: Int) -> CGRect {
        let glyph = layoutManager.glyphIndexForCharacter(at: location)
        let fragment = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let origin = layoutManager.location(forGlyphAt: glyph)
        let size = layoutManager.attachmentSize(forGlyphAt: glyph)
        return CGRect(x: fragment.minX + origin.x + textContainerInset.left,
                      y: fragment.minY + origin.y - size.height + textContainerInset.top,
                      width: size.width, height: size.height)
    }

    func tableView(at location: Int) -> RichTableView? {
        guard let entry = viewerIndex.tables.first(where: { $0.location == location }) else { return nil }
        return tableViews[ObjectIdentifier(entry.attachment)]
    }

    // MARK: - Checkboxes

    /// The checkbox under `point`, with a 44 × 44 pt target.
    func taskItem(at point: CGPoint) -> (location: Int, item: RichTaskItem)? {
        var best: (location: Int, item: RichTaskItem, distance: CGFloat)?
        for location in viewerIndex.taskLocations {
            guard let item = textStorage.attribute(.richTaskItem, at: location, effectiveRange: nil) as? RichTaskItem
            else { continue }
            let rect = glyphRect(NSRange(location: location, length: 1))
            let target = rect.insetBy(dx: min(0, (rect.width - 44) / 2), dy: min(0, (rect.height - 44) / 2))
            guard target.contains(point) else { continue }
            let distance = hypot(point.x - rect.midX, point.y - rect.midY)
            if best == nil || distance < best!.distance { best = (location, item, distance) }
        }
        return best.map { ($0.location, $0.item) }
    }

    func canToggle(_ item: RichTaskItem) -> Bool {
        onToggleTask != nil && item.index != nil
    }

    @objc func handleTaskTap(_ recognizer: UITapGestureRecognizer) {
        guard let hit = taskItem(at: recognizer.location(in: self)) else { return }
        toggleTask(at: hit.location)
    }

    /// Flips the box on screen and tells the host.
    @discardableResult
    func toggleTask(at location: Int) -> Bool {
        guard let item = textStorage.attribute(.richTaskItem, at: location, effectiveRange: nil) as? RichTaskItem,
              let index = item.index, let handler = onToggleTask else { return false }
        let checked = !item.isChecked
        // A new object: the old one is shared with the render cache.
        textStorage.addAttribute(.richTaskItem, value: RichTaskItem(index: index, isChecked: checked),
                                 range: NSRange(location: location, length: 1))
        layoutManager.invalidateDisplay(forCharacterRange: NSRange(location: location, length: 1))
        invalidateViewerAccessibility()
        UIAccessibility.post(notification: .layoutChanged, argument: nil)
        handler(index, checked)
        return true
    }

    // MARK: - Find

    func updateFindInteraction() {
        if isFindEnabled, viewerFindInteraction == nil {
            let interaction = UIFindInteraction(sessionDelegate: findSearcher)
            addInteraction(interaction)
            viewerFindInteraction = interaction
        } else if !isFindEnabled, let interaction = viewerFindInteraction {
            interaction.dismissFindNavigator()
            removeInteraction(interaction)
            viewerFindInteraction = nil
        }
    }

    // MARK: - Accessibility

    /// Checkboxes and tables need their own elements; plain text keeps
    /// UITextView's own accessibility.
    var usesViewerAccessibility: Bool {
        !viewerIndex.taskLocations.isEmpty || !viewerIndex.tables.isEmpty
    }

    func invalidateViewerAccessibility() {
        cachedAccessibilityElements = nil
    }

    func viewerAccessibilityElements() -> [Any] {
        if let cachedAccessibilityElements { return cachedAccessibilityElements }
        var elements: [Any] = []
        let string = textStorage.string as NSString
        var location = 0
        while location < string.length {
            let paragraph = string.paragraphRange(for: NSRange(location: location, length: 0))
            location = NSMaxRange(paragraph)
            if let table = viewerIndex.tables.first(where: { NSLocationInRange($0.location, paragraph) }),
               let view = tableViews[ObjectIdentifier(table.attachment)] {
                elements.append(view)
                continue
            }
            let text = Self.spokenText(string.substring(with: paragraph))
            guard !text.isEmpty else { continue }
            let element: RichTextElement
            if let taskLocation = viewerIndex.taskLocations.first(where: { NSLocationInRange($0, paragraph) }),
               let item = textStorage.attribute(.richTaskItem, at: taskLocation, effectiveRange: nil) as? RichTaskItem {
                element = RichTaskElement(textView: self, location: taskLocation, item: item)
            } else {
                element = RichTextElement(accessibilityContainer: self)
                if viewerIndex.headings.contains(paragraph.location) { element.accessibilityTraits = .header }
                if textStorage.attribute(.link, at: paragraph.location, longestEffectiveRange: nil, in: paragraph) != nil {
                    element.accessibilityTraits.insert(.link)
                }
            }
            element.accessibilityLabel = text
            element.textRange = paragraph
            elements.append(element)
        }
        cachedAccessibilityElements = elements
        return elements
    }

    static func spokenText(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{FFFC}", with: "")
            .replacingOccurrences(of: "\u{2028}", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// One paragraph of text, framed live from the layout.
class RichTextElement: UIAccessibilityElement {
    var textRange = NSRange(location: 0, length: 0)

    override var accessibilityFrameInContainerSpace: CGRect {
        get {
            guard let view = accessibilityContainer as? RichContentTextView else { return .zero }
            var range = textRange
            while range.length > 0, let last = (view.textStorage.string as NSString).substring(with: range).last, last.isNewline {
                range.length -= 1
            }
            return view.glyphRect(range)
        }
        set {}
    }
}

/// A checkbox paragraph: "<text>, Checkbox, checked".
final class RichTaskElement: RichTextElement {
    private let location: Int

    init(textView: RichContentTextView, location: Int, item: RichTaskItem) {
        self.location = location
        super.init(accessibilityContainer: textView)
        accessibilityValue = item.isChecked ? "Checkbox, checked" : "Checkbox, not checked"
        if textView.canToggle(item) {
            accessibilityTraits = .button
            accessibilityHint = item.isChecked ? "Double-tap to uncheck." : "Double-tap to check."
        }
    }

    override func accessibilityActivate() -> Bool {
        (accessibilityContainer as? RichContentTextView)?.toggleTask(at: location) ?? false
    }
}
