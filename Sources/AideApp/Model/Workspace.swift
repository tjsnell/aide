import SwiftUI
import AppKit
import Combine
import UniformTypeIdentifiers
import AideCore
import AideGit

/// Aggregate root for one window: optional root folder, its git repository, and the open tabs.
/// All file operations (open / save / revert / close) go through here so that dirty-state
/// confirmation, recents and git status stay consistent.
@MainActor
final class Workspace: ObservableObject {
    /// Files larger than this open as a "too large" placeholder instead of the editor.
    static let maxEditableBytes: Int64 = 50 * 1024 * 1024
    /// Excel files are compressed; this caps the file, and `XLSXReader.Limits` caps what is shown.
    static let maxSpreadsheetBytes: Int64 = 100 * 1024 * 1024

    @Published private(set) var rootURL: URL?
    @Published private(set) var rootNode: FileNode?
    @Published private(set) var tabs: [EditorTab] = []
    @Published var selectedTabID: EditorTab.ID? {
        didSet { if oldValue != selectedTabID { selectionChanged() } }
    }
    /// Repository containing `rootURL`, if any.
    @Published private(set) var repository: GitRepository?
    @Published private(set) var branchName: String?
    @Published private(set) var gitStatus: GitStatusIndex = .empty
    @Published var sidebarSelection: SidebarItem?
    @Published private(set) var hasDirtyTabs = false
    /// File chosen with "Select for Compare" in the sidebar.
    @Published var compareCandidate: URL?

    private(set) weak var window: NSWindow?
    private var windowDelegateProxy: WindowDelegateProxy?
    private var repositoryCache: [URL: GitRepository] = [:]
    private var untitledCounter = 0
    private var isCheckingExternalChanges = false
    /// Changes arrived during a check; check again when it finishes.
    private var recheckRequested = false
    private var observers: [NSObjectProtocol] = []
    private var cancellables: Set<AnyCancellable> = []
    /// Watches the open folder (and its repository's .git) for changes by any app.
    private var folderWatcher: FolderWatcher?
    /// Watches the folders of open files that are outside the open folder.
    private var tabFolderWatcher: FolderWatcher?
    private var tabFolderPaths: [String] = []
    private var gitStatusGeneration = 0
    /// Files offered by Go to File; rebuilt when the folder changes.
    @Published private(set) var quickOpenFiles: [QuickOpenFile] = []
    private var quickOpenFilesStale = true
    private var quickOpenTask: Task<Void, Never>?
    /// The Go to File or command palette overlay shown in this window.
    @Published var activePicker: PickerKind?

