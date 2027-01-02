import AppKit
import Foundation
import OrionKit

/// A tool's search for new models (spec 0020), kept while the app runs.
struct ModelSearch: Equatable {
    var text = ""
    /// Changed within this many days; nil: any time.
    var days: Int? = 90
    var kind = ""
    var running = false
    var found: [ModelCandidates.Candidate]?
    var problem: String?
}

/// What is known about a tool's updates (spec 0024).
struct UpdateInfo: Equatable {
    var checking = false
    var check: UpdateCheck?
    var checkProblem: String?
    var auto: AutoUpdate?
    var autoBusy = false
    /// The running update is a return to the previous version.
    var goingBack = false
    var autoProblem: String?
}

extension AppModel {
    func ready(_ id: String) -> (name: String, folder: URL, manifest: ToolManifest)? {
        guard let e = entry(id), case .ready(let folder, let manifest, true) = e.tool.presence else { return nil }
        return (e.tool.name, folder, manifest)
    }

    /// A tool whose models live in an LLM engine takes a change without a restart.
    private func usesEngine(_ id: String) -> Bool {
        entry(id)?.loadedStatus?.processes?.contains(where: \.isEngine) == true
    }

    // MARK: Models (spec 0020)

    func findModels(_ id: String) {
        guard let t = ready(id), modelSearches[id]?.running != true else { return }
        var search = modelSearches[id] ?? ModelSearch()
        search.running = true; search.problem = nil
        modelSearches[id] = search
        let runner = CtlRunner(folder: t.folder, manifest: t.manifest, timeout: 60)
        let args = ModelsPanel.discover(search: search.text, days: search.days ?? 3650)
        Task {
            let answer: Result<ModelCandidates, Error> = await Self.run(runner, args)
            modelSearches[id]?.running = false
            switch answer {
            case .success(let c):
                modelSearches[id]?.found = c.candidates
                if !c.candidates.contains(where: { $0.kind == modelSearches[id]?.kind }) { modelSearches[id]?.kind = "" }
            case .failure(let e):
                modelSearches[id]?.found = nil
                modelSearches[id]?.problem = (e as? CtlError)?.sentence ?? e.localizedDescription
            }
        }
    }

    func addModel(_ c: ModelCandidates.Candidate, as name: String, on id: String) {
        changeModels(id, ModelsPanel.add(name: name, repo: c.repo), doing: "Adding \(name)", failed: "\(name) was not added.")
    }

    func removeModel(_ name: String, on id: String) {
        changeModels(id, ModelsPanel.remove(name: name), doing: "Removing \(name)", failed: "\(name) was not removed.")
    }

    /// Puts a model in memory before it is needed (spec 0036).
    func loadModel(_ name: String, on id: String) {
        changeModels(id, ModelsPanel.load(name: name), doing: "Loading \(name)", failed: "\(name) was not loaded.", restart: false)
    }

    /// Gives a model's memory back; nothing to restart, its next use loads it again (spec 0035).
    func unloadModel(_ name: String, on id: String) {
        changeModels(id, ModelsPanel.unload(name: name), doing: "Unloading \(name)", failed: "\(name) was not unloaded.", restart: false)
    }

    func renameModel(_ name: String, to new: String, on id: String) {
        changeModels(id, ModelsPanel.rename(name: name, to: new), doing: "Renaming \(name)", failed: "\(name) was not renamed.")
    }

    /// The tool reads its default when it starts, also one whose models live in an LLM engine.
    func makeDefault(_ name: String, for use: ToolModels.Use, on id: String) {
        changeModels(id, ModelsPanel.makeDefault(name: name, for: use), doing: "Making \(name) the default for \(use.title)",
                     failed: "\(name) was not made the default.", always: true)
    }

    /// Another LLM engine for the tool, with the default it had there (spec 0072).
    func chooseEngine(_ engine: ToolModels.Engine, on id: String) {
        changeModels(id, ModelsPanel.engine(engine.id), doing: "Changing to \(engine.name)", failed: "The engine was not changed.", always: true)
    }

    func cleanModels(_ id: String) {
        changeModels(id, ModelsPanel.clean, doing: "Freeing space", failed: "The unused downloads were not deleted.", restart: false)
    }

    private func changeModels(_ id: String, _ args: [String], doing: String, failed: String, restart: Bool = true, always: Bool = false) {
        guard !isBusy(id), let t = ready(id), let ctl = ManifestReader.inside(t.folder, t.manifest.ctl) else { return }
        modelChanges[id] = doing
        let name = t.manifest.ctl
        runLong(LongCommand(executable: ctl, arguments: args, folder: t.folder), kind: .models, id: id) { [weak self] result in
            guard let self else { return nil }
            self.refreshModelsSoon(only: id)
            if result.succeeded {
                if restart, self.entry(id)?.loadedStatus?.running == true, always || !self.usesEngine(id) { self.needsRestart.insert(id) }
                return nil
            }
            return ModelsPanel.reason(in: self.longRuns[id]?.lines ?? [], ctl: name) ?? failed
        }
    }

    // MARK: Folders (spec 0050)

    /// Asks for the folders a tool looks in, after changing them when there is a change to make.
    func changeFolders(_ change: ToolFolders.Change? = nil, on id: String) {
        guard let t = ready(id), t.manifest.has("folders"), !foldersBusy.contains(id) else { return }
        foldersBusy.insert(id)
        folderProblems[id] = nil
        let runner = CtlRunner(folder: t.folder, manifest: t.manifest)
        Task {
            let answer: Result<ToolFolders, Error> = await Self.run(runner, ToolFolders.arguments(change))
            foldersBusy.remove(id)
            switch answer {
            case .success(let f):
                folders[id] = f
                if f.changed == true, entry(id)?.loadedStatus?.running == true { needsRestart.insert(id) }
            case .failure(let e):
                folderProblems[id] = (e as? CtlError)?.sentence ?? e.localizedDescription
            }
        }
    }

