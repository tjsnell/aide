import AppKit
import AideCore
import AideSyntax

/// Builds a single read-only pane showing a file with a blame annotation gutter
/// (short sha, author, date at the start of each block) and alternating block shading.
enum BlameRenderer {
    static func build(text: String, blame: [BlameLine], language: Language, theme: SyntaxTheme,
                      metrics: PaneMetrics, tokenizer: any SyntaxTokenizing) -> PaneContent {
        let lines = TextContent.lines(of: text)
        let tokens = LineTokenMap.build(text: text, language: language, tokenizer: tokenizer)
        var byLine: [Int: BlameLine] = [:]
        for line in blame { byLine[line.lineNumber] = line }

        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd"
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")

        var builder = PaneBuilder(gutter: [.annotation, .lineNumber])
        var previousCommit: CommitID?
        var odd = false
        for (index, line) in lines.enumerated() {
            let number = index + 1
            let info = byLine[number]
            var annotation = ""
            if let info, info.commitID != previousCommit {
                if previousCommit != nil { odd.toggle() }
                previousCommit = info.commitID
                annotation = annotationText(info, formatter: dateFormatter)
            } else if info == nil, previousCommit != nil {
                previousCommit = nil
                odd.toggle()
            }
            builder.append(line, style: odd ? .blameOdd : .blameEven, gutter: [annotation, "\(number)"],
                           tokens: tokens.tokens(forLine: number))
        }
        return builder.build(theme: theme, metrics: metrics)
    }

    static func isUncommitted(_ id: CommitID) -> Bool {
        !id.rawValue.isEmpty && id.rawValue.allSatisfy { $0 == "0" }
    }

    private static func annotationText(_ line: BlameLine, formatter: DateFormatter) -> String {
        if isUncommitted(line.commitID) { return "Not Committed Yet" }
        let author = line.authorName.count > 16 ? String(line.authorName.prefix(15)) + "…" : line.authorName
        return "\(line.commitID.short) \(formatter.string(from: line.authorDate)) \(author)"
    }
}
