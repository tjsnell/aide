import SwiftUI
import WebKit
import AppKit
import AideCore

public extension Notification.Name {
    /// Posted when the user clicks a link to a local file in a markdown preview.
    /// `object` is the absolute file `URL` (may include a `#fragment`). The app shell opens it.
    static let aideOpenURL = Notification.Name("AideOpenURL")
}

/// Imperative handle to a `MarkdownPreviewView` (scrolling, current position).
///
/// Create one per preview (e.g. `@StateObject`) and pass it as `controller:`. Repeated calls with
/// the same line/anchor scroll again (unlike the declarative `scrollToLine:` parameter).
@MainActor
public final class MarkdownPreviewController: ObservableObject {
    public init() {}

    /// Last source line reported at the top of the preview viewport (1-based).
    @Published public private(set) var topVisibleLine: Int = 1

    weak var coordinator: MarkdownPreviewCoordinator?

    /// Scrolls so that source line `line` (1-based) is at the top, interpolating between blocks.
    public func scrollTo(line: Int, animated: Bool = false) {
        coordinator?.scrollTo(line: line, animated: animated)
    }

    /// Scrolls to the element with id `anchor` (heading anchors from `OutlineItem.anchor`).
    public func scrollTo(anchor: String) {
        coordinator?.scrollTo(anchor: anchor)
    }

    /// The underlying web view (for printing/PDF or custom JS). Nil until the view is created.
    public var webView: WKWebView? { coordinator?.webView }

    func reportTopLine(_ line: Int) { if topVisibleLine != line { topVisibleLine = line } }
}

/// Read-only rendered preview (WKWebView). Relative links/images resolve against `baseURL`.
///
/// Updates are incremental: the first render (and any `baseURL` change) loads a full page;
/// later markdown changes replace only the body via JavaScript, preserving the scroll position.
/// Rendering happens off the main thread.
///
/// Links: `#anchor` scrolls in-page; http(s)/mailto open in the default browser; local files
/// post `Notification.Name.aideOpenURL` with the resolved file URL as `object`.
public struct MarkdownPreviewView: View {
    var markdown: String
    var baseURL: URL?
    var scrollToLine: Int?
    var scrollToAnchor: String?
    var controller: MarkdownPreviewController?
    var onTopLineChange: ((Int) -> Void)?

    /// - Parameters:
    ///   - markdown: Source text.
    ///   - baseURL: The markdown file URL (or its directory) for resolving relative links/images.
    ///   - scrollToLine: When this value changes, scrolls the preview to that source line.
    ///   - scrollToAnchor: When this value changes, scrolls to that heading anchor.
    ///   - controller: Optional imperative handle for scrolling.
    ///   - onTopLineChange: Called (throttled) with the source line at the top as the user scrolls.
    public init(markdown: String, baseURL: URL?, scrollToLine: Int? = nil, scrollToAnchor: String? = nil,
                controller: MarkdownPreviewController? = nil, onTopLineChange: ((Int) -> Void)? = nil) {
        self.markdown = markdown; self.baseURL = baseURL
        self.scrollToLine = scrollToLine; self.scrollToAnchor = scrollToAnchor
        self.controller = controller; self.onTopLineChange = onTopLineChange
    }

    public var body: some View {
        MarkdownWebView(markdown: markdown, baseURL: baseURL, scrollToLine: scrollToLine,
                        scrollToAnchor: scrollToAnchor, controller: controller, onTopLineChange: onTopLineChange)
    }
}

struct MarkdownWebView: NSViewRepresentable {
    var markdown: String
    var baseURL: URL?
    var scrollToLine: Int?
    var scrollToAnchor: String?
    var controller: MarkdownPreviewController?
    var onTopLineChange: ((Int) -> Void)?

    func makeCoordinator() -> MarkdownPreviewCoordinator { MarkdownPreviewCoordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let webView = context.coordinator.makeWebView()
        update(context.coordinator)
        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
        update(context.coordinator)
    }

    static func dismantleNSView(_ nsView: WKWebView, coordinator: MarkdownPreviewCoordinator) {
        coordinator.teardown()
    }

