import XCTest
import Compression
@testable import AideCore

/// Builds ZIP archives in memory: deflated entries (as Excel writes them) unless `stored`.
enum ZipFixture {
    static func make(_ files: [(String, String)], stored: Bool = false) -> Data {
        var out = Data(), central = Data()
        for (name, text) in files {
            let raw = Data(text.utf8)
            let crc = ZipArchive.crc32(raw)
            let body = stored ? raw : deflate(raw)
            let method: UInt16 = stored ? 0 : 8
            let offset = UInt32(out.count)
            let nameData = Data(name.utf8)
            let sizes: [Data] = [le32(UInt32(body.count)), le32(UInt32(raw.count)), le16(UInt16(nameData.count))]
            let local: [Data] = [le32(0x0403_4B50), le16(20), le16(0), le16(method), le16(0), le16(0), le32(crc)]
                + sizes + [le16(0), nameData, body]
            let entry: [Data] = [le32(0x0201_4B50), le16(20), le16(20), le16(0), le16(method), le16(0), le16(0), le32(crc)]
                + sizes + [le16(0), le16(0), le16(0), le16(0), le32(0), le32(offset), nameData]
            out.append(contentsOf: local.reduce(Data(), +))
            central.append(contentsOf: entry.reduce(Data(), +))
        }
        let cdOffset = UInt32(out.count)
        out += central
        let n = UInt16(files.count)
        let end: [Data] = [le32(0x0605_4B50), le16(0), le16(0), le16(n), le16(n), le32(UInt32(central.count)), le32(cdOffset), le16(0)]
        out.append(contentsOf: end.reduce(Data(), +))
        return out
    }

    static func deflate(_ data: Data) -> Data {
        var dst = [UInt8](repeating: 0, count: data.count + 1024)
        let n = data.withUnsafeBytes { src in
            compression_encode_buffer(&dst, dst.count, src.bindMemory(to: UInt8.self).baseAddress!, data.count, nil, COMPRESSION_ZLIB)
        }
        return Data(dst.prefix(n))
    }

    private static func le16(_ v: UInt16) -> Data { Data([UInt8(v & 0xFF), UInt8(v >> 8)]) }
    private static func le32(_ v: UInt32) -> Data { Data((0..<4).map { UInt8((v >> (8 * $0)) & 0xFF) }) }
}

/// A two-sheet workbook (plus one hidden) covering strings, numbers, formats, dates, booleans, errors and merges.
enum WorkbookFixture {
    static let ns = #"xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships""#

