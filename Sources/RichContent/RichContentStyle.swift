import UIKit

/// Visual settings shared by every renderer. All colors default to dynamic
/// system colors, so light / dark mode work without re-rendering native text.
public struct RichContentStyle: Hashable {

    public enum HTMLRendering: Hashable {
        /// Native text for simple HTML; web view for tables, images, media.
        case automatic
        /// Always `NSAttributedString` (fast, selectable, no images).
        case native
        /// Always a sandboxed `WKWebView`.
        case web
    }

    // Text
    public var font: UIFont = .preferredFont(forTextStyle: .body)
    public var textColor: UIColor = .label
    public var secondaryTextColor: UIColor = .secondaryLabel
    public var linkColor: UIColor = .tintColor
    public var codeFont: UIFont = .monospacedSystemFont(
        ofSize: UIFont.preferredFont(forTextStyle: .body).pointSize * 0.9, weight: .regular)
    public var codeBackgroundColor: UIColor = .secondarySystemBackground
    /// Heading fonts by level (1 to 6), size included, for the editor and
    /// Markdown in the viewer. A level without one keeps the default: `font`,
    /// larger and bold. Set with `setHeadingFont` to follow Dynamic Type.
    /// The editor shows levels 4 to 6 like level 3 unless they have a font.
    public var headingFonts: [Int: UIFont] = [:]

    // Spacing
    public var lineSpacing: CGFloat = 2
    public var paragraphSpacing: CGFloat = 8
    public var listIndent: CGFloat = 20

    // Quotes ("> " lines, <blockquote>, markdown quotes)
    public var quoteBarColor: UIColor = .separator
    public var quoteBarWidth: CGFloat = 2
    /// Horizontal step per quote level (bar + gap).
    public var quoteIndent: CGFloat = 12
    public var dimsQuotedText: Bool = true

    // Padding
    public enum WebPadding: Hashable {
        /// Pad simple HTML like text; let designed emails (newsletters with
        /// layout tables / backgrounds) run edge to edge with their own margins.
        case automatic
        case always
        case never
    }
    /// Left / right padding around content.
    public var horizontalPadding: CGFloat = 0
    /// Top / bottom padding around the whole content.
    public var verticalPadding: CGFloat = 0
    public var webPadding: WebPadding = .automatic
    /// Editor only: left / right margin, used exactly as given on both sides.
    /// `nil` (default) uses `horizontalPadding`, widened to fit the block
    /// handle (⋮⋮) when it is shown.
    public var editorHorizontalPadding: CGFloat?

    // Behaviour
    /// Web view only: also apply `font` to HTML that declares its own fonts
    /// (newsletters). Off keeps the sender's design; `font` is still the default.
    public var forcesBaseFontInWebContent: Bool = false
    public var htmlRendering: HTMLRendering = .automatic
    /// Replace the fonts / near-black colors HTML brings with this style's,
    /// so emails match the app and follow dark mode.
    public var normalizesHTMLFonts: Bool = true
    /// Web view only: load remote images, fonts and CSS. On by default; turn
    /// off for untrusted mail to block tracking pixels and remote fonts / CSS.
    public var allowsRemoteContent: Bool = true
    public var detectsLinks: Bool = true
    /// Keep single newlines in Markdown as line breaks (email-style text).
    public var preservesMarkdownLineBreaks: Bool = true

    // Markdown documents (off by default; `.markdownDocument` turns them on)
    /// Markdown: show `- [ ]` / `- [x]` list items with a round checkbox
    /// instead of the brackets. Set `RichContentTextView.onToggleTask` (or
    /// `.onToggleTask` in SwiftUI) to make them tappable.
    public var showsTaskCheckboxes: Bool = false
    /// Markdown: draw tables as a grid with cell borders, a bold header row
    /// and column alignment. Wide tables scroll sideways. Off keeps tab-separated rows.
    public var showsTableGrids: Bool = false
    /// Editor: draw to-dos with the viewer's round checkbox, filled with
    /// `checkboxColor` when checked. Off keeps the square in `linkColor`.
    public var usesRoundEditorCheckboxes: Bool = false
    /// Fill of a checked round checkbox (viewer, and editor with
    /// `usesRoundEditorCheckboxes`).
    public var checkboxColor: UIColor = .tintColor
    /// Tick of a checked round checkbox (viewer and editor). The default is
    /// white in light mode and black in dark mode; `.white` keeps it white.
    public var checkboxCheckmarkColor: UIColor = .systemBackground
    /// Table borders, and the line through checked task items.
    public var tableBorderColor: UIColor = .separator
    public var tableHeaderBackgroundColor: UIColor = .secondarySystemBackground

