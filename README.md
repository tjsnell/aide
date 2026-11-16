# Aide

A native macOS app for working with text in a repository:

- **Markdown editor & viewer** — syntax-highlighted editing, live GitHub-flavored preview, outline, export.
- **Source code viewer** — syntax highlighting for common languages, line numbers, find.
- **Diff viewer** — side-by-side and unified diffs between any two git revisions of a file
  (commit ↔ commit, commit ↔ working tree), plus stepping through a file's history.

Built with SwiftUI + AppKit as a Swift package. See `docs/ARCHITECTURE.md`.

## Build & run

```sh
./scripts/build-app.sh          # builds dist/Aide.app
open dist/Aide.app
swift test                      # run unit tests
```

Requires macOS 14+ and Xcode 16+.
