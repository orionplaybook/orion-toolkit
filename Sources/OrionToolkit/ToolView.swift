import AppKit
import OrionKit
import SwiftUI

struct ToolView: View {
    @Environment(AppModel.self) private var model
    let entry: ToolEntry

    var body: some View {
        // The whole page scrolls under the title bar, as on Home. The boxes keep their width
        // whether or not the scroll bar shows, so opening the details reflows nothing.
        StableScrollView(fills: true) {
            VStack(alignment: .leading, spacing: 18) {
                Subtitle(text: entry.tool.summary)
                if let problem = model.serviceProblems[entry.id] {
                    ServiceProblem(problem: problem) { model.serviceProblems[entry.id] = nil }
                }
                if entry.tool.manifest?.hasUnknownFields == true {
                    Text("This tool has something that this version of the app does not know. Update the app to use it.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if case .ready(let folder, let manifest, true) = entry.tool.presence {
                    if manifest.has("setup"), let needed = entry.loadedStatus?.setupNeeded {
                        SetupNeeded(entry: entry, needed: needed).fixedSize(horizontal: false, vertical: true)
                    }
                    if let problem = model.terminalProblems[entry.id] { WarningLine(text: problem) }
                    if let run = model.longRuns[entry.id], run.kind == .upgrade || run.kind == .pull {
                        LongRunBox(run: run, title: "Updating \(entry.tool.name)") { model.stopLong(entry.id) } close: { model.closeLong(entry.id) }
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    // Only a result stretches to the bottom of the window; the rest keeps its height.
                    LoadStrip(entry: entry).fixedSize(horizontal: false, vertical: true)
                    if model.statusPanelOpen {
                        StatusPanel(entry: entry, folder: folder, manifest: manifest)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    AdvancedSection(entry: entry, manifest: manifest)
                } else {
                    stateCard
                }
            }
            .padding(.bottom, 24).padding(.top, 5)  // the same place as Home's subtitle
            .frame(maxWidth: .infinity, alignment: .leading)  // as wide as the window, like Home
        }
        .task(id: "\(entry.id)-\(model.statusPanelOpen)") {
            if model.statusPanelOpen, model.details[entry.id] == nil { await model.loadDetails(entry.id) }
        }
    }

    /// A tool that is not ready: what is wrong and what to do (spec 0006).
    @ViewBuilder private var stateCard: some View {
        switch entry.tool.presence {
        case .notFound(let looked):
            Card(title: "Not found on this Mac", symbol: "magnifyingglass") {
                if let known = entry.tool.known {
                    GetSection(entry: entry, known: known)
                    Text("Or get it yourself, in Terminal:").padding(.top, 4)
                    CopyableCommand(text: known.cloneCommand(into: model.toolsFolder?.path ?? ".."))
                    Link("Open \(known.repository.absoluteString)", destination: known.repository)
                }
                Text("Or, if it is somewhere else on this Mac, choose its folder.")
                ChooseFolderButton(toolID: entry.id)
                DisclosureGroup("Where the app looked") {
                    VStack(alignment: .leading) {
                        ForEach(looked, id: \.self) { Text($0).font(.caption.monospaced()) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.font(.callout)
            }
        case .savedFolderMissing(let path):
            Card(title: "The folder chosen for it is gone", symbol: "folder.badge.questionmark") {
                Text(path).font(.callout.monospaced()).textSelection(.enabled)
                HStack {
                    ChooseFolderButton(toolID: entry.id)
                    Button("Look next to the app instead") { model.setFolder(nil, for: entry.id) }
                }
            }
        case .noManifest(let folder):
            Card(title: "Found, but needs an update", symbol: "arrow.down.circle") {
                FolderLine(folder: folder)
                Text("This version of the tool does not describe itself to the app yet (no orion-tool.json). Update the tool from its repository; nothing else is needed.")
                if let known = entry.tool.known {
                    Link("Open \(known.repository.absoluteString)", destination: known.repository)
                }
            }
        case .unusable(let folder, let problem):
            Card(title: problem.isNewer ? "Needs a newer version of this app" : "Its description file has problems",
                 symbol: problem.isNewer ? "arrow.down.circle" : "exclamationmark.triangle") {
                FolderLine(folder: folder)
                ForEach(problem.sentences, id: \.self) { Text("• " + $0) }
            }
        case .ready(let folder, let manifest, _):
            SetupCard(entry: entry, folder: folder, manifest: manifest)
        }
    }
}

/// The tool's load and the Mac's, in place of a header; the chevron opens the status panel.
struct LoadStrip: View {
    @Environment(AppModel.self) private var model
    let entry: ToolEntry

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            // One line when it fits (the default window does); a grid only in a narrower window.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 12) { figures }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 16, alignment: .topLeading)],
                          alignment: .leading, spacing: 12) { figures }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                withAnimation(.snappy) { model.statusPanelOpen.toggle() }
            } label: {
                Label("Details", systemImage: "chevron.down")
                    .labelStyle(.iconOnly)
                    .rotationEffect(.degrees(model.statusPanelOpen ? 180 : 0))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.borderless)
            .help(model.statusPanelOpen ? "Hide the details" : "Show the details")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    /// Each figure on one line under its label; the rest goes in tooltips.
    @ViewBuilder private var figures: some View {
        let load = model.loads[entry.id]
        let s = model.system
        switch entry.status {
        case .loaded(let status):
            if let own = load?.own {
                Figure(label: "Memory", value: Fmt.gb(own.footprint)).help("Memory used by \(entry.tool.name)")
                Figure(label: "CPU", value: Fmt.percent(own.cpu)).help("CPU used by \(entry.tool.name)")
            }
            // The local LLM engines together; which ones they are is in the details.
            if let engines = load?.engines, !engines.isEmpty {
                let names = engines.map(\.name).joined(separator: ", ")
                Figure(label: "LLM Mem.", value: Fmt.gb(engines.reduce(0) { $0 + $1.footprint }))
                    .help("Memory used by \(names), models included")
                Figure(label: "LLM CPU",
                       value: Fmt.percent(engines.reduce(Double?(0)) { t, e in t.flatMap { a in e.cpu.map { a + $0 } } }))
                    .help("CPU used by \(names)")
            }
            if load == nil || (load?.own == nil && load?.engines.isEmpty == true) {
                Figure(label: "State",
                       value: status.running ? "Running" : (entry.tool.manifest?.kind == .cli ? "Ready" : "Stopped"))
                    .help(status.message)
            }
        case .failed(let why):
            Figure(label: "State", value: "No answer", tint: .red).help(why)
        case .notAsked, .loading:
            Figure(label: "State", value: "Checking…")
        }
        // The Mac's GPU is on Home; here the tool's own figures need the room (spec 0011).
        Figure(label: "Free Mem.", value: Fmt.gb(s?.memoryAvailable),
               tint: s?.pressure == .normal ? nil : s?.pressure?.color)
            .help(s?.pressure.map { "Memory free on this Mac. " + $0.explanation } ?? "Memory free on this Mac.")
        if case .loaded = entry.status {
            // The tool's own figures, worded by the tool (spec 0011), after the Mac's.
            ForEach(model.models[entry.id]?.figures ?? [], id: \.self) { f in
                Figure(label: f.label, value: f.value).help(f.help ?? "")
            }
        }
    }
}

extension StatusPanel {
    /// "clef-flash 7.1 GB · context 4,096 · idle · used 12:30"
    /// "clef-flash · 7.1 GB · not in memory", or how it is loaded.
    static func describeMain(_ m: ToolModels.Model) -> String {
        switch m.loaded {
        case true?: return describe(m)
        case false?: return m.name + (m.sizeGB.map { String(format: " · %.1f GB when loaded", $0) } ?? "") + " · not in memory"
        case nil: return m.name + (m.sizeGB.map { String(format: " · %.1f GB", $0) } ?? "")
        }
    }

    static func describe(_ m: ToolModels.Model) -> String {
        var parts = [m.name + ((m.memoryGB ?? m.sizeGB).map { String(format: " %.1f GB", $0) } ?? "")]
        if let c = m.contextLength { parts.append("context \(c.formatted())") }
        if let b = m.busy { parts.append(b ? "answering" : "idle") }
        if let t = ToolModels.clock(m.lastUsed) { parts.append("used \(t)") }
        return parts.joined(separator: " · ")
    }
}

/// Everything about the tool, shown only when asked for (spec 0009).
struct StatusPanel: View {
    @Environment(AppModel.self) private var model
    let entry: ToolEntry
    let folder: URL
    let manifest: ToolManifest

    var body: some View {
        let status = entry.loadedStatus
        let details = model.details[entry.id]
        let load = model.loads[entry.id]
        Card(title: "Details", symbol: "info.circle") {
            FolderLine(folder: folder)
            if let repo = URL(string: manifest.repository) {
                HStack(spacing: 6) {
                    Image(systemName: "link").foregroundStyle(.secondary)
                    Link(manifest.repository, destination: repo).font(.callout.monospaced())  // as the path above
                }
            }
            let logs = model.advancedMode && manifest.has("logs")
            // While it is needed, its button is at the top of the page.
            let again = model.advancedMode && manifest.has("setup") && status != nil && status?.setupNeeded == nil
            if logs || again || manifest.has("selftest") {
                HStack(spacing: 10) {
                    if logs { LogButton(entry: entry) }
                    if again {
                        Button("Run setup again…") { model.openInTerminal(entry.id, ["setup"]) }
                            .help("Opens Terminal, to change what \(entry.tool.name) was set up with")
                    }
                    if manifest.has("selftest") { SelfTestButton(entry: entry) }
                }
            }
            if let run = model.longRuns[entry.id], run.kind == .selftest {
                LongRunBox(run: run, title: "Self-test of \(entry.tool.name)") { model.stopLong(entry.id) } close: { model.closeLong(entry.id) }
            }
            if logs { LogOutput(entry: entry) }
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 7) {
                if case .failed(let why) = entry.status { row("State") { Text(why).foregroundStyle(.red) } }
                if let status { row("State") { Text(status.message) } }
                if let url = status?.url ?? details?.config?.url { row("Address") { CopyText(text: url) } }
                if let mcp = details?.config?.mcpURL { row("Address for apps (MCP)") { CopyText(text: mcp) } }
                ForEach(details?.config?.keys ?? [], id: \.name) { key in
                    if model.advancedMode || key.problem != nil {
                        row(key.name) { KeyRow(key: key, id: entry.id) }
                    }
                }
                if let engines = status?.processes?.filter(\.isEngine), !engines.isEmpty {
                    let names = engines.map(\.name).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
                    row("LLM engine") { Text(names.joined(separator: ", ")) }
                }
                if let v = status?.version { row("Version") { Text(status?.runningVersion.map { $0 == v ? v : "\(v), but \($0) is running" } ?? v) } }
                if let line = status?.runsOnLine { row("Runs on") { Text(line) } }
                // From the last check or update; opening the details asks nothing online.
                let updates = model.updates[entry.id]
                if model.advancedMode, let line = HeldVersion.sentence(updates?.check?.held ?? updates?.auto?.held) {
                    row("Not updated automatically") { Text(line) }
                }
                if let service = status?.service {
                    row("Starts at login") {
                        Text(service == "loaded" ? "Yes" : service == "not_loaded" ? "No" : "Unknown")
                    }
                }
                if status?.running == true, let started = load?.own?.started {
                    row("Running for") { Text(Fmt.uptime(since: started)) }
                }
                // A tool whose models live in an LLM engine (Decisions) needs little memory itself.
                let usesEngine = status?.processes?.contains(where: \.isEngine) == true
                if let models = (model.models[entry.id] ?? details?.models)?.models, !models.isEmpty {
                    // The tool's own kind of model: Decisions lists the engine's other LLMs too,
                    // but only its decision models are its business here.
                    let main = models.first { $0.default == true }
                    let own = models.filter { main == nil || $0.kind == main?.kind }
                    let held = own.filter { $0.loaded == true && $0.name != main?.name }
                    row("Models") { Text("\(models.count) known") }
                    if let main {
                        row(usesEngine ? "Its model" : "Default model") { Text(Self.describeMain(main)) }
                    }
                    if !held.isEmpty || main == nil {
                        row(main == nil ? "In memory" : "Also in memory") {
                            if held.isEmpty {
                                Text(models.contains { $0.loaded != nil } ? "None" : "Unknown")
                            } else {
                                VStack(alignment: .leading, spacing: 2) {
                                    ForEach(held, id: \.name) { m in Text(Self.describe(m)) }
                                }
                            }
                        }
                    }
                } else if let loaded = status?.loadedModels, !loaded.isEmpty {
                    row("In memory") { Text(loaded.map(\.name).joined(separator: ", ")) }
                }
                if let mem = manifest.memoryGB {
                    row(usesEngine ? "Server memory" : "Memory it needs") {
                        Text(String(format: "about %.1f GB", mem.typical)
                             + (mem.max.map { String(format: $0 < 10 ? ", up to %.1f GB" : ", up to %.0f GB", $0) } ?? "")
                             + (usesEngine ? ", without its model" : ""))
                    }
                }
            }
            if let files = details?.config?.files, !files.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Files").font(.callout).foregroundStyle(.secondary)
                    ForEach(files, id: \.self) { path in
                        let url = URL(fileURLWithPath: path)
                        HStack(spacing: 8) {
                            Text(path).font(.caption.monospaced()).textSelection(.enabled)
                                .lineLimit(1).truncationMode(.middle)
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                                .buttonStyle(.link).font(.caption)
                            if url.pathExtension == "log" || url.lastPathComponent.contains("log") {
                                Button("Open log") { NSWorkspace.shared.open(url) }.buttonStyle(.link).font(.caption)
                            }
                        }
                    }
                }
            }
            if details == nil {
                HStack { ProgressView().controlSize(.small); Text("Reading the details…").foregroundStyle(.secondary) }
            }
            ForEach(details?.problems ?? [], id: \.self) { Text($0).font(.caption).foregroundStyle(.orange) }
            if model.advancedMode, manifest.has("update") { UpdateSection(entry: entry, manifest: manifest).padding(.top, 4) }
            if manifest.has("tokens") { AccessSection(entry: entry).padding(.top, 4) }
        }
    }

    private func row<V: View>(_ label: String, @ViewBuilder _ value: () -> V) -> some View {
        GridRow(alignment: .firstTextBaseline) {  // a label sits on its value's first line
            Text(label).foregroundStyle(.secondary).gridColumnAlignment(.leading)
            value().textSelection(.enabled)
        }
    }
}

struct CopyText: View {
    let text: String
    @State private var copied = false

