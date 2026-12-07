import SwiftUI
import AideCore

/// The file tree's sort and date options, stored in UserDefaults so every window shares them.
struct FileTreeOptions: DynamicProperty {
    @AppStorage(SettingsKey.fileTreeSortKey) private var keyRaw = FileSortKey.name.rawValue
    @AppStorage(SettingsKey.fileTreeSortAscending) private var ascendingSetting: Bool?
    @AppStorage(SettingsKey.fileTreeFoldersFirst) var foldersFirst = true
    @AppStorage(SettingsKey.fileTreeShowDates) var showDates = false

    var key: FileSortKey { FileSortKey(rawValue: keyRaw) ?? .name }
    var ascending: Bool { ascendingSetting ?? key.defaultAscending }

    var order: FileSortOrder { FileSortOrder(key: key, ascending: ascending, foldersFirst: foldersFirst) }

    /// Choosing a key starts it in its natural direction (A to Z, newest first).
    var keyBinding: Binding<FileSortKey> {
        Binding(get: { key }, set: { newKey in
            guard newKey != key else { return }
            keyRaw = newKey.rawValue
            ascendingSetting = newKey.defaultAscending
        })
    }

    var ascendingBinding: Binding<Bool> {
        Binding(get: { ascending }, set: { ascendingSetting = $0 })
    }

    var foldersFirstBinding: Binding<Bool> {
        Binding(get: { foldersFirst }, set: { foldersFirst = $0 })
    }

    var showDatesBinding: Binding<Bool> {
        Binding(get: { showDates }, set: { showDates = $0 })
    }
}

/// Menu items for sorting the tree and showing dates; used in the sidebar header and the View menu.
struct FileTreeSortMenuItems: View {
    private let options = FileTreeOptions()

    var body: some View {
        Picker("Sort By", selection: options.keyBinding) {
            ForEach(FileSortKey.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .pickerStyle(.inline)
        Picker("Order", selection: options.ascendingBinding) {
            if options.key == .dateModified {
                Text("Newest First").tag(false)
                Text("Oldest First").tag(true)
            } else {
                Text("A to Z").tag(true)
                Text("Z to A").tag(false)
            }
        }
        .pickerStyle(.inline)
        Toggle("Keep Folders on Top", isOn: options.foldersFirstBinding)
        Divider()
        Toggle("Show Date Modified", isOn: options.showDatesBinding)
    }
}