    static func data(date1904: Bool = false) -> Data {
        ZipFixture.make([
            ("[Content_Types].xml", "<Types/>"),
            ("xl/workbook.xml", """
            <workbook \(ns)><workbookPr\(date1904 ? " date1904=\"1\"" : "")/><sheets>
            <sheet name="Sales" sheetId="1" r:id="rId1"/>
            <sheet name="Secret" sheetId="2" state="hidden" r:id="rId2"/>
            <sheet name="Notes &amp; More" sheetId="3" r:id="rId3"/>
            </sheets></workbook>
            """),
            ("xl/_rels/workbook.xml.rels", """
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
            <Relationship Id="rId1" Target="worksheets/sheet1.xml"/>
            <Relationship Id="rId2" Target="worksheets/sheet2.xml"/>
            <Relationship Id="rId3" Target="/xl/worksheets/sheet3.xml"/>
            </Relationships>
            """),
            ("xl/sharedStrings.xml", """
            <sst \(ns)><si><t>Item</t></si><si><t>Amount</t></si>
            <si><r><t>Ap</t></r><r><rPr><b/></rPr><t>ples</t></r><rPh><t>ignored</t></rPh></si>
            <si><t>Quarterly &lt;Report&gt;</t></si></sst>
            """),
            ("xl/styles.xml", """
            <styleSheet \(ns)>
            <numFmts><numFmt numFmtId="164" formatCode="&quot;$&quot;#,##0.00"/><numFmt numFmtId="165" formatCode="yyyy\\-mm\\-dd"/></numFmts>
            <fonts><font/><font><b/></font></fonts>
            <cellXfs>
              <xf numFmtId="0" fontId="0"/>
              <xf numFmtId="0" fontId="1"><alignment horizontal="center"/></xf>
              <xf numFmtId="164" fontId="0"/>
              <xf numFmtId="10" fontId="0"/>
              <xf numFmtId="165" fontId="0"/>
              <xf numFmtId="3" fontId="0"/>
            </cellXfs></styleSheet>
            """),
            ("xl/worksheets/sheet1.xml", """
            <worksheet \(ns)><sheetData>
            <row r="1"><c r="A1" t="s" s="1"><v>3</v></c></row>
            <row r="2"><c r="A2" t="s" s="1"><v>0</v></c><c r="B2" t="s" s="1"><v>1</v></c></row>
            <row r="3"><c r="A3" t="s"><v>2</v></c><c r="B3" s="2"><v>1234.5</v></c><c r="C3" s="3"><v>0.125</v></c></row>
            <row r="4"><c r="A4" t="inlineStr"><is><t>Pears</t></is></c><c r="B4" s="2"><f>B3*2</f><v>-20</v></c>
              <c r="C4" s="4"><v>45000</v></c><c r="D4" t="b"><v>1</v></c><c r="E4" t="e"><v>#DIV/0!</v></c></row>
            <row r="5"><c r="A5"><v>0.1</v></c><c r="F5"><f>SUM(B3:B4)</f></c><c r="B5" s="5"><v>1234567</v></c><c r="C5" t="str"><v>formula text</v></c></row>
            </sheetData><mergeCells count="1"><mergeCell ref="A1:C1"/></mergeCells></worksheet>
            """),
            ("xl/worksheets/sheet2.xml", "<worksheet \(ns)><sheetData/></worksheet>"),
            ("xl/worksheets/sheet3.xml", """
            <worksheet \(ns)><sheetData><row><c><v>7</v></c><c><v>8</v></c></row></sheetData></worksheet>
            """),
        ])
    }
}

final class ZipArchiveTests: XCTestCase {
    func testReadsDeflatedAndStoredEntries() throws {
        for stored in [false, true] {
            let zip = try ZipArchive(data: ZipFixture.make([("a.txt", "hello hello hello"), ("dir/b.xml", "<x/>")], stored: stored))
            XCTAssertEqual(zip.entryNames, ["a.txt", "dir/b.xml"])
            XCTAssertEqual(String(decoding: try zip.read("a.txt"), as: UTF8.self), "hello hello hello")
            XCTAssertThrowsError(try zip.read("missing"))
        }
    }

    func testRejectsGarbageAndTruncation() {
        XCTAssertThrowsError(try ZipArchive(data: Data("not a zip file at all, definitely not".utf8)))
        let good = ZipFixture.make([("a.txt", "some text that is long enough")])
        XCTAssertThrowsError(try ZipArchive(data: good.prefix(good.count - 30)))
        var corrupt = good
        corrupt[37] ^= 0x01   // inside the deflated body (data starts at 30 + "a.txt".count)
        let zip = try? ZipArchive(data: corrupt)
        XCTAssertNotNil(zip, "the directory is intact")
        XCTAssertThrowsError(try zip?.read("a.txt"), "the checksum catches the damage")
    }
}

final class XLSXReaderTests: XCTestCase {
    private let locale = Locale(identifier: "en_US")

    func testSheetsInOrderWithoutHidden() throws {
        let book = try XLSXReader.read(WorkbookFixture.data())
        XCTAssertEqual(book.sheets.map(\.name), ["Sales", "Notes & More"])
    }

