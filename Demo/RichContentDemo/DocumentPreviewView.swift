import SwiftUI
import RichContent

/// A Markdown document preview (1.2): tappable checklists, table grids,
/// Find and jumping to a heading from the outline.
struct DocumentPreviewView: View {
    @State private var markdown = DocumentPreviewView.sample
    @StateObject private var viewer = RichContentViewerController()

    var body: some View {
        NavigationStack {
            ScrollView {
                RichContentView(.markdown(markdown))
                    .richContentStyle(Self.style)
                    .richContentController(viewer)
                    .richContentFindEnabled()
                    .onToggleTask { index, isChecked in
                        markdown = Self.settingTask(index, checked: isChecked, in: markdown)
                    }
            }
            .navigationTitle("Trip plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Menu {
                    ForEach(headings, id: \.line) { heading in
                        Button(heading.title) { viewer.scrollToSourceLine(heading.line) }
                    }
                } label: {
                    Label("Outline", systemImage: "list.bullet.indent")
                }
                Button { viewer.presentFindNavigator() } label: {
                    Label("Find", systemImage: "magnifyingglass")
                }
            }
        }
    }

    private static var style: RichContentStyle {
        var style = RichContentStyle.markdownDocument
        style.setSerifHeadings()
        return style
    }

    private var headings: [(line: Int, title: String)] {
        markdown.components(separatedBy: "\n").enumerated().compactMap { offset, line in
            line.hasPrefix("#") ? (offset + 1, line.trimmingCharacters(in: CharacterSet(charactersIn: "# "))) : nil
        }
    }

    /// What the host app does: rewrite the n-th `- [ ]` line.
    static func settingTask(_ index: Int, checked: Bool, in markdown: String) -> String {
        var count = 0
        var inFence = false
        var lines = markdown.components(separatedBy: "\n")
        for (i, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") { inFence.toggle(); continue }
            guard !inFence, trimmed.hasPrefix("- ["), let close = trimmed.firstIndex(of: "]") else { continue }
            if count == index {
                let indent = line.prefix { $0 == " " || $0 == "\t" }
                lines[i] = indent + (checked ? "- [x]" : "- [ ]") + trimmed[trimmed.index(after: close)...]
                return lines.joined(separator: "\n")
            }
            count += 1
        }
        return markdown
    }

    static let sample = """
    # Lisbon trip

    Four days in **Lisbon** in March. Tap a box to tick it; the Markdown changes underneath.

    ## Before we go

    - [x] Book flights
    - [x] Book the flat in Alfama
    - [ ] Travel insurance
      - [ ] Check the card's cover first
    - [ ] Order euros

    ## Budget

    | Item | Who | Cost |
    |:-----|:---:|-----:|
    | Flights | Sam | €240 |
    | Flat, 4 nights | Shared | €480 |
    | Tram 28 passes | Alex | €26 |
    | Pastéis de nata | Everyone | €18 |

    ## Days

    1. Belém and the river front
    2. Sintra day trip
    3. Alfama, LX Factory, fado at night
    4. Slow breakfast, airport

    > Pack light: the streets are steep and the trams are small.

    ## Packing

    - [ ] Walking shoes
    - [ ] Rain jacket
    - [x] Adapters
    """
}