    private func update(_ coordinator: MarkdownPreviewCoordinator) {
        coordinator.onTopLineChange = onTopLineChange
        if let controller, controller.coordinator !== coordinator {
            controller.coordinator = coordinator
            coordinator.controller = controller
        }
        coordinator.update(markdown: markdown, baseURL: baseURL)
        if let line = scrollToLine, line != coordinator.lastRequestedLine {
            coordinator.lastRequestedLine = line
            coordinator.scrollTo(line: line, animated: false)
        }
        if let anchor = scrollToAnchor, anchor != coordinator.lastRequestedAnchor {
            coordinator.lastRequestedAnchor = anchor
            coordinator.scrollTo(anchor: anchor)
        }
    }
}

/// Owns the WKWebView and performs incremental updates.
@MainActor
final class MarkdownPreviewCoordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    private(set) var webView: WKWebView?
    weak var controller: MarkdownPreviewController?
    var onTopLineChange: ((Int) -> Void)?
    var lastRequestedLine: Int?
    var lastRequestedAnchor: String?

    /// Markdown the caller most recently asked to show.
    private var desiredMarkdown = ""
    /// Markdown that is shown (or being applied) in the current page.
    private var appliedMarkdown: String?
    /// Base URL of the loaded page; `nil` = nothing loaded yet.
    private var loadedBaseURL: URL??
    private var pageReady = false
    private var loadGeneration = 0
    private var fragmentGeneration = 0
    private var pendingScripts: [String] = []
    private var tempFileURL: URL?
    private let renderer = MarkdownRenderer.shared
    /// Rendering preferences the shown page was built with; a change reloads the page.
    private var renderedSettings = RenderSettings.current()
    private var currentBaseURL: URL?
    private var defaultsObserver: NSObjectProtocol?

    func makeWebView() -> WKWebView {
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.extensionsMayHaveChanged() }
        }
        let config = WKWebViewConfiguration()
        let contentController = WKUserContentController()
        contentController.add(WeakScriptMessageHandler(self), name: "aideTopLine")
        contentController.add(WeakScriptMessageHandler(self), name: "aideCopy")
        config.userContentController = contentController
        BundledResourceSchemeHandler.install(in: config)
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = self
        // Avoid a white flash in dark mode before the page paints.
        webView.setValue(false, forKey: "drawsBackground")
        webView.allowsMagnification = true
        webView.pageZoom = ContentZoom.current()
        self.webView = webView
        return webView
    }

    private func extensionsMayHaveChanged() {
        // View ▸ Zoom: the page reflows at the new size, no reload needed.
        let zoom = ContentZoom.current()
        if let webView, webView.pageZoom != zoom { webView.pageZoom = zoom }
        let current = RenderSettings.current()
        guard current != renderedSettings else { return }
        renderedSettings = current
        // Styles live in the page head, so rebuild the whole page, then return to the same place.
        let line = controller?.topVisibleLine ?? 1
        loadedBaseURL = nil
        update(markdown: desiredMarkdown, baseURL: currentBaseURL)
        if line > 1 { scrollTo(line: line, animated: false) }
    }

    func teardown() {
        if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) }
        defaultsObserver = nil
        webView?.configuration.userContentController.removeAllScriptMessageHandlers()
        webView?.navigationDelegate = nil
        if let tempFileURL { try? FileManager.default.removeItem(at: tempFileURL) }
    }

    // MARK: Updates

    func update(markdown: String, baseURL: URL?) {
        desiredMarkdown = markdown
        currentBaseURL = baseURL
        let baseChanged: Bool
        if case .some(let loaded) = loadedBaseURL { baseChanged = loaded != baseURL } else { baseChanged = true }

        if baseChanged {
            loadedBaseURL = .some(baseURL)
            pageReady = false
            appliedMarkdown = markdown
            loadGeneration += 1
            let gen = loadGeneration
            let renderer = self.renderer
            let title = baseURL?.lastPathComponent ?? "Preview"
            Task.detached(priority: .userInitiated) {
                let html = renderer.renderDocument(markdown, title: title, baseURL: baseURL, options: .preview)
                await MainActor.run { [weak self] in
                    guard let self, gen == self.loadGeneration else { return }
                    self.load(html: html, baseURL: baseURL)
                }
            }
        } else if pageReady, markdown != appliedMarkdown {
            applyFragment(markdown)
        }
        // When the page is still loading, didFinish catches up with `desiredMarkdown`.
    }

    private func applyFragment(_ markdown: String) {
        appliedMarkdown = markdown
        fragmentGeneration += 1
        let gen = fragmentGeneration
        let renderer = self.renderer
        Task.detached(priority: .userInitiated) {
            let fragment = renderer.renderFragment(markdown)
            await MainActor.run { [weak self] in
                guard let self, gen == self.fragmentGeneration, let webView = self.webView else { return }
                webView.evaluateJavaScript("window.aideReplaceContent && window.aideReplaceContent(\(HTML.jsStringLiteral(fragment)));", completionHandler: nil)
            }
        }
    }

    private func load(html: String, baseURL: URL?) {
        guard let webView else { return }
        if baseURL?.isFileURL ?? true {
            // Load from a temp file and grant read access to the whole filesystem so that
            // relative images (including ../) under the document's directory load, and so do
            // images given by full path in a document that has no folder yet.
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("AideMarkdownPreview", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let file = tempFileURL ?? dir.appendingPathComponent(UUID().uuidString + ".html")
            tempFileURL = file
            do {
                try html.write(to: file, atomically: true, encoding: .utf8)
                webView.loadFileURL(file, allowingReadAccessTo: URL(fileURLWithPath: "/"))
                return
            } catch {
                NSLog("AideMarkdown: could not write preview file: \(error)")
            }
        }
        webView.loadHTMLString(html, baseURL: baseURL)
    }

    /// Runs JS now if the page is ready, otherwise after it loads.
    private func run(_ script: String) {
        guard let webView else { return }
        if pageReady {
            webView.evaluateJavaScript(script, completionHandler: nil)
        } else {
            pendingScripts.append(script)
        }
    }

    func scrollTo(line: Int, animated: Bool) {
        // Coalesce: only the latest pending line scroll matters.
        pendingScripts.removeAll { $0.hasPrefix("window.aideScrollToLine") }
        run("window.aideScrollToLine && window.aideScrollToLine(\(max(1, line)), \(animated));")
    }

    func scrollTo(anchor: String) {
        run("window.aideScrollToAnchor && window.aideScrollToAnchor(\(HTML.jsStringLiteral(anchor)));")
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        pageReady = true
        if desiredMarkdown != appliedMarkdown { applyFragment(desiredMarkdown) }
        let scripts = pendingScripts
        pendingScripts.removeAll()
        for s in scripts { webView.evaluateJavaScript(s, completionHandler: nil) }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        guard navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        decisionHandler(.cancel)
        MarkdownLinkRouter.open(url, currentPage: tempFileURL)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        // Force a full reload of the latest content.
        let base = loadedBaseURL ?? nil
        loadedBaseURL = nil
        update(markdown: desiredMarkdown, baseURL: base)
    }

    // MARK: WKScriptMessageHandler

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        switch message.name {
        case "aideTopLine":
            guard let line = (message.body as? NSNumber)?.intValue else { return }
            controller?.reportTopLine(line)
            onTopLineChange?(line)
        case "aideCopy":
            guard let text = message.body as? String else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        default:
            break
        }
    }
}

