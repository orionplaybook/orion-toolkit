import OrionKit
import SwiftUI

/// A tool's models (spec 0020). Default mode lists them and chooses the default; Advanced also finds, adds and removes them.
struct ModelsView: View {
    @Environment(AppModel.self) private var model
    let entry: ToolEntry
    let manifest: ToolManifest
    @State private var removing: String?
    @State private var renaming: Renaming?
    @State private var freeing = false
    @State private var adding: ModelCandidates.Candidate?

    private var id: String { entry.id }

    var body: some View {
        let known = model.models[id]
        let shown = known.map(ModelsPanel.shown) ?? []
        let unused = known?.unused ?? []
        let engines = ModelsPanel.engines(known, manifest)
        VStack(alignment: .leading, spacing: 18) {
            Card {
                HStack {
                    Label("Models", systemImage: "square.stack.3d.up").font(.headline)
                    Spacer()
                    if !engines.isEmpty { engineMenu(engines) }
                    if model.advancedMode, manifest.has("models.remove"), !unused.isEmpty {
                        Button("Free space…") { freeing = true }.disabled(model.isBusy(id))
                    }
                }
                if known == nil {
                    HStack { ProgressView().controlSize(.small); Text("Reading the models…").foregroundStyle(.secondary) }
                }
                if let engine = known?.engine, let problem = engine.problem {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        ProblemLine(text: problem)
                        Spacer(minLength: 8)
                        if let command = engine.command {
                            Button("Set key…") { model.openInTerminal(id, command) }.controlSize(.small)
                                .help("Asked for in Terminal, without showing it")
                        }
                    }
                }
                if known?.engines != nil, known?.engine?.problem == nil, shown.isEmpty {
                    Text("No model yet. Download one in \(known?.engine?.name ?? "the engine").").font(.callout).foregroundStyle(.secondary)
                }
                ForEach(shown, id: \.name) { m in
                    if m.name != shown.first?.name { Divider() }
                    ModelRow(m: m, remove: model.advancedMode && manifest.has("models.remove") && m.removable == true
                             ? { removing = m.name } : nil,
                             rename: model.advancedMode && ModelsPanel.canRename(m, manifest) ? { renaming = Renaming(id: m.name) } : nil,
                             defaults: ModelsPanel.defaults(m, manifest),
                             makeDefault: { model.makeDefault(m.name, for: $0, on: id) },
                             load: ModelsPanel.canLoad(m, manifest) ? { model.loadModel(m.name, on: id) } : nil,
                             unload: ModelsPanel.canUnload(m, manifest) ? { model.unloadModel(m.name, on: id) } : nil,
                             busy: model.isBusy(id),
                             kept: model.advancedMode && manifest.has("models.remove") && m.removable == false && ModelsPanel.defaultText(m) == nil,
                             ofEngine: known?.engines != nil)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            if let available = known?.available, !available.isEmpty, manifest.has("models.add") {
                Card {
                    Label("Not installed", systemImage: "arrow.down.circle").font(.headline)
                    ForEach(available) { c in
                        if c.id != available.first?.id { Divider() }
                        AvailableRow(c: c, busy: model.isBusy(id)) { adding = c }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .sheet(item: $adding) { c in AddModelSheet(entry: entry, candidate: c) }
            }
            if let run = model.longRuns[id], run.kind == .models {
                Card { LongRunBox(run: run, title: model.modelChanges[id] ?? "Changing the models") { model.stopLong(id) } close: { model.closeLong(id) } }
                    .fixedSize(horizontal: false, vertical: true)
            }
            if model.needsRestart.contains(id) { RestartCard(entry: entry) }
            if model.advancedMode, manifest.has("models.discover") {
                FindModels(entry: entry, canAdd: manifest.has("models.add"))
            }
        }
        .task(id: id) { model.refreshModelsSoon(only: id) }
        .confirmationDialog("Remove \(removing ?? "") from \(entry.tool.name)?",
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Remove", role: .destructive) { if let name = removing { model.removeModel(name, on: id) } }
        } message: {
            let size = ModelsPanel.gb(shown.first { $0.name == removing }?.sizeGB)
            Text("Its files\(size.map { " (\($0))" } ?? "") are removed too. To have it back, it must be downloaded again.")
        }
        .sheet(item: $renaming) { RenameModelSheet(entry: entry, name: $0.id) }
        .confirmationDialog("Delete downloads that no model uses?", isPresented: $freeing) {
            Button("Delete", role: .destructive) { model.cleanModels(id) }
        } message: {
            Text(unused.map { $0.repo + (ModelsPanel.gb($0.sizeGB).map { ", \($0)" } ?? "") }.joined(separator: "\n")
                 + "\n\nTo have one back, it must be downloaded again.")
        }
    }

    /// Shown only when there is a choice (spec 0072).
    private func engineMenu(_ engines: [ToolModels.Engine]) -> some View {
        Picker("Engine", selection: Binding(
            get: { engines.first(where: \.chosen)?.id ?? "" },
            set: { new in if let e = engines.first(where: { $0.id == new }), !e.chosen { model.chooseEngine(e, on: id) } })) {
            ForEach(engines) { Text($0.name).tag($0.id) }
        }
        .fixedSize().disabled(model.isBusy(id))
        .help("The program that runs the models. Each keeps its own default.")
    }
}

/// A change waits for the tool's restart.
struct RestartCard: View {
    @Environment(AppModel.self) private var model
    let entry: ToolEntry

    var body: some View {
        let id = entry.id
        let job = model.runningTool(id) != nil || model.runningCommand(id) != nil
        return Card {
            HStack(spacing: 10) {
                Label("\(entry.tool.name) uses the change after a restart.", systemImage: "arrow.clockwise.circle")
                if job { Text("The job running now would be cut off.").font(.callout).foregroundStyle(.orange) }
                Spacer()
                Button("Restart") { model.runService(.restart, id) }
                    .disabled(!model.serviceAvailability(id).allows(.restart))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// One model: its name and state, its figures on the right, what it is good for below.
struct ModelRow: View {
    let m: ToolModels.Model
    let remove: (() -> Void)?
    var rename: (() -> Void)?
    var defaults: [ToolModels.Use] = []
    var makeDefault: (ToolModels.Use) -> Void = { _ in }
    var load: (() -> Void)?
    var unload: (() -> Void)?
    let busy: Bool
    /// Not a default, and still not removable: the tool's settings use it.
    var kept = false
    /// Its engine keeps the files: an unknown size does not mean that it is not downloaded.
    var ofEngine = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // In a narrow window the buttons go below the name, rather than cut it short.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) { title; Spacer(minLength: 8); size; buttons }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) { title; Spacer(minLength: 8); size }
                    HStack(spacing: 8) { Spacer(minLength: 0); buttons }
                }
            }
            if let repo = m.repo { RepoLine(repo: repo, revision: m.revision) }
            if let problem = m.problem { ProblemLine(text: problem) }
            if let about = m.description, !about.isEmpty {
                Text(about).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private var title: some View {
        Text(m.name).font(.body.weight(.medium)).textSelection(.enabled).lineLimit(1)
        Text(ModelsPanel.kindTitle(m.kind)).font(.callout).foregroundStyle(.secondary).lineLimit(1)
        if let text = ModelsPanel.defaultText(m) { Tag(text: text, tint: .accentColor) }
        if kept { Tag(text: "In use", tint: .secondary).help("The settings of this tool use it, so it cannot be removed") }
        if m.loaded == true { Tag(text: "In memory", tint: .green) }
    }

    private var size: some View {
        Text(figures).font(.callout.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
            .help("Size on the disk, and the most memory it takes")
    }

    @ViewBuilder private var buttons: some View {
        if let remove { Button("Remove…", action: remove).controlSize(.small).disabled(busy) }
        if let rename { Button("Rename…", action: rename).controlSize(.small).disabled(busy) }
        if defaults.count == 1 {
            Button("Make Default") { makeDefault(defaults[0]) }.controlSize(.small).disabled(busy)
                .help("Use it for \(defaults[0].title) when no model is chosen")
        } else if !defaults.isEmpty {
            Menu("Make Default") {
                ForEach(defaults, id: \.self) { use in Button("For \(use.title)") { makeDefault(use) } }
            }
            .controlSize(.small).fixedSize().disabled(busy)
            .help("Use it when no model is chosen")
        }
        if let load {
            Button("Load", action: load).controlSize(.small).disabled(busy)
                .help("Put it in memory now, so that its next use starts at once. Its usual idle limit still applies.")
        }
        if let unload {
            Button("Unload", action: unload).controlSize(.small).disabled(busy)
                .help("Give its memory back now. Its next use loads it again, which takes a few seconds.")
        }
    }

    private var figures: String {
        var parts: [String] = []
        if let s = ModelsPanel.gb(m.sizeGB) { parts.append(s) } else if !ofEngine { parts.append("not downloaded") }
        if let g = ModelsPanel.gb(m.memoryGB) { parts.append("\(g) in memory") }
        // The licence is usually the end of the description already.
        if let l = m.licence, m.description?.localizedCaseInsensitiveContains(l) != true { parts.append(l) }
        return parts.joined(separator: " · ")
    }
}

/// The exact model, as Hugging Face names it.
struct RepoLine: View {
    let repo: String
    var revision: String?

    var body: some View {
        Group {
            if let page = ModelsPanel.page(repo) { Link(repo, destination: page) } else { Text(repo).foregroundStyle(.secondary).textSelection(.enabled) }
        }
        .font(.callout).lineLimit(1).truncationMode(.middle)
        .help(revision.map { "\(repo), version \($0.prefix(10))" } ?? repo)
    }
}

/// A model that comes with the tool and is not installed.
struct AvailableRow: View {
    let c: ModelCandidates.Candidate
    let busy: Bool
    let add: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(c.name ?? c.repo).font(.body.weight(.medium)).textSelection(.enabled).lineLimit(1)
                Text(ModelsPanel.kindTitle(c.kind)).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 8)
                if let size = ModelsPanel.gb(c.sizeGB) { Text(size).font(.callout.monospacedDigit()).foregroundStyle(.secondary).help("Size of the download") }
                Button("Add…", action: add).controlSize(.small).disabled(busy)
            }
            RepoLine(repo: c.repo)
            if let note = c.note, !note.isEmpty {
                Text(note).font(.callout).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A word in a small coloured capsule.
struct Tag: View {
    let text: String
    let tint: Color
    var body: some View {
        Text(text).font(.caption.weight(.medium)).foregroundStyle(tint)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(tint.opacity(0.14), in: Capsule())
            .fixedSize()
    }
}

/// Finds models on Hugging Face through the tool, and adds one.
struct FindModels: View {
    @Environment(AppModel.self) private var model
    let entry: ToolEntry
    let canAdd: Bool
    @State private var adding: ModelCandidates.Candidate?

    var body: some View {
        let search = model.modelSearches[entry.id] ?? ModelSearch()
        let kinds = (search.found ?? []).reduce(into: [String]()) { if !$0.contains($1.kind) { $0.append($1.kind) } }
        let results = ModelsPanel.results(search.found ?? [], kind: search.kind)
        Card {
            Label("Find models", systemImage: "magnifyingglass").font(.headline)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { searchField.frame(minWidth: 200); filters(search, kinds) }
                VStack(alignment: .leading, spacing: 8) { searchField; HStack(spacing: 10) { filters(search, kinds) } }
            }
            if let problem = search.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor).font(.callout)
            } else if search.found != nil, results.isEmpty {
                Text("Nothing found where this tool looks. Try another word, or a longer time.").font(.callout).foregroundStyle(.secondary)
            }
            if !results.isEmpty {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(results) { c in
                        Divider()
                        row(c)
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .sheet(item: $adding) { c in AddModelSheet(entry: entry, candidate: c) }
    }

    private var searchField: some View {
        TextField("Search", text: set(\.text), prompt: Text("Part of a name, or nothing for all"))
            .textFieldStyle(.roundedBorder).labelsHidden()
            .onSubmit { model.findModels(entry.id) }
    }

    @ViewBuilder private func filters(_ search: ModelSearch, _ kinds: [String]) -> some View {
        Picker("Changed", selection: set(\.days)) {
            Text("Last 30 days").tag(Int?.some(30))
            Text("Last 90 days").tag(Int?.some(90))
            Text("Last year").tag(Int?.some(365))
            Text("Any time").tag(Int?.none)
        }
        .labelsHidden().fixedSize()
        if kinds.count > 1 {
            Picker("Kind", selection: set(\.kind)) {
                Text("Every kind").tag("")
                ForEach(kinds, id: \.self) { Text(ModelsPanel.kindTitle($0)).tag($0) }
            }
            .labelsHidden().fixedSize()
        }
        Button("Find") { model.findModels(entry.id) }.fixedSize().disabled(search.running)
        if search.running { ProgressView().controlSize(.small) }
    }

    private func row(_ c: ModelCandidates.Candidate) -> some View {
        let dimmed = c.supported == false && !ModelsPanel.has(c, in: model.models[entry.id])
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                if let page = c.page { Link(destination: page) { Text(c.repo).foregroundStyle(dimmed ? AnyShapeStyle(.secondary) : AnyShapeStyle(.link)).lineLimit(1).truncationMode(.middle) }.help("Open \(c.repo) on Hugging Face") } else { Text(c.repo) }
                Text(about(c)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if ModelsPanel.has(c, in: model.models[entry.id]) {
                Text("Added").font(.callout).foregroundStyle(.secondary)
            } else if c.supported == false {
                Text("Not supported").font(.callout).foregroundStyle(.secondary)
            } else if canAdd {
                Button("Add…") { adding = c }.controlSize(.small).disabled(model.isBusy(entry.id))
            }
        }
    }

    /// "6.6 GB · apache-2.0 · changed 26 Sep 2026 · what the tool says about it"
    private func about(_ c: ModelCandidates.Candidate) -> String {
        var parts = [ModelsPanel.gb(c.sizeGB) ?? (c.supported == false ? nil : "size unknown"), c.licence.map { $0 == "other" ? "its own licence" : $0 } ?? "no licence given"].compactMap { $0 }
        if let day = c.updated.flatMap({ ToolTokens.Consumer(name: "", created: $0).createdDate }) {
            parts.append("changed \(day.formatted(date: .abbreviated, time: .omitted))")
        }
        if let note = c.note, !note.isEmpty { parts.append(note) }
        return parts.joined(separator: " · ")
    }

    private func set<V>(_ key: WritableKeyPath<ModelSearch, V>) -> Binding<V> {
        Binding(get: { (model.modelSearches[entry.id] ?? ModelSearch())[keyPath: key] },
                set: { model.modelSearches[entry.id, default: ModelSearch()][keyPath: key] = $0 })
    }
}

/// The model whose new name is being asked for.
struct Renaming: Identifiable { let id: String }

/// Asks for another name for a model the user added (spec 0039).
struct RenameModelSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let entry: ToolEntry
    let name: String
    @State private var new = ""

    var body: some View {
        let problem = new == name ? nil : ModelsPanel.nameProblem(new, taken: ModelsPanel.taken(model.models[entry.id]))
        VStack(alignment: .leading, spacing: 12) {
            Text("Rename \(name)").font(.headline)
            TextField("Name", text: $new).textFieldStyle(.roundedBorder).labelsHidden().onSubmit { rename(problem) }
            Text(problem ?? "Programs that ask for “\(name)” must then ask for the new name.").font(.caption)
                .foregroundStyle(problem == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Rename") { rename(problem) }.keyboardShortcut(.defaultAction)
                    .disabled(problem != nil || new == name || model.isBusy(entry.id))
            }
        }
        .padding(20)
        .frame(width: 420)
        .onAppear { new = name }
    }

    private func rename(_ problem: String?) {
        guard problem == nil, new != name else { return }
        model.renameModel(name, to: new, on: entry.id)
        dismiss()
    }
}

/// Asks for the new model's name, unless the tool gives it one itself.
struct AddModelSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let entry: ToolEntry
    let candidate: ModelCandidates.Candidate
    @State private var name = ""

    var body: some View {
        let problem = candidate.name == nil ? ModelsPanel.nameProblem(name, taken: ModelsPanel.taken(model.models[entry.id])) : nil
        VStack(alignment: .leading, spacing: 12) {
            Text("Add a model to \(entry.tool.name)").font(.headline)
            Text(candidate.repo).textSelection(.enabled)
            Text("Downloads \(ModelsPanel.gb(candidate.sizeGB) ?? "it") from Hugging Face.\(candidate.sizeGB == nil ? " Its size is not known." : "")")
                .font(.callout).foregroundStyle(.secondary)
            if candidate.name == nil {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("Name").font(.callout.weight(.medium))
                    TextField("Name", text: $name).textFieldStyle(.roundedBorder).labelsHidden().onSubmit { add(problem) }
                }
                Text(problem ?? "The name to choose it by.").font(.caption)
                    .foregroundStyle(problem == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add") { add(problem) }.keyboardShortcut(.defaultAction).disabled(problem != nil || model.isBusy(entry.id))
            }
        }
        .padding(20)
        .frame(width: 420)
        .onAppear { name = candidate.name ?? ModelsPanel.proposedName(candidate.repo, taken: ModelsPanel.taken(model.models[entry.id])) }
    }

    private func add(_ problem: String?) {
        guard problem == nil else { return }
        model.addModel(candidate, as: name, on: entry.id)
        dismiss()
    }
}
