import AppKit
import AideCore
import AideMarkdown

/// Print for the read-only document tabs (Word and Excel).
@MainActor
enum DocumentPrinting {
    /// Word: lays the document out at the paper's printable width, black on white, paginated by AppKit.
    static func printRichText(_ text: NSAttributedString, title: String, window: NSWindow?) {
        let op = richTextOperation(text, title: title, info: printInfo())
        op.printPanel.options.formUnion([.showsPaperSize, .showsOrientation, .showsScaling, .showsPreview])
        if let window {
            op.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        } else {
            op.run()
        }
    }

    static func printInfo() -> NSPrintInfo {
        let info = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        for side in [\NSPrintInfo.topMargin, \.bottomMargin, \.leftMargin, \.rightMargin] { info[keyPath: side] = 54 }
        return info
    }

    /// The print operation for a Word document: a text view sized to the page's printable width.
    static func richTextOperation(_ text: NSAttributedString, title: String, info: NSPrintInfo) -> NSPrintOperation {
        let width = info.paperSize.width - info.leftMargin - info.rightMargin
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: 100))
        textView.appearance = NSAppearance(named: .aqua)
        textView.isEditable = false
        textView.drawsBackground = false
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.isVerticallyResizable = true
        textView.textStorage?.setAttributedString(text)
        if let container = textView.textContainer, let layout = textView.layoutManager {
            layout.ensureLayout(for: container)
            let height = layout.usedRect(for: container).height
            textView.setFrameSize(NSSize(width: width, height: max(height, 1)))
        }
        let op = NSPrintOperation(view: textView, printInfo: info)
        op.jobTitle = title
        return op
    }

    /// Excel: prints the selected sheet, scaled to fit the page width. Row numbers print on every row.
    static func printSheet(_ sheet: Worksheet, title: String) {
        MarkdownExporter.print(html: SpreadsheetHTML.page(sheet, title: title, mode: .print), title: title)
    }
}
