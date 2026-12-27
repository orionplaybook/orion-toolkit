import AppKit
import OrionKit

/// Getting new versions (spec 0048) and updating the servers that still run an old one (spec 0045), from the menu.
extension AppModel {
    var oldServers: [OldServer] {
        entries.compactMap { e in
            guard case .ready(_, let manifest, true) = e.tool.presence else { return nil }
            return OldServer(id: e.id, name: e.tool.name, kind: manifest.kind, status: e.loadedStatus)
        }
    }

    /// The tools whose last update from the menu failed; their page has the output. Not a server that
    /// runs its folder's version all the same: only a check after the update failed.
    var failedUpgrades: [ToolEntry] {
        entries.filter {
            guard let run = longRuns[$0.id], run.failure != nil else { return false }
            return run.kind == .pull || (run.kind == .upgrade && $0.loadedStatus?.runsItsFolder != true)
        }
    }

    /// Tools whose files are new and whose own update did not work, or was cut off: a stopped server says nothing of it.
    private var unfinished: [ToolEntry] {
        entries.filter { look.pending.contains($0.id) && upgradeCommand($0) != nil }
    }

    private func upgradeCommand(_ e: ToolEntry) -> LongCommand? {
        guard case .ready(let folder, let manifest, true) = e.tool.presence else { return nil }
        return OldServer.command(folder: folder, manifest: manifest, running: restarts(e))
    }

    /// Whether an update restarts it: its scripts go by whether launchd has it, not by whether it answers.
    private func restarts(_ e: ToolEntry) -> Bool {
        guard let status = e.loadedStatus else { return false }
        return switch status.service { case "loaded": true; case "not_loaded": false; default: status.running }
    }

    /// What a click on the button does, as it was when the question was shown (spec 0048).
    struct UpdatePlan: Equatable {
        var new: [NewVersion] = []
        /// Servers that run an old version, and tools with an unfinished update.
        var old: [String] = []
        /// The tools with a job that would be cut off.
        var jobs: Set<String> = []
        var title = "", question = "", help = ""
        var ids: [String] { new.flatMap(\.tools) + old }
        /// Only the app itself.
        var isTheApp: Bool { new.count == 1 && new[0].hasApp && new[0].tools.isEmpty }
        var isEmpty: Bool { new.isEmpty && old.isEmpty }
        var asks: Bool { !new.isEmpty || !jobs.isEmpty }
    }

    /// One for each button. The app's new version has its own: a click on it restarts no server (spec 0067).
    var updatePlans: [UpdatePlan] {
        // One Terminal window at a time: another clone with a script waits for the next click.
        var terminals = 0
        let offered = NewVersion.offered(look.new)
        let new = offered.filter { v in
            if case .terminal = v.way { terminals += 1; return terminals == 1 }
            return true
        }
        let waiting = look.new.contains { $0.way != nil && !offered.contains($0) }
        let inNew = new.flatMap(\.tools), servers = oldServers
        let old = entries.map(\.id).filter { id in
            !inNew.contains(id) && (servers.contains { $0.id == id } || unfinished.contains { $0.id == id })
        }
        let app = UpdatePlan(new: new).isTheApp
        return (app ? [plan(new, [], waiting: waiting), plan([], old)] : [plan(new, old, waiting: waiting)]).filter { !$0.isEmpty }
    }

    private func plan(_ new: [NewVersion], _ old: [String], waiting: Bool = false) -> UpdatePlan {
        var plan = UpdatePlan(new: new, old: old)
        plan.jobs = Set(plan.ids.filter(hasJob))
        func name(_ id: String) -> String { entry(id)?.tool.name ?? id }
        let names = plan.old.map(name)
        plan.title = plan.isTheApp ? "Get the new version of the app?" : !plan.new.isEmpty ? "Get \(plan.new.count == 1 ? "the new version" : "\(plan.new.count) new versions")?" : OldServer.title(names) + "?"
        let ready = entries.filter { if case .ready(_, _, true) = $0.tool.presence { true } else { false } }
        var lines: [String] = []
        if !plan.new.isEmpty {
            lines.append(NewVersion.question(plan.new, running: Set(ready.filter(restarts).map(\.id)), installed: Set(ready.map(\.id)), alsoUpdated: names))
        }
        if waiting { lines.append("The \(plan.isTheApp ? "" : "other ")tools have new versions too. The new app offers them.") }
        if !plan.jobs.isEmpty {
            lines.append("The job running now on \(plan.ids.filter(plan.jobs.contains).map(name).joined(separator: " and ")) would be cut off.")
        }
        plan.question = lines.joined(separator: "\n\n")
        let shown = oldServers.filter { plan.old.contains($0.id) }
        plan.help = !plan.new.isEmpty ? "Asks first, and says what it updates."
            : ((shown.isEmpty ? [] : [OldServer.explanation(shown)])
               + unfinished.filter { e in !shown.contains { $0.id == e.id } }.map { "The last update of \($0.tool.name) did not finish." }).joined(separator: "\n")
        return plan
    }

    private func hasJob(_ id: String) -> Bool { runningTool(id) != nil || runningCommand(id) != nil }