    var body: some View {
        HStack(spacing: 8) {
            Text(text).textSelection(.enabled)
            Button(copied ? "Copied" : "Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                copied = true
            }
            .buttonStyle(.link).font(.caption)
        }
    }
}

/// Default and advanced mode arrive with the tool sections; the switch is in the toolbar.
// MARK: - Small pieces

struct Card<Content: View>: View {
    var title: String? = nil
    var symbol = ""
    /// Takes the height its page has left.
    var fills = false
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title { Label(title, systemImage: symbol).font(.headline) }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: fills ? .infinity : nil, alignment: .topLeading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }
}

struct FolderLine: View {
    let folder: URL

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "folder").foregroundStyle(.secondary)
            Text(folder.path).font(.callout.monospaced()).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
                .buttonStyle(.link)
        }
    }
}

/// Copies the text of the box it is on, and says so with a check mark for a moment (spec 0060).
struct CopyIcon: View {
    let text: String
    var pasteboard = NSPasteboard.general
    @State private var copies = 0
    @State private var copied = false

    var body: some View {
        Button {
            Self.copy(text, to: pasteboard)
            copied = true
            copies += 1
        } label: {
            // As wide as the wider of the two, so nothing beside it moves.
            ZStack {
                Image(systemName: "doc.on.doc").opacity(copied ? 0 : 1)
                Image(systemName: "checkmark").foregroundStyle(.green).opacity(copied ? 1 : 0)
            }
        }
        .buttonStyle(.borderless)
        .help(copied ? "Copied" : "Copy this text")
        .accessibilityLabel(copied ? "Copied" : "Copy the output")
        .task(id: copies) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(2.5))
            if !Task.isCancelled { copied = false }
        }
    }

    static func copy(_ text: String, to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
}

