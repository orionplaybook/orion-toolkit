import AppKit
import OrionKit
import SwiftUI
import UniformTypeIdentifiers

/// What a tool's page offers (spec 0015): a switch with what the tool can do, the form of what is
/// chosen, and its last result. The toolbar's Default/Advanced decides how much of it: Default leaves
/// out what the tool marks as advanced and asks only for what a job needs.
struct AdvancedSection: View {
    @Environment(AppModel.self) private var model
    let entry: ToolEntry
    let manifest: ToolManifest
    /// Kept here, not on their tabs: a server that starts changes the tabs, and must not take away a new token.
    @State private var naming: Naming?
    @State private var addingClient = false

    /// What can be picked: an MCP tool or a manifest action.
    enum Item: Equatable {
        case tool(MCPTool)
        case command(ToolManifest.Action)
        /// The tool's models (spec 0020), in place of an MCP tool that lists them.
        case models
        /// The images the tool has saved (spec 0017).
        case gallery
        /// The profiles of an online service, and who may use them (specs 0057 and 0058).
        case accounts, clients
        /// What the clients did (spec 0064).
        case activity
        /// The websites it reads with its owner's sign-in, and what can be set (specs 0077 and 0078).
        case sites, settings

        var key: String {
            switch self {
            case .tool(let t): return "tool:\(t.name)"
            case .command(let a): return "command:\(a.id)"
            case .models: return "models"
            case .gallery: return "gallery"
            case .accounts: return "accounts"
            case .clients: return "clients"
            case .activity: return "activity"
            case .sites: return "sites"
            case .settings: return "settings"
            }
        }
    }

    private var running: Bool { entry.loadedStatus?.running == true }
    private var hasMCP: Bool { manifest.mcp != nil }
    private var commands: [ToolManifest.Action] { (manifest.actions ?? []).filter { $0.helps == nil } }

    /// MCP tools a person picks; the helpers the app uses on its own are left out.
    private func visibleTools(_ tools: [MCPTool]) -> [MCPTool] {
        let ownTab = ModelsPanel.applies(to: manifest)
        let accounts = AccountsPanel.hasAccounts(manifest)
        return tools.filter {
            !MCPJobs.isHelper($0, in: tools) && !(ownTab && ModelsPanel.listTools.contains($0.name))
                && !(accounts && AccountsPanel.listTools.contains($0.name))
        }
    }

    /// What gets this MCP tool ready and is still to be done (spec 0080).
    private func needed(for tool: String) -> [(action: ToolManifest.Action, why: String)] {
        (manifest.actions ?? []).compactMap { a in
            guard a.helps == tool, let why = entry.loadedStatus?.actionNeeded?[a.id] else { return nil }
            return (a, why)
        }
    }

    private func items(_ tools: [MCPTool]) -> [Item] {
        let last = Set(manifest.mcp?.last ?? []), tools = visibleTools(tools)
        let all = tools.filter { !last.contains($0.name) }.map(Item.tool) + commands.map(Item.command)
            + tools.filter { last.contains($0.name) }.map(Item.tool)
            + (manifest.has("gallery") ? [.gallery] : [])
            + (AccountsPanel.hasAccounts(manifest) ? [.accounts] : [])
            + (SitesPanel.applies(to: manifest) ? [.sites] : [])
            + (AccountsPanel.hasClients(manifest) ? [.clients] : [])
            + (AccountsPanel.hasActivity(manifest) ? [.activity] : [])
            + (ModelsPanel.applies(to: manifest) ? [.models] : [])
            + (ToolSettings.applies(to: manifest) ? [.settings] : [])
        guard !model.advancedMode else { return all }
        return all.filter {
            switch $0 {
            case .tool(let t): return manifest.mcp?.advanced?.contains(t.name) != true
            case .command(let a): return a.advanced != true
            case .models, .gallery, .accounts, .clients, .activity, .sites, .settings: return true
            }
        }
    }