    /// Does what `plan` says, one after the other; one that is busy or fails does not stop the next, Stop does.
    /// Terminal comes last, since it may close the app.
    func updateAll(_ plan: UpdatePlan) {
        guard upgrading == nil, look.terminal == nil else { return }
        look.terminalProblem = nil
        if plan.new.contains(where: { $0.way == .page }) { NSWorkspace.shared.open(AppRelease.page) }
        upgrading = plan.new.first { $0.way == .pull }?.tools.first ?? plan.old.first
        Task {
            var go = true
            for v in plan.new where v.way == .pull && go { go = await get(v, plan.jobs) }
            for id in plan.old where go && (look.pending.contains(id) || oldServers.contains { $0.id == id }) {
                go = await upgrade(id, plan.jobs)
            }
            for v in plan.new where go { if case .terminal(let script) = v.way { await getInTerminal(v, script, plan.jobs) } }
            upgrading = nil
            await compareAgain()
        }
    }

    /// Minutes may have passed since the click: a tool may be busy, or have a job nobody was asked about.
    private func isFree(_ id: String, _ agreed: Set<String>, held: Bool = false) -> Bool {
        !(held ? isRunning(id) : isBusy(id)) && (agreed.contains(id) || !hasJob(id))
    }

    /// Why the clone cannot be pulled now, asked of git once more; nil when it can.
    private func refusal(_ v: NewVersion, _ git: Git) async -> String? {
        guard let clone = v.clone else { return nil }
        let folder = v.tools.first.flatMap(entry)?.tool.presence.folder ?? clone.root
        let file = v.tools.isEmpty ? "scripts/build-app.sh" : ToolManifest.fileName
        return await git.refusal(clone, now: git.clone(of: folder, file: file))
    }

    /// Pulls one clone, then updates the tools in it that are installed. False when the user stopped it.
    private func get(_ v: NewVersion, _ agreed: Set<String>) async -> Bool {
        guard let clone = v.clone, let first = v.tools.first, v.tools.allSatisfy({ isFree($0, agreed) }),
              let git = Git(facts: .read(commands: [], folder: nil)) else { return true }
        upgrading = first
        look.held.formUnion(v.tools)
        defer { look.held.subtract(v.tools) }
        if let refusal = await refusal(v, git) {
            if !isRunning(first) { longRuns[first] = LongRun(kind: .pull, lines: [], running: false, failure: refusal) }
            return true
        }
        guard v.tools.allSatisfy({ isFree($0, agreed, held: true) }) else { return true }
        let marked = v.tools.filter { entry($0).flatMap(upgradeCommand) != nil && !look.pending.contains($0) }
        setPending(marked, true)
        await runLong(git.pull(clone), kind: .pull, id: first) { result in
            result.succeeded ? nil : "git could not get the new version. Nothing was changed."
        }.value
        let stopped = longRuns[first]?.stopped == true
        if stopped || longRuns[first]?.failure != nil { setPending(marked, false); return !stopped }
        for id in v.tools where !(await upgrade(id, agreed, held: true)) { return false }
        return true
    }

    /// Runs an installed tool's own update. False when the user stopped it.
    private func upgrade(_ id: String, _ agreed: Set<String>, held: Bool = false) async -> Bool {
        guard isFree(id, agreed, held: held), let e = entry(id), let command = upgradeCommand(e) else { return true }
        upgrading = id
        let name = e.tool.name
        await runLong(command, kind: .upgrade, id: id) { result in
            guard result.succeeded else { return "The update of \(name) reported a problem." }
            self.needsRestart.remove(id)
            self.setPending([id], false)
            return nil
        }.value
        return longRuns[id]?.stopped != true
    }

    private func getInTerminal(_ v: NewVersion, _ script: String, _ agreed: Set<String>) async {
        guard let root = v.clone?.root, let git = Git(facts: .read(commands: [], folder: nil)) else { return }
        if let refusal = await refusal(v, git) { look.terminalProblem = refusal; return }
        if let busy = v.tools.first(where: { !isFree($0, agreed) }).flatMap(entry) {
            look.terminalProblem = "\(busy.tool.name) is busy. Try again when it is done."
            return
        }
        // The script at the top also builds the app: only when that is the app that runs.
        let args = v.hasApp ? [] : ["--no-app"]
        do {
            guard let text = TerminalCommand.script(folder: root, ctl: script, args: args, app: "Orion Playbook Toolkit", marksEnd: true),
                  let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal")
            else { throw CocoaError(.fileNoSuchFile) }
            let file = try TerminalCommand.write(text)
            look.terminal = file
            look.inTerminal = Set(v.tools)
            NSWorkspace.shared.open([file], withApplicationAt: terminal, configuration: .init()) { _, error in
                guard let why = error?.localizedDescription else { return }
                Task { @MainActor in try? FileManager.default.removeItem(at: file); self.notInTerminal(root, script, why) }
            }
        } catch { notInTerminal(root, script, error.localizedDescription) }
    }

    private func notInTerminal(_ root: URL, _ script: String, _ why: String) {
        look.terminal = nil
        look.terminalProblem = "Terminal did not open: \(why) In \(root.path), run ./\(script)"
    }
}
