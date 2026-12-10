import SwiftUI
import AppKit
import AideCore

/// Read-only view of a Word document: a white page with the document's own formatting,
/// selectable and searchable (⌘F), pinch or ⌘-scroll to zoom. A slim bar offers the default app for editing.
struct RichTextDocumentView: View {
    let text: NSAttributedString
    let url: URL?
    @AppStorage(SettingsKey.contentZoom) private var zoom = ContentZoom.actualSize

    var body: some View {
        VStack(spacing: 0) {
            RichTextPage(text: text, zoom: ContentZoom.clamp(zoom))
            Divider()
            HStack(spacing: 12) {
                Label("Read Only", systemImage: "lock")
                if let format = url.flatMap(RichTextFormat.init(url:)) { Text(format.title) }
                Text("\(wordCount) words")
                Spacer()
                if let url, let app = NSWorkspace.shared.urlForApplication(toOpen: url) {
                    Button("Edit in \(app.deletingPathExtension().lastPathComponent)") {
                        NSWorkspace.shared.open(url)
                    }
                    .buttonStyle(.link)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
        }
    }

    private var wordCount: Int {
        var count = 0
        text.string.enumerateSubstrings(in: text.string.startIndex..., options: [.byWords, .substringNotRequired]) { _, _, _, _ in
            count += 1
        }
        return count
    }
}

/// The page itself: an NSTextView that can't be edited.
private struct RichTextPage: NSViewRepresentable {
    let text: NSAttributedString
    let zoom: Double

    /// The zoom last applied, so a pinch isn't undone by unrelated SwiftUI updates.
    final class Coordinator {
        var appliedZoom: Double?
        var boundsObserver: NSObjectProtocol?
        deinit { boundsObserver.map(NotificationCenter.default.removeObserver) }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.hasVerticalScroller = true
        scrollView.allowsMagnification = true
        scrollView.minMagnification = ContentZoom.steps.first!
        scrollView.maxMagnification = 4
        scrollView.backgroundColor = .windowBackgroundColor
        let textView = PageTextView(frame: scrollView.contentView.bounds)
        textView.autoresizingMask = [.width]
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = true
        textView.importsGraphics = false
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        // Word documents assume black text on white paper; keep that in Dark Mode.
        textView.appearance = NSAppearance(named: .aqua)
        textView.drawsBackground = true
        textView.backgroundColor = .white
        textView.textContainer?.widthTracksTextView = true
        scrollView.documentView = textView
        textView.textStorage?.setAttributedString(text)
        // Zooming shrinks the visible width in page coordinates; re-wrap the page to it instead of running off the edge.
        let clip = scrollView.contentView
        clip.postsBoundsChangedNotifications = true
        context.coordinator.boundsObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { [weak textView, weak clip] _ in
            MainActor.assumeIsolated {
                guard let textView, let clip, abs(textView.frame.width - clip.bounds.width) > 0.5 else { return }
                textView.setFrameSize(NSSize(width: clip.bounds.width, height: textView.frame.height))
            }
        }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        if context.coordinator.appliedZoom != zoom {
            context.coordinator.appliedZoom = zoom
            scrollView.magnification = zoom
        }
        guard let textView = scrollView.documentView as? NSTextView,
              let storage = textView.textStorage, !storage.isEqual(to: text) else { return }
        storage.setAttributedString(text)
    }
}

/// Keeps lines at a readable page width: the margins grow when the window is wider than a page.
private final class PageTextView: NSTextView {
    private let pageWidth: CGFloat = 680
    private let minimumMargin: CGFloat = 36

    override func setFrameSize(_ newSize: NSSize) {
        let margin = max(minimumMargin, (newSize.width - pageWidth) / 2)
        if textContainerInset.width != margin {
            textContainerInset = NSSize(width: margin, height: 32)
        }
        super.setFrameSize(newSize)
    }
}