struct CopyableCommand: View {
    let text: String
    @State private var copied = false

    var body: some View {
        HStack {
            Text(text).font(.callout.monospaced()).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(copied ? "Copied" : "Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                copied = true
            }
        }
        .padding(8)
        .background(.background, in: RoundedRectangle(cornerRadius: 6))
    }
}

struct ChooseFolderButton: View {
    @Environment(AppModel.self) private var model
    let toolID: String

    var body: some View {
        Button("Choose Folder…") {
            if let path = chooseFolder(prompt: "Use This Folder") { model.setFolder(path, for: toolID) }
        }
    }
}

@MainActor
func chooseFolder(prompt: String, message: String? = nil) -> String? {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.allowsMultipleSelection = false
    panel.prompt = prompt
    if let message { panel.message = message }
    return panel.runModal() == .OK ? panel.url?.path : nil
}

/// What the tool still needs from its user, and the button that settles it in Terminal (spec 0028).
struct SetupNeeded: View {
    @Environment(AppModel.self) private var model
    let entry: ToolEntry
    let needed: String

    var body: some View {
        HStack(spacing: 12) {
            Label(needed, systemImage: "key.fill").font(.headline)
            Spacer()
            Text("Its questions open in Terminal").font(.caption).foregroundStyle(.secondary)
            Button("Set up…") { model.openInTerminal(entry.id, ["setup"]) }
                .buttonStyle(.borderedProminent)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }
}

struct WarningLine: View {
    let text: String
    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
            .font(.callout).textSelection(.enabled)
    }
}