/// Avoids the retain cycle WKUserContentController creates with its handlers.
private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: (any WKScriptMessageHandler)?
    init(_ target: any WKScriptMessageHandler) { self.target = target }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

/// Decides what to do with a clicked link.
@MainActor
enum MarkdownLinkRouter {
    static func open(_ url: URL, currentPage: URL?) {
        switch url.scheme?.lowercased() {
        case "http", "https", "mailto", "tel", "ftp":
            NSWorkspace.shared.open(url)
        case "file":
            // A same-page fragment link that slipped past the JS handler.
            if let currentPage, url.path == currentPage.path { return }
            NotificationCenter.default.post(name: .aideOpenURL, object: url)
        case nil, "about":
            break
        default:
            NSWorkspace.shared.open(url)
        }
    }
}

/// The preferences that affect rendered output.
private struct RenderSettings: Equatable {
    var extensions: Set<MarkdownExtension>
    var style: String
    var styleRevision: Int
    var codeTheme: CodeBlockTheme

    static func current() -> RenderSettings {
        RenderSettings(extensions: MarkdownExtension.enabled(), style: MarkdownStyles.selected(),
                       styleRevision: UserDefaults.standard.integer(forKey: SettingsKey.markdownStyleRevision),
                       codeTheme: CodeBlockTheme.current())
    }
}
