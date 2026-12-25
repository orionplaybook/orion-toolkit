import OrionKit
import SwiftUI

/// The folders a tool looks in, under the form that uses them (spec 0050).
struct FoldersView: View {
    @Environment(AppModel.self) private var model
    let entry: ToolEntry

    private var id: String { entry.id }

    var body: some View {
        let list = model.folders[id], busy = model.foldersBusy.contains(id)
        Card {
            HStack {
                Label("Folders", systemImage: "folder").font(.headline)
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button("Add folder…") { add(shared: list?.shared ?? true) }.disabled(busy || list == nil)
            }
            if let list {
                if list.folders.isEmpty { Text("No folder yet.").font(.callout).foregroundStyle(.secondary) }
                ForEach(list.folders) { f in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(f.shown()).lineLimit(1).truncationMode(.middle).help(f.path).textSelection(.enabled)
                            if let note = f.note { Text(note).font(.caption).foregroundStyle(.secondary) }
                        }
                        Spacer(minLength: 8)
                        if f.removable {
                            Button("Remove") { model.changeFolders(.remove(f.path), on: id) }.controlSize(.small).disabled(busy)
                                .help("\(entry.tool.name) no longer looks there. The folder and its files stay.")
                        }
                    }
                }
                if list.shared {
                    Text(Self.sharedNote(entry.tool.name)).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let problem = model.folderProblems[id] {
                Label(problem, systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor).font(.callout)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        if model.needsRestart.contains(id) { RestartCard(entry: entry) }
    }

    private static func sharedNote(_ tool: String) -> String {
        "Every program with access to \(tool) can use the files in these folders, unless it has folders of its own."
    }

    private func add(shared: Bool) {
        guard let path = chooseFolder(prompt: "Add Folder", message: shared ? Self.sharedNote(entry.tool.name) : nil) else { return }
        model.changeFolders(.add(path), on: id)
    }
}
