import Foundation
import WebKit

/// Mermaid diagrams in rendered markdown. The page script loads Mermaid the first time a page
/// contains a ```mermaid block, draws each block as SVG next to its (hidden) source, and keeps
/// the last good drawing on screen while the source is being edited.
enum DiagramScript {
    static let mermaidVersion = "12.4.1"
    /// Subresource integrity of the CDN copy; matches the bundled `mermaid.min.js`.
    static let mermaidIntegrity = "sha384-z0cuOi4jvuyyFKlaE/uufTDT1IuX+FasUgwIYWcQpTQbzihEruzZs4waB7YMxREO"
    static let cdnURL = "https://cdn.jsdelivr.net/npm/mermaid@\(mermaidVersion)/dist/mermaid.min.js"
    /// Served from the app bundle by `BundledResourceSchemeHandler` (in-app preview, print, PDF).
    static let bundledURL = "\(BundledResourceSchemeHandler.scheme)://resources/mermaid.min.js"

    /// - Parameters:
    ///   - bundled: load Mermaid from the app (works offline) rather than the CDN (exported HTML,
    ///     opened in a browser).
    ///   - theme: "auto" follows the page's light/dark appearance; "light" or "dark" fixes it.
    static func script(nonce: String, bundled: Bool, theme: String) -> String {
        let src = bundled ? bundledURL : cdnURL
        let integrity = bundled ? "" : mermaidIntegrity
        return """
        (function () {
          var loading = false, failedToLoad = false, initializedTheme = null, seq = 0, pending = 0;
          var cache = {}, cacheSize = 0, lastGood = {};
          function theme() {
            var fixed = "\(theme)";
            if (fixed === "light") return "default";
            if (fixed === "dark") return "dark";
            return window.matchMedia && window.matchMedia("(prefers-color-scheme: dark)").matches ? "dark" : "default";
          }
          function diagramOf(block) {
            var out = block.querySelector(".mermaid-diagram");
            if (!out) { out = document.createElement("div"); out.className = "mermaid-diagram"; block.appendChild(out); }
            return out;
          }
          function errorOf(block, message) {
            var note = block.querySelector(".mermaid-error");
            if (!message) { if (note) note.remove(); return; }
            if (!note) { note = document.createElement("div"); note.className = "mermaid-error"; block.appendChild(note); }
            note.textContent = message;
          }
          function show(block, svg, key) {
            diagramOf(block).innerHTML = svg;
            block.classList.add("rendered");
            block.setAttribute("data-rendered", key);
            errorOf(block, null);
            lastGood[block.getAttribute("data-line") || ""] = svg;
          }
          function fail(block, error, key) {
            // Mermaid's parse errors span lines: where, a caret under the spot, and what it expected.
            var message = String((error && (error.message || error.str)) || error || "Unknown error").slice(0, 600);
            block.setAttribute("data-rendered", key);
            if (block.classList.contains("rendered")) {
              errorOf(block, "Diagram not updated: " + message);
            } else {
              errorOf(block, "Mermaid could not draw this diagram: " + message);
            }
          }
          function render(root) {
            var blocks = (root || document).querySelectorAll(".mermaid-block");
            if (!blocks.length) return;
            if (!window.mermaid) { load(); return; }
            var t = theme();
            if (initializedTheme !== t) {
              window.mermaid.initialize({ startOnLoad: false, securityLevel: "strict", theme: t,
                                          suppressErrorRendering: true,
                                          fontFamily: "-apple-system, BlinkMacSystemFont, 'Helvetica Neue', sans-serif" });
              initializedTheme = t;
            }
            for (var i = 0; i < blocks.length; i++) draw(blocks[i], t);
          }
          function draw(block, t) {
            var code = block.querySelector("pre.mermaid code");
            if (!code) return;
            var source = code.textContent;
            var key = t + "\\n" + source;
            if (block.getAttribute("data-rendered") === key || block.getAttribute("data-pending") === key) return;
            if (cache[key]) { show(block, cache[key], key); return; }
            // While the new version draws, keep showing the last drawing at this line.
            var previous = lastGood[block.getAttribute("data-line") || ""];
            if (previous && !block.classList.contains("rendered")) {
              diagramOf(block).innerHTML = previous;
              block.classList.add("rendered");
            }
            var id = "aide-mermaid-" + (++seq);
            pending++;
            block.setAttribute("data-pending", key);
            window.mermaid.render(id, source).then(function (result) {
              if (cacheSize > 200) { cache = {}; cacheSize = 0; }
              cache[key] = result.svg; cacheSize++;
              if (block.isConnected) show(block, result.svg, key);
            }, function (error) {
              var stray = document.getElementById("d" + id);
              if (stray) stray.remove();
              if (block.isConnected) fail(block, error, key);
            }).then(function () { pending--; }, function () { pending--; });
          }
          function load() {
            if (loading || failedToLoad) return;
            loading = true;
            var js = document.createElement("script");
            js.src = "\(src)";
            if ("\(integrity)") { js.integrity = "\(integrity)"; js.crossOrigin = "anonymous"; }
            js.nonce = "\(nonce)";
            js.onload = function () { loading = false; render(document); };
            js.onerror = function () {
              loading = false; failedToLoad = true;
              var blocks = document.querySelectorAll(".mermaid-block");
              for (var i = 0; i < blocks.length; i++) errorOf(blocks[i], "Mermaid could not be loaded.");
            };
            document.head.appendChild(js);
          }
          window.aideRenderDiagrams = render;
          // Print and PDF wait for this to reach 0 before capturing the page.
          window.aideDiagramsPending = function () {
            if (failedToLoad) return 0;
            if (!window.mermaid) return document.querySelector(".mermaid-block") ? 1 : 0;
            return pending;
          };
          if (window.matchMedia && "\(theme)" === "auto") {
            window.matchMedia("(prefers-color-scheme: dark)").addEventListener("change", function () { render(document); });
          }
          if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", function () { render(document); });
          else render(document);
        })();
        """
    }
}

/// Serves files bundled with AideMarkdown to web views under `aide-resource://resources/<name>`,
/// so large scripts such as Mermaid load from disk instead of being inlined in every page.
/// Only the files listed in `allowed` are served.
public final class BundledResourceSchemeHandler: NSObject, WKURLSchemeHandler {
    public static let scheme = "aide-resource"
    static let allowed: [String: String] = ["mermaid.min.js": "text/javascript"]

    /// Registers the handler on a web view configuration (before the web view is created).
    @MainActor public static func install(in configuration: WKWebViewConfiguration) {
        configuration.setURLSchemeHandler(BundledResourceSchemeHandler(), forURLScheme: scheme)
    }

    public func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url, url.host == "resources",
              let mime = Self.allowed[url.lastPathComponent],
              let file = Bundle.module.url(forResource: (url.lastPathComponent as NSString).deletingPathExtension,
                                           withExtension: url.pathExtension),
              let data = try? Data(contentsOf: file, options: .mappedIfSafe) else {
            urlSchemeTask.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": mime, "Content-Length": String(data.count),
                                                      "Access-Control-Allow-Origin": "*"])!
        urlSchemeTask.didReceive(response)
        urlSchemeTask.didReceive(data)
        urlSchemeTask.didFinish()
    }

    public func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {}
}
