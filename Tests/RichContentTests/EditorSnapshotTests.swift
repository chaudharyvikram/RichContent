import XCTest
import SwiftUI
@testable import RichContent

/// Renders the editor to PNGs for eyeballing (not compared). Set
/// RICH_SNAPSHOT_DIR to choose where they go.
@MainActor
final class EditorSnapshotTests: XCTestCase {

    private func render(_ view: UIView, name: String, dark: Bool = false) throws {
        let window = UIWindow(frame: view.frame)
        window.overrideUserInterfaceStyle = dark ? .dark : .light
        window.addSubview(view)
        window.isHidden = false
        view.setNeedsLayout()
        view.layoutIfNeeded()
        let image = UIGraphicsImageRenderer(bounds: view.bounds).image { context in
            UIColor.systemBackground.resolvedColor(with: view.traitCollection).setFill()
            context.fill(view.bounds)
            view.layer.render(in: context.cgContext)
        }
        let directory = ProcessInfo.processInfo.environment["RICH_SNAPSHOT_DIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory
        let url = directory.appendingPathComponent("\(name).png")
        try image.pngData()?.write(to: url)
        print("SNAPSHOT \(url.path)")
        window.isHidden = true
    }

    /// Heading fonts and round checkboxes, in the editor and the viewer.
    func testRenderHeadingFontsAndRoundCheckboxes() throws {
        let markdown = "# Trip to **Lisbon**\n\n## Before we go\n\n- [x] Book flights\n- [ ] Travel insurance\n"
            + "  - [ ] Check the card's cover\n- plain bullet\n\n### Notes with `code`\n\nBody text.\n"
        var style = RichContentStyle.markdownDocument
        style.setHeadingFont(UIFont(name: "Georgia", size: 32)!, level: 1)
        style.setHeadingFont(UIFont(name: "Georgia", size: 25)!, level: 2)
        style.setHeadingFont(UIFont(name: "Georgia-Italic", size: 20)!, level: 3)
        style.usesRoundEditorCheckboxes = true
        style.checkboxColor = .systemGreen
        for dark in [false, true] {
            let suffix = dark ? "-dark" : ""
            let editor = RichEditorController(content: .markdown(markdown))
            let textView = RichEditorTextView()
            textView.frame = CGRect(x: 0, y: 0, width: 393, height: 460)
            textView.isScrollEnabled = false
            editor.attach(textView, style: style)
            try render(textView, name: "editor-headings-checkboxes\(suffix)", dark: dark)

            let viewer = RichContentTextView()
            viewer.richStyle = style
            viewer.frame = CGRect(x: 0, y: 0, width: 393, height: 460)
            viewer.attributedText = RichContentRenderer.attributedString(for: .markdown(markdown), style: style)
            try render(viewer, name: "viewer-headings-checkboxes\(suffix)", dark: dark)
        }
    }

    /// Expanded heading font with italic and bold words, and a white tick.
    func testRenderExpandedHeadingAndWhiteTick() throws {
        let markdown = "# Plan for *today*\n\n## Some **bold** and *italic*\n\n- [x] Done\n- [ ] Open\n"
        var style = RichContentStyle.markdownDocument
        style.setHeadingFont(.systemFont(ofSize: 33, weight: .heavy, width: .expanded), level: 1)
        style.setHeadingFont(.systemFont(ofSize: 22, weight: .regular, width: .expanded), level: 2)
        style.usesRoundEditorCheckboxes = true
        style.checkboxColor = .systemGreen
        style.checkboxCheckmarkColor = .white
        for dark in [false, true] {
            let editor = RichEditorController(content: .markdown(markdown))
            let textView = RichEditorTextView()
            textView.frame = CGRect(x: 0, y: 0, width: 393, height: 220)
            textView.isScrollEnabled = false
            editor.attach(textView, style: style)
            try render(textView, name: "editor-expanded-heading\(dark ? "-dark" : "")", dark: dark)

            let viewer = RichContentTextView()
            viewer.richStyle = style
            viewer.frame = CGRect(x: 0, y: 0, width: 393, height: 220)
            viewer.attributedText = RichContentRenderer.attributedString(for: .markdown(markdown), style: style)
            try render(viewer, name: "viewer-expanded-heading\(dark ? "-dark" : "")", dark: dark)
        }
    }

    func testRenderNotes() throws {
        for dark in [false, true] {
            let editor = RichEditorController(content: .html(RichEditorSamples.notesHTML))
            let textView = RichEditorTextView()
            textView.frame = CGRect(x: 0, y: 0, width: 393, height: 1100)
            textView.isScrollEnabled = false
            editor.attach(textView, style: .standard)
            textView.layoutIfNeeded()
            try render(textView, name: dark ? "editor-notes-dark" : "editor-notes", dark: dark)
        }
    }
}
