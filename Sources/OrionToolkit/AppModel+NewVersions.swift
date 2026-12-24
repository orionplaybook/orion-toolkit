import Foundation
import OrionKit

/// What was found on GitHub, and the last look (spec 0047).
struct LookState: Equatable {
    var new: [NewVersion] = []
    /// Folders that are not looked at, "Voice: not a git clone".
    var not: [String] = []
    var looking = false
    /// The app was built in the private repository, so that is what is asked.
    var isPrivate = false
    var last: Date?
    /// The last look that did not work, and why.
    var failed: Date?
    var problem: String?
    /// The script Terminal runs to get a new version: its file is there until it ends (spec 0048).
    var terminal: URL?
    /// The tools it updates, and those in a clone that is being pulled: nothing else may run on them.
    var inTerminal: Set<String> = []
    var held: Set<String> = []
    /// Tools whose files are new, and whose own update has not worked yet.
    var pending: Set<String> = []
    /// Why Terminal did not open, or was not asked to.
    var terminalProblem: String?
}

extension AppModel {
    private static let lastKey = "newVersions.last", failedKey = "newVersions.failed", answersKey = "newVersions.answers", pendingKey = "newVersions.pending"

    /// Nil when started without its app, as the release check does: then nothing is looked at.
    private var runningVersion: String? { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String }

    /// The app and every tool found on this Mac.
    private var versionedFolders: [VersionedFolder] {
        let app = VersionedFolder.app(bundle: Bundle.main.bundleURL, name: "the app")
        return (app.map { [$0] } ?? []) + entries.compactMap { e in
            guard let folder = e.tool.presence.folder else { return nil }
            return VersionedFolder(id: e.id, name: e.tool.name, folder: folder, file: ToolManifest.fileName)
        }
    }

    /// At the start, on a timer and when a window is seen again; `starting` also tries a failed look again.
    func lookIfDue(starting: Bool = false) {
        guard runningVersion != nil, lastRefresh != nil else { return }  // the tools are not known before
        if starting {
            look.last = lookDefaults.object(forKey: Self.lastKey) as? Date
            look.failed = lookDefaults.object(forKey: Self.failedKey) as? Date
            look.pending = Set(lookDefaults.stringArray(forKey: Self.pendingKey) ?? [])
        }
        if lookEvery.isDue(last: look.last, failed: look.failed, starting: starting) { lookNow() }
        else if starting { Task { await compareAgain() } }
    }

    /// Asks each remote and the app's releases, in a Task no view owns.
    func lookNow() {
        guard !look.looking, lastRefresh != nil, let running = runningVersion else { return }
        look.looking = true
        let folders = versionedFolders
        Task {
            let results = await Task.detached { await Self.ask(folders) }.value
            let answers = Dictionary(uniqueKeysWithValues: results.compactMap { r in r.answer.map { (r.key, $0) } })
            let problems = results.compactMap(\.problem)
            // An answer that did not come this time keeps the one before.
            let asked = Set(results.map(\.key))
            lookDefaults.set(savedAnswers.filter { asked.contains($0.key) }.merging(answers) { $1 }, forKey: Self.answersKey)
            look.problem = Set(problems).sorted().first
            look.failed = problems.isEmpty ? nil : Date()
            if problems.isEmpty { look.last = Date() }
            lookDefaults.set(look.last, forKey: Self.lastKey)
            lookDefaults.set(look.failed, forKey: Self.failedKey)
            await compareAgain(running: running)
            look.looking = false
        }
    }

    /// One remote's answer, or why there is none. A struct on purpose: with a tuple holding a `Result`, the task group
    /// below gave back nothing in a release build, and it worked in a debug one.
    private struct Asked: Sendable {
        let key: String
        var answer: String?
        var problem: String?

        init(_ key: String, _ ask: () async throws -> String) async {
            self.key = key
            do { answer = try await ask() } catch { problem = (error as? LookFailed)?.sentence ?? "The look did not work." }
        }
    }

    /// Every remote at the same time, and the app's releases for a downloaded app.
    private nonisolated static func ask(_ folders: [VersionedFolder]) async -> [Asked] {
        let git = Git(facts: .read(commands: [], folder: nil))
        let found = await LookedAt.find(folders, git: git)
        return await withTaskGroup(of: Asked.self) { group in
            if let git {
                for (clone, _) in found.clones { group.addTask { await Asked(clone.key) { try await git.remoteCommit(clone) } } }
            }
            if !folders.contains(where: { $0.id == VersionedFolder.appID }) {
                group.addTask { await Asked(VersionedFolder.appID) { try await AppRelease.latest() } }
            }
            var all: [Asked] = []
            for await one in group { all.append(one) }
            return all
        }
    }

    func setPending(_ ids: [String], _ on: Bool) {
        if on { look.pending.formUnion(ids) } else { look.pending.subtract(ids) }
        lookDefaults.set(look.pending.sorted(), forKey: Self.pendingKey)
    }

    /// Whether the script in Terminal has ended.
    func checkTerminal() {
        if let file = look.terminal, !FileManager.default.fileExists(atPath: file.path) { look.terminal = nil }
    }

    private var savedAnswers: [String: String] { lookDefaults.dictionary(forKey: Self.answersKey) as? [String: String] ?? [:] }

    /// Compares what is on this Mac with the last answers, asking nobody: after an update, also one by hand,
    /// what was new no longer is.
    func compareAgain(running: String? = nil) async {
        checkTerminal()
        guard let running = running ?? runningVersion else { return }
        let answers = savedAnswers, folders = versionedFolders
        let (new, not, isPrivate) = await Task.detached { () -> ([NewVersion], [String], Bool) in
            let git = Git(facts: .read(commands: [], folder: nil))
            let found = await LookedAt.find(folders, git: git)
            var new: [NewVersion] = []
            if !folders.contains(where: { $0.id == VersionedFolder.appID }), let latest = answers[VersionedFolder.appID],
               let release = AppRelease.new(latest, running: running, name: "the app") { new.append(release) }
            if let git { new += await found.new(answers: answers, git: git, running: running) }
            return (new, found.not.map { "\($0.name): \($0.why.sentence)" }, found.isPrivate)
        }.value
        if look.new != new { look.new = new }
        if look.not != not { look.not = not }
        if look.isPrivate != isPrivate { look.isPrivate = isPrivate }
    }
}
