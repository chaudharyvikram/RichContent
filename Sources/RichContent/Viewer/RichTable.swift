import UIKit

/// A Markdown table, kept as cells so the viewer can draw it as a grid.
final class RichTable {
    var alignments: [NSTextAlignment]
    /// Row 0 is the header row.
    var rows: [[NSAttributedString]]
    let style: RichContentStyle

    init(alignments: [NSTextAlignment], rows: [[NSAttributedString]], style: RichContentStyle) {
        self.alignments = alignments
        self.rows = rows
        self.style = style
    }

    var columnCount: Int { max(alignments.count, rows.map(\.count).max() ?? 0) }

    func cell(_ row: Int, _ column: Int) -> NSAttributedString {
        guard row < rows.count, column < rows[row].count else { return NSAttributedString() }
        return rows[row][column]
    }

    func alignment(_ column: Int) -> NSTextAlignment {
        column < alignments.count ? alignments[column] : .natural
    }

    /// Cell text as drawn: alignment and the header's font applied.
    func displayText(_ row: Int, _ column: Int) -> NSAttributedString {
        let text = NSMutableAttributedString(attributedString: cell(row, column))
        let full = NSRange(location: 0, length: text.length)
        let p = NSMutableParagraphStyle()
        p.alignment = alignment(column)
        p.lineBreakMode = .byWordWrapping
        text.addAttribute(.paragraphStyle, value: p, range: full)
        if row == 0 {
            text.enumerateAttribute(.font, in: full) { value, range, _ in
                let font = (value as? UIFont) ?? style.font
                text.addAttribute(.font, value: font.withSize(font.pointSize * 0.92).adding(.traitBold), range: range)
            }
        }
        return text
    }

    // MARK: Layout

    struct Layout: Equatable {
        var columnWidths: [CGFloat]
        var rowHeights: [CGFloat]
        var size: CGSize
    }

    var padding: (horizontal: CGFloat, vertical: CGFloat) {
        (ceil(style.font.pointSize * 0.8), ceil(style.font.pointSize * 0.55))
    }

    private var cachedLayout: (width: CGFloat, layout: Layout)?

