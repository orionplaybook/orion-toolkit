import OrionKit
import SwiftUI

/// The settings that a tool describes, each changed in its place (spec 0078).
struct ToolSettingsView: View {
    @Environment(AppModel.self) private var model
    let entry: ToolEntry

    private var id: String { entry.id }

    var body: some View {
        let state = model.toolSettings[id] ?? ToolSettingsState()
        VStack(alignment: .leading, spacing: 18) {
            if model.needsRestart.contains(id) { RestartCard(entry: entry) }
            if let problem = state.readProblem { Card { ProblemLine(text: problem) }.fixedSize(horizontal: false, vertical: true) }
            ForEach(state.list?.groups(advanced: model.advancedMode) ?? [], id: \.title) { group in
                Card {
                    Text(group.title).font(.headline)
                    ForEach(group.settings) { s in
                        if s.id != group.settings.first?.id { Divider() }
                        SettingRow(setting: s, busy: state.changing != nil, problem: state.problems[s.id]) { value in
                            await model.changeSetting(s.id, to: value, on: id)
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .task(id: id) { await model.loadSettings(id) }
    }
}

private struct SettingRow: View {
    let setting: ToolSettings.Setting
    let busy: Bool
    let problem: String?
    /// Another value, or nil for the default; false when it was refused.
    let change: (FieldValue?) async -> Bool
    /// What was typed or chosen and is not the tool's yet.
    @State private var draft: FieldValue?

    var body: some View {
        let waits = draft.map { ToolSettings.differs($0, from: setting.value) } == true && !setting.changesAtOnce
        VStack(alignment: .leading, spacing: 6) {
            if setting.isFolder { folder } else if let field = setting.field {
                FieldRow(field: field, note: setting.help, value: Binding(
                    get: { draft ?? setting.value.field },
                    set: { new in
                        guard new != (draft ?? setting.value.field) else { return }
                        draft = new
                        if setting.changesAtOnce { send(new) }
                    }))
                    .onSubmit { if waits, let draft { send(draft) } }
            }
            if let problem { ProblemLine(text: problem) }
            if waits || setting.isChanged {
                HStack(spacing: 8) {
                    if waits, let draft {
                        Button("Save") { send(draft) }
                        Button("Cancel") { self.draft = nil }
                    } else {
                        Button("Put back the default") { send(nil) }.buttonStyle(.link)
                            .help(defaultText)
                    }
                }
                .controlSize(.small)
            }
        }
        .disabled(busy)
    }

    private var folder: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(setting.title).font(.callout.weight(.medium)).fixedSize()
                Text(verbatim: (path as NSString).abbreviatingWithTildeInPath).textSelection(.enabled).lineLimit(1).truncationMode(.middle).help(path)
                Spacer(minLength: 8)
                Button("Change…") { if let new = chooseFolder(prompt: "Choose") { send(.text(new)) } }.controlSize(.small)
            }
            if !setting.help.isEmpty { Text(setting.help).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
    }

    private var path: String { if case .text(let s) = setting.value { s } else { "" } }

    private var defaultText: String {
        switch setting.default {
        case .text(let s): s.isEmpty ? "Empty" : s
        case .flag(let on): on ? "On" : "Off"
        case .number(let n): String(n)
        case .list(let l): l.isEmpty ? "Empty" : l.joined(separator: ", ")
        }
    }

    /// A refused text stays in its field, to be corrected; a refused switch goes back.
    private func send(_ value: FieldValue?) {
        Task { if await change(value) || setting.changesAtOnce { draft = nil } }
    }
}
