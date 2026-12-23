import OrionKit
import SwiftUI

/// Options as rows: a name, and when it applies (spec 0018).
struct OptionRows: View {
    @Binding var rows: [OptionRow]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(rows.indices, id: \.self) { i in
                HStack(spacing: 8) {
                    TextField("Name", text: at(i, \.name), prompt: Text("Name")).frame(width: 150)
                    TextField("When it applies", text: at(i, \.meaning), prompt: Text("When it applies"))
                    RemoveRow(shown: rows.count > 2) { rows.remove(at: i) }
                }
                .textFieldStyle(.roundedBorder).labelsHidden()
            }
            AddRow(name: "Add option") { rows.append(OptionRow()) }
        }
    }

    /// Safe while a row is being removed: SwiftUI can still ask for the one that has gone.
    private func at(_ i: Int, _ part: WritableKeyPath<OptionRow, String>) -> Binding<String> {
        Binding(get: { rows.indices.contains(i) ? rows[i][keyPath: part] : "" },
                set: { if rows.indices.contains(i) { rows[i][keyPath: part] = $0 } })
    }
}

/// Levels as rows, the lowest first.
struct LevelRows: View {
    @Binding var rows: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(rows.indices, id: \.self) { i in
                HStack(spacing: 8) {
                    TextField("Level \(i + 1)", text: Binding(
                        get: { rows.indices.contains(i) ? rows[i] : "" },
                        set: { if rows.indices.contains(i) { rows[i] = $0 } }),
                        prompt: Text(i == 0 ? "Lowest" : i == rows.count - 1 ? "Highest" : ""))
                        .textFieldStyle(.roundedBorder).labelsHidden()
                    RemoveRow(shown: rows.count > 2) { rows.remove(at: i) }
                }
            }
            AddRow(name: "Add level") { rows.append("") }
        }
    }
}

/// Several questions about the same text, each with the fields its kind needs.
struct QuestionRows: View {
    @Binding var questions: [Question]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(questions.indices, id: \.self) { i in
                let q = Binding(get: { questions.indices.contains(i) ? questions[i] : Question() },
                                set: { if questions.indices.contains(i) { questions[i] = $0 } })
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        TextField("What to decide", text: q.instructions, prompt: Text("What to decide"))
                            .textFieldStyle(.roundedBorder).labelsHidden()
                        Picker("Kind of answer", selection: q.kind) {
                            ForEach(Question.Kind.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        .labelsHidden().fixedSize()
                        RemoveRow(shown: questions.count > 1) { questions.remove(at: i) }
                    }
                    switch q.wrappedValue.kind {
                    case .yesNo: EmptyView()
                    case .choice: OptionRows(rows: q.options).padding(.leading, 20)
                    case .score: LevelRows(rows: q.levels).padding(.leading, 20)
                    }
                }
                if i < questions.count - 1 { Divider() }
            }
            AddRow(name: "Add question") { questions.append(Question()) }
        }
    }
}

private struct RemoveRow: View {
    let shown: Bool
    let action: () -> Void
    var body: some View {
        if shown {
            Button(action: action) { Image(systemName: "minus.circle") }.buttonStyle(.borderless).help("Remove")
        }
    }
}

private struct AddRow: View {
    let name: String
    let action: () -> Void
    var body: some View {
        Button(action: action) { Label(name, systemImage: "plus") }.buttonStyle(.borderless).font(.callout)
    }
}

/// A decision model's answers in words, with a bar for each possibility (spec 0018).
struct AnswersView: View {
    @Environment(AppModel.self) private var model
    let answers: [Answer]
    let note: String
    let json: String
    /// What each question asked, by its key; shown when there are several.
    let asked: [String: String]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(answers) { a in
                if a.id != answers.first?.id { Divider() }
                VStack(alignment: .leading, spacing: 8) {
                    if answers.count > 1 {
                        Text(asked[a.id] ?? a.id).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(a.result).font(.title2.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                        if !a.detail.isEmpty { Text(a.detail).font(.callout).foregroundStyle(.secondary) }
                    }
                    Shares(answer: a)
                }
                .textSelection(.enabled)
            }
            if !note.isEmpty { Text(note).font(.caption).foregroundStyle(.secondary) }
            if model.advancedMode { DisclosureGroup("JSON") { TextBox(text: json, mono: true) }.font(.callout) }
        }
    }
}

/// One line for each possibility: its name, its bar and its share, in three columns.
private struct Shares: View {
    let answer: Answer

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 7) {
            ForEach(Array(answer.shares.enumerated()), id: \.offset) { _, s in
                let chosen = s.label == answer.chosen
                GridRow {
                    Text(s.label).fontWeight(chosen ? .medium : .regular).fixedSize(horizontal: false, vertical: true)
                        .layoutPriority(1)  // as wide as the longest name; the bar takes what is left
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(.quaternary.opacity(0.6))
                            Capsule().fill(chosen ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                                .frame(width: s.value > 0 ? max(geo.size.width * s.value, 6) : 0)
                        }
                    }
                    .frame(minWidth: 80, maxWidth: 420).frame(height: 6)
                    Text(s.percent).monospacedDigit().foregroundStyle(chosen ? .primary : .secondary)
                        .gridColumnAlignment(.trailing)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .font(.callout)
    }
}

/// A secret the tool needs for another program: whether it is set, and the command that stores it.
/// The app never asks for it.
struct KeyRow: View {
    @Environment(AppModel.self) private var model
    let key: ToolConfig.Key
    let id: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(key.problem ?? (key.set ? "Set" : "Not set")).foregroundStyle(key.problem == nil ? Color.primary : .orange)
                if let file = key.file, key.set || key.problem != nil {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file)]) }
                        .buttonStyle(.link).font(.caption)
                }
            }
            if let command = key.command, !key.set || key.problem != nil {
                HStack(spacing: 8) {
                    Button("Set key…") { model.openInTerminal(id, command) }
                    Text("Asked for in Terminal, without showing it." + (key.problem != nil ? " Delete the old key's file first." : ""))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}
