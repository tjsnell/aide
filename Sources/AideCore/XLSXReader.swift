import Foundation

/// Reads an Office Open XML workbook (.xlsx / .xlsm) into a display-ready `Workbook`.
/// Values are shown as last calculated by Excel (formulas aren't evaluated); hidden sheets are skipped.
public enum XLSXReader {
    public struct Limits: Sendable {
        public var maxRows: Int
        public var maxColumns: Int
        public var maxCells: Int

        public init(maxRows: Int = 10_000, maxColumns: Int = 200, maxCells: Int = 500_000) {
            self.maxRows = maxRows
            self.maxColumns = maxColumns
            self.maxCells = maxCells
        }

        public static let `default` = Limits()
    }

    public enum ReadError: Error, LocalizedError {
        case notAWorkbook
        case noSheets

        public var errorDescription: String? {
            switch self {
            case .notAWorkbook: return "It isn’t an Excel workbook."
            case .noSheets: return "The workbook has no visible sheets."
            }
        }
    }

    public static func read(_ data: Data, limits: Limits = .default) throws -> Workbook {
        let zip: ZipArchive
        do { zip = try ZipArchive(data: data) } catch { throw ReadError.notAWorkbook }
        guard zip.contains("xl/workbook.xml") else { throw ReadError.notAWorkbook }

        let workbookXML = try XMLTree.parse(zip.read("xl/workbook.xml"))
        let date1904 = workbookXML.first("workbookPr").map { ["1", "true"].contains($0["date1904"] ?? "") } ?? false
        let relationships = try zip.contains("xl/_rels/workbook.xml.rels")
            ? relationshipTargets(XMLTree.parse(zip.read("xl/_rels/workbook.xml.rels")), base: "xl/") : [:]
        let strings = try zip.contains("xl/sharedStrings.xml") ? SharedStringsParser.parse(zip.read("xl/sharedStrings.xml")) : []
        let styles = try zip.contains("xl/styles.xml") ? CellStyles(XMLTree.parse(zip.read("xl/styles.xml"))) : CellStyles()

        var sheets: [Worksheet] = []
        for (index, sheet) in workbookXML.all("sheet").enumerated() {
            let state = sheet["state"] ?? "visible"
            guard state == "visible" else { continue }
            let name = sheet["name"] ?? "Sheet\(index + 1)"
            let path = sheet["id"].flatMap { relationships[$0] } ?? "xl/worksheets/sheet\(index + 1).xml"
            guard zip.contains(path) else { continue }
            let parser = SheetParser(strings: strings, styles: styles, date1904: date1904, limits: limits)
            sheets.append(try parser.parse(zip.read(path), name: name))
        }
        guard !sheets.isEmpty else { throw ReadError.noSheets }
        return Workbook(sheets: sheets)
    }

    /// Relationship Id -> archive path.
    private static func relationshipTargets(_ rels: XMLTree, base: String) -> [String: String] {
        var map: [String: String] = [:]
        for rel in rels.all("Relationship") {
            guard let id = rel["Id"], let target = rel["Target"] else { continue }
            map[id] = target.hasPrefix("/") ? String(target.dropFirst()) : normalize(base + target)
        }
        return map
    }

    private static func normalize(_ path: String) -> String {
        var parts: [Substring] = []
        for part in path.split(separator: "/") {
            if part == ".." { _ = parts.popLast() } else if part != "." { parts.append(part) }
        }
        return parts.joined(separator: "/")
    }
}

// MARK: Styles

/// Number format and font per cell style index (`s` attribute), from styles.xml.
struct CellStyles {
    struct Style {
        var format: SpreadsheetNumberFormat = .general
        var bold = false
        var italic = false
        var alignment: SpreadsheetCell.Alignment?
    }

    private var styles: [Style] = []

    init() {}

