import AppKit
import OrionKit
import Foundation
import Observation

/// What the app knows about one tool: where it is, and its last status.
struct ToolEntry: Identifiable, Equatable {
    var tool: DiscoveredTool
    var status: StatusState = .notAsked

    var id: String { tool.id }

    var loadedStatus: ToolStatus? {
        if case .loaded(let s) = status { return s }
        return nil
    }
}

enum StatusState: Equatable {
    case notAsked
    case loading
    case loaded(ToolStatus)
    case failed(String)
}

enum SidebarItem: Hashable {
    case home
    case tool(String)
    case lmStudio
}

/// A tool's own load and each engine's, added up from its processes (spec 0008).
struct ToolLoad: Equatable {
    struct Part: Equatable {
        let name: String
        let footprint: UInt64
        let cpu: Double?
        let started: Date?
    }
    var own: Part?
    var engines: [Part] = []
}

/// What the status panel shows beyond `status`: read when the panel opens.
struct ToolDetails: Equatable {
    var config: ToolConfig?
    var models: ToolModels?
    var problems: [String] = []
}

@MainActor
@Observable
final class AppModel {
    var entries: [ToolEntry] = []
    var selection: SidebarItem? = .home
    /// The groups that are closed, each place on its own (spec 0041), kept between launches.
    private(set) var collapsed: Set<String> = [] {
        didSet { defaults.set(collapsed.sorted(), forKey: Self.collapsedKey) }
    }
    /// Counts up when ⌘F asks for the search, and when a search ends.
    var searchAsked = 0
    var searchEnded = 0
    /// Of `searchAsked`, what a search field has taken: a sidebar shown later does not take it again.
    @ObservationIgnored var searchAnswered = 0
    var refreshing = false
    var lastRefresh: Date?

    var system: SystemSnapshot?
    var loads: [String: ToolLoad] = [:]
    var details: [String: ToolDetails] = [:]
    /// Each tool's last `models list` answer (spec 0011), asked every 5 minutes, on ⌘R and when
    /// the details open. A failed request keeps the last answer.
    var models: [String: ToolModels] = [:]
    @ObservationIgnored private var modelsRunning: Set<String> = []
    @ObservationIgnored private var modelsTimer: Task<Void, Never>?
    static let modelsEvery: Double = 300
    /// The local LLM engines that tools report, each counted once even when two tools list it.
    var llmEngines: [String] {
        var names: [String] = []
        for load in loads.values.sorted(by: { $0.engines.count > $1.engines.count }) {
            for e in load.engines where !names.contains(e.name) { names.append(e.name) }
        }
        return names.sorted()
    }

    /// Their memory together, models included; nil when no tool reports an engine.
    var llmMemory: UInt64? {
        var byName: [String: UInt64] = [:]
        for load in loads.values { for e in load.engines { byName[e.name] = max(byName[e.name] ?? 0, e.footprint) } }
        return byName.isEmpty ? nil : byName.values.reduce(0, +)
    }

    /// Advanced mode (spec 0015): each server's MCP tools, and the last run of each tool (by `runKey`).
    var galleries: [String: GalleryState] = [:]
    var mcpTools: [String: MCPToolsState] = [:]
    var mcpRuns: [String: MCPRun] = [:]
    /// The chosen tool on each server, and what was typed in each tool's form ("server/tool"),
    /// kept while the app runs so leaving a page loses nothing.
    var mcpSelected: [String: String] = [:]
    var mcpValues: [String: [String: FieldValue]] = [:]
    /// The last run of each command (by `runKey`), and each tool's process while one runs.
    var commandRuns: [String: CommandRun] = [:]
    /// Plays the sounds among the results.
    let player = SoundPlayer()
    @ObservationIgnored var commandProcesses: [String: LongCommand] = [:]
    @ObservationIgnored var mcpTasks: [String: Task<Void, Never>] = [:]

    /// The app's own access to each tool with `tokens` (spec 0014).
    var access: [String: AccessInfo] = [:]
    @ObservationIgnored let tokenStore: TokenStore = AppIdentity.tokenStore()