/// A start, stop or restart that failed (spec 0012): one sentence, the tool's last lines of
/// output, and a button to close it.
struct ServiceProblem: View {
    let problem: ServiceResult
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Label(problem.sentence, systemImage: "exclamationmark.triangle.fill")
                    .symbolRenderingMode(.multicolor)
                    .font(.headline)
                Spacer()
                if !problem.lastLines.isEmpty { CopyIcon(text: problem.lastLines.joined(separator: "\n")) }
                Button(action: close) { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .help("Close this message")
                    .accessibilityLabel("Close this message")
            }
            if !problem.lastLines.isEmpty {
                Text(problem.lastLines.joined(separator: "\n"))
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(16)
        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
    }
}

// MARK: Setup (spec 0013)

/// Get: clone the tool's public repository into the tools folder, asked for the first time.
struct GetSection: View {
    @Environment(AppModel.self) private var model
    let entry: ToolEntry
    let known: KnownTool
    @State private var problem: String?
    @State private var needsAppleTools = false
    @State private var askFolder = false

    var body: some View {
        let run = model.longRuns[entry.id]
        Text("Get it from its public repository\(model.toolsFolder.map { " into \($0.path)" } ?? ""):")
        if needsAppleTools {
            Text("This needs Apple's Command Line Tools first, a free download from Apple.").foregroundStyle(.secondary)
            CommandLineToolsButton()
        } else {
            HStack {
                Button("Get \(known.name)") {
                    if model.toolsFolder == nil { askFolder = true } else { model.getTool(entry.id) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(problem != nil || run?.running == true)
                .help(problem ?? "Download it with git into the tools folder")
                if let problem { Text(problem).font(.callout).foregroundStyle(.secondary) }
            }
        }
        if let run, run.kind == .get { LongRunBox(run: run, title: "Downloading \(known.name)") { model.stopLong(entry.id) } close: { model.closeLong(entry.id) } }
        EmptyView()
            .task(id: "\(model.toolsFolder?.path ?? "")-\(run?.running == true)") { await check() }
            .alert("Where should the tools go?", isPresented: $askFolder) {
                Button("Use \(Self.tilde(GetTool.defaultToolsFolder))") {
                    model.setToolsFolder(GetTool.defaultToolsFolder)
                    model.getTool(entry.id)
                }
                Button("Choose Another…") { choose() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Each tool you get goes in its own folder inside this one. You can change it in Settings.")
            }
    }

    private func check() async {
        let folder = model.toolsFolder ?? GetTool.defaultToolsFolder
        let known = known
        repeat {
            (problem, needsAppleTools) = await Task.detached {
                let facts = MachineFacts.read(commands: [], folder: folder)
                return (GetTool.problem(known, toolsFolder: folder, facts: facts), !facts.has("git"))
            }.value
            // Looks again until the button's installer is done.
            if needsAppleTools { try? await Task.sleep(for: .seconds(3)) }
        } while needsAppleTools && !Task.isCancelled
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Use This Folder"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.setToolsFolder(url)
        model.getTool(entry.id)
    }

    static func tilde(_ url: URL) -> String {
        url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }
}

/// A tool that is found but not installed: what it needs, and Install.
struct SetupCard: View {
    @Environment(AppModel.self) private var model
    let entry: ToolEntry
    let folder: URL
    let manifest: ToolManifest
    @State private var needs: [Prerequisite]?

    var body: some View {
        let run = model.longRuns[entry.id]
        if let run, run.kind == .install, run.running {
            // Nothing else to do or read here until it ends.
            Card(title: "Installing \(entry.tool.name)", symbol: "shippingbox") {
                Text("Downloading its models can take a long time. You can use the other tools meanwhile, but quitting this app stops the install.")
                    .foregroundStyle(.secondary)
                LongRunBox(run: run, title: "In progress", fills: true) { model.stopLong(entry.id) }
            }
        } else {
            setup(run)
        }
    }

    private func setup(_ run: LongRun?) -> some View {
        Card(title: "Set up \(entry.tool.name)", symbol: "shippingbox") {
            FolderLine(folder: folder)
            if run == nil, model.unfinishedInstalls.contains(entry.id) {
                WarningLine(text: "Its last install did not finish. Install it again to complete it.")
            }
            if let needs {
                if !needs.isEmpty { Text("What it needs").font(.headline).padding(.top, 2) }
                ForEach(needs) { PrerequisiteRow(item: $0) }
                let problem = InstallTool.problem(folder: folder, manifest: manifest, prerequisites: needs)
                HStack {
                    Button("Install \(entry.tool.name)") { model.installTool(entry.id) }
                        .buttonStyle(.borderedProminent)
                        .disabled(problem != nil || run?.running == true)
                        .help(problem ?? "Run its install script; it can take a few minutes")
                    if let problem { Text(problem).font(.callout).foregroundStyle(.secondary) }
                }
                .padding(.top, 4)
            } else {
                ProgressView().controlSize(.small)
            }
            if let run, run.kind == .install || run.kind == .get {
                LongRunBox(run: run, title: run.kind == .install ? "Installing \(entry.tool.name)" : "Downloading \(entry.tool.name)") {
                    model.stopLong(entry.id)
                } close: {
                    model.closeLong(entry.id)
                }
            }
            if let install = manifest.install {
                DisclosureGroup("Or install it in Terminal") {
                    CopyableCommand(text: "cd \"\(folder.path)\" && ./\(install.script)")
                }.font(.callout)
            }
        }
        .task(id: run?.running == true) {
            let requires = manifest.requires, folder = folder
            // Looks again while something is missing, so the page follows what is installed meanwhile.
            repeat {
                let now = await Task.detached {
                    Prerequisites.check(requires, facts: MachineFacts.read(commands: requires?.commands ?? [], folder: folder))
                }.value
                if now != needs { needs = now }
                if Prerequisites.firstProblem(now) == nil { return }
                try? await Task.sleep(for: .seconds(3))
            } while !Task.isCancelled
        }
    }
}

/// Opens Apple's installer; the page around it notices when it is done (spec 0021).
struct CommandLineToolsButton: View {
    @State private var opened: Bool?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button("Install Apple's Command Line Tools") {
                Task { opened = await Task.detached { CommandLineTools.openInstaller() }.value }
            }
            .buttonStyle(.borderedProminent)
            if opened == true {
                Text("Apple's installer opens in its own window. This page goes on by itself when it is done.")
                    .font(.callout).foregroundStyle(.secondary)
            } else if opened == false {
                Text("Apple's installer did not open. It may be running already; if not, run this in Terminal:").font(.callout)
                CopyableCommand(text: "xcode-select --install")
            }
        }
    }
}

struct PrerequisiteRow: View {
    let item: Prerequisite

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label {
                Text(LocalizedStringKey(item.title))
            } icon: {
                Image(systemName: item.met ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .foregroundStyle(item.met ? .green : .red)
            }
            if let fix = item.fix {
                Text(fix).font(.callout).foregroundStyle(.secondary).padding(.leading, 24)
                if item.id == Prerequisite.commandLineTools { CommandLineToolsButton().padding(.leading, 24) }
                if let command = item.command { CopyableCommand(text: command).padding(.leading, 24) }
                if let link = item.link { Link(link.absoluteString, destination: link).font(.callout).padding(.leading, 24) }
            }
        }
    }
}

