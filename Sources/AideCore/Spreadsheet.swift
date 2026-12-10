import Foundation

// MARK: Domain model (read-only view of a workbook)

/// Zero-based row and column of a cell. Value object.
public struct CellPosition: Hashable, Sendable, Comparable {
    public var row: Int
    public var column: Int

    public init(row: Int, column: Int) {
        self.row = row
        self.column = column
    }

    /// Parses an A1-style reference ("B3", "$AA$10"). Nil for anything else.
    public init?(reference: String) {
        var column = 0, row = 0, sawLetter = false, sawDigit = false
        for ch in reference.utf8 where ch != UInt8(ascii: "$") {
            switch ch {
            case UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "a")...UInt8(ascii: "z"):
                guard !sawDigit else { return nil }
                sawLetter = true
                column = column * 26 + Int((ch | 0x20) - UInt8(ascii: "a")) + 1
                if column > 1_000_000 { return nil }
            case UInt8(ascii: "0")...UInt8(ascii: "9"):
                guard sawLetter else { return nil }
                sawDigit = true
                row = row * 10 + Int(ch - UInt8(ascii: "0"))
                if row > 100_000_000 { return nil }
            default:
                return nil
            }
        }
        guard sawLetter, sawDigit, row > 0 else { return nil }
        self.init(row: row - 1, column: column - 1)
    }

    /// "A", "B", … "Z", "AA", …
    public static func columnName(_ column: Int) -> String {
        var n = column + 1
        var name = ""
        while n > 0 {
            let r = (n - 1) % 26
            name = String(UnicodeScalar(UInt8(65 + r))) + name
            n = (n - 1) / 26
        }
        return name
    }

    public static func < (a: CellPosition, b: CellPosition) -> Bool {
        (a.row, a.column) < (b.row, b.column)
    }
}

/// A rectangle of cells, inclusive. Used for merged cells.
public struct CellRange: Hashable, Sendable {
    public var start: CellPosition
    public var end: CellPosition

    public init(start: CellPosition, end: CellPosition) {
        self.start = CellPosition(row: min(start.row, end.row), column: min(start.column, end.column))
        self.end = CellPosition(row: max(start.row, end.row), column: max(start.column, end.column))
    }

    /// "A1:C2". Nil when malformed.
    public init?(reference: String) {
        let parts = reference.split(separator: ":")
        guard parts.count == 2, let a = CellPosition(reference: String(parts[0])),
              let b = CellPosition(reference: String(parts[1])) else { return nil }
        self.init(start: a, end: b)
    }

    public var rowSpan: Int { end.row - start.row + 1 }
    public var columnSpan: Int { end.column - start.column + 1 }

    public func contains(_ p: CellPosition) -> Bool {
        (start.row...end.row).contains(p.row) && (start.column...end.column).contains(p.column)
    }
}

/// One cell as displayed: its formatted text and presentation. Value object.
public struct SpreadsheetCell: Equatable, Sendable {
    public enum Alignment: String, Sendable { case left, center, right }

    public var text: String
    public var alignment: Alignment
    public var bold: Bool
    public var italic: Bool
    public var isError: Bool

    public init(text: String, alignment: Alignment = .left, bold: Bool = false, italic: Bool = false, isError: Bool = false) {
        self.text = text
        self.alignment = alignment
        self.bold = bold
        self.italic = italic
        self.isError = isError
    }
}

/// One sheet. Cells are sparse; empty cells are absent.
public struct Worksheet: Equatable, Sendable {
    public var name: String
    public var cells: [CellPosition: SpreadsheetCell]
    public var merges: [CellRange]
    /// Number of rows and columns to show (through the last non-empty cell or merge).
    public var rowCount: Int
    public var columnCount: Int
    /// True when cells beyond the display limits were dropped.
    public var truncated: Bool

    public init(name: String, cells: [CellPosition: SpreadsheetCell] = [:], merges: [CellRange] = [],
                truncated: Bool = false) {
        self.name = name
        self.cells = cells
        self.merges = merges
        self.truncated = truncated
        let positions = cells.keys.map { ($0.row, $0.column) } + merges.map { ($0.end.row, $0.end.column) }
        self.rowCount = (positions.map(\.0).max() ?? -1) + 1
        self.columnCount = (positions.map(\.1).max() ?? -1) + 1
    }

    public subscript(_ reference: String) -> SpreadsheetCell? {
        CellPosition(reference: reference).flatMap { cells[$0] }
    }
}

/// A workbook's visible sheets, in tab order. Aggregate root for the spreadsheet viewer.
public struct Workbook: Equatable, Sendable {
    public var sheets: [Worksheet]

    public init(sheets: [Worksheet]) { self.sheets = sheets }

    public func sheet(named name: String) -> Worksheet? { sheets.first { $0.name == name } }
}

