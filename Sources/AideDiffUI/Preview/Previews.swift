#if DEBUG
import SwiftUI
import AideCore
import AideSyntax

/// Sample texts for previews.
enum PreviewSamples {
    static let old = """
    import Foundation

    /* A small model
       used in previews. */
    struct Person {
        var name: String
        var age: Int

        func describe() -> String {
            return name + " is " + String(age)
        }
    }
    """ + String(repeating: "\n// filler line", count: 40) + """

    func main() {
        let p = Person(name: "Ada", age: 36)
        print(p.describe())
    }
    """

    static let new = """
    import Foundation

    /* A small model
       used in previews (updated). */
    struct Person: Codable {
        var name: String
        var age: Int
        var email: String?

        func describe() -> String {
            "\\(name) is \\(age)"
        }
    }
    """ + String(repeating: "\n// filler line", count: 40) + """

    func main() {
        let p = Person(name: "Ada", age: 36, email: nil)
        print(p.describe())
    }
    """
}

/// Hosts a `DiffView` with the preview engine and a local layout state.
private struct DiffPreviewHost: View {
    var old = PreviewSamples.old
    var new = PreviewSamples.new
    var isBinary = false
    @State var layout: DiffLayout = .sideBySide

    var body: some View {
        DiffView(oldText: old, newText: new, language: .swift, oldTitle: "Person.swift @ a1b2c3d",
                 newTitle: "Person.swift (Working Tree)", layout: $layout, isBinary: isBinary,
                 engine: PreviewDiffEngine(), tokenizer: SyntaxHighlighter.shared)
    }
}

#Preview("Diff – side by side") {
    DiffPreviewHost()
        .frame(width: 1000, height: 600)
}

#Preview("Diff – unified") {
    DiffPreviewHost(layout: .unified)
        .frame(width: 800, height: 600)
}

#Preview("Diff – identical") {
    DiffPreviewHost(new: PreviewSamples.old)
        .frame(width: 700, height: 400)
}

#Preview("Diff – binary") {
    DiffPreviewHost(isBinary: true)
        .frame(width: 700, height: 400)
}

#Preview("File history") {
    FileHistoryView(repository: PreviewRepository(), fileURL: PreviewRepository.fileURL, workingText: nil)
        .environment(\.diffEngine, PreviewDiffEngine())
        .frame(width: 1200, height: 700)
}

#Preview("Repository browser") {
    RepositoryBrowserView(repository: PreviewRepository())
        .environment(\.diffEngine, PreviewDiffEngine())
        .frame(width: 1300, height: 700)
}

#Preview("Working changes") {
    WorkingChangesView(repository: PreviewRepository())
        .environment(\.diffEngine, PreviewDiffEngine())
        .frame(width: 1100, height: 600)
}
#endif