    public init() {}

    public static var standard: RichContentStyle { RichContentStyle() }

    /// Uses a custom base font everywhere (native text, Markdown headings,
    /// HTML, web view). Bold / italic come from the same family's faces.
    /// - Parameters:
    ///   - font: e.g. `UIFont(name: "Inter-Regular", size: 16)!`
    ///   - textStyle: Dynamic Type style to scale with.
    ///   - scalesWithDynamicType: pass `false` for a fixed size.
    public mutating func setFont(_ font: UIFont,
                                 relativeTo textStyle: UIFont.TextStyle = .body,
                                 scalesWithDynamicType: Bool = true) {
        self.font = scalesWithDynamicType
            ? UIFontMetrics(forTextStyle: textStyle).scaledFont(for: font)
            : font
    }

    /// Same as `setFont`, for a monospaced code font.
    public mutating func setCodeFont(_ font: UIFont,
                                     relativeTo textStyle: UIFont.TextStyle = .body,
                                     scalesWithDynamicType: Bool = true) {
        self.codeFont = scalesWithDynamicType
            ? UIFontMetrics(forTextStyle: textStyle).scaledFont(for: font)
            : font
    }

    /// Uses a custom font, at its own size, for headings of one level in the
    /// editor and in Markdown. Bold / italic inside the heading come from the
    /// same family, at the same width; a family without them keeps `font`.
    /// - Parameters:
    ///   - level: 1 to 6; other levels are ignored.
    ///   - textStyle: Dynamic Type style to scale with. `nil` picks the title
    ///     style of the level; those grow less than body text, so large
    ///     headings still fit at accessibility sizes.
    ///   - scalesWithDynamicType: pass `false` for a fixed size.
    public mutating func setHeadingFont(_ font: UIFont, level: Int,
                                        relativeTo textStyle: UIFont.TextStyle? = nil,
                                        scalesWithDynamicType: Bool = true) {
        guard (1...6).contains(level) else { return }
        let defaults: [UIFont.TextStyle] = [.title1, .title2, .title3, .headline, .headline, .headline]
        headingFonts[level] = scalesWithDynamicType
            ? UIFontMetrics(forTextStyle: textStyle ?? defaults[level - 1]).scaledFont(for: font)
            : font
    }

    /// Returns a copy with a custom base font.
    public func font(_ font: UIFont, relativeTo textStyle: UIFont.TextStyle = .body) -> RichContentStyle {
        var copy = self
        copy.setFont(font, relativeTo: textStyle)
        return copy
    }

    /// Returns a copy with padding.
    public func padding(horizontal: CGFloat, vertical: CGFloat = 0) -> RichContentStyle {
        var copy = self
        copy.horizontalPadding = horizontal
        copy.verticalPadding = vertical
        return copy
    }

    /// Reading style for Markdown documents (notes, READMEs): checkboxes,
    /// table grids, no Markdown line breaks kept, 16 pt side padding.
    public static var markdownDocument: RichContentStyle {
        var style = RichContentStyle()
        style.showsTaskCheckboxes = true
        style.showsTableGrids = true
        style.preservesMarkdownLineBreaks = false
        style.paragraphSpacing = 10
        style.horizontalPadding = 16
        style.verticalPadding = 12
        return style
    }

    /// Compact reading style used on the email detail screen.
    public static var email: RichContentStyle {
        var style = RichContentStyle()
        style.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: .systemFont(ofSize: 16))
        style.codeFont = UIFontMetrics(forTextStyle: .body)
            .scaledFont(for: .monospacedSystemFont(ofSize: 14, weight: .regular))
        style.paragraphSpacing = 6
        style.quoteIndent = 12
        style.horizontalPadding = 16
        style.verticalPadding = 8
        return style
    }
}