    /// Get, install or self-test, by tool id (spec 0013): the one running now, or the last one,
    /// with its output, until the next starts.
    var longRuns: [String: LongRun] = [:]
    @ObservationIgnored var longCommands: [String: LongCommand] = [:]
    /// The Models tab (spec 0020): each tool's search, what its last change was, and the tools that
    /// use a change only after a restart.
    var modelSearches: [String: ModelSearch] = [:]
    var modelChanges: [String: String] = [:]
    var needsRestart: Set<String> = []
    /// The folders each tool looks in (spec 0050), why the last change failed, and the tools being asked.
    var folders: [String: ToolFolders] = [:]
    var folderProblems: [String: String] = [:]
    var foldersBusy: Set<String> = []
    /// The files whose text can fill a field (spec 0075), by tool and command.
    var toolFiles: [String: ToolFilesState] = [:]
    /// The Accounts and Clients tabs (specs 0057 and 0058).
    var accounts: [String: AccountsState] = [:]
    var clients: [String: ClientsState] = [:]
    var activity: [String: ActivityState] = [:]
    /// The Sites and Settings tabs (specs 0077 and 0078).
    var sites: [String: SitesState] = [:]
    var toolSettings: [String: ToolSettingsState] = [:]
    @ObservationIgnored var listsInUse: Set<String> = []
    /// Notifications of what clients schedule and publish (spec 0066). `newsAllowed`: what macOS says; nil: not asked yet.
    var tellsNews: Bool { didSet { if tellsNews != oldValue { tellsNewsChanged() } } }
    var newsAllowed: Bool?
    @ObservationIgnored var notifier: Notifying? = Notifier.forThisCopy()
    @ObservationIgnored var newsTimer: Task<Void, Never>?
    @ObservationIgnored var newsRead: Set<String> = []
    @ObservationIgnored var readingNews = false
    /// The server being updated from the menu (spec 0045).
    var upgrading: String?
    /// New versions on GitHub (spec 0047).
    var look = LookState()
    var lookEvery: LookEvery {
        didSet { defaults.set(lookEvery.rawValue, forKey: "lookEvery"); lookIfDue() }
    }
    @ObservationIgnored var lookDefaults: UserDefaults { defaults }
    @ObservationIgnored private var lookTimer: Task<Void, Never>?
    @ObservationIgnored private var lookAsked: Date?
    /// Updates and logs (spec 0024).
    var updates: [String: UpdateInfo] = [:]
    var logs: [String: LongRun] = [:]
    @ObservationIgnored var logCommands: [String: LongCommand] = [:]
    /// LM Studio, read with the tools' statuses (spec 0023); nil until the first answer.
    var lmStudio: LMStudio?
    /// The last self-test of each tool, kept between launches.
    private(set) var selfTests: [String: SelfTestResult] = [:]
    /// Where Get puts the tools; nil until the user has chosen it.
    private(set) var toolsFolder: URL?

    /// Start, stop or restart running now, by tool id (spec 0012): one at a time per tool.
    var serviceRunning: [String: ServiceAction] = [:]
    /// Tools with a command opened in Terminal since the app was last in front (spec 0028).
    var inTerminal: Set<String> = []
    var terminalProblems: [String: String] = [:]
    /// Tools whose install was started here and has not succeeded, kept between launches: a failed,
    /// stopped or interrupted install is not an installed tool, whatever files it left.
    private(set) var unfinishedInstalls: Set<String> = [] {
        didSet { defaults.set(unfinishedInstalls.sorted(), forKey: Self.unfinishedKey) }
    }
    /// The last command that failed, by tool id, shown under the subtitle until closed, until a
    /// command succeeds, or until a status shows what it was meant to do.
    var serviceProblems: [String: ServiceResult] = [:]
    /// Process ids of the running commands, so quitting the app stops them with SIGTERM.
    @ObservationIgnored private var servicePIDs: [String: Int32] = [:]
    @ObservationIgnored private var quitObserver: NSObjectProtocol?
    @ObservationIgnored private var activeObserver: NSObjectProtocol?
    @ObservationIgnored private var occlusionObserver: NSObjectProtocol?
    /// A window can be seen; true until macOS says otherwise.
    @ObservationIgnored private var seen = true
    /// When a timer or a person last asked for the statuses and for the models.
    @ObservationIgnored private var statusAsked: Date?
    @ObservationIgnored private var modelsAsked: Date?

    /// The status panel on tool pages: closed at launch, then as the user leaves it.
    var statusPanelOpen = false

    var advancedMode: Bool { didSet { defaults.set(advancedMode, forKey: "advancedMode") } }
    var appearance: Appearance {
        didSet { defaults.set(appearance.rawValue, forKey: "appearance"); appearance.apply() }
    }
    var systemRate: Rate {
        didSet { defaults.setRate(systemRate, for: "systemRate"); restartSystemTimer() }
    }
    var statusRate: Rate {
        didSet { defaults.setRate(statusRate, for: "statusRate"); restartStatusTimer() }
    }

    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private let systemSampler = SystemSampler()
    @ObservationIgnored private let processSampler = ProcessSampler()
    @ObservationIgnored private var systemTimer: Task<Void, Never>?
    @ObservationIgnored private var statusTimer: Task<Void, Never>?
    private static let folderKeyPrefix = "toolFolder."
    private var refreshAgain = false
    @ObservationIgnored private var started = false
    @ObservationIgnored private var lastSample: Date?
    /// When each tool's status was read: a listed process that started later is not the one listed.
    @ObservationIgnored private var statusTimes: [String: Date] = [:]

