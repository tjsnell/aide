import AppKit
import WebKit
import UniformTypeIdentifiers
import AideCore

/// HTML / PDF export and printing of rendered markdown.
@MainActor
public enum MarkdownExporter {

    // MARK: Panels

    /// Presents a save panel and writes standalone HTML (CSS inlined, light/dark aware, no scripts).
    public static func exportHTML(markdown: String, suggestedName: String, baseURL: URL?) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.html]
        panel.nameFieldStringValue = fileName(suggestedName, ext: "html")
        panel.canCreateDirectories = true
        panel.directoryURL = baseURL.map { $0.hasDirectoryPath ? $0 : $0.deletingLastPathComponent() } ?? DefaultFolder.url()
        present(panel) { url in
            do {
                try writeHTML(markdown: markdown, title: title(from: suggestedName), baseURL: baseURL, to: url)
            } catch {
                presentError(error)
            }
        }
    }

    /// Presents a save panel and writes a paginated (US Letter / A4 per locale) PDF.
    public static func exportPDF(markdown: String, suggestedName: String, baseURL: URL?) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = fileName(suggestedName, ext: "pdf")
        panel.canCreateDirectories = true
        panel.directoryURL = baseURL.map { $0.hasDirectoryPath ? $0 : $0.deletingLastPathComponent() } ?? DefaultFolder.url()
        present(panel) { url in
            Task { @MainActor in
                do {
                    try await writePDF(markdown: markdown, title: title(from: suggestedName), baseURL: baseURL, to: url)
                } catch {
                    presentError(error)
                }
            }
        }
    }

    /// Prints the rendered document (shows the standard print panel).
    public static func print(markdown: String, title: String, baseURL: URL?) {
        Task { @MainActor in
            do {
                let job = try await OffscreenRenderJob.load(markdown: markdown, title: title, baseURL: baseURL)
                job.print(info: defaultPrintInfo(), showPanels: true, parentWindow: NSApp.keyWindow ?? NSApp.mainWindow)
            } catch {
                presentError(error)
            }
        }
    }

    /// Prints an already-rendered, self-contained HTML page (shows the standard print panel).
    /// Used for documents that aren't markdown, such as spreadsheets.
    public static func print(html: String, title: String) {
        Task { @MainActor in
            do {
                let job = try await OffscreenRenderJob.load(html: html)
                job.print(info: defaultPrintInfo(), showPanels: true, parentWindow: NSApp.keyWindow ?? NSApp.mainWindow)
            } catch {
                presentError(error)
            }
        }
    }

    // MARK: Headless API

    /// Writes standalone HTML for `markdown` to `url`.
    public static func writeHTML(markdown: String, title: String, baseURL: URL?, to url: URL) throws {
        let html = MarkdownRenderer.shared.renderDocument(markdown, title: title, baseURL: baseURL, options: .export)
        try html.write(to: url, atomically: true, encoding: .utf8)
    }

    /// Renders `markdown` with an offscreen web view and writes a paginated PDF to `url`.
    public static func writePDF(markdown: String, title: String, baseURL: URL?, to url: URL) async throws {
        let job = try await OffscreenRenderJob.load(markdown: markdown, title: title, baseURL: baseURL)
        let info = defaultPrintInfo()
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = url
        try await job.printToFile(info: info)
        guard FileManager.default.fileExists(atPath: url.path) else { throw ExportError.pdfNotCreated }
    }

    /// Writes a paginated PDF of a self-contained HTML page (as `print(html:title:)` would print it).
    public static func writePDF(html: String, to url: URL) async throws {
        let job = try await OffscreenRenderJob.load(html: html)
        let info = defaultPrintInfo()
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = url
        try await job.printToFile(info: info)
        guard FileManager.default.fileExists(atPath: url.path) else { throw ExportError.pdfNotCreated }
    }

    /// Errors raised by export.
    public enum ExportError: LocalizedError {
        case loadFailed(String)
        case pdfNotCreated

        public var errorDescription: String? {
            switch self {
            case .loadFailed(let msg): "The document could not be rendered: \(msg)"
            case .pdfNotCreated: "The PDF could not be created."
            }
        }
    }

    // MARK: Helpers

    static func defaultPrintInfo() -> NSPrintInfo {
        let info = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
        info.topMargin = 42
        info.bottomMargin = 42
        info.leftMargin = 42
        info.rightMargin = 42
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        info.orientation = .portrait
        return info
    }

    private static func fileName(_ suggested: String, ext: String) -> String {
        let base = (suggested as NSString).deletingPathExtension
        return (base.isEmpty ? "Untitled" : base) + "." + ext
    }

    private static func title(from suggested: String) -> String {
        let base = (suggested as NSString).deletingPathExtension
        return base.isEmpty ? "Untitled" : base
    }

    private static func present(_ panel: NSSavePanel, completion: @escaping (URL) -> Void) {
        if let window = NSApp.keyWindow ?? NSApp.mainWindow {
            panel.beginSheetModal(for: window) { response in
                if response == .OK, let url = panel.url { completion(url) }
            }
        } else if panel.runModal() == .OK, let url = panel.url {
            completion(url)
        }
    }

    private static func presentError(_ error: Error) {
        let alert = NSAlert(error: error)
        if let window = NSApp.keyWindow {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }
}

