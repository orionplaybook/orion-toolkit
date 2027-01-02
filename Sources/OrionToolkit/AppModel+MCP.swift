import Foundation
import OrionKit

/// A server's MCP tools, as last read (spec 0015).
struct MCPToolsState: Equatable {
    var tools: [MCPTool]?
    var loading = false
    var problem: String?
    /// The access was refused: the token must be set up again.
    var refused = false
}

/// The last run of one tool on a server, kept until that tool runs again.
struct MCPRun: Equatable {
    var tool: String
    var running = true
    var note: String?
    var parts: [ResultPart] = []
    var problem: String?
    var stopped = false
    /// The run started a job on the server that may go on after Stop.
    var leftJob = false
    var started = Date()
    /// What each question asked, by its key, for a run with several (spec 0018).
    var asked: [String: String] = [:]
}

/// The files a tool offers for a field, or why there is no list.
struct ToolFilesState: Equatable {
    var files: [ToolFiles.File] = []
    var problem: String?
}

extension AppModel {
    /// The client for a running server with MCP and the app's token, or why there is none.
    func mcpClient(_ id: String) async -> Result<(MCPClient, String), MCPProblem> {
        guard let e = entry(id), case .ready(let folder, let manifest, true) = e.tool.presence, manifest.mcp != nil
        else { return .failure(.noMCP) }
        guard e.loadedStatus?.running == true else { return .failure(.stopped) }
        let store = tokenStore
        let runner = CtlRunner(folder: folder, manifest: manifest)
        let found = await Task.detached { () -> Result<(URL, String), MCPProblem> in
            let token: String?
            do { token = try store.read(id) } catch { return .failure(.keychain) }
            guard let token else { return .failure(.noToken) }
            do {
                let config: ToolConfig = try await runner.runJSON(["config"])
                guard let s = config.mcpURL, let url = URL(string: s) else { return .failure(.noAddress) }
                return .success((url, token))
            } catch {
                return .failure(.config((error as? CtlError)?.sentence ?? error.localizedDescription))
            }
        }.value
        return found.map { (MCPClient(url: $0.0, token: $0.1), e.tool.name) }
    }

    func loadMCPTools(_ id: String) async {
        guard mcpTools[id]?.loading != true else { return }
        mcpTools[id, default: MCPToolsState()].loading = true
        var state = mcpTools[id] ?? MCPToolsState()
        switch await mcpClient(id) {
        case .failure(let p):
            state.tools = nil; state.problem = p.sentence(entry(id)?.tool.name ?? id); state.refused = false
        case .success(let (client, name)):
            do {
                state.tools = try await client.listTools()
                state.problem = nil; state.refused = false
            } catch is CancellationError {
                // The page was left before the answer: nothing went wrong, and the next visit asks again.
            } catch let e as MCPError {
                state.tools = nil; state.problem = e.sentence(tool: name); state.refused = e == .unauthorized
            } catch {
                state.tools = nil; state.problem = error.localizedDescription
            }
        }
        state.loading = false
        mcpTools[id] = state
    }

    /// Runs one MCP tool on a server; one run at a time per server.
    func runMCP(_ tool: MCPTool, arguments: JSONValue, chosenPaths: [String], fields: [FormField] = [], on id: String) {
        guard runningTool(id) == nil else { return }
        let key = Self.runKey(id, tool: tool.name)
        let tools = mcpTools[id]?.tools ?? []
        mcpRuns[key] = MCPRun(tool: tool.name)
        for q in arguments["questions"]?.members ?? [] { mcpRuns[key]?.asked[q.key] = q.value["instructions"]?.string }
        mcpTasks[id] = Task { [weak self] in
            guard let self else { return }
            // Read here and not when the form is checked: reading may take a moment, or a question from macOS.
            let read = await Task.detached { ToolFiles.withTexts(fields, arguments) }.value
            guard case .success(let arguments) = read else {
                if case .failure(let p) = read { self.finishRun(id, key, problem: p.sentence) }
                return
            }
            guard !Task.isCancelled else { return self.finishRun(id, key, stopped: true) }
            switch await self.mcpClient(id) {
            case .failure(let p):
                self.finishRun(id, key, problem: p.sentence(self.entry(id)?.tool.name ?? id))
            case .success(let (client, name)):
                do {
                    let result = try await MCPJobs.run(tool, arguments: arguments, tools: tools, client: client,
                                                       transport: URLSessionTransport(), chosenPaths: chosenPaths) { note in
                        Task { @MainActor [weak self] in
                            self?.mcpRuns[key]?.note = note
                            // Every note but an upload's is a job's: Stop would leave that job running.
                            if !note.hasPrefix("Sending ") { self?.mcpRuns[key]?.leftJob = true }
                        }
                    }
                    let parts = await Task.detached { ResultSorter.parts(result) }.value
                    self.finishRun(id, key, parts: parts)
                } catch is CancellationError {
                    self.finishRun(id, key, stopped: true)
                } catch let e as MCPError {
                    if e == .unauthorized { self.mcpTools[id]?.refused = true }
                    self.finishRun(id, key, problem: e.sentence(tool: name))
                } catch {
                    self.finishRun(id, key, problem: error.localizedDescription)
                }
            }
        }
    }

    /// Asks a tool for the files whose text can fill a field (spec 0075).
    func loadFiles(_ source: ToolManifest.FileSource, on id: String) async {
        guard let t = ready(id) else { return }
        let answer: Result<ToolFiles, Error> = await Self.run(CtlRunner(folder: t.folder, manifest: t.manifest), source.arguments)
        guard !Task.isCancelled else { return }  // the form was left: the next one asks again
        switch answer {
        case .success(let f): toolFiles[Self.filesKey(id, source)] = ToolFilesState(files: f.files)
        case .failure(let e): toolFiles[Self.filesKey(id, source)] = ToolFilesState(problem: (e as? CtlError)?.sentence ?? e.localizedDescription)
        }
    }