    func testCellValuesAndFormats() throws {
        let sales = try XCTUnwrap(XLSXReader.read(WorkbookFixture.data()).sheet(named: "Sales"))
        XCTAssertEqual(sales["A1"]?.text, "Quarterly <Report>")
        XCTAssertEqual(sales["A2"], SpreadsheetCell(text: "Item", alignment: .center, bold: true))
        XCTAssertEqual(sales["A3"]?.text, "Apples", "rich text runs joined, phonetic hints dropped")
        XCTAssertEqual(sales["A4"]?.text, "Pears")
        XCTAssertEqual(sales["B3"]?.alignment, .right)
        XCTAssertEqual(sales["D4"]?.text, "TRUE")
        XCTAssertEqual(sales["E4"]?.isError, true)
        XCTAssertEqual(sales["A5"]?.text, "0.1")
        XCTAssertEqual(sales["C5"]?.text, "formula text")
        XCTAssertEqual(sales.merges, [CellRange(reference: "A1:C1")!])
        XCTAssertEqual(sales.rowCount, 5)
        XCTAssertEqual(sales["F5"], SpreadsheetCell(text: "=SUM(B3:B4)", italic: true), "formula without a cached value")
        XCTAssertEqual(sales["B4"]?.text, SpreadsheetNumberFormat(code: "\"$\"#,##0.00").format(-20), "cached value wins over formula")
        XCTAssertEqual(sales.columnCount, 6)
        XCTAssertFalse(sales.truncated)
    }

    func testFormattedNumbersInCurrentLocale() throws {
        let sales = try XCTUnwrap(XLSXReader.read(WorkbookFixture.data()).sheet(named: "Sales"))
        // The reader formats with Locale.current; compare against the same formatting.
        XCTAssertEqual(sales["B3"]?.text, SpreadsheetNumberFormat(code: "\"$\"#,##0.00").format(1234.5))
        XCTAssertEqual(sales["C3"]?.text, SpreadsheetNumberFormat(code: "0.00%").format(0.125))
        XCTAssertEqual(sales["B5"]?.text, SpreadsheetNumberFormat(code: "#,##0").format(1_234_567))
        XCTAssertEqual(sales["C4"]?.text, SpreadsheetNumberFormat(code: "yyyy-mm-dd").format(45000))
    }

    func testCellsWithoutReferences() throws {
        let notes = try XCTUnwrap(XLSXReader.read(WorkbookFixture.data()).sheet(named: "Notes & More"))
        XCTAssertEqual(notes["A1"]?.text, "7")
        XCTAssertEqual(notes["B1"]?.text, "8")
    }

    func testLimitsTruncate() throws {
        let book = try XLSXReader.read(WorkbookFixture.data(), limits: .init(maxRows: 3, maxColumns: 2, maxCells: 100))
        let sales = book.sheets[0]
        XCTAssertTrue(sales.truncated)
        XCTAssertNil(sales["C3"])
        XCTAssertNotNil(sales["B3"])
        XCTAssertEqual(sales.merges, [CellRange(reference: "A1:B1")!])
    }

    func testNotAWorkbook() {
        XCTAssertThrowsError(try XLSXReader.read(Data("plain text".utf8)))
        XCTAssertThrowsError(try XLSXReader.read(ZipFixture.make([("word/document.xml", "<w/>")])))
    }
}

final class SpreadsheetNumberFormatTests: XCTestCase {
    private let en = Locale(identifier: "en_US")

    /// Formatted, with the narrow no-break space macOS puts before AM/PM made a plain space.
    private func f(_ code: String, _ v: Double) -> String {
        SpreadsheetNumberFormat(code: code).format(v, locale: en).replacingOccurrences(of: "\u{202F}", with: " ")
    }

    func testNumbers() {
        XCTAssertEqual(f("General", 3), "3")
        XCTAssertEqual(f("General", 0.1 + 0.2), "0.3")
        XCTAssertEqual(f("General", 1.0 / 3.0), "0.3333333333")
        XCTAssertEqual(f("0.00", 2.005), "2.01")
        XCTAssertEqual(f("#,##0", 1_234_567.8), "1,234,568")
        XCTAssertEqual(f("#,##0.00", -1234.5), "-1,234.50")
        XCTAssertEqual(f("0%", 0.256), "26%")
        XCTAssertEqual(f("0.00E+00", 12345), "1.23E+04")
        XCTAssertEqual(f("0.0", -0.01), "0.0", "no negative zero")
    }