/// Self-test in the details panel: the button and the last result; its output is shown below.
struct SelfTestButton: View {
    @Environment(AppModel.self) private var model
    let entry: ToolEntry

    var body: some View {
        let run = model.longRuns[entry.id]
        HStack(spacing: 10) {
            Button("Run self-test") { model.selfTest(entry.id) }
                .disabled(run?.running == true || model.serviceRunning[entry.id] != nil)
                .help("Run \(entry.tool.name)'s own checks; they can take a few minutes")
            if let last = model.selfTests[entry.id], run?.running != true {
                Label(last.passed ? "Passed" : "Failed", systemImage: last.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .foregroundStyle(last.passed ? .green : .red)
                Text(last.date, format: .relative(presentation: .named)).foregroundStyle(.secondary)
            }
        }
    }
}

/// A long command's state and its output, following the end, with Stop while it runs.
struct LongRunBox: View {
    let run: LongRun
    let title: String
    /// The output takes the height its page has left, and never less than its usual height.
    var fills = false
    let stop: () -> Void
    /// Takes the box off the page; offered only once the command has ended.
    var close: (() -> Void)?

    @ViewBuilder private var copy: some View {
        if !run.lines.isEmpty { CopyIcon(text: run.lines.joined(separator: "\n")) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if run.running {
                    ProgressView().controlSize(.small)
                    // An update that is stopped puts everything back first, which can take minutes.
                    Text(!run.stopping ? title + "…" : run.kind == .update ? "Going back to the previous versions…" : "Stopping…")
                    Spacer()
                    Text(run.started, style: .timer).monospacedDigit().foregroundStyle(.secondary).help("Time so far")
                    copy
                    Button("Stop", action: stop).disabled(run.stopping)
                } else if run.stopped {
                    Label("Stopped.", systemImage: "stop.circle").foregroundStyle(.secondary)
                } else if let failure = run.failure {
                    Label(failure, systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
                } else {
                    Label("Done.", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                }
                if !run.running { Spacer(); copy }
                if !run.running, let close {
                    Button(action: close) { Image(systemName: "xmark") }
                        .buttonStyle(.borderless)
                        .help("Close")
                        .accessibilityLabel("Close the output")
                }
            }
            .font(.callout.weight(.medium))
            if run.running, let done = run.download {
                ProgressView(value: done) { EmptyView() } currentValueLabel: {
                    Text((run.lines.last ?? "").trimmingCharacters(in: .whitespaces)).monospacedDigit()
                }
            }
            if !run.lines.isEmpty { OutputLines(lines: run.lines, fills: fills) }
        }
    }
}

/// A command's output, following its end.
struct OutputLines: View {
    let lines: [String]
    var fills = false