    static func filesKey(_ id: String, _ source: ToolManifest.FileSource) -> String { "\(id)/\(source.list.joined(separator: " "))" }

    /// Results belong to a tool or command of a server, as the switch lists them.
    static func runKey(_ id: String, tool: String) -> String { "\(id)/tool:\(tool)" }
    static func runKey(_ id: String, command: String) -> String { "\(id)/command:\(command)" }

    /// The tool, or the command, running on a server now: one of each at a time.
    func runningTool(_ id: String) -> MCPRun? {
        mcpRuns.first { $0.key.hasPrefix(id + "/") && $0.value.running }?.value
    }
    func runningCommand(_ id: String) -> CommandRun? {
        commandRuns.first { $0.key.hasPrefix(id + "/") && $0.value.run.running }?.value
    }

    func stopMCP(_ id: String) { mcpTasks[id]?.cancel() }

    private func finishRun(_ id: String, _ key: String, parts: [ResultPart] = [], problem: String? = nil, stopped: Bool = false) {
        mcpRuns[key]?.running = false
        mcpRuns[key]?.parts = parts
        mcpRuns[key]?.problem = problem
        mcpRuns[key]?.stopped = stopped
        mcpRuns[key]?.note = nil
        mcpTasks[id] = nil
    }
}

/// What a screen says while the app was never given access: the same words for every tool, on every screen (spec 0060).
/// Losing access, or being refused, is a problem and has words of its own.
enum NoAccess {
    static let headline = "Running. Give this app access to try its tools here."
    static let details = "This app has no access yet. It's needed only to try the tools here."
    static func tab(_ tool: String) -> String {
        "\(tool) is running. This app needs access only to try its tools here; other apps are not affected."
    }
}

enum MCPProblem: Error, Equatable {
    case noMCP, stopped, noToken, keychain, noAddress
    case config(String)

    func sentence(_ tool: String) -> String {
        switch self {
        case .noMCP: return "\(tool) has no MCP tools."
        case .stopped: return "Start \(tool) to use its tools."
        case .noToken: return "This app has no access to \(tool) yet."
        case .keychain: return "The Keychain did not give the app its token for \(tool)."
        case .noAddress: return "\(tool) did not say where its MCP tools are."
        case .config(let why): return "\(tool)'s settings could not be read: \(why)"
        }
    }
}

/// One command run on a tool (spec 0015, Part 2).
struct CommandRun: Equatable {
    let actionID: String
    let title: String
    var run: LongRun
    /// The file a `save` param named, shown when the command ends well.
    var saved: URL?
    /// `saved` is the app's own temporary file, kept until the next run or until the app quits.
    var temporary = false
}

extension AppModel {
    /// Runs a manifest action through the tool's `ctl`, keeping its output.
    func runCommand(_ action: ToolManifest.Action, values: [String: FieldValue], on id: String) {
        guard runningCommand(id) == nil, let e = entry(id),
              case .ready(let folder, let manifest, true) = e.tool.presence,
              let ctl = ManifestReader.inside(folder, manifest.ctl),
              let results = Self.resultsFolder(create: true) else { return }
        let (values, temporary) = ActionForms.withTemporaryFile(action, values, in: results)
        guard case .success(let args) = ActionForms.arguments(action, values) else { return }
        let saved = ActionForms.savedFile(action, values)
        let key = Self.runKey(id, command: action.id)
        if let old = commandRuns[key], old.temporary, let file = old.saved {
            player.stop(file)
            try? FileManager.default.removeItem(at: file)
        }
        let env = CtlRunner(folder: folder, manifest: manifest).environment()
        let command = LongCommand(executable: ctl, arguments: args, folder: folder, environment: env,
                                  grace: 60)  // the benchmark loads back the models it found before it ends
        commandRuns[key] = CommandRun(actionID: action.id, title: action.title,
                                     run: LongRun(kind: .command, lines: [], running: true, failure: nil), saved: nil)
        commandProcesses[id] = command
        let events = command.start(limit: nil)
        let name = e.tool.name
        Task {
            for await event in events {
                switch event {
                case .line(let line):
                    commandRuns[key]?.run.append(line)
                case .finished(let result):
                    commandProcesses[id] = nil
                    commandRuns[key]?.run.running = false
                    if result.stopped { commandRuns[key]?.run.stopped = true }
                    else if let why = result.couldNotStart { commandRuns[key]?.run.failure = "It could not start: \(why)" }
                    else if !result.succeeded { commandRuns[key]?.run.failure = "\(name) reported a problem: see its output." }
                    else if let saved, FileManager.default.fileExists(atPath: saved.path) {
                        commandRuns[key]?.saved = saved
                        if temporary != nil {
                            commandRuns[key]?.temporary = true
                            commandRuns[key]?.run.lines = []  // only where the temporary file was written
                            if ResultSorter.kind(of: saved.path) == .audio { player.play(saved) }
                        }
                    }
                    if action.helps != nil {  // its card goes once the tool no longer asks for it
                        if result.succeeded, entry(id)?.loadedStatus?.running == true { needsRestart.insert(id) }
                        await refresh()
                    }
                }
            }
        }
    }

    /// Where results nobody asked to save are kept while the app runs.
    nonisolated static func resultsFolder(create: Bool) -> URL? {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("orion-toolkit-results-\(ProcessInfo.processInfo.processIdentifier)")
        if create {
            do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } catch { return nil }
        }
        return folder
    }

    func stopCommand(_ id: String) { commandProcesses[id]?.stop() }
}
