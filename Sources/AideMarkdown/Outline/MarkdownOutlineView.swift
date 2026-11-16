import SwiftUI
import AideCore

/// Outline (table of contents) list; `onSelect` receives the chosen item.
/// Headings are indented by level; the outline re-parses (debounced) as `markdown` changes.
public struct MarkdownOutlineView: View {
    private let markdown: String
    private let onSelect: (OutlineItem) -> Void
    @State private var items: [OutlineItem]
    @State private var selection: OutlineItem.ID?

    public init(markdown: String, onSelect: @escaping (OutlineItem) -> Void) {
        self.markdown = markdown
        self.onSelect = onSelect
        self._items = State(initialValue: MarkdownRenderer.shared.outline(of: markdown))
    }

    public var body: some View {
        Group {
            if items.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "list.bullet.indent").font(.title2)
                    Text("No Headings").font(.callout)
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(items, selection: $selection) { item in
                    Text(item.title.isEmpty ? "Untitled" : item.title)
                        .font(item.level == 1 ? .body.weight(.semibold) : .body)
                        .foregroundStyle(item.level <= 2 ? .primary : .secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .padding(.leading, CGFloat(max(0, item.level - minLevel)) * 12)
                        .help(item.title)
                        .tag(item.id)
                }
                .listStyle(.sidebar)
            }
        }
        .onChange(of: selection) { _, newValue in
            guard let id = newValue, let item = items.first(where: { $0.id == id }) else { return }
            onSelect(item)
            // Clear so selecting the same heading again re-triggers navigation.
            DispatchQueue.main.async { selection = nil }
        }
        .task(id: markdown) {
            try? await Task.sleep(nanoseconds: 200_000_000)
            if Task.isCancelled { return }
            let snapshot = markdown
            let newItems = await Task.detached(priority: .utility) {
                MarkdownRenderer.shared.outline(of: snapshot)
            }.value
            if !Task.isCancelled, newItems != items { items = newItems }
        }
    }

    private var minLevel: Int { items.map(\.level).min() ?? 1 }
}