    /// Folders the user chose in Settings, by tool id. Stored, so views update when it changes.
    private(set) var savedFolders: [String: String] = [:]

    init() {
        let d = UserDefaults.standard
        advancedMode = d.bool(forKey: "advancedMode")
        appearance = Appearance(rawValue: d.string(forKey: "appearance") ?? "") ?? .system
        systemRate = d.rate("systemRate", default: 5)
        statusRate = d.rate("statusRate", default: 60)
        lookEvery = LookEvery(rawValue: d.string(forKey: "lookEvery") ?? "") ?? .week
        tellsNews = d.object(forKey: "tellsNews") == nil || d.bool(forKey: "tellsNews")
        toolsFolder = d.string(forKey: Self.toolsFolderKey).map { URL(fileURLWithPath: $0) }
        if let data = d.data(forKey: Self.selfTestsKey),
           let saved = try? JSONDecoder().decode([String: SelfTestResult].self, from: data) { selfTests = saved }
        collapsed = Set(d.stringArray(forKey: Self.collapsedKey) ?? [])
        unfinishedInstalls = Set(d.stringArray(forKey: Self.unfinishedKey) ?? [])
        for (key, value) in d.dictionaryRepresentation() where key.hasPrefix(Self.folderKeyPrefix) {
            if let path = value as? String { savedFolders[String(key.dropFirst(Self.folderKeyPrefix.count))] = path }
        }
        notifier?.opened = { [weak self] in self?.openActivity($0) }
    }

    func setCollapsed(_ key: String, _ closed: Bool) {
        if closed { collapsed.insert(key) } else { collapsed.remove(key) }
    }