    var body: some View {
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView([.vertical, .horizontal]) {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
                            Text(line.isEmpty ? " " : line).fixedSize().id(i)  // one line each, never wrapped
                        }
                    }
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(8)
                    // Top left when shorter or narrower than the box, not centred.
                    .frame(minWidth: geo.size.width, minHeight: geo.size.height, alignment: .topLeading)
                }
                .background(.background.tertiary, in: RoundedRectangle(cornerRadius: 8))
                // The last line itself: the number of lines stays the same once the oldest are dropped.
                .onChange(of: lines, initial: true) { proxy.scrollTo(lines.count - 1, anchor: .bottomLeading) }
            }
        }
        .frame(minHeight: 180, maxHeight: fills ? .infinity : 180)
    }
}

// MARK: The app's own access (spec 0014)

/// Whether the app has its own token on this server, the button that changes it, and the apps
/// that have access.
struct AccessSection: View {
    @Environment(AppModel.self) private var model
    let entry: ToolEntry
    @State private var confirm: AppModel.AccessAction?

    var body: some View {
        let info = model.access[entry.id]
        let name = entry.tool.name
        VStack(alignment: .leading, spacing: 6) {
            Text("Access").font(.headline)
            HStack(spacing: 10) {
                AccessLine(info: info, tool: name)
                Spacer()
                if info?.busy == true { ProgressView().controlSize(.small) }
                switch info?.state {
                case .none?:
                    Button("Give the app access") { Task { await model.changeAccess(.give, entry.id) } }
                        .help("Make a token named \(AppAccess.consumer) on \(name) and keep it in your Keychain")
                case .granted?:
                    Button("Remove the app's access") { confirm = .remove }
                case .lostHere?, .revokedThere?:
                    Button("Set up again") { confirm = .setUpAgain }
                case nil:
                    EmptyView()
                }
            }
            .disabled(info?.busy == true)
            if let message = info?.message {
                Label(message, systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor).font(.callout)
            }
            if let consumers = info?.consumers {
                Text("Apps with access: " + (consumers.isEmpty ? "none" : consumers.map {
                    ($0.name == AppAccess.consumer ? "This app" : $0.name) + ($0.createdDate.map { " (\($0.formatted(date: .abbreviated, time: .omitted)))" } ?? "")
                }.joined(separator: ", ")))
                .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
        .task(id: entry.id) { await model.loadAccess(entry.id) }
        .confirmationDialog(confirm == .remove ? "Remove the app's access to \(name)?" : "Set up the app's access to \(name) again?",
                            isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } })) {
            Button(confirm == .remove ? "Remove Access" : "Set Up Again", role: confirm == .remove ? .destructive : nil) {
                if let action = confirm { Task { await model.changeAccess(action, entry.id) } }
            }
        } message: {
            Text(confirm == .remove
                 ? "The app's token on \(name) is revoked and removed from your Keychain. Other apps keep their access."
                 : "The app's old token on \(name) is revoked and a new one is kept in your Keychain. Other apps keep their access.")
        }
    }
}

/// One line saying where the app's access stands.
struct AccessLine: View {
    let info: AccessInfo?
    let tool: String

    var body: some View {
        if let problem = info?.listProblem ?? info?.keychainProblem {
            Text("Access could not be read: \(problem)").foregroundStyle(.secondary)
        } else {
            switch info?.state {
            case .granted(let since)?:
                Label("This app has access" + (since.map { " since \($0.formatted(date: .abbreviated, time: .omitted))" } ?? ""),
                      systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case .none?:
                Label(NoAccess.details, systemImage: "key").foregroundStyle(.secondary)
            case .lostHere?:
                Label("This app's access was lost: its token is not in this Mac's Keychain", systemImage: "exclamationmark.circle")
                    .foregroundStyle(.orange)
            case .revokedThere?:
                Label("This app's access was lost: \(tool) no longer lists it", systemImage: "exclamationmark.circle")
                    .foregroundStyle(.orange)
            case nil:
                ProgressView().controlSize(.small)
            }
        }
    }
}