    init() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                Task { await self.checkExternalChanges() }
                self.refreshGitStatus()
            }
        })
        $tabs.sink { [weak self] _ in
            DispatchQueue.main.async { self?.updateTabFolderWatcher() }
        }.store(in: &cancellables)
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    // MARK: Derived state

    var selectedTab: EditorTab? { tabs.first { $0.id == selectedTabID } }
    var isEmpty: Bool { rootURL == nil && tabs.isEmpty }

    var windowTitle: String {
        if let tab = selectedTab { return tab.title }
        return rootURL?.lastPathComponent ?? "Aide"
    }

    var windowSubtitle: String {
        var parts: [String] = []
        if let root = rootURL, selectedTab != nil { parts.append(root.lastPathComponent) }
        if let branch = branchName { parts.append(branch) }
        return parts.joined(separator: " — ")
    }

    /// Current buffer text of an open document, so diffs/history include unsaved edits.
    func openText(for url: URL) -> String? {
        let url = url.standardizedFileURL
        return tabs.first { $0.fileURL == url && $0.loadState == .loaded }?.text
    }

    // MARK: Window

    /// Called by the window accessor once the hosting NSWindow is known.
    func attach(_ window: NSWindow) {
        if self.window !== window {
            self.window = window
            window.tabbingMode = .disallowed
        }
        if windowDelegateProxy == nil { windowDelegateProxy = WindowDelegateProxy(workspace: self) }
        windowDelegateProxy?.install(on: window)
        updateWindowDocumentState()
    }

    private func updateWindowDocumentState() {
        guard let window else { return }
        window.isDocumentEdited = hasDirtyTabs
        window.representedURL = selectedTab?.fileURL ?? (selectedTab == nil ? rootURL : nil)
    }

    // MARK: Actions

    func perform(_ action: WorkspaceAction) {
        switch action {
        case .open(let urls): open(urls)
        case .newDocument: newUntitledDocument()
        case .compare(let a, let b): compareFiles(a, b)
        case .openFilePanel: showOpenPanel(foldersOnly: false)
        case .openFolderPanel: showOpenPanel(foldersOnly: true)
        }
    }

    /// Opens files and folders. A folder becomes this window's root if the window is empty;
    /// otherwise it opens in a new window.
    func open(_ urls: [URL]) {
        for url in urls {
            let url = url.standardizedFileURL
            guard FileManager.default.fileExists(atPath: url.path) else {
                Alerts.show(ShellError.fileNotFound(url), for: window)
                continue
            }
            if url.isExistingDirectory {
                openFolder(url)
            } else {
                openFile(url)
            }
        }
    }

    func openFolder(_ url: URL) {
        let url = url.standardizedFileURL
        if url == rootURL { return }
        if !isEmpty {
            WorkspaceRegistry.shared.openInNewWindow(.open([url]))
            return
        }
        setRoot(url)
    }

    /// Opens (or focuses) a document tab for `url`.
    func openFile(_ url: URL, line: Int? = nil) {
        let url = url.standardizedFileURL
        RecentItems.shared.add(url)
        if let existing = tabs.first(where: { $0.descriptor?.url == url && !$0.isUntitled }) {
            selectedTabID = existing.id
            if let line { existing.editorController.scrollTo(line: line, select: true) }
            return
        }
        let tab = EditorTab(content: .document(DocumentDescriptor(url: url)))
        insert(tab)
        Task {
            await load(tab)
            if let line { tab.editorController.scrollTo(line: line, select: true) }
        }
    }

    func newUntitledDocument() {
        untitledCounter += 1
        let name = untitledCounter == 1 ? "Untitled.md" : "Untitled \(untitledCounter).md"
        let placeholder = FileManager.default.temporaryDirectory
            .appendingPathComponent("aide-untitled-\(UUID().uuidString)")
            .appendingPathComponent(name)
        let tab = EditorTab(content: .document(DocumentDescriptor(url: placeholder, language: .markdown, kind: .markdown)),
                            isUntitled: true)
        tab.applyLoaded(TextContent(text: ""), modificationDate: nil)
        tab.previewMode = .split
        insert(tab)
    }

    func showRepositoryHistory() {
        withActiveRepository { self.showSingleton(.repository, repository: $0) }
    }

    func showWorkingChanges() {
        withActiveRepository { self.showSingleton(.workingChanges, repository: $0) }
    }

    /// Uses the folder's repository, or else the repository containing the selected file.
    private func withActiveRepository(_ body: @escaping (GitRepository) -> Void) {
        if let repo = repository { body(repo); return }
        if let repo = selectedTab?.repository ?? tabs.lazy.compactMap(\.repository).first { body(repo); return }
        guard let url = selectedTab?.fileURL ?? tabs.lazy.compactMap(\.fileURL).first else {
            Alerts.show(ShellError.noRepository, for: window); return
        }
        Task {
            guard let repo = await repository(containing: url) else {
                Alerts.show(ShellError.noRepository, for: window); return
            }
            body(repo)
        }
    }

    /// Opens the git history of `url` (default: the selected document).
    func showFileHistory(for url: URL? = nil) {
        guard let url = (url ?? selectedTab?.fileURL)?.standardizedFileURL else { NSSound.beep(); return }
        if let existing = tabs.first(where: { $0.content == .fileHistory(url) }) {
            selectedTabID = existing.id
            return
        }
        Task {
            guard let repo = await repository(containing: url) else {
                Alerts.show(ShellError.notInRepository(url), for: window)
                return
            }
            let tab = EditorTab(content: .fileHistory(url))
            tab.repository = repo
            insert(tab)
        }
    }

    func compareFiles(_ a: URL, _ b: URL) {
        let content = TabContent.compareFiles(a.standardizedFileURL, b.standardizedFileURL)
        if let existing = tabs.first(where: { $0.content == content }) {
            selectedTabID = existing.id
            return
        }
        insert(EditorTab(content: content))
    }

    // MARK: Panels

    func showOpenPanel(foldersOnly: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = !foldersOnly
        panel.allowsMultipleSelection = !foldersOnly
        panel.prompt = "Open"
        panel.directoryURL = rootURL ?? DefaultFolder.url()
        panel.message = foldersOnly ? "Choose a folder to browse." : "Choose files or a folder to open."
        Task {
            let response = await runPanel(panel)
            guard response == .OK else { return }
            open(panel.urls)
        }
    }

    /// Asks for two files (one panel with multi-select, or two consecutive panels).
    func compareTwoFilesInteractively(first preset: URL? = nil) {
        Task {
            var chosen: [URL] = preset.map { [$0] } ?? []
            while chosen.count < 2 {
                let panel = NSOpenPanel()
                panel.canChooseFiles = true
                panel.canChooseDirectories = false
                panel.allowsMultipleSelection = chosen.isEmpty
                panel.directoryURL = chosen.first?.deletingLastPathComponent() ?? rootURL ?? DefaultFolder.url()
                panel.prompt = "Compare"
                panel.message = chosen.isEmpty
                    ? "Choose two files to compare (or one, then pick the second)."
                    : "Choose the file to compare with “\(chosen[0].lastPathComponent)”."
                guard await runPanel(panel) == .OK else { return }
                chosen.append(contentsOf: panel.urls)
            }
            compareFiles(chosen[0], chosen[1])
        }
    }

    private func runPanel(_ panel: NSSavePanel) async -> NSApplication.ModalResponse {
        if let window, window.isVisible, window.attachedSheet == nil {
            return await panel.beginSheetModal(for: window)
        }
        return panel.runModal()
    }

    // MARK: Tabs

    func select(_ tab: EditorTab) { selectedTabID = tab.id }

    func selectNextTab(_ offset: Int) {
        guard !tabs.isEmpty else { return }
        let index = tabs.firstIndex { $0.id == selectedTabID } ?? 0
        selectedTabID = tabs[(index + offset + tabs.count) % tabs.count].id
    }

    func moveTab(_ id: EditorTab.ID, before target: EditorTab.ID) {
        guard id != target, let from = tabs.firstIndex(where: { $0.id == id }),
              let to = tabs.firstIndex(where: { $0.id == target }) else { return }
        let tab = tabs.remove(at: from)
        tabs.insert(tab, at: to)
    }

    /// Closes a tab, asking to save if it has unsaved changes. Returns false if cancelled.
    @discardableResult
    func close(_ tab: EditorTab) async -> Bool {
        guard tabs.contains(where: { $0 === tab }) else { return true }
        if tab.isDirty {
            selectedTabID = tab.id
            switch await Alerts.askToSave(documentName: tab.title, for: window) {
            case .save: guard await save(tab) else { return false }
            case .discard: break
            case .cancel: return false
            }
        }
        remove(tab)
        return true
    }

    func closeSelectedTab() {
        guard let tab = selectedTab else { window?.performClose(nil); return }
        Task { await close(tab) }
    }

    func closeOtherTabs(except keep: EditorTab) {
        Task {
            for tab in tabs where tab !== keep {
                guard await close(tab) else { return }
            }
        }
    }

    /// Asks about every dirty tab. Returns false if the user cancelled.
    func confirmCloseAll() async -> Bool {
        for tab in tabs where tab.isDirty {
            selectedTabID = tab.id
            switch await Alerts.askToSave(documentName: tab.title, for: window) {
            case .save: guard await save(tab) else { return false }
            case .discard: continue
            case .cancel: return false
            }
        }
        return true
    }

    private func insert(_ tab: EditorTab) {
        tab.onDirtyChange = { [weak self] _ in self?.dirtyStateChanged() }
        if let index = tabs.firstIndex(where: { $0.id == selectedTabID }) {
            tabs.insert(tab, at: index + 1)
        } else {
            tabs.append(tab)
        }
        selectedTabID = tab.id
        dirtyStateChanged()
    }

    private func remove(_ tab: EditorTab) {
        guard let index = tabs.firstIndex(where: { $0 === tab }) else { return }
        tabs.remove(at: index)
        if selectedTabID == tab.id {
            selectedTabID = tabs.isEmpty ? nil : tabs[min(index, tabs.count - 1)].id
        }
        dirtyStateChanged()
    }

    private func showSingleton(_ content: TabContent, repository: GitRepository) {
        if let existing = tabs.first(where: { $0.content == content }) {
            selectedTabID = existing.id
            return
        }
        let tab = EditorTab(content: content)
        tab.repository = repository
        insert(tab)
    }

    private func dirtyStateChanged() {
        let dirty = tabs.contains { $0.isDirty }
        if dirty != hasDirtyTabs { hasDirtyTabs = dirty }
        updateWindowDocumentState()
    }

    private func selectionChanged() {
        updateWindowDocumentState()
        guard let tab = selectedTab else { return }
        switch tab.content {
        case .document:
            if let url = tab.fileURL { sidebarSelection = .file(url) }
            Task { await checkExternalChanges(only: tab) }
        case .repository: sidebarSelection = .repositoryHistory
        case .workingChanges: sidebarSelection = .workingChanges
        default: break
        }
    }

    /// Reacts to a click in the sidebar.
    func sidebarSelectionChanged(_ item: SidebarItem?) {
        switch item {
        case .file(let url)?: openFile(url)
        case .repositoryHistory?: showRepositoryHistory()
        case .workingChanges?: showWorkingChanges()
        case nil: break
        }
    }

    // MARK: Loading

    private enum LoadResult: @unchecked Sendable {
        case text(TextContent, Date?)
        /// Immutable once built, so handing it to the main actor is safe.
        case richText(NSAttributedString, Date?)
        case spreadsheet(Workbook, Date?)
        case binary(Int64, Bool, Date?)
        case failure(String)
    }

    /// Reads the tab's file off the main thread and installs the result.
    func load(_ tab: EditorTab) async {
        guard let url = tab.fileURL else { return }
        let limit = Self.maxEditableBytes
        let richFormat = tab.descriptor?.kind == .richText ? RichTextFormat(url: url) : nil
        let isSpreadsheet = tab.descriptor?.kind == .spreadsheet
        let spreadsheetLimit = Self.maxSpreadsheetBytes
        let result = await Task.detached(priority: .userInitiated) { () -> LoadResult in
            do {
                let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
                let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
                let modified = attrs[.modificationDate] as? Date
                if let richFormat {
                    return .richText(try RichTextImporter.read(url, format: richFormat), modified)
                }
                if isSpreadsheet {
                    if size > spreadsheetLimit { return .binary(size, true, modified) }
                    do {
                        return .spreadsheet(try XLSXReader.read(Data(contentsOf: url)), modified)
                    } catch {
                        throw ShellError.unreadable(url, error.localizedDescription)
                    }
                }
                if size > limit { return .binary(size, true, modified) }
                let data = try Data(contentsOf: url)
                if let content = TextContent.decode(data) { return .text(content, modified) }
                return .binary(size, false, modified)
            } catch {
                return .failure(error.localizedDescription)
            }
        }.value
        switch result {
        case .text(let content, let date): tab.applyLoaded(content, modificationDate: date)
        case .richText(let text, let date): tab.applyRichText(text, modificationDate: date)
        case .spreadsheet(let workbook, let date): tab.applySpreadsheet(workbook, modificationDate: date)
        case .binary(let size, let tooLarge, let date): tab.applyBinary(size: size, tooLarge: tooLarge, modificationDate: date)
        case .failure(let message): tab.applyFailure(message)
        }
    }

    // MARK: Saving

    /// Saves the tab in place (or via Save As for untitled buffers). Returns success.
    @discardableResult
    func save(_ tab: EditorTab) async -> Bool {
        guard tab.content.isDocument, tab.loadState == .loaded else { return false }
        guard let url = tab.fileURL else { return await saveAs(tab) }
        return await write(tab, to: url)
    }

    @discardableResult
    func saveAs(_ tab: EditorTab) async -> Bool {
        guard tab.content.isDocument, tab.loadState == .loaded else { return false }
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = tab.descriptor?.displayName ?? "Untitled.md"
        panel.directoryURL = tab.fileURL?.deletingLastPathComponent() ?? rootURL ?? DefaultFolder.url()
        if tab.isMarkdown, let md = UTType("net.daringfireball.markdown") {
            panel.allowedContentTypes = [md, .plainText]
            panel.allowsOtherFileTypes = true
        }
        guard await runPanel(panel) == .OK, let url = panel.url else { return false }
        return await write(tab, to: url)
    }

    private func write(_ tab: EditorTab, to url: URL) async -> Bool {
        // The document now has a folder: point pictures pasted while it was untitled at paths
        // relative to it. Put back if the save fails.
        let textBeforeRelinking = tab.text
        if tab.isUntitled, !tab.pastedImages.isEmpty {
            let folder = url.deletingLastPathComponent().path
            let relinked = ImagePaste.relinking(tab.text, tab.pastedImages.mapValues {
                ImagePaste.destination(forPath: ImagePaste.relativePath(to: $0.path, from: folder))
            })
            if relinked != tab.text { tab.text = relinked }
        }
        let saved = await writeBuffer(tab, to: url)
        if saved {
            tab.pastedImages = [:]
        } else if tab.text != textBeforeRelinking, tab.isUntitled {
            tab.text = textBeforeRelinking
        }
        return saved
    }

    // MARK: Pasted pictures

    /// Stores a picture pasted into `tab` and returns the link destination to insert, or nil
    /// when nothing was stored. A saved document gets the picture next to it; an untitled one
    /// has no folder yet, so the user chooses where the picture goes.
    func storePastedImage(_ data: Data, for tab: EditorTab) async -> String? {
        let fm = FileManager.default
        if let document = tab.fileURL {
            let folder = document.deletingLastPathComponent()
            let existing = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
            let name = ImagePaste.fileName(forDocument: document.lastPathComponent, existing: existing)
            do {
                // Never replace a file that appeared since the folder was listed.
                try data.write(to: folder.appendingPathComponent(name), options: .withoutOverwriting)
            } catch {
                Alerts.show(error, for: window)
                return nil
            }
            return ImagePaste.destination(forPath: name)
        }

        let panel = NSSavePanel()
        panel.title = "Store Pasted Image"
        panel.message = "“\(tab.title)” hasn’t been saved, so it has no folder yet. Choose where to store the pasted image."
        panel.prompt = "Store"
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.allowedContentTypes = [.png]
        let folder = tab.pastedImageFolder ?? rootURL ?? DefaultFolder.url()
        let existing = folder.flatMap { try? fm.contentsOfDirectory(atPath: $0.path) } ?? []
        panel.directoryURL = folder
        panel.nameFieldStringValue = ImagePaste.fileName(forDocument: nil, existing: existing)
        guard await runPanel(panel) == .OK, let url = panel.url else { return nil }
        return storePastedImage(data, at: url, for: tab)
    }

    /// Writes a pasted picture to the place the user chose and returns the link destination.
    func storePastedImage(_ data: Data, at url: URL, for tab: EditorTab) -> String? {
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            Alerts.show(error, for: window)
            return nil
        }
        tab.pastedImageFolder = url.deletingLastPathComponent()
        // Saved in the meantime? Then the document has a folder to be relative to.
        if let document = tab.fileURL {
            return ImagePaste.destination(forPath: ImagePaste.relativePath(
                to: url.path, from: document.deletingLastPathComponent().path))
        }
        let destination = ImagePaste.destination(forPath: url.path)
        tab.pastedImages[destination] = url
        return destination
    }

    private func writeBuffer(_ tab: EditorTab, to url: URL) async -> Bool {
        let data: Data
        do {
            data = try tab.encodedData()
        } catch {
            let convert = await Alerts.confirm(
                error.localizedDescription,
                info: "Do you want to save the document using UTF-8 instead?",
                confirmTitle: "Save as UTF-8", for: window)
            guard convert else { return false }
            tab.setEncoding(.utf8)
            guard let utf8 = try? tab.encodedData() else { return false }
            data = utf8
        }
        do {
            try data.write(to: url, options: .atomic)
            let modified = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
            tab.markSaved(at: url, modificationDate: modified)
            RecentItems.shared.add(url)
            dirtyStateChanged()
            refreshGitStatus()
            if let root = rootURL, url.path.hasPrefix(root.path) { rootNode?.refresh() }
            updateTabFolderWatcher()
            return true
        } catch {
            Alerts.show(error, for: window)
            return false
        }
    }

    func revert(_ tab: EditorTab) async {
        guard tab.content.isDocument, !tab.isUntitled else { return }
        if tab.isDirty {
            let ok = await Alerts.confirm(
                "Do you want to revert “\(tab.title)” to the saved version?",
                info: "Your current changes will be lost.", confirmTitle: "Revert", for: window)
            guard ok else { return }
        }
        await load(tab)
    }

    // MARK: External changes

    /// Reloads documents changed on disk. Clean tabs reload silently; dirty tabs prompt.
    /// - Parameter promptIfDirty: false while Aide is in the background: tabs with unsaved
    ///   edits are left for the check made when Aide becomes active again.
    func checkExternalChanges(only single: EditorTab? = nil, promptIfDirty: Bool = true) async {
        guard !isCheckingExternalChanges else {
            recheckRequested = true
            return
        }
        isCheckingExternalChanges = true
        defer {
            isCheckingExternalChanges = false
            if recheckRequested {
                recheckRequested = false
                Task { await checkExternalChanges(promptIfDirty: NSApp.isActive) }
            }
        }
        for tab in single.map({ [$0] }) ?? tabs {
            guard let url = tab.fileURL, tab.loadState != .loading else { continue }
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else {
                if !tab.fileMissing { tab.fileMissing = true }
                continue
            }
            tab.fileMissing = false
            let modified = attrs[.modificationDate] as? Date
            guard let modified, let known = tab.fileModificationDate, modified != known else { continue }
            if !tab.isDirty {
                await load(tab)
            } else if promptIfDirty {
                let reload = await Alerts.confirm(
                    "“\(tab.title)” was changed by another application.",
                    info: "Do you want to reload it from disk and lose your unsaved changes, or keep the version in Aide?",
                    confirmTitle: "Reload", cancelTitle: "Keep Aide Version", for: window)
                if reload { await load(tab) } else { tab.fileModificationDate = modified }
            }
        }
    }

    // MARK: Folder & git

    private func setRoot(_ url: URL) {
        rootURL = url
        let node = FileNode(url: url, isDirectory: true)
        node.isExpanded = true
        rootNode = node
        RecentItems.shared.add(url)
        updateWindowDocumentState()
        quickOpenFilesStale = true
        quickOpenFiles = []
        startFolderWatcher()
        Task {
            let repo = await repository(containing: url)
            guard rootURL == url else { return }
            repository = repo
            refreshGitStatus()
            startFolderWatcher()
            updateTabFolderWatcher()
        }
    }

    // MARK: Watching for changes

    /// The path as FSEvents reports it. `realpath`, not `resolvingSymlinksInPath`, which turns
    /// `/private/tmp` into `/tmp` while FSEvents keeps `/private`.
    static func resolved(_ url: URL) -> String {
        let path = url.standardizedFileURL.path
        guard let real = realpath(path, nil) else { return path }
        defer { free(real) }
        return String(cString: real)
    }

    /// The repository's .git folder, when it is a folder (not a worktree's .git file).
    private var gitDirectory: URL? {
        guard let repo = repository else { return nil }
        let dir = repo.rootURL.appendingPathComponent(".git")
        return dir.isExistingDirectory ? dir : nil
    }

    private func startFolderWatcher() {
        folderWatcher = nil
        guard let root = rootURL else { return }
        var paths = [Self.resolved(root)]
        if let git = gitDirectory, !isInside(git, root) { paths.append(Self.resolved(git)) }
        folderWatcher = FolderWatcher(paths: paths, fileLevel: true) { [weak self] events in
            MainActor.assumeIsolated { self?.folderChanged(events) }
        }
    }

    private func folderChanged(_ events: FolderWatcher.Events) {
        guard let root = rootURL, let rootNode else { return }
        let watchedRoot = Self.resolved(root)
        let batch = FileChangeBatch(paths: events.paths, root: watchedRoot,
                                    gitDirectory: gitDirectory.map(Self.resolved),
                                    ignoredNames: FileNode.hiddenNames, rescan: events.rescan)
        guard !batch.isEmpty else { return }
        if batch.needsFullRescan {
            rootNode.refresh()
        } else {
            for directory in batch.directories {
                if directory == watchedRoot {
                    rootNode.reloadListing()
                } else if directory.hasPrefix(watchedRoot + "/") {
                    let components = directory.dropFirst(watchedRoot.count + 1).split(separator: "/").map(String.init)
                    rootNode.descendant(components)?.reloadListing()
                }
            }
        }
        if batch.refreshesGitStatus { refreshGitStatus() }
        if batch.needsFullRescan || !batch.changedPaths.isEmpty {
            quickOpenFilesStale = true
            Task { await checkExternalChanges(promptIfDirty: NSApp.isActive) }
        }
    }

    /// Open files outside the folder are watched through their own folders.
    private func updateTabFolderWatcher() {
        let root = rootURL
        let folders = Set(tabs.compactMap { tab -> String? in
            guard let url = tab.fileURL, !tab.isUntitled else { return nil }
            if let root, isInside(url, root) { return nil }
            return Self.resolved(url.deletingLastPathComponent())
        }).sorted()
        guard folders != tabFolderPaths else { return }
        tabFolderPaths = folders
        tabFolderWatcher = FolderWatcher(paths: folders, fileLevel: false) { [weak self] events in
            MainActor.assumeIsolated {
                guard let self else { return }
                let changed = Set(events.paths.map { URL(fileURLWithPath: $0).standardizedFileURL.path })
                guard events.rescan || !changed.isDisjoint(with: self.tabFolderPaths) else { return }
                Task { await self.checkExternalChanges(promptIfDirty: NSApp.isActive) }
            }
        }
    }

    // MARK: Go to File and command palette

    /// Commands captured when the palette opened (before it took focus, so Copy, Find and
    /// other commands are enabled for what you were working in).
    private(set) var paletteCommands: [MenuCommand] = []
    private weak var responderBeforePicker: NSResponder?

    /// Shows Go to File or the command palette; the same command again closes it.
    func togglePicker(_ kind: PickerKind) {
        if activePicker == kind { closePicker(); return }
        if activePicker == nil { responderBeforePicker = window?.firstResponder }
        switch kind {
        case .files: refreshQuickOpenFiles()
        case .commands: paletteCommands = MenuCommandIndex.collect()
        }
        activePicker = kind
    }

    /// Closes the picker and gives focus back to what had it.
    func closePicker() {
        guard activePicker != nil else { return }
        activePicker = nil
        if let responder = responderBeforePicker, let window {
            window.makeFirstResponder(responder)
        }
        responderBeforePicker = nil
    }


    /// Starts listing the folder's files for Go to File if the list is out of date.
    func refreshQuickOpenFiles() {
        guard let root = rootURL, quickOpenFilesStale else { return }
        quickOpenFilesStale = false
        quickOpenTask?.cancel()
        let repo = repository
        quickOpenTask = Task {
            let files = await QuickOpenIndex.files(in: root, repository: repo)
            guard !Task.isCancelled, rootURL == root else { return }
            quickOpenFiles = files
        }
    }

    func refreshFileTree() {
        rootNode?.refresh()
        refreshGitStatus()
    }

    /// Re-reads `git status` and the current branch in the background.
    func refreshGitStatus() {
        guard let repo = repository else { return }
        gitStatusGeneration += 1
        let generation = gitStatusGeneration
        Task {
            let statuses = (try? await repo.status()) ?? []
            let branch = try? await repo.currentBranch()
            // A newer refresh started meanwhile; let it report.
            guard generation == gitStatusGeneration else { return }
            let index = GitStatusIndex(statuses: statuses)
            if index != gitStatus { gitStatus = index }
            if branch != branchName { branchName = branch }
        }
    }

    /// Repository containing `url`, cached by root.
    func repository(containing url: URL) async -> GitRepository? {
        if let repo = repository, isInside(url, repo.rootURL) { return repo }
        if let cached = repositoryCache.first(where: { isInside(url, $0.key) })?.value { return cached }
        let repo = await Task.detached(priority: .userInitiated) { GitRepository.open(containing: url) }.value
        if let repo { repositoryCache[repo.rootURL.standardizedFileURL] = repo }
        return repo
    }

    /// Git badge for a file or folder in the tree.
    func gitBadge(for url: URL) -> GitBadge? {
        guard let path = repoRelativePath(url) else { return nil }
        return gitStatus.files[path]
    }

    func folderHasChanges(_ url: URL) -> Bool {
        guard let path = repoRelativePath(url) else { return false }
        return gitStatus.directories.contains(path)
    }

    private func repoRelativePath(_ url: URL) -> String? {
        guard let repo = repository, !gitStatus.files.isEmpty else { return nil }
        if let rel = repo.relativePath(for: url) { return rel }
        let root = repo.rootURL.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(root + "/") else { return nil }
        return String(path.dropFirst(root.count + 1))
    }

    private func isInside(_ url: URL, _ root: URL) -> Bool {
        let r = root.standardizedFileURL.path, p = url.standardizedFileURL.path
        return p == r || p.hasPrefix(r.hasSuffix("/") ? r : r + "/")
    }

    // MARK: State restoration

    private struct Snapshot: Codable {
        var root: String?
        var files: [String]
        var selected: Int?
    }

    /// JSON describing the root folder and open file tabs (for `SceneStorage`).
    var persistentState: String {
        let files = tabs.compactMap { $0.fileURL }
        let selected = selectedTab?.fileURL.flatMap { files.firstIndex(of: $0) }
        let snapshot = Snapshot(root: rootURL?.path, files: files.map(\.path), selected: selected)
        guard let data = try? JSONEncoder().encode(snapshot) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    func restore(from state: String) {
        guard isEmpty, !state.isEmpty,
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: Data(state.utf8)) else { return }
        if let root = snapshot.root, FileManager.default.fileExists(atPath: root) {
            setRoot(URL(fileURLWithPath: root))
        }
        let selectedPath = snapshot.selected.flatMap { snapshot.files.indices.contains($0) ? snapshot.files[$0] : nil }
        let files = snapshot.files.map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        for url in files {
            let tab = EditorTab(content: .document(DocumentDescriptor(url: url)))
            tab.onDirtyChange = { [weak self] _ in self?.dirtyStateChanged() }
            tabs.append(tab)
            Task { await load(tab) }
        }
        if let path = selectedPath, let index = files.firstIndex(where: { $0.path == path }) {
            selectedTabID = tabs[index].id
        } else {
            selectedTabID = tabs.first?.id
        }
    }
}
