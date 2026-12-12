import SwiftUI
import AppKit
import UniformTypeIdentifiers
import AideCore

/// One row of Go to File or the command palette.
struct QuickPickerRow: Identifiable {
    let id: String
    let title: AttributedString
    let detail: AttributedString?
    let trailing: String
    let icon: NSImage?
    let isChecked: Bool
    let run: @MainActor () -> Void
}

/// Type-to-find overlay at the top of the window, after Herdr's picker: type to filter,
/// ↑/↓ (or ⌃P/⌃N) to choose, Return to run, Esc or a click outside to leave.
struct QuickPickerOverlay: View {
    @ObservedObject var workspace: Workspace
    let kind: PickerKind

    @State private var query = ""
    @State private var rows: [QuickPickerRow] = []
    @State private var selection = 0
    @State private var keyMonitor: Any?
    @FocusState private var fieldFocused: Bool

    static let maxRows = 60
    static let rowHeight: CGFloat = 42

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.08)
                .contentShape(Rectangle())
                .onTapGesture { workspace.closePicker() }
            card
                .padding(.top, 48)
        }
        .onAppear(perform: installKeys)
        .onDisappear(perform: removeKeys)
        .task(id: RankKey(query: query, fileCount: workspace.quickOpenFiles.count)) { await updateRows() }
    }

    private var card: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: kind == .files ? "doc.text.magnifyingglass" : "command")
                    .foregroundStyle(.secondary)
                TextField(kind == .files ? "Go to file" : "Run a command", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 17))
                    .focused($fieldFocused)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            Divider()
            if rows.isEmpty {
                Text(emptyText)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 18)
            } else {
                list
            }
        }
        .frame(width: 600)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.12)))
        .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
        .onAppear { fieldFocused = true }
    }

    private var emptyText: String {
        switch kind {
        case .files:
            if workspace.rootURL == nil { return "Open a folder to find files in it." }
            return workspace.quickOpenFiles.isEmpty && query.isEmpty ? "Listing files…" : "No matching files"
        case .commands:
            return "No matching commands"
        }
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        rowView(row, selected: index == selection)
                            .contentShape(Rectangle())
                            .onTapGesture { run(row) }
                            .onHover { if $0 { selection = index } }
                    }
                }
                .padding(6)
            }
            .frame(height: min(CGFloat(rows.count) * Self.rowHeight + 12, 380))
            .onChange(of: selection) { _, value in
                if rows.indices.contains(value) { proxy.scrollTo(rows[value].id) }
            }
        }
    }

    private func rowView(_ row: QuickPickerRow, selected: Bool) -> some View {
        HStack(spacing: 10) {
            if let icon = row.icon {
                Image(nsImage: icon).resizable().frame(width: 18, height: 18)
            } else {
                Image(systemName: "checkmark")
                    .font(.caption.weight(.semibold))
                    .frame(width: 18)
                    .opacity(row.isChecked ? 1 : 0)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(row.title).lineLimit(1)
                if let detail = row.detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
            }
            Spacer(minLength: 12)
            if !row.trailing.isEmpty {
                Text(row.trailing)
                    .font(.callout.monospaced())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: Self.rowHeight)
        .background(RoundedRectangle(cornerRadius: 6).fill(selected ? Color.accentColor.opacity(0.22) : .clear))
    }

    // MARK: Ranking

    private struct RankKey: Equatable {
        var query: String
        var fileCount: Int
    }

    private func updateRows() async {
        let newRows: [QuickPickerRow]
        switch kind {
        case .commands:
            newRows = MenuCommandIndex.rank(query, workspace.paletteCommands, limit: Self.maxRows).map { command, match in
                QuickPickerRow(id: "c\(command.id)",
                               title: Self.highlight(command.title, match?.positions ?? []),
                               detail: AttributedString(command.menuPath),
                               trailing: command.shortcut, icon: nil, isChecked: command.isChecked,
                               run: { command.perform() })
            }
        case .files:
            guard let root = workspace.rootURL else { rows = []; return }
            let files = workspace.quickOpenFiles
            let typed = query
            let limit = Self.maxRows
            let hits: [QuickOpenRanker.Hit]
            if typed.trimmingCharacters(in: .whitespaces).isEmpty {
                hits = recentFirst(files, root: root)
            } else {
                hits = await Task.detached(priority: .userInitiated) {
                    QuickOpenRanker.rank(typed, files, limit: limit)
                }.value
            }
            guard !Task.isCancelled else { return }
            newRows = hits.map { hit in fileRow(hit, root: root) }
        }
        rows = newRows
        selection = 0
    }

    /// With nothing typed: files opened recently in this folder, then the rest in order.
    private func recentFirst(_ files: [QuickOpenFile], root: URL) -> [QuickOpenRanker.Hit] {
        let base = root.standardizedFileURL.path + "/"
        let recent = RecentItems.shared.urls
            .map { $0.standardizedFileURL.path }
            .filter { $0.hasPrefix(base) && !URL(fileURLWithPath: $0).isExistingDirectory }
            .map { QuickOpenFile(relativePath: String($0.dropFirst(base.count))) }
        var seen = Set(recent.map(\.relativePath))
        var ordered = recent
        for file in files where ordered.count < Self.maxRows && !seen.contains(file.relativePath) {
            seen.insert(file.relativePath)
            ordered.append(file)
        }
        return ordered.prefix(Self.maxRows).map { QuickOpenRanker.Hit(file: $0, score: 0, namePositions: [], pathPositions: []) }
    }

    private func fileRow(_ hit: QuickOpenRanker.Hit, root: URL) -> QuickPickerRow {
        let file = hit.file
        let folder = file.folder
        // Path matches split into the folder part and the name part (after the "/").
        var namePositions = hit.namePositions
        var folderPositions: [Int] = []
        if !hit.pathPositions.isEmpty {
            let nameStart = folder.isEmpty ? 0 : folder.count + 1
            folderPositions = hit.pathPositions.filter { $0 < folder.count }
            namePositions = hit.pathPositions.filter { $0 >= nameStart }.map { $0 - nameStart }
        }
        let type = UTType(filenameExtension: (file.name as NSString).pathExtension) ?? .data
        let url = root.appendingPathComponent(file.relativePath)
        let ws = workspace
        return QuickPickerRow(id: "f" + file.relativePath,
                              title: Self.highlight(file.name, namePositions),
                              detail: folder.isEmpty ? AttributedString(root.lastPathComponent)
                                                     : Self.highlight(folder, folderPositions),
                              trailing: "", icon: NSWorkspace.shared.icon(for: type), isChecked: false,
                              run: { ws.openFile(url) })
    }

    static func highlight(_ text: String, _ positions: [Int]) -> AttributedString {
        guard !positions.isEmpty else { return AttributedString(text) }
        let marked = Set(positions)
        var result = AttributedString()
        for (index, ch) in text.enumerated() {
            var piece = AttributedString(String(ch))
            if marked.contains(index) {
                piece.foregroundColor = .accentColor
                piece.inlinePresentationIntent = .stronglyEmphasized
            }
            result += piece
        }
        return result
    }

    // MARK: Keys

    private func run(_ row: QuickPickerRow) {
        workspace.closePicker()
        let action = row.run
        DispatchQueue.main.async { action() }
    }

    private func installKeys() {
        let window = workspace.window
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.window === window else { return event }
            let control = event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .control
            switch event.keyCode {
            case 125: move(1); return nil                 // ↓
            case 126: move(-1); return nil                // ↑
            case 121: move(8); return nil                 // Page Down
            case 116: move(-8); return nil                // Page Up
            case 53: workspace.closePicker(); return nil  // Esc
            case 36, 76:                                  // Return, Enter
                if rows.indices.contains(selection) { run(rows[selection]) } else { NSSound.beep() }
                return nil
            default:
                if control, event.charactersIgnoringModifiers == "n" { move(1); return nil }
                if control, event.charactersIgnoringModifiers == "p" { move(-1); return nil }
                return event
            }
        }
    }

    private func removeKeys() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    private func move(_ delta: Int) {
        guard !rows.isEmpty else { return }
        selection = max(0, min(rows.count - 1, selection + delta))
    }
}
