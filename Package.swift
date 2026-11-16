// swift-tools-version: 6.0
import PackageDescription

let v5: [SwiftSetting] = [.swiftLanguageMode(.v5)]

let package = Package(
    name: "Aide",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Aide", targets: ["AideApp"]),
    ],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-markdown.git", from: "0.5.0"),
    ],
    targets: [
        // Domain model + service contracts. No UI, no dependencies.
        .target(name: "AideCore", swiftSettings: v5),

        // Syntax highlighting engine + code text view (NSTextView based).
        .target(name: "AideSyntax", dependencies: ["AideCore"], swiftSettings: v5),

        // Markdown -> HTML rendering, preview (WKWebView) and editor views.
        .target(name: "AideMarkdown",
                dependencies: ["AideCore", "AideSyntax",
                               .product(name: "Markdown", package: "swift-markdown")],
                resources: [.process("Resources")],
                swiftSettings: v5),

        // Line/word diff algorithms.
        .target(name: "AideDiff", dependencies: ["AideCore"], swiftSettings: v5),

        // Git access via the git CLI.
        .target(name: "AideGit", dependencies: ["AideCore"], swiftSettings: v5),

        // Diff + history UI.
        .target(name: "AideDiffUI",
                dependencies: ["AideCore", "AideSyntax", "AideDiff", "AideGit"],
                swiftSettings: v5),

        // App shell.
        .executableTarget(name: "AideApp",
                          dependencies: ["AideCore", "AideSyntax", "AideMarkdown",
                                         "AideDiff", "AideGit", "AideDiffUI"],
                          swiftSettings: v5),

        .testTarget(name: "AideCoreTests", dependencies: ["AideCore"], swiftSettings: v5),
        .testTarget(name: "AideSyntaxTests", dependencies: ["AideSyntax"], swiftSettings: v5),
        .testTarget(name: "AideMarkdownTests", dependencies: ["AideMarkdown"], swiftSettings: v5),
        .testTarget(name: "AideDiffTests", dependencies: ["AideDiff"], swiftSettings: v5),
        .testTarget(name: "AideGitTests", dependencies: ["AideGit"], swiftSettings: v5),
    ]
)
