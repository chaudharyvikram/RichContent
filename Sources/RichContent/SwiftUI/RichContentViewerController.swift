import SwiftUI
import UIKit

/// Commands for a `RichContentView` from SwiftUI: scroll to a Markdown
/// source line, read the line at the top, open Find.
///
/// ```swift
/// @StateObject private var viewer = RichContentViewerController()
///
/// ScrollView {
///     RichContentView(.markdown(document.text))
///         .richContentStyle(.markdownDocument)
///         .richContentController(viewer)
///         .richContentFindEnabled()
///         .onToggleTask { index, isChecked in document.setTask(index, checked: isChecked) }
/// }
/// // Outline tap:
/// viewer.scrollToSourceLine(heading.line)
/// ```
/// The view scrolls the `ScrollView` it sits in.
@MainActor
public final class RichContentViewerController: ObservableObject {

    private final class Entry {
        weak var view: RichContentTextView?
        var order: Int
        init(view: RichContentTextView, order: Int) { self.view = view; self.order = order }
    }

    private var entries: [Entry] = []

    public init() {}

    /// Text views of the content, in document order.
    var textViews: [RichContentTextView] {
        entries.removeAll { $0.view == nil }
        return entries.sorted { $0.order < $1.order }.compactMap(\.view)
    }

    func register(_ view: RichContentTextView, order: Int) {
        if let entry = entries.first(where: { $0.view === view }) {
            entry.order = order
        } else {
            entries.append(Entry(view: view, order: order))
        }
        view.findViews = { [weak self, weak view] in
            self?.textViews ?? (view.map { [$0] } ?? [])
        }
    }

    /// Scrolls so the block that starts at `line` (1-based Markdown source
    /// line) is at the top. A line inside a block scrolls to that block.
    public func scrollToSourceLine(_ line: Int, animated: Bool = true) {
        let views = textViews.filter { !$0.sourceLines.isEmpty }
        let target = views.last { ($0.sourceLines.first ?? .max) <= line } ?? views.first
        target?.scrollToSourceLine(line, animated: animated)
    }

    /// Source line of the first block visible at the top, e.g. to keep an
    /// editor in step. `nil` before the content shows or when it isn't Markdown.
    public var topVisibleSourceLine: Int? {
        let views = textViews.filter { !$0.sourceLines.isEmpty }
        for view in views {
            guard let scroll = view.scrollContainer else { continue }
            let top = CGPoint(x: 0, y: scroll.contentOffset.y + scroll.adjustedContentInset.top)
            let y = (scroll === view ? top : scroll.convert(top, to: view)).y
            if y < view.bounds.height { return view.sourceLine(atY: y) }
        }
        return views.last?.sourceLines.last
    }

    /// Opens the system Find panel (needs `.richContentFindEnabled()`).
    public func presentFindNavigator() {
        textViews.first { $0.richFindInteraction != nil }?.presentFindNavigator()
    }
}

// MARK: - Environment

private struct TaskToggleKey: EnvironmentKey {
    static var defaultValue: ((Int, Bool) -> Void)? { nil }
}

private struct FindEnabledKey: EnvironmentKey {
    static var defaultValue: Bool { false }
}

private struct KeepsEndVisibleKey: EnvironmentKey {
    static var defaultValue: Bool { false }
}

private struct ViewerControllerKey: EnvironmentKey {
    static var defaultValue: RichContentViewerController? { nil }
}

extension EnvironmentValues {
    var richContentTaskToggle: ((Int, Bool) -> Void)? {
        get { self[TaskToggleKey.self] }
        set { self[TaskToggleKey.self] = newValue }
    }
    var richContentFindEnabled: Bool {
        get { self[FindEnabledKey.self] }
        set { self[FindEnabledKey.self] = newValue }
    }
    var richContentKeepsEndVisible: Bool {
        get { self[KeepsEndVisibleKey.self] }
        set { self[KeepsEndVisibleKey.self] = newValue }
    }
    var richContentController: RichContentViewerController? {
        get { self[ViewerControllerKey.self] }
        set { self[ViewerControllerKey.self] = newValue }
    }
}

public extension View {
    /// Makes task checkboxes tappable (needs `showsTaskCheckboxes` in the
    /// style). Called with the item's 0-based index among the document's
    /// `- [ ]` / `- [x]` lines and the new value; update the Markdown.
    func onToggleTask(_ action: @escaping (_ index: Int, _ isChecked: Bool) -> Void) -> some View {
        environment(\.richContentTaskToggle, action)
    }

    /// Turns on the system Find panel (⌘F, or the controller's
    /// `presentFindNavigator()`), searching text and table cells.
    func richContentFindEnabled(_ enabled: Bool = true) -> some View {
        environment(\.richContentFindEnabled, enabled)
    }

    /// When the content changes while the reader is at the end (within
    /// 72 pt), scroll to the new end. Otherwise the position is kept.
    func richContentKeepsEndVisible(_ enabled: Bool = true) -> some View {
        environment(\.richContentKeepsEndVisible, enabled)
    }

    /// Connects a controller for scrolling to source lines and Find.
    func richContentController(_ controller: RichContentViewerController) -> some View {
        environment(\.richContentController, controller)
    }
}