    /// Called once the app has launched.
    /// Runs once, whatever the number of windows.
    func start() {
        guard !started else { return }
        started = true
        appearance.apply()
        sampleNow()
        refreshSoon()
        restartSystemTimer()
        restartStatusTimer()
        quitObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.stopServiceCommands() }
            if let results = Self.resultsFolder(create: false) { try? FileManager.default.removeItem(at: results) }
        }
        activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: nil
        ) { [weak self] _ in MainActor.assumeIsolated { self?.cameBack() } }
        occlusionObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeOcclusionStateNotification, object: nil, queue: nil
        ) { [weak self] _ in MainActor.assumeIsolated { self?.checkSeen() } }
        modelsAsked = Date()  // the first refresh asks for what is missing
        restartModelsTimer()
        lookAsked = Date()  // the first look comes after the first refresh, once the tools are found
        restartLookTimer()
        restartNewsTimer()
    }

    /// Which of start, stop and restart can be clicked on a tool's page.
    func serviceAvailability(_ id: String) -> ServiceAvailability {
        guard let e = entry(id), case .ready(_, let manifest, true) = e.tool.presence,
              manifest.has("service") else { return .none }
        return ServiceAvailability(status: e.loadedStatus, busy: isBusy(id))
    }

    /// Runs the tool's own `ctl start|stop|restart`, then reads every status again. The command
    /// is owned by no view, so leaving the page does not stop it.
    func runService(_ action: ServiceAction, _ id: String) {
        guard serviceAvailability(id).allows(action), let e = entry(id),
              case .ready(let folder, let manifest, true) = e.tool.presence else { return }
        serviceRunning[id] = action
        let name = e.tool.name
        Task {
            let result = await ServiceCommand.run(action, tool: name, folder: folder, ctl: manifest.ctl) {
                pid in Task { @MainActor in self.servicePIDs[id] = pid }
            }
            servicePIDs[id] = nil
            serviceRunning[id] = nil
            serviceProblems[id] = result.ok ? nil : result
            if result.ok { needsRestart.remove(id) }
            await refresh()
        }
    }

    /// SIGTERM to every command still running, as the app quits.
    private func stopServiceCommands() {
        for pid in servicePIDs.values { kill(pid, SIGTERM) }
        for command in longCommands.values { command.stop() }
        for command in commandProcesses.values { command.stop() }
        for command in logCommands.values { command.stop() }
    }

    /// What quitting now would stop halfway, for the question before it.
    var stoppedByQuitting: [String] {
        entries.compactMap { e in
            guard let run = longRuns[e.id], run.running else { return nil }
            switch run.kind {
            case .install: return "\(e.tool.name) is being installed."
            case .get: return "\(e.tool.name) is being downloaded."
            case .models: return "A model of \(e.tool.name) is being changed."
            case .update, .upgrade, .pull: return "\(e.tool.name) is being updated."
            case .signIn: return "A window to sign in for \(e.tool.name) is open."
            case .selftest, .command, .log: return nil
            }
        }
    }

    /// A refresh no view or timer owns, so closing a window or changing a rate cannot cancel it
    /// halfway and mark the tools as failed.
    func refreshSoon() {
        statusAsked = Date()
        Task { await refresh() }
    }

    /// ⌘R and the Refresh button: the status and the models too.
    func refreshAllSoon() {
        refreshSoon()
        refreshModelsSoon()
        Task { await compareAgain() }
    }

    /// Asks every ready tool with the `models` feature for its models, one request per tool at a
    /// time, in Tasks no view owns.
    func refreshModelsSoon(onlyMissing: Bool = false, only: String? = nil) {
        if !onlyMissing, only == nil { modelsAsked = Date() }
        for e in entries where only == nil || e.id == only {
            guard case .ready(let folder, let manifest, true) = e.tool.presence, manifest.has("models"),
                  !modelsRunning.contains(e.id), !(onlyMissing && models[e.id] != nil) else { continue }
            modelsRunning.insert(e.id)
            let id = e.id, runner = CtlRunner(folder: folder, manifest: manifest)
            Task {
                let answer: Result<ToolModels, Error> = await Self.run(runner, ["models", "list"])
                if case .success(let m) = answer { self.models[id] = m }
                self.modelsRunning.remove(id)
            }
        }
    }

    func setFolder(_ path: String?, for id: String) {
        savedFolders[id] = path
        details[id] = nil
        if let path { defaults.set(path, forKey: Self.folderKeyPrefix + id) }
        else { defaults.removeObject(forKey: Self.folderKeyPrefix + id) }
        refreshSoon()
    }

    static let toolsFolderKey = "toolsFolder"
    static let selfTestsKey = "selfTests"
    static let unfinishedKey = "unfinishedInstalls"

    func setToolsFolder(_ url: URL?) {
        toolsFolder = url
        if let url { defaults.set(url.path, forKey: Self.toolsFolderKey) }
        else { defaults.removeObject(forKey: Self.toolsFolderKey) }
        refreshSoon()
    }

    // MARK: The app's own access (spec 0014)

    /// Installed tools with the `tokens` feature, in sidebar order.
    var tokenTools: [ToolEntry] {
        entries.filter { if case .ready(_, let m, true) = $0.tool.presence { return m.has("tokens") }; return false }
    }

    private func tokenRunner(_ id: String) -> (String, CtlRunner)? {
        guard let e = entry(id), case .ready(let folder, let manifest, true) = e.tool.presence,
              manifest.has("tokens") else { return nil }
        return (e.tool.name, CtlRunner(folder: folder, manifest: manifest))
    }

    /// Reads the tool's consumers and whether a token is kept here.
    func loadAccess(_ id: String) async {
        guard let (_, runner) = tokenRunner(id) else { return }
        let store = tokenStore
        let (list, has) = await Task.detached { () -> (Result<ToolTokens, Error>, Result<Bool, Error>) in
            async let list: Result<ToolTokens, Error> = { do { return .success(try await runner.runJSON(["tokens", "list"])) } catch { return .failure(error) } }()
            let has: Result<Bool, Error> = Result { try store.has(id) }
            return (await list, has)
        }.value
        var info = access[id] ?? AccessInfo()
        switch list {
        case .success(let t): info.consumers = t.tokens.sorted { $0.name < $1.name }; info.listProblem = nil
        case .failure(let e): info.consumers = nil; info.listProblem = (e as? CtlError)?.sentence ?? e.localizedDescription
        }
        switch has {
        case .success(let h): info.hasToken = h; info.keychainProblem = nil
        case .failure(let e): info.hasToken = nil; info.keychainProblem = (e as? KeychainError)?.sentence ?? e.localizedDescription
        }
        access[id] = info
    }

    /// For the dots in the menu and on Home (spec 0051). A change that is being made reads it again itself.
    private func loadAllAccess() async {
        await withTaskGroup(of: Void.self) { group in
            for e in tokenTools where access[e.id]?.busy != true { group.addTask { await self.loadAccess(e.id) } }
        }
    }

    enum AccessAction { case give, setUpAgain, remove }

    func changeAccess(_ action: AccessAction, _ id: String) async {
        guard access[id]?.busy != true, let (name, runner) = tokenRunner(id) else { return }
        let listed = access[id]?.consumers?.contains { $0.name == AppAccess.consumer } ?? false
        let store = tokenStore
        access[id, default: AccessInfo()].busy = true
        access[id]?.message = nil
        let outcome = await Task.detached { () -> String? in
            switch action {
            case .give: return await AppAccess.give(tool: name, toolID: id, runner: runner, store: store)
            case .setUpAgain: return await AppAccess.setUpAgain(tool: name, toolID: id, listed: listed, runner: runner, store: store)
            case .remove: return await AppAccess.remove(tool: name, toolID: id, listed: listed, runner: runner, store: store)
            }
        }.value
        access[id]?.busy = false
        access[id]?.message = outcome
        await loadAccess(id)
        if clients[id] != nil { await loadClients(id) }
    }

    /// Removes the app's access on every tool that has it (Settings, "Remove all").
    func removeAllAccess() async {
        for e in tokenTools {
            let info = access[e.id]
            if info?.hasToken == true || info?.consumers?.contains(where: { $0.name == AppAccess.consumer }) == true {
                await changeAccess(.remove, e.id)
            }
        }
    }

    // MARK: Get, install, self-test (spec 0013)

    /// Clones a tool that is not on the Mac into the tools folder (created if missing).
    func getTool(_ id: String) {
        guard longRuns[id]?.running != true, let known = Catalog.tool(id: id), let folder = toolsFolder else { return }
        let facts = MachineFacts.read(commands: [], folder: folder)
        if let problem = GetTool.problem(known, toolsFolder: folder, facts: facts) {
            longRuns[id] = LongRun(kind: .get, lines: [], running: false, failure: problem); return
        }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let command = GetTool.command(known, toolsFolder: folder, facts: facts) else { return }
        let target = GetTool.target(known, in: folder)
        runLong(command, kind: .get, id: id) { result in
            if result.succeeded { return nil }
            try? FileManager.default.removeItem(at: target)  // a half-made clone, so Get can run again
            return "\(known.name) could not be downloaded."
        }
    }

    /// Runs a found tool's own install script.
    func installTool(_ id: String) {
        guard !isBusy(id), let e = entry(id),
              case .ready(let folder, let manifest, _) = e.tool.presence,
              let command = InstallTool.command(folder: folder, manifest: manifest) else { return }
        let name = e.tool.name
        unfinishedInstalls.insert(id)
        runLong(command, kind: .install, id: id) { result in
            if result.succeeded, InstallTool.isInstalled(folder: folder, manifest: manifest) {
                self.unfinishedInstalls.remove(id)
                return nil
            }
            if result.succeeded {
                return "\(name) did not install: the install finished without producing \(manifest.install?.installedWhen ?? "its files")."
            }
            return "\(name) did not install."
        }
    }

    /// Runs `ctl selftest` and keeps its result.
    func selfTest(_ id: String) {
        guard !isBusy(id), let e = entry(id),
              case .ready(let folder, let manifest, true) = e.tool.presence,
              let ctl = ManifestReader.inside(folder, manifest.ctl) else { return }
        let name = e.tool.name
        let command = LongCommand(executable: ctl, arguments: ["selftest"], folder: folder)
        runLong(command, kind: .selftest, id: id, limit: SelfTestResult.limit) { [weak self] result in
            self?.recordSelfTest(id, passed: result.succeeded)
            if result.succeeded { return nil }
            if result.timedOut { return "\(name)'s self-test did not finish within 10 minutes." }
            return "\(name)'s self-test failed."
        }
    }

    func isInstalling(_ id: String) -> Bool { longRuns[id]?.kind == .install && longRuns[id]?.running == true }

    func stopLong(_ id: String) {
        longRuns[id]?.stopping = true
        longCommands[id]?.stop()
    }

    /// Takes an ended command's output off the page; one that still runs stays.
    func closeLong(_ id: String) {
        if longRuns[id]?.running == false { longRuns[id] = nil }
    }

    /// Something that must not overlap runs on this tool: get, install, self-test, update, a change
    /// to its models, or start, stop, restart.
    func isBusy(_ id: String) -> Bool { isRunning(id) || look.held.contains(id) || (look.terminal != nil && look.inTerminal.contains(id)) }
    func isRunning(_ id: String) -> Bool { longRuns[id]?.running == true || serviceRunning[id] != nil }

    /// Runs a long command for a tool, keeping its last 500 lines; `judge` turns its end into a
    /// failure sentence, or nil when it worked. Then every status is read again.
    @discardableResult
    func runLong(_ command: LongCommand, kind: LongRun.Kind, id: String, limit: Double? = nil,
                         judge: @escaping @MainActor (LongResult) -> String?) -> Task<Void, Never> {
        let run = LongRun(kind: kind, lines: [], running: true, failure: nil)
        longRuns[id] = run
        longCommands[id] = command
        let events = command.start(limit: limit)
        return Task {
            for await event in events {
                switch event {
                case .line(let line):
                    longRuns[id]?.append(line)
                case .finished(let result):
                    // Before anything is assigned: `judge` reads longRuns, and Swift ends the app when
                    // a value is read while it is being written.
                    let failure = result.stopped || result.couldNotStart != nil ? nil : judge(result)
                    longCommands[id] = nil
                    longRuns[id]?.running = false
                    if result.stopped { longRuns[id]?.stopped = true }
                    else if let why = result.couldNotStart { longRuns[id]?.failure = "It could not start: \(why)" }
                    else { longRuns[id]?.failure = failure }
                }
            }
            await refresh()
            clearLong(id, run: run.id)
        }
    }

    /// Takes a command that worked off the page, which moves on to its next step. Not one that was started
    /// while the statuses were read again.
    func clearLong(_ id: String, run: UUID) {
        guard let last = longRuns[id], last.id == run, last.failure == nil, !last.stopped, !last.kind.keepsResult else { return }
        longRuns[id] = nil
    }

    private func recordSelfTest(_ id: String, passed: Bool) {
        selfTests[id] = SelfTestResult(passed: passed, date: Date())
        if let data = try? JSONEncoder().encode(selfTests) { defaults.set(data, forKey: Self.selfTestsKey) }
    }

    /// The places the app looks in: the parents of the app's own location.
    var searchRoots: [URL] { ToolDiscovery.roots(around: Bundle.main.bundleURL) }

    func entry(_ id: String) -> ToolEntry? { entries.first { $0.id == id } }

    // MARK: Timers

    /// Whether any window can be seen, at least in part (spec 0043). While none can, nothing is read
    /// on a timer; commands, downloads and jobs are not timers and go on.
    private func checkSeen() {
        let now = NSApp.occlusionState.contains(.visible)
        guard now != seen else { return }
        seen = now
        if now, let wait = Timing.wait(rate: systemRate.seconds, last: lastSample), wait == 0 {
            // CPU is measured between two readings: the first ends the time the window was hidden,
            // the second gives the load of now.
            sampleNow()
            Task { try? await Task.sleep(for: .seconds(1)); sampleNow() }
        }
        restartSystemTimer()
        restartStatusTimer()
        restartModelsTimer()
        restartLookTimer()
    }

    /// Reads at `seconds`, counted from the last reading, for as long as a window can be seen.
    private func timer(_ seconds: Double?, last: @escaping @MainActor (AppModel) -> Date?,
                       read: @escaping @MainActor (AppModel) -> Void) -> Task<Void, Never>? {
        guard seen, seconds != nil else { return nil }
        return Task { [weak self] in
            while !Task.isCancelled {
                guard let wait = self.flatMap({ Timing.wait(rate: seconds, last: last($0)) }) else { return }
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled, let self else { return }
                read(self)
            }
        }
    }

    private func restartSystemTimer() {
        systemTimer?.cancel()
        systemTimer = timer(systemRate.seconds) { $0.lastSample } read: { $0.sampleNow() }
    }

    private func restartStatusTimer() {
        statusTimer?.cancel()
        // The refresh is not awaited: cancelling the timer never cancels one halfway.
        statusTimer = timer(statusRate.seconds) { $0.statusAsked } read: { $0.refreshSoon() }
    }

    private func restartModelsTimer() {
        modelsTimer?.cancel()
        modelsTimer = timer(Self.modelsEvery) { $0.modelsAsked } read: { $0.refreshModelsSoon() }
    }

    /// Whether a look at GitHub is due is asked once an hour (spec 0047).
    private func restartLookTimer() {
        lookTimer?.cancel()
        lookTimer = timer(3600) { $0.lookAsked } read: { $0.lookAsked = Date(); $0.lookIfDue() }
    }

    /// Reads the Mac's figures and each tool's processes: kernel reads only, no tool command.
    /// Each process tree is walked and sampled once per tick, however many tools list it.
    func sampleNow() {
        lastSample = Date()
        system = systemSampler.sample()
        var trees: [Int32: [Int32]] = [:]
        func tree(_ pid: Int32) -> [Int32] {
            if let t = trees[pid] { return t }
            let t = ProcessSampler.descendants(of: pid)
            trees[pid] = t
            return t
        }
        var snaps: [Int32: ProcessSnapshot?] = [:]
        func snap(_ pid: Int32) -> ProcessSnapshot? {
            if let s = snaps[pid] { return s }
            let s = processSampler.sampleTree(pid: pid, descendants: tree(pid))
            snaps[pid] = s
            return s
        }
        func part(_ name: String, _ members: [ProcessSnapshot]) -> ToolLoad.Part {
            ToolLoad.Part(name: name, footprint: members.reduce(0) { $0 + $1.footprint },
                          cpu: members.reduce(Double?(0)) { total, m in total.flatMap { t in m.cpu.map { t + $0 } } },
                          started: members.first?.started)
        }
        var result: [String: ToolLoad] = [:]
        for entry in entries {
            // A stopped server shows "Stopped", not the figures of an engine it left running.
            guard let status = entry.loadedStatus, status.running || entry.tool.manifest?.kind == .cli,
                  let processes = status.processes, !processes.isEmpty else { continue }
            let readAt = statusTimes[entry.id] ?? .distantPast
            // A listed process that is a child of another listed one is counted with its parent;
            // a process listed twice is counted once.
            let pids = Set(processes.map(\.pid))
            var inside = Set<Int32>()
            for p in pids { inside.formUnion(tree(p).filter { pids.contains($0) }) }
            var counted = Set<Int32>()
            var own: [ProcessSnapshot] = []
            var engines: [(name: String, members: [ProcessSnapshot])] = []
            for p in processes where !inside.contains(p.pid) && counted.insert(p.pid).inserted {
                guard let s = snap(p.pid) else { continue }
                // Started after the status was read: the id now belongs to another process.
                if let started = s.started, started > readAt.addingTimeInterval(2) { continue }
                if !p.isEngine { own.append(s) }
                else if let i = engines.firstIndex(where: { $0.name == p.name }) { engines[i].members.append(s) }
                else { engines.append((p.name, [s])) }
            }
            var load = ToolLoad()
            if !own.isEmpty { load.own = part(entry.tool.name, own) }
            load.engines = engines.map { part($0.name, $0.members) }
            result[entry.id] = load
        }
        var asked = Set<Int32>()
        for (pid, s) in snaps where s != nil { asked.insert(pid); asked.formUnion(trees[pid] ?? []) }
        processSampler.keep(only: asked)
        loads = result
    }

    // MARK: Status

    func refresh() async {
        // A refresh asked for during another one runs once more when that one ends.
        guard !refreshing else { refreshAgain = true; return }
        refreshing = true
        repeat {
            refreshAgain = false
            await refreshOnce()
        } while refreshAgain
        refreshing = false
        checkTerminal()
        let first = lastRefresh == nil
        lastRefresh = Date()
        if first { lookIfDue(starting: true) }
        // ⌘R also reads the Mac's figures, even when they are set to manual; not twice within a
        // second, which would turn CPU into a figure measured over a few milliseconds.
        if Date().timeIntervalSince(lastSample ?? .distantPast) > 1 { sampleNow() }
        if statusPanelOpen, case .tool(let id) = selection { await loadDetails(id) }
        await loadAllAccess()
        refreshModelsSoon(onlyMissing: true)  // a tool found or started since: no 5-minute wait
    }

    private func refreshOnce() async {
        let discovery = ToolDiscovery(searchRoots: searchRoots, savedFolders: savedFolders, toolsFolder: toolsFolder)
        let found = await Task.detached { discovery.discover() }.value
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        // An install that was finished outside the app: its server answers.
        for tool in found where unfinishedInstalls.contains(tool.id) && longRuns[tool.id]?.running != true {
            guard case .ready(let folder, let manifest, true) = tool.presence else { continue }
            let answer: Result<ToolStatus, Error> = await Self.run(CtlRunner(folder: folder, manifest: manifest), ["status"])
            if case .success(let s) = answer, s.running, longRuns[tool.id]?.running != true { unfinishedInstalls.remove(tool.id) }
        }
        let previous = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
        entries = found.map {
            ToolEntry(tool: unfinishedInstalls.contains($0.id) ? $0.withUnfinishedInstall : $0,
                      status: previous[$0.id]?.status ?? .notAsked)
        }
        // Details read from another folder no longer apply.
        for entry in entries where previous[entry.id]?.tool.presence.folder != entry.tool.presence.folder {
            details[entry.id] = nil
        }

        let studio = LMStudioApp.facts()
        async let lmStudio = LMStudio.read(home: URL(fileURLWithPath: NSHomeDirectory()),
                                           appInstalled: studio.installed, appRunning: studio.running)
        await withTaskGroup(of: (String, StatusState).self) { group in
            for entry in entries {
                guard case .ready(let folder, let manifest, let installed) = entry.tool.presence,
                      installed else { continue }
                if let i = entries.firstIndex(where: { $0.id == entry.id }), entries[i].loadedStatus == nil {
                    entries[i].status = .loading
                }
                let runner = CtlRunner(folder: folder, manifest: manifest)
                let before = entry.status
                group.addTask {
                    do {
                        let status: ToolStatus = try await runner.runJSON(["status"])
                        return (entry.id, .loaded(status))
                    } catch where Task.isCancelled {
                        return (entry.id, before)  // stopped by the app, not a failure of the tool
                    } catch let error as CtlError {
                        return (entry.id, .failed(error.sentence))
                    } catch {
                        return (entry.id, .failed(error.localizedDescription))
                    }
                }
            }
            for await (id, state) in group {
                if let i = entries.firstIndex(where: { $0.id == id }) {
                    if case .loaded(let status) = state {
                        statusTimes[id] = Date()
                        if let problem = serviceProblems[id], problem.action.reached(status) { serviceProblems[id] = nil }
                    }
                    // Its setup is done: its models can be read now.
                    let wasNeeded = entries[i].loadedStatus?.setupNeeded != nil
                    entries[i].status = state
                    if wasNeeded, let now = entries[i].loadedStatus, now.setupNeeded == nil { refreshModelsSoon(only: id) }
                }
            }
        }
        let read = await lmStudio
        if !Task.isCancelled { self.lmStudio = read }
        for i in entries.indices {
            if case .ready(_, _, true) = entries[i].tool.presence { continue }
            entries[i].status = .notAsked
        }
    }

    /// Config, consumers and models for the status panel: read-only commands of the contract.
    func loadDetails(_ id: String) async {
        guard let entry = entry(id), case .ready(let folder, let manifest, true) = entry.tool.presence
        else { return }
        let runner = CtlRunner(folder: folder, manifest: manifest)
        async let config: Result<ToolConfig, Error>? = manifest.has("config") ? Self.run(runner, ["config"]) : nil
        async let models: Result<ToolModels, Error>? = manifest.has("models") ? Self.run(runner, ["models", "list"]) : nil
        var d = ToolDetails()
        let (c, m) = await (config, models)
        // Left the page or closed the panel meanwhile: the runs were stopped, nothing to keep.
        guard !Task.isCancelled else { return }
        func take<T>(_ r: Result<T, Error>?, _ what: String) -> T? {
            switch r {
            case .success(let v): return v
            case .failure(let e):
                d.problems.append("\(what): " + ((e as? CtlError)?.sentence ?? e.localizedDescription))
                return nil
            case nil: return nil
            }
        }
        d.config = take(c, "Settings")
        d.models = take(m, "Models")
        if let fresh = d.models { self.models[id] = fresh }
        details[id] = d
    }

    nonisolated static func run<T: Decodable & Sendable>(_ r: CtlRunner, _ args: [String]) async -> Result<T, Error> {
        do { return .success(try await r.runJSON(args)) } catch { return .failure(error) }
    }
}