/// Loads a rendered markdown page into an offscreen WKWebView for printing / PDF.
@MainActor
final class OffscreenRenderJob: NSObject, WKNavigationDelegate {
    private static var active: Set<OffscreenRenderJob> = []

    let webView: WKWebView
    private let window: NSWindow
    private var loadContinuation: CheckedContinuation<Void, Error>?
    private var printContinuation: CheckedContinuation<Void, Error>?
    private var tempFile: URL?

    private override init() {
        let frame = NSRect(x: 0, y: 0, width: 816, height: 1056)
        let configuration = WKWebViewConfiguration()
        BundledResourceSchemeHandler.install(in: configuration)
        webView = WKWebView(frame: frame, configuration: configuration)
        webView.appearance = NSAppearance(named: .aqua)
        window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = webView
        window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        super.init()
        webView.navigationDelegate = self
    }

    /// Renders and loads the document; returns once the page (including images) has loaded.
    static func load(markdown: String, title: String, baseURL: URL?) async throws -> OffscreenRenderJob {
        let html = await Task.detached(priority: .userInitiated) {
            MarkdownRenderer.shared.renderDocument(markdown, title: title, baseURL: baseURL, options: .print)
        }.value
        let job = OffscreenRenderJob()
        active.insert(job)
        do {
            try await job.load(html: html, baseURL: baseURL, localFiles: baseURL?.isFileURL ?? true)
            await job.waitForDiagrams()
        } catch {
            job.finish()
            throw error
        }
        return job
    }

    /// Waits (up to `timeout`) until the page's Mermaid diagrams are drawn, so print and PDF
    /// capture the diagrams rather than their source.
    func waitForDiagrams(timeout: TimeInterval = 10) async {
        let deadline = Date.now + timeout
        while Date.now < deadline {
            let pending = try? await webView.evaluateJavaScript(
                "window.aideDiagramsPending ? window.aideDiagramsPending() : 0") as? Int
            if (pending ?? 0) == 0 { break }
            try? await Task.sleep(for: .milliseconds(50))
        }
        // Let the drawn SVGs lay out.
        try? await Task.sleep(for: .milliseconds(50))
    }

    /// Loads a self-contained page (no relative resources).
    static func load(html: String) async throws -> OffscreenRenderJob {
        let job = OffscreenRenderJob()
        active.insert(job)
        do {
            try await job.load(html: html, baseURL: nil, localFiles: false)
        } catch {
            job.finish()
            throw error
        }
        return job
    }

    /// - Parameter localFiles: the page may show files on disk (a markdown document's images).
    private func load(html: String, baseURL: URL?, localFiles: Bool) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            loadContinuation = continuation
            if localFiles {
                let file = FileManager.default.temporaryDirectory
                    .appendingPathComponent("aide-export-\(UUID().uuidString).html")
                do {
                    try html.write(to: file, atomically: true, encoding: .utf8)
                    tempFile = file
                    webView.loadFileURL(file, allowingReadAccessTo: URL(fileURLWithPath: "/"))
                    return
                } catch {
                    // Fall through to loadHTMLString.
                }
            }
            webView.loadHTMLString(html, baseURL: baseURL)
        }
    }

    /// Runs a print operation that saves to the URL in `info` without UI.
    func printToFile(info: NSPrintInfo) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            printContinuation = continuation
            runPrint(info: info, showPanels: false, parentWindow: nil)
        }
    }

    /// Shows the print panel for the loaded document.
    func print(info: NSPrintInfo, showPanels: Bool, parentWindow: NSWindow?) {
        runPrint(info: info, showPanels: showPanels, parentWindow: parentWindow)
    }

    private func runPrint(info: NSPrintInfo, showPanels: Bool, parentWindow: NSWindow?) {
        let op = webView.printOperation(with: info)
        op.showsPrintPanel = showPanels
        op.showsProgressPanel = showPanels
        op.jobTitle = webView.title
        op.printPanel.options.formUnion([.showsPaperSize, .showsOrientation, .showsScaling, .showsPreview])
        op.view?.frame = webView.bounds
        let host = parentWindow ?? window
        op.runModal(for: host, delegate: self,
                    didRun: #selector(printOperationDidRun(_:success:contextInfo:)), contextInfo: nil)
    }

    /// AppKit may call this on the print operation's background thread; hop to main.
    @objc nonisolated private func printOperationDidRun(_ op: NSPrintOperation, success: Bool, contextInfo: UnsafeMutableRawPointer?) {
        DispatchQueue.main.async { [self] in
            MainActor.assumeIsolated { self.completePrint() }
        }
    }

    private func completePrint() {
        if let c = printContinuation {
            printContinuation = nil
            c.resume()
        }
        finish()
    }

    private func finish() {
        webView.navigationDelegate = nil
        window.contentView = nil
        if let tempFile { try? FileManager.default.removeItem(at: tempFile) }
        Self.active.remove(self)
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // Let layout settle (fonts/images) before printing.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.loadContinuation?.resume()
            self?.loadContinuation = nil
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        loadContinuation?.resume(throwing: MarkdownExporter.ExportError.loadFailed(error.localizedDescription))
        loadContinuation = nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        loadContinuation?.resume(throwing: MarkdownExporter.ExportError.loadFailed(error.localizedDescription))
        loadContinuation = nil
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        decisionHandler(navigationAction.navigationType == .linkActivated ? .cancel : .allow)
    }
}