    /// Columns take their one-line width (capped), and are stretched to
    /// fill `width` when the table is narrower. Wider tables scroll sideways.
    func layout(width: CGFloat) -> Layout {
        if let cached = cachedLayout, abs(cached.width - width) < 0.5 { return cached.layout }
        let (hPad, vPad) = padding
        let columns = columnCount
        let maxColumn = max(140, width * 0.7)
        var widths = (0..<columns).map { column -> CGFloat in
            let natural = rows.indices.map { row in
                ceil(displayText(row, column).boundingRect(
                    with: CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).width)
            }.max() ?? 0
            return min(maxColumn, max(natural, style.font.pointSize * 2)) + hPad * 2
        }
        let total = widths.reduce(0, +)
        if total < width, total > 0 {
            let extra = width - total
            widths = widths.map { $0 + extra * ($0 / total) }
        }
        let heights = rows.indices.map { row -> CGFloat in
            (0..<columns).map { column in
                ceil(displayText(row, column).boundingRect(
                    with: CGSize(width: widths[column] - hPad * 2, height: CGFloat.greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height)
            }.max().map { $0 + vPad * 2 } ?? 0
        }
        let layout = Layout(columnWidths: widths, rowHeights: heights,
                            size: CGSize(width: ceil(widths.reduce(0, +)), height: ceil(heights.reduce(0, +)) + 2))
        cachedLayout = (width, layout)
        return layout
    }

    func cellFrame(_ row: Int, _ column: Int, in layout: Layout) -> CGRect {
        let x = layout.columnWidths.prefix(column).reduce(0, +)
        let y = 1 + layout.rowHeights.prefix(row).reduce(0, +)
        return CGRect(x: x, y: y, width: layout.columnWidths[column], height: layout.rowHeights[row])
    }
}

/// Stands in for a table in the text; the viewer lays a `RichTableView`
/// over it. As wide as the line, as tall as the table.
final class RichTableGridAttachment: NSTextAttachment {
    let table: RichTable

    init(table: RichTable) {
        self.table = table
        super.init(data: nil, ofType: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func attachmentBounds(for textContainer: NSTextContainer?, proposedLineFragment lineFrag: CGRect,
                                   glyphPosition position: CGPoint, characterIndex charIndex: Int) -> CGRect {
        let width = max(lineFrag.width - 1, 1)
        return CGRect(x: 0, y: 0, width: width, height: table.layout(width: width).size.height)
    }

    override func image(forBounds imageBounds: CGRect, textContainer: NSTextContainer?, characterIndex charIndex: Int) -> UIImage? {
        Self.blank
    }

    private static let blank = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image { _ in }
}

/// The grid: rounded card with cell borders, bold header row, sideways
/// scrolling when wider than the text.
final class RichTableView: UIView {
    let table: RichTable
    private let scrollView = UIScrollView()
    private let grid: GridView
    private let border = CardBorderView()
    private var labels: [[UILabel]] = []
    private var highlights: [UIView] = []

    init(table: RichTable) {
        self.table = table
        self.grid = GridView(table: table)
        super.init(frame: .zero)
        layer.cornerRadius = 14
        layer.cornerCurve = .continuous
        clipsToBounds = true
        scrollView.showsVerticalScrollIndicator = false
        scrollView.alwaysBounceHorizontal = false
        scrollView.alwaysBounceVertical = false
        scrollView.isDirectionalLockEnabled = true
        addSubview(scrollView)
        scrollView.addSubview(grid)
        border.color = table.style.tableBorderColor
        border.isUserInteractionEnabled = false
        addSubview(border)

        labels = table.rows.indices.map { row in
            (0..<table.columnCount).map { column in
                let label = UILabel()
                label.numberOfLines = 0
                label.attributedText = table.displayText(row, column)
                if row == 0 { label.accessibilityTraits.insert(.header) }
                grid.addSubview(label)
                return label
            }
        }
        accessibilityContainerType = .dataTable
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let layout = table.layout(width: bounds.width)
        scrollView.frame = bounds
        border.frame = bounds
        scrollView.contentSize = CGSize(width: max(layout.size.width, bounds.width), height: bounds.height)
        grid.frame = CGRect(origin: .zero, size: CGSize(width: max(layout.size.width, bounds.width), height: bounds.height))
        grid.layoutInfo = layout
        let (hPad, vPad) = table.padding
        for (row, cells) in labels.enumerated() {
            for (column, label) in cells.enumerated() {
                label.frame = table.cellFrame(row, column, in: layout).insetBy(dx: hPad, dy: vPad)
            }
        }
    }

    // MARK: Find

    func label(row: Int, column: Int) -> UILabel? {
        guard row < labels.count, column < labels[row].count else { return nil }
        return labels[row][column]
    }

    /// Paints found ranges in a cell (`nil` color clears).
    func setHighlight(_ color: UIColor?, row: Int, column: Int, range: NSRange) {
        guard let label = label(row: row, column: column) else { return }
        let text = NSMutableAttributedString(attributedString: table.displayText(row, column))
        if let existing = label.attributedText {
            existing.enumerateAttribute(.richFindHighlight, in: NSRange(location: 0, length: existing.length)) { value, r, _ in
                if let value, NSMaxRange(r) <= text.length {
                    text.addAttribute(.backgroundColor, value: value, range: r)
                    text.addAttribute(.richFindHighlight, value: value, range: r)
                }
            }
        }
        if NSMaxRange(range) <= text.length {
            if let color {
                text.addAttribute(.backgroundColor, value: color, range: range)
                text.addAttribute(.richFindHighlight, value: color, range: range)
            } else {
                text.removeAttribute(.backgroundColor, range: range)
                text.removeAttribute(.richFindHighlight, range: range)
            }
        }
        label.attributedText = text
    }

    func clearHighlights() {
        for (row, cells) in labels.enumerated() {
            for (column, label) in cells.enumerated() { label.attributedText = table.displayText(row, column) }
        }
    }

    /// Scrolls sideways so the cell shows; returns its frame in this view.
    @discardableResult
    func reveal(row: Int, column: Int, animated: Bool) -> CGRect {
        let frame = table.cellFrame(row, column, in: table.layout(width: bounds.width))
        scrollView.scrollRectToVisible(frame.insetBy(dx: -8, dy: 0), animated: animated)
        return convert(frame, from: grid)
    }
}

extension NSAttributedString.Key {
    static let richFindHighlight = NSAttributedString.Key("RichContent.findHighlight")
}

/// Header fill and the lines between cells.
private final class GridView: UIView {
    let table: RichTable
    var layoutInfo: RichTable.Layout? { didSet { if layoutInfo != oldValue { setNeedsDisplay() } } }

    init(table: RichTable) {
        self.table = table
        super.init(frame: .zero)
        isOpaque = false
        backgroundColor = .clear
        contentMode = .redraw
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let layout = layoutInfo, !layout.rowHeights.isEmpty else { return }
        let line = 1 / max(traitCollection.displayScale, 1)
        table.style.tableHeaderBackgroundColor.setFill()
        UIRectFill(CGRect(x: 0, y: 0, width: bounds.width, height: 1 + layout.rowHeights[0]))
        table.style.tableBorderColor.setFill()
        var y: CGFloat = 1
        for height in layout.rowHeights.dropLast() {
            y += height
            UIRectFill(CGRect(x: 0, y: y - line / 2, width: bounds.width, height: line))
        }
        var x: CGFloat = 0
        for width in layout.columnWidths.dropLast() {
            x += width
            UIRectFill(CGRect(x: x - line / 2, y: 0, width: line, height: bounds.height))
        }
    }
}

private final class CardBorderView: UIView {
    var color: UIColor = .separator

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        contentMode = .redraw
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        let line = 1 / max(traitCollection.displayScale, 1)
        let path = UIBezierPath(roundedRect: bounds.insetBy(dx: line / 2, dy: line / 2), cornerRadius: 14)
        path.lineWidth = line
        color.setStroke()
        path.stroke()
    }
}
