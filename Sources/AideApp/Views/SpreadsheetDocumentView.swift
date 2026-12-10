import SwiftUI
import AppKit
import WebKit
import AideCore

/// Read-only Excel workbook: the selected sheet as a grid, with sheet tabs and an Edit link along the bottom.
struct SpreadsheetDocumentView: View {
    let workbook: Workbook
    @ObservedObject var tab: EditorTab
    @AppStorage(SettingsKey.contentZoom) private var zoom = ContentZoom.actualSize

    private var sheet: Worksheet { workbook.sheets[min(tab.selectedSheet, workbook.sheets.count - 1)] }

    var body: some View {
        VStack(spacing: 0) {
            SheetWebView(html: SpreadsheetHTML.page(sheet, title: tab.title), zoom: ContentZoom.clamp(zoom))
            Divider()
            HStack(spacing: 12) {
                if workbook.sheets.count > 1 {
                    Picker("Sheet", selection: $tab.selectedSheet) {
                        ForEach(workbook.sheets.indices, id: \.self) { Text(workbook.sheets[$0].name).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .controlSize(.small)
                } else {
                    Text(sheet.name)
                }
                Label("Read Only", systemImage: "lock")
                Text("\(sheet.rowCount) rows × \(sheet.columnCount) columns")
                if sheet.truncated {
                    Text("(partial)").help("Only the first \(XLSXReader.Limits.default.maxRows) rows and \(XLSXReader.Limits.default.maxColumns) columns are shown.")
                }
                Spacer()
                if let url = tab.fileURL, let app = NSWorkspace.shared.urlForApplication(toOpen: url) {
                    Button("Edit in \(app.deletingPathExtension().lastPathComponent)") { NSWorkspace.shared.open(url) }
                        .buttonStyle(.link)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
        }
    }
}

/// Shows generated HTML with JavaScript off and no network (the page's CSP allows nothing external).
private struct SheetWebView: NSViewRepresentable {
    let html: String
    let zoom: Double

    final class Coordinator { var html: String? }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.setValue(false, forKey: "drawsBackground")
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        if webView.pageZoom != zoom { webView.pageZoom = zoom }
        guard context.coordinator.html != html else { return }
        context.coordinator.html = html
        webView.loadHTMLString(html, baseURL: nil)
    }
}
