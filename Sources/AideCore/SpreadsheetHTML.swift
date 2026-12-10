import Foundation

/// Renders a worksheet as a self-contained HTML page: a grid with Excel-style column letters and row
/// numbers, merged cells, and no scripts or external resources.
public enum SpreadsheetHTML {
    public enum Mode: Sendable {
        /// On screen: sticky headers, follows light/dark appearance.
        case screen
        /// Printing: light, with the file and sheet name as a heading.
        case print
    }

    public static func page(_ sheet: Worksheet, title: String, mode: Mode = .screen) -> String {
        var html = """
        <!DOCTYPE html>
        <html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'">
        <title>\(escape(title))</title>
        <style>\(css(mode))</style></head><body>

        """
        if mode == .print {
            html += "<h1>\(escape(title)) — \(escape(sheet.name))</h1>\n"
        }
        if sheet.rowCount == 0 {
            html += "<p class=\"empty\">This sheet is empty.</p>\n</body></html>\n"
            return html
        }
        html += "<table>\n<thead><tr><th class=\"corner\"></th>"
        for column in 0..<sheet.columnCount {
            html += "<th>\(CellPosition.columnName(column))</th>"
        }
        html += "</tr></thead>\n<tbody>\n"

        // Merged ranges: the top-left cell spans; the others are skipped.
        var spans: [CellPosition: CellRange] = [:]
        var covered = Set<CellPosition>()
        for range in sheet.merges {
            spans[range.start] = range
            for r in range.start.row...range.end.row {
                for c in range.start.column...range.end.column where !(r == range.start.row && c == range.start.column) {
                    covered.insert(CellPosition(row: r, column: c))
                }
            }
        }

        for row in 0..<sheet.rowCount {
            html += "<tr><th>\(row + 1)</th>"
            for column in 0..<sheet.columnCount {
                let position = CellPosition(row: row, column: column)
                if covered.contains(position) { continue }
                var attributes = ""
                if let span = spans[position] {
                    if span.rowSpan > 1 { attributes += " rowspan=\"\(span.rowSpan)\"" }
                    if span.columnSpan > 1 { attributes += " colspan=\"\(span.columnSpan)\"" }
                }
                guard let cell = sheet.cells[position] else {
                    html += "<td\(attributes)></td>"
                    continue
                }
                var classes: [String] = []
                if cell.alignment != .left { classes.append(cell.alignment.rawValue) }
                if cell.bold { classes.append("b") }
                if cell.italic { classes.append("i") }
                if cell.isError { classes.append("err") }
                if !classes.isEmpty { attributes += " class=\"\(classes.joined(separator: " "))\"" }
                let text = escape(cell.text)
                if cell.text.count > 40 { attributes += " title=\"\(text)\"" }
                html += "<td\(attributes)>\(text)</td>"
            }
            html += "</tr>\n"
        }
        html += "</tbody></table>\n"
        if sheet.truncated {
            html += "<p class=\"note\">Only the first rows and columns are shown. Open the file in Excel to see all of it.</p>\n"
        }
        html += "</body></html>\n"
        return html
    }

    static func escape(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count)
        for c in s {
            switch c {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&#39;"
            case "\n": out += "<br>"
            default: out.append(c)
            }
        }
        return out
    }

    private static func css(_ mode: Mode) -> String {
        let common = """
        body { margin: 0; font: 12px -apple-system, "Helvetica Neue", sans-serif; }
        table { border-collapse: separate; border-spacing: 0; }
        td, th { padding: 2px 6px; white-space: nowrap; border-right: 1px solid var(--grid); border-bottom: 1px solid var(--grid); }
        td { max-width: 32em; overflow: hidden; text-overflow: ellipsis; vertical-align: bottom; }
        th { font-weight: normal; color: var(--header-text); background: var(--header); text-align: center; min-width: 2.5em; }
        tbody th { text-align: right; }
        td.right { text-align: right; font-variant-numeric: tabular-nums; }
        td.center { text-align: center; }
        td.b { font-weight: 600; }
        td.i { font-style: italic; }
        td.err { color: #c62828; }
        .empty, .note { color: var(--header-text); margin: 12px; }
        """
        switch mode {
        case .screen:
            return common + """

            :root { --grid: #e1e1e1; --header: #f3f3f3; --header-text: #666; color-scheme: light dark; }
            body { background: #fff; color: #000; }
            @media (prefers-color-scheme: dark) {
              :root { --grid: #3a3a3a; --header: #2a2a2a; --header-text: #9a9a9a; }
              body { background: #1e1e1e; color: #e6e6e6; }
            }
            thead th { position: sticky; top: 0; z-index: 2; }
            tbody th { position: sticky; left: 0; z-index: 1; }
            thead th.corner { left: 0; z-index: 3; }
            """
        case .print:
            return common + """

            :root { --grid: #bbb; --header: #eee; --header-text: #555; }
            body { color: #000; background: #fff; }
            h1 { font-size: 13px; font-weight: 600; margin: 0 0 8px; }
            table { border-top: 1px solid var(--grid); border-left: 1px solid var(--grid); }
            thead { display: table-header-group; }
            tr { break-inside: avoid; }
            td { max-width: none; }
            """
        }
    }
}
