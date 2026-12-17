import UIKit

/// A match: in a text view's text, or in a table cell.
final class RichFoundRange: UITextRange {
    weak var view: RichContentTextView?
    /// Order of the text view among those searched together.
    let viewOrder: Int
    /// Table attachment location, when the match is in a cell.
    let tableLocation: Int?
    let row: Int
    let column: Int
    /// In the text view's text, or in the cell's text.
    let range: NSRange

    init(view: RichContentTextView, viewOrder: Int, tableLocation: Int?, row: Int = 0, column: Int = 0, range: NSRange) {
        self.view = view
        self.viewOrder = viewOrder
        self.tableLocation = tableLocation
        self.row = row
        self.column = column
        self.range = range
    }

    private final class Position: UITextPosition {}
    private let startPosition = Position()
    private let endPosition = Position()
    override var start: UITextPosition { startPosition }
    override var end: UITextPosition { endPosition }
    override var isEmpty: Bool { range.length == 0 }

    /// Document order.
    var sortKey: [Int] {
        [viewOrder, tableLocation ?? range.location, tableLocation == nil ? 0 : 1, row, column, range.location]
    }
}

/// Searches the text views of one document and the cells of their table
/// grids for the system Find panel.
final class RichFindSearcher: NSObject, UITextSearching, UIFindInteractionDelegate {
    private weak var owner: RichContentTextView?
    private var decorated: [RichFoundRange] = []

    init(owner: RichContentTextView) {
        self.owner = owner
    }

    private var views: [RichContentTextView] { owner?.findViews() ?? [] }

    // MARK: UIFindInteractionDelegate

    func findInteraction(_ interaction: UIFindInteraction, sessionFor view: UIView) -> UIFindSession? {
        UITextSearchingFindSession(searchableObject: self)
    }

    // MARK: UITextSearching

    var selectedTextRange: UITextRange? { nil }

    func compare(_ foundRange: UITextRange, toRange: UITextRange, document: AnyHashable??) -> ComparisonResult {
        guard let a = (foundRange as? RichFoundRange)?.sortKey, let b = (toRange as? RichFoundRange)?.sortKey else {
            return .orderedSame
        }
        if a == b { return .orderedSame }
        return a.lexicographicallyPrecedes(b) ? .orderedAscending : .orderedDescending
    }

    func performTextSearch(queryString: String, options: UITextSearchOptions,
                           resultAggregator: UITextSearchAggregator<AnyHashable?>) {
        for range in Self.search(queryString, options: options.stringCompareOptions, in: views) {
            resultAggregator.foundRange(range, searchString: queryString, document: nil)
        }
        resultAggregator.finishedSearching()
    }

    func decorate(foundTextRange: UITextRange, document: AnyHashable??, usingStyle style: UITextSearchFoundTextStyle) {
        guard let found = foundTextRange as? RichFoundRange, let view = found.view else { return }
        let color: UIColor?
        switch style {
        case .found: color = UIColor.systemYellow.withAlphaComponent(0.35)
        case .highlighted: color = UIColor.systemYellow
        default: color = nil
        }
        if let location = found.tableLocation {
            view.tableView(at: location)?.setHighlight(color, row: found.row, column: found.column, range: found.range)
        } else if NSMaxRange(found.range) <= view.textStorage.length {
            view.setFindHighlight(color, range: found.range)
        }
        if color != nil { decorated.append(found) }
    }

    func clearAllDecoratedFoundText() {
        for found in decorated {
            guard let view = found.view else { continue }
            if let location = found.tableLocation {
                view.tableView(at: location)?.clearHighlights()
            } else {
                view.clearFindHighlights()
            }
        }
        decorated.removeAll()
    }

    func scrollRangeToVisible(_ range: UITextRange, inDocument: AnyHashable??) {
        guard let found = range as? RichFoundRange, let view = found.view else { return }
        var rect: CGRect
        if let location = found.tableLocation, let table = view.tableView(at: location) {
            rect = view.convert(table.reveal(row: found.row, column: found.column, animated: true), from: table)
        } else {
            rect = view.glyphRect(found.range)
        }
        rect = rect.insetBy(dx: 0, dy: -24)
        guard let scroll = view.scrollContainer else { return }
        scroll.scrollRectToVisible(scroll === view ? rect : view.convert(rect, to: scroll), animated: true)
    }

    // MARK: Search

    static func search(_ query: String, options: NSString.CompareOptions,
                       in views: [RichContentTextView]) -> [RichFoundRange] {
        guard !query.isEmpty else { return [] }
        var results: [RichFoundRange] = []
        for (order, view) in views.enumerated() {
            for range in ranges(of: query, in: view.textStorage.string, options: options) {
                results.append(RichFoundRange(view: view, viewOrder: order, tableLocation: nil, range: range))
            }
            for entry in view.viewerIndex.tables {
                let table = entry.attachment.table
                for row in table.rows.indices {
                    for column in 0..<table.columnCount {
                        for range in ranges(of: query, in: table.cell(row, column).string, options: options) {
                            results.append(RichFoundRange(view: view, viewOrder: order, tableLocation: entry.location,
                                                          row: row, column: column, range: range))
                        }
                    }
                }
            }
        }
        return results.sorted { $0.sortKey.lexicographicallyPrecedes($1.sortKey) }
    }

    static func ranges(of query: String, in text: String, options: NSString.CompareOptions) -> [NSRange] {
        let string = text as NSString
        var results: [NSRange] = []
        var searchRange = NSRange(location: 0, length: string.length)
        while searchRange.length > 0 {
            let found = string.range(of: query, options: options, range: searchRange)
            guard found.location != NSNotFound, found.length > 0 else { break }
            results.append(found)
            let next = NSMaxRange(found)
            searchRange = NSRange(location: next, length: string.length - next)
        }
        return results
    }
}
