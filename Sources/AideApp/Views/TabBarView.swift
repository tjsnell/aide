import SwiftUI
import UniformTypeIdentifiers

/// Custom tab strip: closable tabs with dirty dots, middle-click close, drag to reorder.
struct TabBarView: View {
    @ObservedObject var workspace: Workspace

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(workspace.tabs) { tab in
                        TabItemView(tab: tab, workspace: workspace,
                                    isSelected: tab.id == workspace.selectedTabID)
                            .id(tab.id)
                        Divider().frame(height: 18)
                    }
                }
            }
            .onChange(of: workspace.selectedTabID) { _, id in
                guard let id else { return }
                withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id) }
            }
        }
        .frame(height: 30)
        .background(.bar)
    }
}

private struct TabItemView: View {
    @ObservedObject var tab: EditorTab
    @ObservedObject var workspace: Workspace
    let isSelected: Bool
    @State private var isHovering = false
    @State private var isHoveringClose = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: tab.content.symbolName)
                .font(.system(size: 11))
                .foregroundStyle(isSelected ? Color.accentColor : .secondary)
            Text(tab.title)
                .font(.system(size: 12))
                .lineLimit(1)
                .italic(tab.fileMissing)
                .strikethrough(tab.fileMissing)
            closeButton
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .frame(height: 30)
        .frame(minWidth: 90, maxWidth: 240)
        .background(isSelected ? Color(nsColor: .controlBackgroundColor) : (isHovering ? Color.primary.opacity(0.05) : .clear))
        .overlay(alignment: .bottom) {
            if isSelected { Rectangle().fill(Color.accentColor).frame(height: 2) }
        }
        .contentShape(Rectangle())
        .onTapGesture { workspace.select(tab) }
        .overlay(MiddleClickCatcher { Task { await workspace.close(tab) } })
        .onHover { isHovering = $0 }
        .help(tab.toolTip)
        .onDrag { NSItemProvider(object: tab.id.uuidString as NSString) }
        .onDrop(of: [.text], delegate: TabDropDelegate(target: tab.id, workspace: workspace))
        .contextMenu {
            Button("Close Tab") { Task { await workspace.close(tab) } }
            Button("Close Other Tabs") { workspace.closeOtherTabs(except: tab) }
                .disabled(workspace.tabs.count < 2)
            if let url = tab.fileURL {
                Divider()
                FileLocationMenuItems(url: url, workspace: workspace,
                                      extraRoots: [tab.repository?.rootURL].compactMap { $0 })
                Divider()
                Button("Show File History") { workspace.showFileHistory(for: url) }
            }
        }
    }

    private var closeButton: some View {
        Button {
            Task { await workspace.close(tab) }
        } label: {
            ZStack {
                if tab.isDirty && !isHovering {
                    Circle().fill(Color.primary.opacity(0.6)).frame(width: 7, height: 7)
                } else {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                        .opacity(isHovering || isSelected ? 1 : 0)
                }
            }
            .frame(width: 16, height: 16)
            .background(isHoveringClose ? Color.primary.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 4))
        }
        .buttonStyle(.plain)
        .onHover { isHoveringClose = $0 }
        .help(tab.isDirty ? "Unsaved changes — close" : "Close")
        .accessibilityLabel("Close \(tab.title)")
    }
}

/// Reorders tabs while one is dragged over another.
private struct TabDropDelegate: DropDelegate {
    let target: EditorTab.ID
    let workspace: Workspace

    func dropEntered(info: DropInfo) {
        guard let provider = info.itemProviders(for: [.text]).first else { return }
        _ = provider.loadObject(ofClass: NSString.self) { object, _ in
            guard let string = object as? String, let id = UUID(uuidString: string) else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    withAnimation(.easeOut(duration: 0.15)) { workspace.moveTab(id, before: target) }
                }
            }
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool { true }
}