    // MARK: Updates (spec 0024)

    func checkUpdates(_ id: String) {
        guard let t = ready(id), updates[id]?.checking != true else { return }
        updates[id, default: UpdateInfo()].checking = true
        updates[id]?.checkProblem = nil
        // It works the update out in full, which needs the network.
        let runner = CtlRunner(folder: t.folder, manifest: t.manifest, timeout: 300)
        Task {
            let answer: Result<UpdateCheck, Error> = await Self.run(runner, ["update", "--check"])
            updates[id]?.checking = false
            switch answer {
            case .success(let c): updates[id]?.check = c
            case .failure(let e):
                updates[id]?.check = nil
                updates[id]?.checkProblem = (e as? CtlError)?.sentence ?? e.localizedDescription
            }
        }
    }

    /// Installs what is new, or returns to the previous version (spec 0027).
    func installUpdate(_ id: String, back: Bool = false) {
        guard !isBusy(id), let t = ready(id), let ctl = ManifestReader.inside(t.folder, t.manifest.ctl) else { return }
        updates[id, default: UpdateInfo()].check = nil
        updates[id]?.goingBack = back
        let name = t.name, ctlName = t.manifest.ctl
        // Never killed: it puts the previous versions back before it ends.
        runLong(LongCommand(executable: ctl, arguments: back ? AutoUpdate.back : ["update"], folder: t.folder, grace: nil), kind: .update, id: id) { [weak self] result in
            guard let self else { return nil }
            self.refreshModelsSoon(only: id)
            Task { await self.loadAutoUpdate(id) }
            if result.succeeded { self.needsRestart.remove(id); return nil }
            return ModelsPanel.reason(in: self.longRuns[id]?.lines ?? [], ctl: ctlName) ?? "\(name) " + (back ? "did not change version" : "was not updated") + ": see its output."
        }
    }

    func loadAutoUpdate(_ id: String) async {
        guard let t = ready(id), t.manifest.has("autoupdate") else { return }
        let answer: Result<AutoUpdate, Error> = await Self.run(CtlRunner(folder: t.folder, manifest: t.manifest), ["autoupdate", "status"])
        guard !Task.isCancelled else { return }
        switch answer {
        case .success(let a): updates[id, default: UpdateInfo()].auto = a; updates[id]?.autoProblem = nil
        case .failure(let e): updates[id, default: UpdateInfo()].autoProblem = (e as? CtlError)?.sentence ?? e.localizedDescription
        }
    }

    /// Turns the weekly update on (at a day and time) or off.
    func setAutoUpdate(_ id: String, weekday: String?, time: String) {
        guard let t = ready(id), updates[id]?.autoBusy != true else { return }
        updates[id, default: UpdateInfo()].autoBusy = true
        let args = weekday.map { AutoUpdate.enable(weekday: $0, time: time) } ?? AutoUpdate.disable
        let runner = CtlRunner(folder: t.folder, manifest: t.manifest, timeout: 30)
        Task {
            var problem: String?
            do {
                let out = try await runner.run(args)
                if out.exitCode != 0 {
                    problem = ModelsPanel.reason(in: out.stderrText.split(separator: "\n").map(String.init), ctl: t.manifest.ctl)
                        ?? "The weekly update could not be changed."
                }
            } catch { problem = (error as? CtlError)?.sentence ?? error.localizedDescription }
            await loadAutoUpdate(id)
            updates[id]?.autoBusy = false
            if let problem { updates[id]?.autoProblem = problem }
        }
    }

    // MARK: Log (spec 0024)

    /// Follows the tool's log; it is not the tool's one long command, so everything else still works.
    func openLog(_ id: String) {
        guard logCommands[id] == nil, let t = ready(id), let ctl = ManifestReader.inside(t.folder, t.manifest.ctl) else { return }
        let command = LongCommand(executable: ctl, arguments: ["logs"], folder: t.folder, grace: 3)
        logCommands[id] = command
        logs[id] = LongRun(kind: .log, lines: [], running: true, failure: nil)
        let events = command.start(), name = t.name
        Task {
            for await event in events where logCommands[id] === command {
                switch event {
                case .line(let line): logs[id]?.append(line)
                case .finished(let result):
                    logCommands[id] = nil
                    logs[id]?.running = false
                    if !result.stopped { logs[id]?.failure = "\(name)'s log could not be followed." }
                }
            }
        }
    }

    func closeLog(_ id: String) {
        logCommands[id]?.stop()
        logCommands[id] = nil
        logs[id] = nil
    }

    // MARK: LM Studio (spec 0023)

    static let lmStudioID = "lmstudio"

    func startLMStudioServer() {
        guard longRuns[Self.lmStudioID]?.running != true else { return }
        let base = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(LMStudio.folder)
        guard let ctl = ManifestReader.inside(base, LMStudio.ctl) else { return }
        runLong(LongCommand(executable: ctl, arguments: LMStudio.startServer, folder: base), kind: .command,
                id: Self.lmStudioID, limit: 60) { result in
            result.succeeded ? nil : "LM Studio's server did not start."
        }
    }
}

/// LM Studio as an app on this Mac.
@MainActor
enum LMStudioApp {
    static let symbol = "cpu"

    static func facts() -> (installed: Bool, running: Bool) {
        (NSWorkspace.shared.urlForApplication(withBundleIdentifier: LMStudio.bundleID) != nil,
         !NSRunningApplication.runningApplications(withBundleIdentifier: LMStudio.bundleID).isEmpty)
    }

    static func open() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: LMStudio.bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }
}
