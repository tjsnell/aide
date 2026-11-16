import SwiftUI
import AideCore

struct FileHistoryContentView: View {
    let repository: any GitRepositoryService
    let fileURL: URL
    let workingText: String?
    var body: some View { EmptyView() }
}

struct RepositoryBrowserContentView: View {
    let repository: any GitRepositoryService
    var body: some View { EmptyView() }
}

struct WorkingChangesContentView: View {
    let repository: any GitRepositoryService
    var body: some View { EmptyView() }
}
