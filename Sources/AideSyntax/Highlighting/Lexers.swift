import Foundation
import AideCore

/// Registry of the lexer used for each language. Built once; lexers are immutable.
enum Lexers {
    private static let table: [Language: Lexer] = {
        var t: [Language: Lexer] = [:]
        for lang in Language.allCases {
            let lexer: Lexer?
            switch lang {
            case .swift: lexer = CodeLexer(LanguageSpecs.swift)
            case .python: lexer = CodeLexer(LanguageSpecs.python)
            case .javascript: lexer = CodeLexer(LanguageSpecs.javascript)
            case .typescript: lexer = CodeLexer(LanguageSpecs.typescript)
            case .c: lexer = CodeLexer(LanguageSpecs.c)
            case .cpp: lexer = CodeLexer(LanguageSpecs.cpp)
            case .objc: lexer = CodeLexer(LanguageSpecs.objc)
            case .java: lexer = CodeLexer(LanguageSpecs.java)
            case .kotlin: lexer = CodeLexer(LanguageSpecs.kotlin)
            case .csharp: lexer = CodeLexer(LanguageSpecs.csharp)
            case .go: lexer = CodeLexer(LanguageSpecs.go)
            case .rust: lexer = CodeLexer(LanguageSpecs.rust)
            case .ruby: lexer = CodeLexer(LanguageSpecs.ruby)
            case .php: lexer = CodeLexer(LanguageSpecs.php)
            case .sql: lexer = CodeLexer(LanguageSpecs.sql)
            case .json: lexer = JSONLexer()
            case .yaml: lexer = YAMLLexer()
            case .toml: lexer = TOMLLexer()
            case .html: lexer = MarkupLexer(isHTML: true)
            case .xml: lexer = MarkupLexer(isHTML: false)
            case .css: lexer = CSSLexer()
            case .shell: lexer = ShellLexer()
            case .dockerfile: lexer = DockerfileLexer()
            case .makefile: lexer = MakefileLexer()
            case .markdown: lexer = MarkdownLexer()
            case .plainText: lexer = nil
            }
            if let lexer { t[lang] = lexer }
        }
        return t
    }()

    static func lexer(for language: Language) -> Lexer? { table[language] }
}