    var body: some View {
        let state = model.mcpTools[entry.id]
        let waiting = running && hasMCP && state?.tools == nil && state?.problem == nil
        let all = items(running ? state?.tools ?? [] : [])
        let chosen = all.first { $0.key == model.mcpSelected[entry.id] } ?? all.first
        VStack(alignment: .leading, spacing: 18) {
            if waiting {
                HStack { ProgressView().controlSize(.small); Text("Reading what \(entry.tool.name) can do…").foregroundStyle(.secondary) }
                    .frame(maxWidth: .infinity)
            } else {
                if all.count > 1 {
                    ItemSwitch(items: all, chosen: chosen, short: manifest.mcp?.short ?? [:]) { model.mcpSelected[entry.id] = $0.key }
                        .frame(maxWidth: .infinity)
                }
                if hasMCP && !running {
                    Label("Start \(entry.tool.name) to see everything it can do.", systemImage: "pause.circle")
                        .foregroundStyle(.secondary).frame(maxWidth: .infinity)
                } else if hasMCP, onlyNoAccess(state) {
                    // What is shown without access works without it: nothing is wrong.
                    Card {
                        HStack {
                            Text(NoAccess.tab(entry.tool.name)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            Button("Give the app access") { Task { await model.changeAccess(.give, entry.id) } }
                                .disabled(model.access[entry.id]?.busy == true)
                        }
                    }
                    .task { await model.loadAccess(entry.id) }
                } else if hasMCP, let problem = state?.problem {
                    Card { problemView(problem, state: state) }
                }
                if chosen == .models {
                    ModelsView(entry: entry, manifest: manifest)
                } else if chosen == .gallery {
                    GalleryView(entry: entry)
                } else if chosen == .accounts {
                    AccountsView(entry: entry, naming: $naming)
                } else if chosen == .clients {
                    ClientsView(entry: entry, adding: $addingClient)
                } else if chosen == .activity {
                    ActivityView(entry: entry)
                } else if chosen == .sites {
                    SitesView(entry: entry)
                } else if chosen == .settings {
                    ToolSettingsView(entry: entry)
                } else if let chosen {
                    if case .tool(let t) = chosen {
                        if model.needsRestart.contains(entry.id), (manifest.actions ?? []).contains(where: { $0.helps == t.name }) { RestartCard(entry: entry) }
                        ForEach(needed(for: t.name), id: \.action.id) { one in
                            WarningLine(text: one.why).fixedSize(horizontal: false, vertical: true)
                            ItemCard(entry: entry, item: .command(one.action), ctl: manifest.ctl, serverRunning: true, allOptions: true)
                                .fixedSize(horizontal: false, vertical: true)
                            if let c = model.commandRuns[AppModel.runKey(entry.id, command: one.action.id)] {
                                Card { LongRunBox(run: c.run, title: c.title) { model.stopCommand(entry.id) } }.fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    ItemCard(entry: entry, item: chosen, ctl: manifest.ctl, serverRunning: running || manifest.kind == .cli)
                        .fixedSize(horizontal: false, vertical: true)
                        .id(chosen.key)  // each tool or command has its own state
                    if manifest.has("folders"), case .tool(let t) = chosen {
                        VStack(alignment: .leading, spacing: 18) {
                            if model.folders[entry.id].map({ $0.usedBy == t.name }) == true { FoldersView(entry: entry) }
                            // Never read, so what uses them is not known either.
                            else if model.folders[entry.id] == nil, let problem = model.folderProblems[entry.id] {
                                Label("The folders could not be read. \(problem)", systemImage: "exclamationmark.triangle.fill")
                                    .symbolRenderingMode(.multicolor).font(.callout)
                            }
                        }
                        .task(id: "\(entry.id) \(t.name)") { model.changeFolders(on: entry.id) }
                    }
                    ResultCard(entry: entry, item: chosen)
                }
            }
        }
        .environment(\.toolID, entry.id)
        .sheet(item: $naming) { NameSheet(entry: entry, naming: $0) }
        .sheet(isPresented: $addingClient) { if let list = model.clients[entry.id]?.list { AddClientSheet(entry: entry, list: list) } }
        .task(id: "\(entry.id)-\(running)-\(model.access[entry.id]?.state.map { "\($0)" } ?? "")") {
            if running && hasMCP { await model.loadMCPTools(entry.id) }
        }
    }

    /// The app was never given access, and nothing else is wrong.
    private func onlyNoAccess(_ state: MCPToolsState?) -> Bool {
        guard state?.problem == MCPProblem.noToken.sentence(entry.tool.name) else { return false }
        return [nil, AccessState.none].contains(model.access[entry.id]?.state)
    }

    @ViewBuilder private func problemView(_ problem: String, state: MCPToolsState?) -> some View {
        Label(problem, systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
        HStack {
            switch model.access[entry.id]?.state {
            case .none?:
                Button("Give the app access") { Task { await model.changeAccess(.give, entry.id) } }
            case .lostHere?, .revokedThere?:
                Button("Set up again") { Task { await model.changeAccess(.setUpAgain, entry.id) } }
            default:
                if state?.refused == true {
                    Button("Set up again") { Task { await model.changeAccess(.setUpAgain, entry.id) } }
                }
            }
            Button("Try again") { Task { await model.loadMCPTools(entry.id) } }
        }
        .disabled(model.access[entry.id]?.busy == true || state?.loading == true)
        .task { await model.loadAccess(entry.id) }
    }
}

/// Everything a tool can do, as a switch that looks and moves like the toolbar's Default/Advanced
/// one. That is the system's segmented control, but only a toolbar draws it as a glass pill: in a
/// page it has dividers and an accent-coloured selection, and it cannot wrap. This one goes on as
/// many lines as it needs. For VoiceOver it is the system's control.
struct ItemSwitch: View {
    let items: [AdvancedSection.Item]
    let chosen: AdvancedSection.Item?
    /// What the tool calls its MCP tools here (spec 0061).
    let short: [String: String]
    let pick: (AdvancedSection.Item) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var space
    @State private var hovered: String?

    var body: some View {
        let names = FormBuilder.switchNames(items.map(\.title), given: items.map { $0.short(short) })
        CenteredLines(spacing: 2) {
            ForEach(Array(zip(items, names)), id: \.0.key) { item, name in segment(item, name) }
        }
        .padding(4)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: chosen?.key)
        .accessibilityRepresentation {
            Picker("What to do", selection: Binding(
                get: { chosen?.key ?? "" },
                set: { key in if let i = items.first(where: { $0.key == key }) { pick(i) } })) {
                ForEach(Array(zip(items, names)), id: \.0.key) { item, name in Text(name).tag(item.key) }
            }
        }
    }

    private func segment(_ item: AdvancedSection.Item, _ name: String) -> some View {
        Button { pick(item) } label: {
            Text(name).lineLimit(1)
                .padding(.horizontal, 14).frame(height: 28)
                .background {
                    if chosen?.key == item.key {
                        Capsule().fill(Color.primary.opacity(0.1)).matchedGeometryEffect(id: "chosen", in: space)
                    } else if hovered == item.key {
                        Capsule().fill(Color.primary.opacity(0.05))
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(name == item.title ? "" : item.title)
        .onHover { inside in if inside { hovered = item.key } else if hovered == item.key { hovered = nil } }
    }
}

/// Views side by side, on a new line when the width is used up, each line centred.
struct CenteredLines: SwiftUI.Layout {
    var spacing: CGFloat

    private func lines(_ width: CGFloat, _ sizes: [CGSize]) -> [(items: Range<Int>, size: CGSize)] {
        var out: [(items: Range<Int>, size: CGSize)] = []
        for (i, s) in sizes.enumerated() {
            if let last = out.last, last.size.width + spacing + s.width <= width {
                out[out.count - 1] = (last.items.lowerBound..<(i + 1),
                                      CGSize(width: last.size.width + spacing + s.width, height: max(last.size.height, s.height)))
            } else { out.append((i..<(i + 1), s)) }
        }
        return out
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let l = lines(proposal.width ?? .infinity, subviews.map { $0.sizeThatFits(.unspecified) })
        return CGSize(width: l.map(\.size.width).max() ?? 0,
                      height: l.map(\.size.height).reduce(0, +) + spacing * CGFloat(max(l.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        var y = bounds.minY
        // Half a point more than the size asked for: rounding must not start a new line.
        for line in lines(bounds.width + 0.5, sizes) {
            var x = bounds.midX - line.size.width / 2
            for i in line.items {
                subviews[i].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sizes[i]))
                x += sizes[i].width + spacing
            }
            y += line.size.height + spacing
        }
    }
}

extension AdvancedSection.Item {
    var title: String {
        switch self {
        case .tool(let t): return t.displayName
        case .command(let a): return a.title
        case .models: return "Models"
        case .gallery: return "Gallery"
        case .accounts: return "Accounts"
        case .clients: return "Clients"
        case .activity: return "Activity"
        case .sites: return "Sites"
        case .settings: return "Settings"
        }
    }

    /// The short name the tool gives it, if any.
    func short(_ names: [String: String]) -> String? {
        switch self {
        case .tool(let t): return names[t.name]
        case .command(let a): return a.short
        case .models, .gallery, .accounts, .clients, .activity, .sites, .settings: return nil
        }
    }

    /// The heading of its form, what it does in one sentence, and the rest for the tooltip.
    func heading(ctl: String) -> (first: String, rest: String) {
        switch self {
        case .tool(let t):
            let parts = FormBuilder.firstSentence(t.description)
            return parts.first.isEmpty ? (title, "") : parts
        case .command(let a):
            return (a.description ?? a.title, "Runs “\(ctl) \(a.args.joined(separator: " "))”.")
        case .models, .gallery, .accounts, .clients, .activity, .sites, .settings: return (title, "")
        }
    }

    var fields: [FormField] {
        switch self {
        case .tool(let t): return FormBuilder.fields(t.inputSchema)
        case .command(let a): return ActionForms.fields(a)
        case .models, .gallery, .accounts, .clients, .activity, .sites, .settings: return []
        }
    }
}

/// The chosen tool or command: what it does, its form and Run.
struct ItemCard: View {
    @Environment(AppModel.self) private var model
    let entry: ToolEntry
    let item: AdvancedSection.Item
    let ctl: String
    let serverRunning: Bool
    /// Shows every option in Default mode too.
    var allOptions = false
    @State private var confirm = false

    private var key: String { "\(entry.id)/\(item.key)" }
    /// What was typed, for the fields in sight: an option changed in Advanced mode is kept for it,
    /// and never used unseen in Default mode.
    private var values: [String: FieldValue] {
        let (main, options) = FormBuilder.shown(fields, advanced: model.advancedMode || allOptions)
        let seen = Set((main + options).map(\.name))
        return (model.mcpValues[key] ?? [:]).filter { seen.contains($0.key) }
    }
    private var fields: [FormField] {
        switch item {
        case .tool(let t):
            let mcp = entry.tool.manifest?.mcp
            let own = FormBuilder.withHelp(FormBuilder.without(mcp?.hide, item.fields, for: t.name), mcp?.help, for: t.name)
            let formed = FormBuilder.withSuggestions(FormBuilder.withForms(own, mcp?.forms, for: t.name), mcp?.choices, for: t.name)
            return FormBuilder.withFiles(FormBuilder.withModels(formed, model.models[entry.id], for: t.name, other: false), mcp?.files, for: t.name)
        case .command(let a):
            let models = model.models[entry.id]
            return FormBuilder.withChoices(FormBuilder.withModels(item.fields, models, for: a.id, other: true), models, for: a.id,
                                           model.mcpValues[key] ?? [:])
        case .models, .gallery, .accounts, .clients, .activity, .sites, .settings: return []
        }
    }

    var body: some View {
        let fields = self.fields
        let values = self.values
        let problem = check(fields, values)
        let (main, optional) = FormBuilder.shown(fields, advanced: model.advancedMode || allOptions)
        let running = self.running
        Card {
            heading
            if !main.isEmpty {
                VStack(alignment: .leading, spacing: 12) { ForEach(main) { row($0, values) } }
            }
            if !optional.isEmpty { options(optional, values).padding(.top, 2) }
            HStack(spacing: 10) {
                Button { run(problem) } label: { Text("Run").frame(minWidth: 60) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(allOptions ? nil : KeyboardShortcut(.return, modifiers: .command))
                    .disabled(running != nil || problem != nil || !serverRunning)
                Group {
                    if !serverRunning { Text("Start \(entry.tool.name) first.") }
                    else if let running { Text(running.here ? "Running… the result is below." : "\(running.title) is still running.") }
                    else if let problem { Text(problem) }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            .padding(.top, 4)
        }
        .id(key)
        // When the form comes up, and after each run: that may have saved a file.
        .task(id: "\(key) \(running != nil)") {
            guard running == nil else { return }
            for s in Set(fields.compactMap(fileSource)) { await model.loadFiles(s, on: entry.id) }
        }
        .confirmationDialog("Run \(item.title)?", isPresented: $confirm) {
            Button("Run", role: .destructive) { start() }
        } message: {
            Text("\(entry.tool.name) says this tool may delete things.")
        }
    }

    private var icon: String {
        if case .command = item { return "terminal" }
        return "wrench.and.screwdriver"
    }

    private var heading: some View {
        let h = item.heading(ctl: ctl)
        return Heading(text: h.first, more: h.rest, icon: icon)
    }

    /// Short options side by side, as many as fit, then the wide ones, then the switches. One with a longer help is not
    /// put in a column, so that its help uses the whole width.
    private func options(_ fields: [FormField], _ values: [String: FieldValue]) -> some View {
        let columns = [GridItem(.adaptive(minimum: 230), spacing: 20, alignment: .topLeading)]
        let follows = fields.filter(\.isOfModel)  // right under the model they depend on
        let short = fields.filter { !$0.isWide && $0.kind != .boolean && $0.hasShortHelp }
        let wide = fields.filter { !$0.isOfModel && $0.kind != .boolean && ($0.isWide || !$0.hasShortHelp) }
        let switches = fields.filter { $0.kind == .boolean && $0.hasShortHelp }
        let explained = fields.filter { $0.kind == .boolean && !$0.hasShortHelp }
        return VStack(alignment: .leading, spacing: 14) {
            ForEach(follows) { row($0, values) }
            if !short.isEmpty {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 14) { ForEach(short) { row($0, values) } }
            }
            ForEach(wide) { row($0, values) }
            if !switches.isEmpty {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 10) { ForEach(switches) { row($0, values) } }
            }
            if !explained.isEmpty {
                VStack(alignment: .leading, spacing: 10) { ForEach(explained) { row($0, values) } }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ f: FormField, _ values: [String: FieldValue]) -> some View {
        // Read when asked, not from `values`: a text box given the text from before a keystroke puts the cursor at the end.
        FieldRow(field: f, note: note(f, values), files: fileSource(f).flatMap { model.toolFiles[AppModel.filesKey(entry.id, $0)]?.files } ?? [], value: Binding(
            get: { model.mcpValues[key]?[f.name] ?? FormBuilder.initialValue(f) },
            set: {
                if case .command(let a) = item, f.isModel, case .text(let name) = $0 {
                    model.mcpValues[key] = FormBuilder.changingModel(model.mcpValues[key] ?? [:], to: name, model.models[entry.id], for: a.id)
                } else {
                    model.mcpValues[key, default: [:]][f.name] = $0
                }
            }))
    }

    /// Where the files of a field's menu come from (spec 0075).
    private func fileSource(_ f: FormField) -> ToolManifest.FileSource? {
        guard f.isFileText, case .tool(let t) = item, let files = entry.tool.manifest?.mcp?.files else { return nil }
        return files["\(t.name).\(f.name)"] ?? files["*.\(f.name)"]
    }

    /// The line under a field: about the chosen model for a model menu, else the field's own help.
    private func note(_ f: FormField, _ values: [String: FieldValue]) -> String {
        if let s = fileSource(f), let problem = model.toolFiles[AppModel.filesKey(entry.id, s)]?.problem { return problem }
        guard case .model(let names, let earlier, _) = f.kind else { return f.help }
        var chosen = ""
        if case .text(let s)? = values[f.name] { chosen = s }
        let user: String
        switch item { case .tool(let t): user = t.name; case .command(let a): user = a.id; case .models, .gallery, .accounts, .clients, .activity, .sites, .settings: return f.help }
        if let n = model.models[entry.id]?.note(for: user, chosen: chosen) { return n }
        return (names + earlier).contains(chosen) ? "" : f.help
    }

    /// What is running on this server, when that keeps this item from running.
    private var running: (title: String, here: Bool)? {
        switch item {
        case .tool(let t):
            return model.runningTool(entry.id).map { (FormBuilder.readable($0.tool), $0.tool == t.name) }
        case .command(let a):
            return model.runningCommand(entry.id).map { ($0.title, $0.actionID == a.id) }
        case .models, .gallery, .accounts, .clients, .activity, .sites, .settings: return nil
        }
    }

    /// Why Run is greyed out, or nil.
    private func check(_ fields: [FormField], _ values: [String: FieldValue]) -> String? {
        if case .failure(let p) = FormBuilder.arguments(fields, values) { return p.sentences.joined(separator: " ") }
        return nil
    }

    private func run(_ problem: String?) {
        guard problem == nil else { return }
        if case .tool(let t) = item, t.destructive { confirm = true } else { start() }
    }

    private func start() {
        switch item {
        case .tool(let t):
            let fields = self.fields
            guard case .success(let a) = FormBuilder.arguments(fields, values) else { return }
            let paths = fields.flatMap { f -> [String] in
                switch (f.kind, values[f.name]) {
                case (.text(_, true), .text(let s)?): return [s]
                case (.list(_, _, true), .list(let l)?): return l
                default: return []
                }
            }.map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.hasPrefix("/") }
            model.runMCP(t, arguments: a, chosenPaths: paths, fields: fields, on: entry.id)
        case .command(let a):
            model.runCommand(a, values: values, on: entry.id)
        case .models, .gallery, .accounts, .clients, .activity, .sites, .settings: break
        }
    }
}

/// What a tool does, with an (i) after it when there is more to say. The rest shows in a bubble
/// while the pointer rests on the line, or after a click on it. Not a `.help` tooltip: those are for
/// a few words, and these texts run to a thousand characters.
struct Heading: View {
    let text: String
    let more: String
    let icon: String
    @State private var open = false
    @State private var pinned = false
    @State private var wait: Task<Void, Never>?

    var body: some View {
        if more.isEmpty { line(Text(text)) } else {
            let info = Text(Image(systemName: "info.circle")).fontWeight(.regular).foregroundStyle(.secondary)
            line(Text("\(text)  \(info)"))
                .contentShape(Rectangle())
                .onHover(perform: hover)
                .onTapGesture { wait?.cancel(); pinned = !(open && pinned); open = pinned }
                .popover(isPresented: $open, arrowEdge: .bottom) {
                    ScrollView {
                        FormattedText(text: more)
                            .frame(width: 380, alignment: .leading)
                            .padding(14)
                    }
                    .frame(maxHeight: 360)
                    .fixedSize(horizontal: true, vertical: true)
                }
                .onChange(of: open) { if !open { pinned = false } }
                .onDisappear { wait?.cancel() }
                .accessibilityHint(more)
        }
    }

    private func line(_ t: Text) -> some View {
        Label { t.fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: icon) }.font(.headline)
    }

    /// Opens after a moment, as a tooltip does, and closes when the pointer leaves, unless clicked.
    private func hover(_ inside: Bool) {
        wait?.cancel()
        guard !pinned else { return }
        wait = Task {
            try? await Task.sleep(for: .milliseconds(inside ? 500 : 150))
            if !Task.isCancelled && !pinned { open = inside }
        }
    }
}

/// A tool's own text with its bullets, examples and `code` shown as such.
struct FormattedText: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(TextBlock.parse(text).enumerated()), id: \.offset) { _, block in
                switch block {
                case .paragraph(let t): Text(TextBlock.inline(t))
                case .bullet(let t):
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("•").foregroundStyle(.secondary)
                        Text(TextBlock.inline(t, boldLead: true))
                    }
                case .code(let t):
                    Text(verbatim: t).font(.caption.monospaced()).padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
                }
            }
        }
        .font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
    }
}

/// The last run of the chosen tool or command, under its form and down to the bottom of the window.
struct ResultCard: View {
    @Environment(AppModel.self) private var model
    let entry: ToolEntry
    let item: AdvancedSection.Item

    var body: some View {
        switch item {
        case .tool(let t):
            if let run = model.mcpRuns[AppModel.runKey(entry.id, tool: t.name)] {
                Card(title: "Result of \(item.title)", symbol: "text.below.photo", fills: true) {
                    RunResult(run: run) { model.stopMCP(entry.id) }
                }
            }
        case .command(let a):
            if let c = model.commandRuns[AppModel.runKey(entry.id, command: a.id)] {
                // Down to the bottom of the window for its output; a sound alone needs no more than its buttons.
                Card(title: "Result of \(item.title)", symbol: "text.below.photo", fills: !c.run.lines.isEmpty) {
                    LongRunBox(run: c.run, title: c.title, fills: true) { model.stopCommand(entry.id) }
                    if let saved = c.saved { FileView(url: saved, kind: ResultSorter.kind(of: saved.path), temporary: c.temporary) }
                }
            }
        case .models, .gallery, .accounts, .clients, .activity, .sites, .settings: EmptyView()
        }
    }
}

/// One field of a generated form.
struct FieldRow: View {
    let field: FormField
    let note: String
    /// The files a field can take its text from.
    var files: [ToolFiles.File] = []
    @Binding var value: FieldValue

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            switch field.kind {
            case .boolean:
                control
            case .text(multiline: true, _), .json, .options, .levels, .questions:
                // A tall box: its name above it, with the help beside the name.
                (note.isEmpty ? name : Text("\(name)  \(help)")).fixedSize(horizontal: false, vertical: true)
                control
            default:
                // One line, all of the same height so that neighbours line up; the help is under it.
                HStack(alignment: .firstTextBaseline, spacing: 10) { name.fixedSize(); control }
                    .frame(minHeight: 24)
                if !note.isEmpty && !isList {
                    help.textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// A list says its help beside its Add button.
    private var isList: Bool { if case .list = field.kind { return true }; return false }
    private var items: [String] { if case .list(let l) = value { return l }; return [""] }
    private var name: Text { Text(field.label).font(.callout.weight(.medium)) }
    private var help: Text { Text(note).font(.caption).foregroundStyle(.secondary) }

    private var text: Binding<String> {
        Binding(get: { if case .text(let s) = value { return s }; return "" }, set: { value = .text($0) })
    }

    @ViewBuilder private var control: some View {
        switch field.kind {
        case .text(let multiline, let path):
            if multiline { Editor(text: text, mono: false) }
            else {
                HStack {
                    TextField(field.label, text: text, prompt: Text(field.required || field.eitherOr ? "" : "Default"))
                        .textFieldStyle(.roundedBorder).labelsHidden()
                    if path { ChooseButton(extensions: field.extensions) { text.wrappedValue = $0 } }
                }
                .takesFile(path) { text.wrappedValue = $0 }
            }
        case .save(let extensions):
            HStack {
                TextField(field.label, text: text, prompt: Text("Not saved"))
                    .textFieldStyle(.roundedBorder).labelsHidden()
                SaveButton(extensions: extensions) { text.wrappedValue = $0 }
            }
        case .choice(let options):
            Picker(field.label, selection: text) {
                if !field.required && field.defaultValue == nil { Text("Default").tag("") }
                ForEach(options, id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden().fixedSize()
        case .model(let names, let earlier, let other):
            ModelMenu(field: field, names: names, earlier: earlier, other: other, text: text)
        case .ofModel(let named, let own):
            ModelMenu(field: field, names: named, earlier: own, group: "The model's own", prompt: "Name", other: true, text: text)
        case .suggested(let values):
            ModelMenu(field: field, names: values, prompt: "Value", other: true, text: text)
        case .fileText:
            FileMenu(field: field, files: files, path: text)
        case .integer(let lo, let hi), .number(let lo, let hi):
            TextField(field.label, text: text, prompt: Text(Self.range(lo, hi, required: field.required)))
                .textFieldStyle(.roundedBorder).labelsHidden()
        case .boolean:
            Toggle(isOn: Binding(get: { if case .flag(let b) = value { return b }; return false },
                                 set: { value = .flag($0) })) {
                VStack(alignment: .leading, spacing: 4) {
                    name
                    if !note.isEmpty { help.fixedSize(horizontal: false, vertical: true) }
                }
            }
        case .options:
            OptionRows(rows: Binding(get: { if case .options(let r) = value { return r }; return [] }, set: { value = .options($0) }))
        case .levels:
            LevelRows(rows: Binding(get: { if case .list(let r) = value { return r }; return [] }, set: { value = .list($0) }))
        case .questions:
            QuestionRows(questions: Binding(get: { if case .questions(let q) = value { return q }; return [] },
                                            set: { value = .questions($0) }))
        case .list(_, let max, let path):
            let items = self.items
            VStack(alignment: .leading, spacing: 4) {
                ForEach(items.indices, id: \.self) { i in
                    HStack {
                        TextField(field.label, text: Binding(
                            get: { let l = self.items; return i < l.count ? l[i] : "" },
                            set: { var l = self.items; if i < l.count { l[i] = $0 }; value = .list(l) }), prompt: Text(""))
                            .textFieldStyle(.roundedBorder).labelsHidden()
                        if path {
                            ChooseButton(extensions: field.extensions) { var l = items; l[i] = $0; value = .list(l) }
                        }
                        if items.count > 1 {
                            Button { var l = items; l.remove(at: i); value = .list(l) } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless).help("Remove")
                        }
                    }
                    .takesFile(path) { var l = items; if i < l.count { l[i] = $0 }; value = .list(l) }
                }
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    if max.map({ items.count < $0 }) ?? true {
                        Button { value = .list(items + [""]) } label: { Label("Add", systemImage: "plus") }
                            .buttonStyle(.borderless).font(.callout)
                    }
                    if !note.isEmpty { help.fixedSize(horizontal: false, vertical: true) }
                }
            }
        case .json(allowsText: true, _):
            Editor(text: text, mono: false)
        case .json(_, let schema):
            Editor(text: text, mono: true)
            DisclosureGroup("JSON in this shape") {
                Text(schema).font(.caption.monospaced()).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.caption)
        }
    }

    static func range(_ lo: Double?, _ hi: Double?, required: Bool) -> String {
        func s(_ d: Double) -> String { d.rounded() == d ? String(Int64(d)) : String(d) }
        switch (lo, hi) {
        case let (l?, h?): return "\(s(l)) to \(s(h))"
        case let (l?, nil): return "\(s(l)) or more"
        case let (nil, h?): return "up to \(s(h))"
        default: return required ? "" : "Default"
        }
    }
}

private extension View {
    /// Lets a file be dropped where its path would be typed.
    @ViewBuilder func takesFile(_ yes: Bool, _ dropped: @escaping (String) -> Void) -> some View {
        if yes {
            dropDestination(for: URL.self) { urls, _ in
                guard let url = urls.first(where: \.isFileURL) else { return false }
                dropped(url.path)
                return true
            }
        } else { self }
    }
}

/// The tool's models, or what the chosen one takes, as a menu: the names, a second group with its title, and "Other…" to type a name when the command takes one.
struct ModelMenu: View {
    let field: FormField
    let names: [String]
    var earlier: [String] = []
    var group = "Tested earlier"
    var prompt = "Name, or part of it"
    let other: Bool
    @Binding var text: String
    @State private var typing = false

    private static let otherTag = "\u{0}other"
    /// A name that is not in the menu: typed, or of a model that has gone since.
    private var isUnlisted: Bool { !text.isEmpty && !names.contains(text) && !earlier.contains(text) }

    var body: some View {
        HStack {
            // As wide as its longest name; in a narrow window, as wide as there is room.
            ViewThatFits(in: .horizontal) { menu.fixedSize(); menu }
            if other && (typing || isUnlisted) {
                TextField(field.label, text: $text, prompt: Text(prompt))
                    .textFieldStyle(.roundedBorder).labelsHidden().frame(minWidth: 110)
            }
        }
    }

    private var menu: some View {
        Picker(field.label, selection: Binding(
            get: { other && (typing || isUnlisted) ? Self.otherTag : text },
            set: { let isOther = $0 == Self.otherTag; typing = isOther; text = isOther ? "" : $0 })) {
            if field.defaultValue == nil || text.isEmpty {  // else its default is one of the names
                Text(field.required ? (field.isModel ? "Choose a model" : "Choose one") : "Default").tag("")
            }
            ForEach(names, id: \.self) { Text($0).tag($0) }
            if !earlier.isEmpty {
                Section(group) { ForEach(earlier, id: \.self) { Text($0).tag($0) } }
            }
            if other {
                if earlier.isEmpty { Divider() }  // a titled group ends with its own line
                Text("Other…").tag(Self.otherTag)
            } else if isUnlisted {
                Text(text).tag(text)
            }
        }
        .labelsHidden()
    }
}

/// The files whose text a field can take, by their titles, and "Other…" to choose one (spec 0075).
struct FileMenu: View {
    let field: FormField
    let files: [ToolFiles.File]
    @Binding var path: String

    private static let otherTag = "\u{0}other"

    var body: some View {
        ViewThatFits(in: .horizontal) { menu.fixedSize(); menu }
            .takesFile(true) { path = $0 }
    }

    private var menu: some View {
        let names = ToolFiles.names(files)
        return Picker(field.label, selection: Binding(
            get: { path },
            // Once the menu has closed.
            set: { new in if new == Self.otherTag { Task { @MainActor in if let p = chooseFile(field.extensions) { path = p } } } else { path = new } })) {
            Text(field.required ? "Choose one" : "None").tag("")
            ForEach(files) { f in Text(verbatim: names[f.path] ?? f.title).tag(f.path) }
            Divider()
            if !path.isEmpty && !files.contains(where: { $0.path == path }) {
                Text(verbatim: (path as NSString).lastPathComponent).tag(path)
            }
            Text("Other…").tag(Self.otherTag)
        }
        .labelsHidden()
    }
}

struct Editor: View {
    @Binding var text: String
    let mono: Bool
    var body: some View {
        TextEditor(text: $text)
            .font(mono ? .body.monospaced() : .body)
            .scrollContentBackground(.hidden)
            .padding(6)
            .frame(minHeight: 70, maxHeight: 160)
            // The text fields' colour. `.background` would be the card's own inside a card.
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
    }
}

private func contentTypes(_ extensions: [String]) -> [UTType] {
    extensions.compactMap { UTType(filenameExtension: $0) }
}

@MainActor private func chooseFile(_ extensions: [String]) -> String? {
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    let types = contentTypes(extensions)
    if !types.isEmpty { panel.allowedContentTypes = types }
    return panel.runModal() == .OK ? panel.url?.path : nil
}

struct ChooseButton: View {
    var extensions: [String] = []
    let chosen: (String) -> Void
    var body: some View {
        Button("Choose…") { if let path = chooseFile(extensions) { chosen(path) } }
    }
}

struct SaveButton: View {
    var title = "Save As…"
    var name = "Untitled"
    let extensions: [String]
    let chosen: (String) -> Void
    var body: some View {
        Button(title) {
            let panel = NSSavePanel()
            let types = contentTypes(extensions)
            if !types.isEmpty { panel.allowedContentTypes = types }
            panel.nameFieldStringValue = name + (extensions.first.map { ".\($0)" } ?? "")
            if panel.runModal() == .OK, let url = panel.url { chosen(url.path) }
        }
    }
}

/// The state and answer of an MCP run.
struct RunResult: View {
    @Environment(AppModel.self) private var model
    let run: MCPRun
    let stop: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if run.running {
                    ProgressView().controlSize(.small)
                    TimelineView(.periodic(from: run.started, by: 1)) { ctx in
                        Text((run.note ?? "Working…") + "  \(Int(ctx.date.timeIntervalSince(run.started))) s")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Stop", action: stop)
                } else if run.stopped {
                    Label(run.leftJob ? "Stopped following it. The job may still finish on the server." : "Stopped.",
                          systemImage: "stop.circle").foregroundStyle(.secondary)
                } else if let problem = run.problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
                } else {
                    Label("Done.", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                }
            }
            let parts = ResultSorter.shown(run.parts, advanced: model.advancedMode)
            ForEach(parts.indices, id: \.self) { i in PartView(part: parts[i], asked: run.asked) }
        }
    }
}

struct PartView: View {
    let part: ResultPart
    var asked: [String: String] = [:]

    var body: some View {
        switch part {
        case .error(let s):
            Label(s, systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor).textSelection(.enabled)
        case .text(let s): TextBox(text: s, mono: false)
        case .json(let s): TextBox(text: s, mono: true)
        case .cut(let shown, let total):
            TextBox(text: shown, mono: false)
            Text("Only the first \(ByteCountFormatter.string(fromByteCount: Int64(shown.utf8.count), countStyle: .file)) of \(ByteCountFormatter.string(fromByteCount: Int64(total), countStyle: .file)) shown.")
                .font(.caption).foregroundStyle(.secondary)
        case .image(let data):
            if let img = NSImage(data: data) { Picture(image: img) }
        case .answers(let answers, let note, let json): AnswersView(answers: answers, note: note, json: json, asked: asked)
        case .file(let url, let kind): FileView(url: url, kind: kind)
        case .transcript(let t): TranscriptSave(file: t)
        case .found(let f): FoundView(found: f)
        case .document(let d): DocumentView(document: d)
        }
    }
}

/// A result's text. It takes the height its page has left; when there is little, it is as tall as
/// its text, up to 300 points, and scrolls.
struct TextBox: View {
    let text: String
    let mono: Bool
    @State private var textHeight: CGFloat = 0
    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            ScrollView {
                Text(text).font(mono ? .callout.monospaced() : .callout).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .topLeading).padding(8)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { textHeight = $0 }
            }
            // The ideal height too: without it, a long text would make the page as long as itself.
            .frame(minHeight: min(textHeight, 300), idealHeight: min(textHeight, 300), maxHeight: .infinity)
            .background(.background, in: RoundedRectangle(cornerRadius: 6))
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
            .buttonStyle(.link).font(.caption)
        }
    }
}

struct Picture: View {
    let image: NSImage
    var body: some View {
        Image(nsImage: image).resizable().scaledToFit()
            .frame(maxWidth: 480, maxHeight: 360, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)  // never squeezed by a text beside it
            .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

/// Saves a finished transcript, named after its recording.
struct TranscriptSave: View {
    @Environment(AppModel.self) private var model
    let file: TranscriptFile
    @State private var problem: String?

    var body: some View {
        SaveButton(title: "Save as \(file.type == "md" ? "Markdown" : file.type.uppercased())…", name: file.name,
                   extensions: [file.type]) { path in
            problem = nil
            do { try Data(file.text.utf8).write(to: URL(fileURLWithPath: path), options: .atomic) }
            catch { problem = error.localizedDescription }
        }
        // Advanced mode has it in the JSON.
        if !file.note.isEmpty && !model.advancedMode {
            Text(file.note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        if let problem {
            Label(problem, systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
        }
    }
}

/// A file among the results: a picture, a sound to play, or its name.
struct FileView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.toolID) private var toolID
    let url: URL
    let kind: ResultPart.FileKind
    /// The app's own file, which goes away: it can be saved instead of shown in the Finder.
    var temporary = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if kind == .image, let img = NSImage(contentsOf: url) { Picture(image: img).draggable(url) }
            HStack(spacing: 10) {
                if kind == .audio {
                    let playing = model.player.playing == url
                    Button { playing ? model.player.stop() : model.player.play(url) } label: {
                        Label(playing ? "Stop" : "Play", systemImage: playing ? "stop.fill" : "play.fill").frame(minWidth: 60)
                    }
                } else {
                    Image(systemName: kind == .image ? "photo" : "doc")
                }
                if temporary {
                    SaveButton(extensions: [url.pathExtension]) { path in
                        saveProblem = nil
                        do { try Data(contentsOf: url).write(to: URL(fileURLWithPath: path), options: .atomic) }
                        catch { saveProblem = error.localizedDescription }
                    }
                } else {
                    Text(url.lastPathComponent).font(.callout.monospaced()).textSelection(.enabled)
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                        .buttonStyle(.link).font(.caption)
                    if kind == .image, let toolID { ImageSteps(id: toolID, url: url) }
                }
            }
            if kind == .audio, model.player.failed == url {
                Label("The sound could not be played.", systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
            }
            if let saveProblem {
                Label(saveProblem, systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
            }
        }
    }

    @State private var saveProblem: String?
}
