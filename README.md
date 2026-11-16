# Aide

A native macOS app for working with text in a repository:

- **Markdown editor & viewer** — syntax-highlighted editing, live GitHub-flavored preview, outline, export.
- **Source code viewer** — syntax highlighting for common languages, line numbers, find.
- **Diff viewer** — side-by-side and unified diffs between any two git revisions of a file
  (commit ↔ commit, commit ↔ working tree), plus stepping through a file's history.

Built with SwiftUI + AppKit as a Swift package. See `docs/ARCHITECTURE.md`.

## Build & run

```sh
./scripts/build-app.sh          # release build → dist/Aide.app (ad-hoc signed)
./scripts/run.sh [files…]       # build, then launch (optionally opening files/folders)
open dist/Aide.app
swift run Aide                  # run unbundled (debug); activates as a regular app
swift test                      # run unit tests
```

Requires macOS 14+ and Xcode 16+ (Swift 6 toolchain; modules use Swift 5 language mode).

`build-app.sh` builds the `Aide` product, assembles `Contents/MacOS`, writes `Info.plist`
(bundle id `com.tjsnell.aide`, document types for Markdown, source code and plain text),
generates the icon with `scripts/make-icon.swift` + `iconutil` (cached in `.build/aide-icon`),
copies SwiftPM resource bundles into `Contents/Resources` (where `Bundle.module` looks first),
and code-signs ad hoc. Set `CONFIG=debug` or `VERSION=x.y.z` to override.

## Using Aide

- **Open** files or a folder with ⌘O / ⇧⌘O, from the welcome screen, by dropping them on a window
  or the Dock icon, or with Finder's *Open With → Aide* (`open -a Aide file.md`).
- A window shows one **workspace**: an optional folder (file tree with git status badges and a *Git*
  section for repositories) plus tabs. Opening a folder in a window that already has content opens a
  new window.
- Markdown opens in the editor with live preview; other text files open in the code editor with a
  status bar (cursor position, language, encoding, line endings, read-only toggle). Binary files show
  an info placeholder (images are previewed).
- Saving preserves the file's original encoding and line endings. Files changed on disk reload
  automatically when unmodified; otherwise Aide asks.
- Open tabs and the folder are restored per window.

## Keyboard shortcuts

| Action | Shortcut |
|---|---|
| New Markdown Document | ⌘N |
| New Window | ⇧⌘N |
| Open… / Open Folder… | ⌘O / ⇧⌘O |
| Save / Save As… | ⌘S / ⇧⌘S |
| Close Tab / Close Window | ⌘W / ⇧⌘W (middle-click a tab also closes it) |
| Next / Previous Tab | ⇧⌘] / ⇧⌘[ |
| Markdown: Editor / Split / Preview | ⌘1 / ⌘2 / ⌘3 |
| Toggle Sidebar | ⌃⌘S |
| Show Line Numbers / Wrap Lines | ⌥⌘L / ⌥⌘Z |
| Font Size Bigger / Smaller / Actual | ⌘+ / ⌘- / ⌘0 |
| Refresh Folder | ⇧⌘R |
| Find | ⌘F |
| Show File History | ⌥⌘H |
| Compare With Revision… | ⌥⌘D |
| Repository History | ⇧⌥⌘H |
| Working Changes | ⇧⌥⌘C |
| Compare Two Files… | ⇧⌥⌘D |
| Export as HTML… / PDF… | ⇧⌘E / ⌥⌘E |
| Print… | ⌘P |
| Settings… | ⌘, |

Markdown formatting shortcuts (⌘B, ⌘I, ⌘K, …) live in the *Format* menu provided by the markdown module.
