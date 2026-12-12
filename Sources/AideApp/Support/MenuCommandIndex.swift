import AppKit
import AideCore

/// A menu bar command the palette can run.
struct MenuCommand: Identifiable {
    let id: Int
    let title: String
    /// Menus above it, e.g. "View ▸ Sort Files".
    let menuPath: String
    let shortcut: String
    let isChecked: Bool
    weak var item: NSMenuItem?

    /// Runs the command as if chosen from the menu bar.
    @MainActor func perform() {
        guard let item, let menu = item.menu, let index = menu.items.firstIndex(of: item) else { NSSound.beep(); return }
        menu.performActionForItem(at: index)
    }
}

/// Collects the menu bar's enabled commands. The menus are the single source of truth: every
/// command and shortcut added to the menus shows up in the palette without extra work.
@MainActor
enum MenuCommandIndex {
    /// Titles left out: the palette itself and system-provided lists.
    static let excludedTitles: Set<String> = ["Command Palette…", "Services"]

    static func collect() -> [MenuCommand] {
        guard let main = NSApp.mainMenu else { return [] }
        main.update()
        var commands: [MenuCommand] = []
        // The application menu (About, Hide, Quit) goes last: it is rarely what you want.
        let tops = Array(main.items.dropFirst()) + Array(main.items.prefix(1))
        for top in tops {
            guard let menu = top.submenu, !top.isHidden else { continue }
            // The application menu's title in the menu bar is the app name.
            let name = top === main.items.first ? ProcessInfo.processInfo.processName : top.title
            walk(menu, path: [name], into: &commands)
        }
        return commands
    }

    private static func walk(_ menu: NSMenu, path: [String], into commands: inout [MenuCommand]) {
        menu.update()
        for item in menu.items {
            guard !item.isSeparatorItem, !item.isHidden, item.isEnabled, !item.title.isEmpty,
                  !excludedTitles.contains(item.title) else { continue }
            if let sub = item.submenu {
                guard sub !== NSApp.servicesMenu else { continue }
                walk(sub, path: path + [item.title], into: &commands)
                continue
            }
            let flags = item.keyEquivalentModifierMask
            let shortcut = ShortcutLabel.describe(key: item.keyEquivalent, command: flags.contains(.command),
                                                  shift: flags.contains(.shift), option: flags.contains(.option),
                                                  control: flags.contains(.control))
            commands.append(MenuCommand(id: commands.count, title: item.title,
                                        menuPath: path.joined(separator: " ▸ "), shortcut: shortcut,
                                        isChecked: item.state == .on, item: item))
        }
    }

    /// Commands for a query: the title counts most, the menu path helps ("view zoom").
    static func rank(_ query: String, _ commands: [MenuCommand], limit: Int) -> [(MenuCommand, FuzzyMatch?)] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return commands.prefix(limit).map { ($0, nil) } }
        var hits: [(command: MenuCommand, score: Int, titleMatch: FuzzyMatch?)] = []
        for command in commands {
            let title = FuzzyMatch.match(trimmed, in: command.title)
            let full = FuzzyMatch.match(trimmed, in: command.menuPath + " ▸ " + command.title)
            if let title, title.score + 25 >= (full?.score ?? Int.min) {
                hits.append((command, title.score + 25, title))
            } else if let full {
                hits.append((command, full.score, nil))
            }
        }
        hits.sort { a, b in
            if a.score != b.score { return a.score > b.score }
            return a.command.title.count < b.command.title.count
        }
        return hits.prefix(limit).map { ($0.command, $0.titleMatch) }
    }
}