    func testCurrencyAndLiterals() {
        XCTAssertEqual(f("\"$\"#,##0.00", 1234.5), "$1,234.50")
        XCTAssertEqual(f("$#,##0.00_);($#,##0.00)", -5), "-$5.00")
        XCTAssertEqual(f("[$€-407]#,##0.00", 3), "€3.00")
        XCTAssertEqual(f("0.0\" kg\"", 2), "2.0 kg")
    }

    func testDates() {
        XCTAssertEqual(SpreadsheetNumberFormat(id: 14, code: nil).format(45000, locale: en), "Mar 15, 2023")
        XCTAssertEqual(f("yyyy-mm-dd", 1), "Jan 1, 1900")
        XCTAssertEqual(f("yyyy-mm-dd", 59), "Feb 28, 1900")
        XCTAssertEqual(f("yyyy-mm-dd", 61), "Mar 1, 1900", "Excel's fictitious 29 Feb 1900 is absorbed")
        XCTAssertEqual(f("h:mm", 0.75), "6:00 PM")
        XCTAssertEqual(f("m/d/yyyy h:mm", 45000.5), "Mar 15, 2023 at 12:00 PM")
        XCTAssertEqual(SpreadsheetNumberFormat(code: "yyyy-mm-dd").format(0, date1904: true, locale: en), "Jan 1, 1904")
        XCTAssertEqual(f("mmm-yy", 45000), "Mar 15, 2023")
    }

    func testClassification() {
        XCTAssertEqual(SpreadsheetNumberFormat(code: "@").kind, .text)
        XCTAssertTrue(SpreadsheetNumberFormat(code: "[h]:mm:ss").isDate)
        XCTAssertTrue(SpreadsheetNumberFormat(id: 30, code: nil).isDate)
        XCTAssertFalse(SpreadsheetNumberFormat(code: "0.00\" days\"").isDate, "quoted text isn't a date token")
        XCTAssertEqual(SpreadsheetNumberFormat(id: 200, code: nil), .general)
    }

    func testCellReferences() {
        XCTAssertEqual(CellPosition(reference: "A1"), CellPosition(row: 0, column: 0))
        XCTAssertEqual(CellPosition(reference: "$AB$12"), CellPosition(row: 11, column: 27))
        XCTAssertNil(CellPosition(reference: "1A"))
        XCTAssertNil(CellPosition(reference: "A0"))
        XCTAssertEqual(CellPosition.columnName(0), "A")
        XCTAssertEqual(CellPosition.columnName(27), "AB")
        XCTAssertEqual(CellPosition.columnName(702), "AAA")
    }
}

final class SpreadsheetHTMLTests: XCTestCase {
    func testGridEscapingAndMerges() throws {
        let sales = try XCTUnwrap(XLSXReader.read(WorkbookFixture.data()).sheet(named: "Sales"))
        let html = SpreadsheetHTML.page(sales, title: "Book <1>")
        XCTAssertTrue(html.contains("<title>Book &lt;1&gt;</title>"))
        XCTAssertTrue(html.contains("<th>A</th><th>B</th><th>C</th><th>D</th><th>E</th><th>F</th></tr>"))
        XCTAssertTrue(html.contains("<tr><th>1</th><td colspan=\"3\" class=\"center b\">Quarterly &lt;Report&gt;</td><td></td><td></td><td></td></tr>"))
        XCTAssertFalse(html.contains("<script"))
        XCTAssertTrue(html.contains("default-src 'none'"))
        XCTAssertFalse(html.contains("Only the first rows"))
    }

    func testPrintModeAndEmptySheet() {
        let html = SpreadsheetHTML.page(Worksheet(name: "Empty"), title: "Book", mode: .print)
        XCTAssertTrue(html.contains("<h1>Book — Empty</h1>"))
        XCTAssertTrue(html.contains("This sheet is empty."))
    }

    func testTruncationNote() {
        let sheet = Worksheet(name: "Big", cells: [CellPosition(row: 0, column: 0): SpreadsheetCell(text: "x")], truncated: true)
        XCTAssertTrue(SpreadsheetHTML.page(sheet, title: "B").contains("Only the first rows"))
    }
}
