# Aide architecture

Swift package, macOS 14+, SwiftUI with AppKit where needed (NSTextView, WKWebView). Swift 5 language mode.

## Bounded contexts / modules

| Module | Context | Responsibility | Owner |
|---|---|---|---|
| `AideCore` | Shared kernel | Domain model (Language, DocumentDescriptor, TextContent, Commit, RevisionRef, FileDiff, DiffLine, SyntaxToken, OutlineItem, settings keys) and service protocols (`GitRepositoryService`, `DiffComputing`, `SyntaxTokenizing`, `MarkdownRendering`). No dependencies. | lead |
| `AideSyntax` | Presentation of source | Tokenizer for all languages, themes (light/dark), `CodeTextView` (NSTextView + line-number gutter), `CodeEditorController`. | syntax |
| `AideMarkdown` | Markdown authoring | swift-markdown → HTML (GFM: tables, task lists, strikethrough, fenced code w/ highlighting), preview (WKWebView), editor (split/preview/editor), outline, HTML/PDF export, print. | markdown |
| `AideDiff` | Comparison | Myers line diff, inline word diff, hunks, side-by-side rows, unified patch. | engine |
| `AideGit` | Version history | `GitRepository` over git CLI: log, file history (--follow), show file at revision, status, changed files between revisions, blame, branches. | engine |
| `AideDiffUI` | Comparison UI | `DiffView` (side-by-side/unified), `FileHistoryView` (multi-revision compare, stepping), `RepositoryBrowserView`, `WorkingChangesView`. | diffui |
| `AideApp` | App shell | Windows, folder sidebar, tabs, document routing, menus/commands, settings, `.app` bundling. | shell |

Dependency direction: `AideApp → AideDiffUI → {AideSyntax, AideDiff, AideGit} → AideCore`; `AideMarkdown → {AideSyntax, AideCore}`.

## Contracts
Each module's public surface was first defined as compilable stubs in `Sources/<Module>/API.swift`.
Owners replace the stubs with implementations while keeping signatures (additive changes only).

## Key decisions
- **git via CLI** (`/usr/bin/git` or `xcrun git`) rather than libgit2: no native dependency, full feature parity.
- **Native diff engine** so arbitrary texts (unsaved buffers, two files) can be compared, not only git objects.
- **Own tokenizer** rather than JS highlighters: same tokens feed NSTextView attributes and HTML preview spans.
- **WKWebView preview** for faithful HTML/CSS rendering of markdown, with `data-line` attributes for scroll sync.