    init(_ xml: XMLTree) {
        var codes: [Int: String] = [:]
        for fmt in xml.first("numFmts")?.all("numFmt") ?? [] {
            if let id = fmt["numFmtId"].flatMap(Int.init), let code = fmt["formatCode"] { codes[id] = code }
        }
        let fonts = (xml.first("fonts")?.children(named: "font") ?? []).map { font in
            (bold: font.child("b").map(Self.isOn) ?? false, italic: font.child("i").map(Self.isOn) ?? false)
        }
        for xf in xml.first("cellXfs")?.children(named: "xf") ?? [] {
            var style = Style()
            let id = xf["numFmtId"].flatMap(Int.init) ?? 0
            style.format = SpreadsheetNumberFormat(id: id, code: codes[id])
            if let f = xf["fontId"].flatMap(Int.init), fonts.indices.contains(f) {
                style.bold = fonts[f].bold
                style.italic = fonts[f].italic
            }
            switch xf.child("alignment")?["horizontal"] {
            case "center", "centerContinuous": style.alignment = .center
            case "right": style.alignment = .right
            case "left": style.alignment = .left
            default: break
            }
            styles.append(style)
        }
    }

    private static func isOn(_ node: XMLTree) -> Bool { !["0", "false"].contains(node["val"] ?? "1") }

    subscript(_ index: Int?) -> Style {
        guard let index, styles.indices.contains(index) else { return Style() }
        return styles[index]
    }
}

// MARK: Shared strings (SAX: can be large)

final class SharedStringsParser: NSObject, XMLParserDelegate {
    private var strings: [String] = []
    private var current = ""
    private var inItem = false
    private var inText = false
    /// Phonetic runs (<rPh>) hold reading hints, not cell text.
    private var inPhonetic = false

    static func parse(_ data: Data) -> [String] {
        let delegate = SharedStringsParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.strings
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        switch localName(name) {
        case "si": inItem = true; current = ""
        case "t": inText = inItem && !inPhonetic
        case "rPh": inPhonetic = true
        default: break
        }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        switch localName(name) {
        case "si": strings.append(current); inItem = false
        case "t": inText = false
        case "rPh": inPhonetic = false
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inText { current += string }
    }
}

// MARK: Sheet (SAX: can be large)

final class SheetParser: NSObject, XMLParserDelegate {
    private let strings: [String]
    private let styles: CellStyles
    private let date1904: Bool
    private let limits: XLSXReader.Limits

    private var cells: [CellPosition: SpreadsheetCell] = [:]
    private var merges: [CellRange] = []
    private var truncated = false

    private var rowIndex = -1
    private var nextColumn = 0
    private var cellPosition: CellPosition?
    private var cellType = "n"
    private var cellStyle: Int?
    private var value = ""
    private var inlineText = ""
    private var formula = ""
    private var collecting: Collect = .none

    private enum Collect { case none, value, inline, formula }

    init(strings: [String], styles: CellStyles, date1904: Bool, limits: XLSXReader.Limits) {
        self.strings = strings
        self.styles = styles
        self.date1904 = date1904
        self.limits = limits
    }