/// A get, install or self-test of one tool, and its output (spec 0013).
struct LongRun: Equatable {
    enum Kind {
        case get, install, selftest, command, models, signIn, update, upgrade, pull, log
        /// Its output stays on the page when it has worked; the others make way for the next step.
        var keepsResult: Bool { self == .selftest || self == .models || self == .update }
    }
    static let keep = 500

    let id = UUID()
    let kind: Kind
    var lines: [String]
    var running: Bool
    let started = Date()
    /// How far its current download is, from its last line.
    var download: Double? { lines.last.flatMap(DownloadProgress.fraction) }
    /// One sentence when it failed.
    var failure: String?
    var stopped = false
    /// Stop was clicked, and it has not ended yet.
    var stopping = false

    mutating func append(_ line: String) {
        DownloadProgress.append(line, to: &lines)
        if lines.count > Self.keep { lines.removeFirst(lines.count - Self.keep) }
    }
}

struct SelfTestResult: Codable, Equatable {
    static let limit: Double = 600
    let passed: Bool
    let date: Date
}

/// The app's access to one tool, as last read (spec 0014).
struct AccessInfo: Equatable {
    var consumers: [ToolTokens.Consumer]?
    var listProblem: String?
    var hasToken: Bool?
    var keychainProblem: String?
    var busy = false
    /// The last change's failure, until the next one.
    var message: String?

    /// Nil until both the list and the Keychain have answered.
    var state: AccessState? {
        guard let consumers, let hasToken else { return nil }
        return AppAccess.state(listed: consumers, hasToken: hasToken)
    }
}
