import XCTest
import WebKit
import PDFKit
import AideCore
@testable import AideMarkdown

/// Exercises the generated page inside a real WKWebView.
@MainActor
final class WebIntegrationTests: XCTestCase {

    override func setUp() async throws {
        // Print operations need an application object (always present in the real app).
        _ = NSApplication.shared
    }

    private final class LoadWaiter: NSObject, WKNavigationDelegate {
        var done: (() -> Void)?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done?(); done = nil }
    }

    private func loadPage(_ markdown: String) async throws -> (WKWebView, LoadWaiter) {
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 400))
        let waiter = LoadWaiter()
        webView.navigationDelegate = waiter
        let html = MarkdownRenderer.shared.renderDocument(markdown, title: "t", baseURL: nil)
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            waiter.done = { c.resume() }
            webView.loadHTMLString(html, baseURL: nil)
        }
        return (webView, waiter)
    }

    func testScriptsRunAndEmbeddedScriptsAreBlocked() async throws {
        let md = "# Title\n\n<script>window.injected = 1</script>\n\n<img src=x onerror=\"window.injected2 = 1\">\n"
        let (webView, waiter) = try await loadPage(md)
        _ = waiter
        let hasRuntime = try await webView.evaluateJavaScript("typeof window.aideScrollToLine") as? String
        XCTAssertEqual(hasRuntime, "function", "nonce'd preview script must run under CSP")
        let injected = try await webView.evaluateJavaScript("typeof window.injected + typeof window.injected2") as? String
        XCTAssertEqual(injected, "undefinedundefined", "scripts in markdown must be blocked by CSP")
    }

    func testIncrementalReplaceAndScroll() async throws {
        let long = (1...200).map { "Paragraph \($0)\n" }.joined(separator: "\n")
        let (webView, waiter) = try await loadPage(long)
        _ = waiter
        let fragment = MarkdownRenderer.shared.renderFragment("# New\n\n" + long)
        _ = try await webView.evaluateJavaScript("window.aideScrollToLine(201); 0")
        try await Task.sleep(nanoseconds: 100_000_000)
        let before = try await webView.evaluateJavaScript("window.scrollY") as? Double ?? 0
        XCTAssertGreaterThan(before, 100)
        _ = try await webView.evaluateJavaScript("window.aideReplaceContent(\(HTML.jsStringLiteral(fragment))); 0")
        let after = try await webView.evaluateJavaScript("window.scrollY") as? Double ?? 0
        XCTAssertEqual(before, after, accuracy: 1, "scroll position preserved across content replacement")
        let h1 = try await webView.evaluateJavaScript("document.querySelector('h1').id") as? String
        XCTAssertEqual(h1, "new")
        let found = try await webView.evaluateJavaScript("window.aideScrollToAnchor('new')") as? Bool
        XCTAssertEqual(found, true)
    }

    func testPaginatedPDFExport() async throws {
        let md = "# Report\n\n" + (1...150).map { "Line of text number \($0) with some words." }.joined(separator: "\n\n")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("aide-test-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        try await MarkdownExporter.writePDF(markdown: md, title: "Report", baseURL: nil, to: url)
        let pdf = try XCTUnwrap(PDFDocument(url: url))
        XCTAssertGreaterThan(pdf.pageCount, 1, "long document should paginate")
        let text = pdf.page(at: 0)?.string ?? ""
        XCTAssertTrue(text.contains("Report"), text)
    }

    /// Polls `script` until it returns true or times out.
    private func waitFor(_ webView: WKWebView, _ script: String, timeout: TimeInterval = 5) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let ok = try? await webView.evaluateJavaScript(script) as? Bool, ok { return true }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return false
    }

    func testPreviewCoordinatorLoadsLocalImagesAndUpdatesIncrementally() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aide-img-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("docs"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        // 1x1 PNG one directory above the document, referenced via ../
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!
        try png.write(to: dir.appendingPathComponent("pixel.png"))
        let doc = dir.appendingPathComponent("docs/readme.md")

        let coordinator = MarkdownPreviewCoordinator()
        let webView = coordinator.makeWebView()
        webView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        coordinator.update(markdown: "# One\n\n![p](../pixel.png)\n", baseURL: doc)
        let loaded = await waitFor(webView, "document.images.length == 1 && document.images[0].complete && document.images[0].naturalWidth == 1")
        XCTAssertTrue(loaded, "relative image above the document directory should load")

        // Mark the page, then update: the marker must survive (no full reload).
        _ = try await webView.evaluateJavaScript("window.__marker = 42; 0")
        coordinator.update(markdown: "# Two\n", baseURL: doc)
        let updated = await waitFor(webView, "document.querySelector('h1') && document.querySelector('h1').id == 'two'")
        XCTAssertTrue(updated)
        let marker = try await webView.evaluateJavaScript("window.__marker") as? Int
        XCTAssertEqual(marker, 42, "text updates should not reload the page")
        coordinator.teardown()
    }

    func testHTMLExport() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("aide-test-\(UUID().uuidString).html")
        defer { try? FileManager.default.removeItem(at: url) }
        try MarkdownExporter.writeHTML(markdown: "# Hi", title: "Hi", baseURL: nil, to: url)
        let html = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(html.contains("<h1 id=\"hi\""))
        XCTAssertFalse(html.contains("<script"))
    }
}