    func parse(_ data: Data, name: String) throws -> Worksheet {
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.parse()
        let visibleMerges = merges.filter { $0.start.row < limits.maxRows && $0.start.column < limits.maxColumns }
            .map { CellRange(start: $0.start, end: CellPosition(row: min($0.end.row, limits.maxRows - 1),
                                                                 column: min($0.end.column, limits.maxColumns - 1))) }
        return Worksheet(name: name, cells: cells, merges: visibleMerges, truncated: truncated)
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        switch localName(name) {
        case "row":
            rowIndex = attributes["r"].flatMap(Int.init).map { $0 - 1 } ?? rowIndex + 1
            nextColumn = 0
        case "c":
            let position = attributes["r"].flatMap(CellPosition.init(reference:))
                ?? CellPosition(row: max(rowIndex, 0), column: nextColumn)
            cellPosition = position
            nextColumn = position.column + 1
            cellType = attributes["t"] ?? "n"
            cellStyle = attributes["s"].flatMap(Int.init)
            value = ""
            inlineText = ""
            formula = ""
        case "v":
            collecting = .value
        case "f":
            collecting = .formula
        case "t":
            if cellPosition != nil, cellType == "inlineStr" { collecting = .inline }
        case "mergeCell":
            if let range = attributes["ref"].flatMap(CellRange.init(reference:)) { merges.append(range) }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        switch localName(name) {
        case "v", "t", "f":
            collecting = .none
        case "c":
            if let position = cellPosition { store(position) }
            cellPosition = nil
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        switch collecting {
        case .value: value += string
        case .inline: inlineText += string
        case .formula: formula += string
        case .none: break
        }
    }

    private func store(_ position: CellPosition) {
        guard position.row < limits.maxRows, position.column < limits.maxColumns, cells.count < limits.maxCells else {
            truncated = true
            return
        }
        let style = styles[cellStyle]
        var cell: SpreadsheetCell
        // Files written by tools other than Excel may have formulas without a calculated value: show the formula.
        if value.isEmpty, cellType != "inlineStr", !formula.isEmpty {
            cells[position] = SpreadsheetCell(text: "=" + formula, alignment: style.alignment ?? .left,
                                              bold: style.bold, italic: true)
            return
        }
        switch cellType {
        case "s":
            guard let i = Int(value), strings.indices.contains(i) else { return }
            cell = SpreadsheetCell(text: strings[i])
        case "inlineStr":
            cell = SpreadsheetCell(text: inlineText)
        case "str":
            cell = SpreadsheetCell(text: value)
        case "b":
            cell = SpreadsheetCell(text: value == "1" ? "TRUE" : "FALSE", alignment: .center)
        case "e":
            cell = SpreadsheetCell(text: value, alignment: .center, isError: true)
        case "d":
            cell = SpreadsheetCell(text: value, alignment: .right)
        default:
            guard !value.isEmpty else { return }
            guard let number = Double(value) else { cell = SpreadsheetCell(text: value); break }
            cell = SpreadsheetCell(text: style.format.format(number, date1904: date1904), alignment: .right)
        }
        if cell.text.isEmpty && cellType != "s" && cellType != "inlineStr" { return }
        if let alignment = style.alignment { cell.alignment = alignment }
        cell.bold = style.bold
        cell.italic = style.italic
        cells[position] = cell
    }
}

private func localName(_ name: String) -> Substring {
    name.lastIndex(of: ":").map { name[name.index(after: $0)...] } ?? Substring(name)
}

// MARK: Small DOM for the short XML parts (workbook, rels, styles)

final class XMLTree: NSObject, XMLParserDelegate {
    let name: String
    let attributes: [String: String]
    private(set) var children: [XMLTree] = []
    private var stack: [XMLTree] = []

    private init(name: String, attributes: [String: String]) {
        self.name = name
        // Keyed by local name so "r:id" is found as "id".
        var local: [String: String] = [:]
        for (k, v) in attributes { local[String(localName(k))] = v }
        self.attributes = local
    }

    static func parse(_ data: Data) throws -> XMLTree {
        let root = XMLTree(name: "#document", attributes: [:])
        root.stack = [root]
        let parser = XMLParser(data: data)
        parser.delegate = root
        guard parser.parse() else {
            throw ZipArchive.ZipError.corrupt(parser.parserError?.localizedDescription ?? "XML")
        }
        root.stack = []
        return root
    }

    subscript(_ attribute: String) -> String? { attributes[attribute] }

    func child(_ name: String) -> XMLTree? { children.first { $0.name == name } }
    func children(named name: String) -> [XMLTree] { children.filter { $0.name == name } }

    /// First descendant with the given local name.
    func first(_ name: String) -> XMLTree? {
        for c in children {
            if c.name == name { return c }
            if let found = c.first(name) { return found }
        }
        return nil
    }

    /// All descendants with the given local name, in document order.
    func all(_ name: String) -> [XMLTree] {
        children.flatMap { ($0.name == name ? [$0] : []) + $0.all(name) }
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        let node = XMLTree(name: String(localName(name)), attributes: attributes)
        stack.last?.children.append(node)
        stack.append(node)
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        stack.removeLast()
    }
}