/// Spreadsheet file types Aide can display, read-only.
public enum SpreadsheetFormat: String, CaseIterable, Sendable {
    /// Excel workbook (Office Open XML).
    case xlsx
    /// Excel macro-enabled workbook; macros are ignored.
    case xlsm

    public init?(url: URL) { self.init(rawValue: url.pathExtension.lowercased()) }

    public var title: String {
        switch self {
        case .xlsx: return "Excel Workbook"
        case .xlsm: return "Excel Macro-Enabled Workbook"
        }
    }
}

// MARK: Number formats

/// The subset of Excel number formats needed to show values the way the sheet's author chose:
/// general, fixed decimals, thousands separators, percent, scientific, currency symbols, dates and times.
public struct SpreadsheetNumberFormat: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case general
        case text
        case number(decimals: Int, grouping: Bool, percent: Bool, scientific: Bool)
        case dateTime(date: Bool, time: Bool, seconds: Bool)
    }

    public var kind: Kind
    public var prefix: String
    public var suffix: String

    public init(kind: Kind, prefix: String = "", suffix: String = "") {
        self.kind = kind
        self.prefix = prefix
        self.suffix = suffix
    }

    public static let general = SpreadsheetNumberFormat(kind: .general)

    public var isDate: Bool { if case .dateTime = kind { return true } else { return false } }

    /// Built-in format IDs (ECMA-376 §18.8.30) that need no code in styles.xml.
    static let builtInCodes: [Int: String] = [
        0: "General", 1: "0", 2: "0.00", 3: "#,##0", 4: "#,##0.00", 9: "0%", 10: "0.00%", 11: "0.00E+00",
        12: "# ?/?", 13: "# ??/??", 14: "m/d/yyyy", 15: "d-mmm-yy", 16: "d-mmm", 17: "mmm-yy",
        18: "h:mm AM/PM", 19: "h:mm:ss AM/PM", 20: "h:mm", 21: "h:mm:ss", 22: "m/d/yyyy h:mm",
        37: "#,##0 ;(#,##0)", 38: "#,##0 ;[Red](#,##0)", 39: "#,##0.00;(#,##0.00)", 40: "#,##0.00;[Red](#,##0.00)",
        45: "mm:ss", 46: "[h]:mm:ss", 47: "mmss.0", 48: "##0.0E+0", 49: "@",
    ]

    public init(id: Int, code: String?) {
        if let code { self = Self(code: code); return }
        if let builtIn = Self.builtInCodes[id] { self = Self(code: builtIn); return }
        // Locale-specific built-in date IDs (27–36, 50–58) default to a date.
        if (27...36).contains(id) || (50...58).contains(id) {
            self = SpreadsheetNumberFormat(kind: .dateTime(date: true, time: false, seconds: false))
        } else {
            self = .general
        }
    }

    public init(code: String) {
        let section = Self.firstSection(code)
        // Literal text (quotes, backslash escapes) and bracketed modifiers removed, for classification.
        var plain = ""
        var literalPrefix = "", literalSuffix = ""
        var seenPlaceholder = false
        var chars = Array(section)
        var i = 0
        func appendLiteral(_ s: String) {
            if seenPlaceholder { literalSuffix += s } else { literalPrefix += s }
        }
        while i < chars.count {
            let c = chars[i]
            switch c {
            case "\"":
                var j = i + 1, s = ""
                while j < chars.count, chars[j] != "\"" { s.append(chars[j]); j += 1 }
                appendLiteral(s)
                i = j + 1
                continue
            case "\\":
                if i + 1 < chars.count { appendLiteral(String(chars[i + 1])) }
                i += 2
                continue
            case "[":
                var j = i + 1, s = ""
                while j < chars.count, chars[j] != "]" { s.append(chars[j]); j += 1 }
                if s.hasPrefix("$") {
                    // [$€-407]: currency symbol before the locale.
                    let symbol = s.dropFirst().split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
                    appendLiteral(String(symbol))
                } else if ["h", "hh", "m", "mm", "s", "ss"].contains(s.lowercased()) {
                    plain += s   // elapsed time: [h]:mm
                }
                i = j + 1
                continue
            case "_", "*":
                i += 2   // padding / fill: skip the following character
                continue
            case "$", "€", "£", "¥", "(", ")", "+", "-", " ", ":", "/", ",", ".", "%":
                if c == "$" || c == "€" || c == "£" || c == "¥" { appendLiteral(String(c)) }
                plain.append(c)
            case "0", "#", "?":
                seenPlaceholder = true
                plain.append(c)
            default:
                plain.append(c)
            }
            i += 1
        }
        chars = Array(plain.lowercased())
        let lower = String(chars)

        if lower.trimmingCharacters(in: .whitespaces) == "general" || lower.isEmpty && literalPrefix.isEmpty {
            self = .general
            return
        }
        if lower.contains("@") && !lower.contains("0") && !lower.contains("#") {
            self = SpreadsheetNumberFormat(kind: .text)
            return
        }
        let hasDate = lower.contains("d") || lower.contains("y")
        let hasTime = lower.contains("h") || lower.contains("s")
        let hasMonth = lower.contains("m")
        if hasDate || hasTime || (hasMonth && !lower.contains("0") && !lower.contains("#")) {
            self = SpreadsheetNumberFormat(kind: .dateTime(date: hasDate || (hasMonth && !hasTime),
                                                           time: hasTime, seconds: lower.contains("s")))
            return
        }
        let scientific = lower.contains("e+") || lower.contains("e-")
        var decimals = 0
        if let dot = lower.firstIndex(of: ".") {
            decimals = lower[lower.index(after: dot)...].prefix { "0#?".contains($0) }.count
        }
        let percent = lower.contains("%")
        let grouping = lower.contains(",") && (lower.contains("#,") || lower.contains("0,"))
        let suffix = literalSuffix.trimmingCharacters(in: .whitespaces)
        self = SpreadsheetNumberFormat(
            kind: .number(decimals: decimals, grouping: grouping, percent: percent, scientific: scientific),
            prefix: literalPrefix.trimmingCharacters(in: .whitespaces),
            suffix: suffix.isEmpty ? "" : (suffix.first?.isLetter == true ? " " + suffix : suffix))
    }

    /// The part of a format code for positive numbers (before the first unquoted ';').
    private static func firstSection(_ code: String) -> String {
        var inQuote = false
        var result = ""
        var escape = false
        for c in code {
            if escape { result.append(c); escape = false; continue }
            if c == "\\" { escape = true; result.append(c); continue }
            if c == "\"" { inQuote.toggle() }
            if c == ";" && !inQuote { break }
            result.append(c)
        }
        return result
    }

    /// Formats a numeric cell value.
    public func format(_ value: Double, date1904: Bool = false, locale: Locale = .current) -> String {
        switch kind {
        case .general, .text:
            return Self.general(value)
        case let .number(decimals, grouping, percent, scientific):
            let v = percent ? value * 100 : value
            var body: String
            if scientific {
                body = String(format: "%.\(decimals)E", locale: Locale(identifier: "en_US_POSIX"), v)
            } else {
                let f = NumberFormatter()
                f.locale = locale
                f.numberStyle = .decimal
                f.usesGroupingSeparator = grouping
                f.minimumFractionDigits = decimals
                f.maximumFractionDigits = decimals
                f.roundingMode = .halfUp
                body = f.string(from: NSNumber(value: abs(v))) ?? Self.general(abs(v))
                if v < 0, body.contains(where: { $0 != "0" && $0.isNumber }) { body = "-" + body }
            }
            if body.hasPrefix("-"), !prefix.isEmpty {
                return "-" + prefix + body.dropFirst() + (percent ? "%" : "") + suffix
            }
            return prefix + body + (percent ? "%" : "") + suffix
        case let .dateTime(date, time, seconds):
            guard let d = Self.date(fromSerial: value, date1904: date1904) else { return Self.general(value) }
            let f = DateFormatter()
            f.locale = locale
            f.timeZone = TimeZone(identifier: "UTC")
            if date {
                f.dateStyle = .medium
                f.timeStyle = time ? (seconds ? .medium : .short) : .none
            } else {
                f.dateStyle = .none
                f.timeStyle = seconds ? .medium : .short
            }
            return f.string(from: d)
        }
    }

    /// Excel's "General": integers as is, others to at most 10 significant digits.
    static func general(_ value: Double) -> String {
        if value.isNaN || value.isInfinite { return "#NUM!" }
        if value == value.rounded(), abs(value) < 1e15 { return String(Int64(value)) }
        var s = String(format: "%.10g", locale: Locale(identifier: "en_US_POSIX"), value)
        if s.contains("e") { return s.uppercased() }
        if s.contains(".") {
            while s.hasSuffix("0") { s.removeLast() }
            if s.hasSuffix(".") { s.removeLast() }
        }
        return s
    }

    /// Serial day number to a UTC date. Excel's 1900 system treats 1900 as a leap year, so serial 1 is
    /// 1 Jan 1900 and serial 61 is 1 Mar 1900: count from 1899-12-31 before the fictitious 29 Feb, 1899-12-30 after.
    public static func date(fromSerial serial: Double, date1904: Bool = false) -> Date? {
        guard serial.isFinite, serial >= 0, serial < 2_958_466 else { return nil }
        let epoch: Double = date1904 ? -2_082_844_800   // 1904-01-01 UTC
            : serial < 60 ? -2_209_075_200               // 1899-12-31
            : -2_209_161_600                              // 1899-12-30
        let seconds = (serial * 86_400).rounded()
        return Date(timeIntervalSince1970: epoch + seconds)
    }
}
