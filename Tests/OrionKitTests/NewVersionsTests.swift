import Foundation
import Testing
@testable import OrionKit

/// Spec 0047, on repositories made in a temporary folder: nothing is asked on the internet.
@Suite struct NewVersionsTests {
    let git = Git(facts: .read(commands: [], folder: nil))!

    /// "github" (a bare repository), the author's clone of it, and "mac", the clone the app looks at.
    struct Setup {
        let t: TempFolder
        var mac: URL { t.url.appendingPathComponent("mac") }
        var author: URL { t.url.appendingPathComponent("author") }

        init() throws {
            t = try TempFolder()
            try Self.git(t.url, "init", "-q", "--bare", "-b", "main", "github")
            try Self.git(t.url, "clone", "-q", "github", "author")
            try t.file("author/voice/orion-tool.json", "{}")
            try t.file("author/image/orion-tool.json", "{}")
            try commit("one")
            try Self.git(t.url, "clone", "-q", "github", "mac")
        }

        @discardableResult static func git(_ folder: URL, _ args: String...) throws -> String {
            let p = Process(), out = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            p.arguments = ["-c", "user.name=t", "-c", "user.email=t@example.invalid", "-c", "commit.gpgsign=false"] + args
            p.currentDirectoryURL = folder
            p.environment = ["PATH": "/usr/bin:/bin", "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1"]
            p.standardOutput = out; p.standardError = FileHandle.nullDevice
            try p.run()
            let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            p.waitUntilExit()
            try #require(p.terminationStatus == 0, "git \(args)")
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        func commit(_ text: String) throws {
            try t.file("author/voice/notes.txt", text)
            try Self.git(author, "add", "-A")
            try Self.git(author, "commit", "-q", "-m", text)
            try Self.git(author, "push", "-q", "origin", "main")
        }

        func tool(_ name: String) -> VersionedFolder {
            VersionedFolder(id: name, name: name.capitalized, folder: mac.appendingPathComponent(name), file: "orion-tool.json")
        }

        /// Every file of the clone's .git with its size and date: a look must not change it.
        func trace() -> [String] {
            let e = FileManager.default.enumerator(at: mac.appendingPathComponent(".git"),
                                                   includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])!
            return e.compactMap { ($0 as? URL).flatMap { u in
                (try? u.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]))
                    .map { "\(u.path) \($0.contentModificationDate!) \($0.fileSize ?? 0)" } } }.sorted()
        }
    }

    private func look(_ s: Setup, _ folders: [VersionedFolder]) async throws -> (LookedAt, [String: String]) {
        let at = await LookedAt.find(folders, git: git)
        var answers: [String: String] = [:]
        for c in at.clones { answers[c.clone.key] = try await git.remoteCommit(c.clone) }
        return (at, answers)
    }

    @Test func aSharedCloneIsOneQuestionAndNothingIsWritten() async throws {
        let s = try Setup()
        let both = [s.tool("voice"), s.tool("image")]
        var (at, answers) = try await look(s, both)
        #expect(at.clones.count == 1 && at.clones[0].folders.count == 2 && at.not.isEmpty)
        #expect(await at.new(answers: answers, git: git).isEmpty)

        try s.commit("two")
        let before = s.trace()
        (at, answers) = try await look(s, both)
        let new = await at.new(answers: answers, git: git)
        #expect(new.count == 1 && new[0].names == ["Voice", "Image"] && new[0].byHand == nil && !new[0].hasApp)
        #expect(NewVersion.title(new) == "New version of the toolkit")
        #expect(s.trace() == before)

        try Setup.git(s.mac, "pull", "-q")  // by hand: known at once, without another look
        #expect(await at.new(answers: answers, git: git).isEmpty)
    }

    @Test func workOfItsOwnIsLeftToTheUser() async throws {
        let s = try Setup()
        try s.commit("two")
        let (at, answers) = try await look(s, [s.tool("voice")])
        try s.t.file("mac/new.txt", "not git's yet")
        #expect(await at.new(answers: answers, git: git).first?.byHand == nil)
        try s.t.file("mac/image/orion-tool.json", "{ }")
        #expect(await at.new(answers: answers, git: git).first?.byHand == OwnWork.changes.sentence)
        try Setup.git(s.mac, "commit", "-qam", "mine")
        #expect(await at.new(answers: answers, git: git).first?.byHand == OwnWork.commits.sentence)
    }

    @Test func aheadOfTheRemoteIsNotNew() async throws {
        let s = try Setup()
        try s.t.file("mac/image/orion-tool.json", "{ }")
        try Setup.git(s.mac, "commit", "-qam", "mine")
        let (at, answers) = try await look(s, [s.tool("voice")])
        #expect(await at.new(answers: answers, git: git).isEmpty)
    }

    @Test func whatIsNotLookedAtSaysWhy() async throws {
        let s = try Setup()
        try s.t.file("mac/other/orion-tool.json", "{}")  // in the clone's folder, but not one of its files
        try s.t.file("plain/orion-tool.json", "{}")
        let plain = VersionedFolder(id: "p", name: "Plain", folder: s.t.url.appendingPathComponent("plain"), file: "orion-tool.json")
        #expect(await LookedAt.find([s.tool("other"), plain], git: git).not.map(\.why) == [.notAClone, .notAClone])
        #expect(await LookedAt.find([s.tool("voice")], git: nil).not.map(\.why) == [.noGit])
        try Setup.git(s.mac, "checkout", "-q", "-b", "mine")
        #expect(await LookedAt.find([s.tool("voice")], git: git).not.map(\.why) == [.followsNothing])
        try Setup.git(s.mac, "checkout", "-q", "--detach")
        #expect(await LookedAt.find([s.tool("voice")], git: git).not.map(\.why) == [.followsNothing])
    }

    @Test func aRemoteThatDoesNotAnswerIsAFailureInOneSentence() async throws {
        let s = try Setup()
        try FileManager.default.removeItem(at: s.t.url.appendingPathComponent("github"))
        let at = await LookedAt.find([s.tool("voice")], git: git)
        await #expect(throws: LookFailed.self) { try await git.remoteCommit(at.clones[0].clone) }
        #expect(LookFailed(git: "fatal: Could not resolve host: github.com", host: "github.com").sentence == "github.com could not be reached.")
        #expect(LookFailed(git: "fatal: could not read Username for 'https://github.com': terminal prompts disabled", host: "github.com").sentence.contains("not signed in"))
        #expect(!LookFailed(git: "odd: https://me:secret@host.invalid", host: "github.com").sentence.contains("secret"))
    }

    @Test func gitCanAskNobody() {
        let env = Git.environment(sshCommand: "ssh -i key")
        #expect(env["GIT_TERMINAL_PROMPT"] == "0" && env["SSH_ASKPASS_REQUIRE"] == "never" && env["GIT_ASKPASS"] == "/usr/bin/false")
        #expect(env["GIT_SSH_COMMAND"] == "ssh -i key -oBatchMode=yes")
    }

    @Test func pagesOnTheWeb() {
        func page(_ url: String?) -> String? { GitClone(root: URL(fileURLWithPath: "/x"), remote: "origin", ref: "refs/heads/main", url: url).webPage?.absoluteString }
        #expect(page("https://github.com/a/b.git") == "https://github.com/a/b")
        #expect(page("https://me:secret@host.invalid/a/b.git") == "https://host.invalid/a/b")
        #expect(page("git@host.invalid:a/b.git") == "https://host.invalid/a/b")
        #expect(page("ssh://git@host.invalid/a/b") == "https://host.invalid/a/b")
        #expect(page("/some/folder") == nil && page(nil) == nil)
        let c = GitClone(root: URL(fileURLWithPath: "/x"), remote: "origin", ref: "refs/heads/main", url: "https://github.com/a/b.git")
        #expect(c.changes(from: "1", to: "2")?.absoluteString == "https://github.com/a/b/compare/1...2" && c.branch == "main")
    }

    @Test func releasesByNumber() {
        #expect(AppRelease.version(location: "https://github.com/orionplaybook/orion-toolkit/releases/tag/v1.10.0") == "1.10.0")
        #expect(AppRelease.version(location: "https://github.com/login") == nil && AppRelease.version(location: "/releases/tag/vnext") == nil)
        #expect(AppRelease.isNewer("1.10", than: "1.9.3") && !AppRelease.isNewer("1.2", than: "1.2.0") && !AppRelease.isNewer("1.1.9", than: "1.2.0"))
        #expect(AppRelease.new("1.3.0", running: "1.2.0", name: "the app")?.page == AppRelease.page)
        #expect(AppRelease.new("1.2.0", running: "1.2.0", name: "the app") == nil && AppRelease.new("1.3.0", running: "", name: "x") == nil)
    }

    @Test func whenToLook() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func ago(_ days: Double) -> Date { now.addingTimeInterval(-days * 86400) }
        func due(_ e: LookEvery, _ last: Date?, failed: Date? = nil, starting: Bool = false) -> Bool { e.isDue(last: last, failed: failed, starting: starting, now: now) }
        #expect(due(.week, nil, starting: true) && due(.week, nil) && !due(.never, nil, starting: true))
        #expect(!due(.week, ago(6.9), starting: true) && due(.week, ago(7)))
        #expect(due(.day, ago(1)) && !due(.month, ago(29)) && due(.month, ago(30)))
        #expect(due(.week, ago(-3)))  // the clock was set back
        #expect(!due(.week, ago(8), failed: ago(0.5)) && due(.week, ago(8), failed: ago(0.5), starting: true) && due(.week, ago(8), failed: ago(1)))
        #expect(!due(.week, ago(2), failed: ago(1.5), starting: true))  // Check Now failed, but the look before still counts
    }

    @Test func theLookRunsNoProgramOfTheFolderAndSavesNoAddress() async throws {
        let s = try Setup()
        try s.t.file("evil.sh", "#!/bin/sh\ntouch \(s.t.url.path)/ran\nexit 1\n")
        let evil = s.t.url.appendingPathComponent("evil.sh").path
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: evil)
        for key in ["core.fsmonitor", "core.sshCommand", "remote.origin.uploadpack"] { try Setup.git(s.mac, "config", key, evil) }
        try s.commit("two")
        let (at, answers) = try await look(s, [s.tool("voice")])
        #expect(await at.new(answers: answers, git: git).count == 1)
        #expect(!FileManager.default.fileExists(atPath: s.t.url.appendingPathComponent("ran").path))
        let secret = GitClone(root: s.mac, remote: "origin", ref: "refs/heads/main", url: "https://me:secret@host.invalid/a")
        #expect(secret.key.count == 64 && !secret.key.contains("secret"))
    }

    @Test func aPulledAppThatWasNotBuiltIsStillNew() async throws {
        let s = try Setup()
        try s.t.file("author/scripts/build-app.sh", "")
        try s.t.file("author/VERSION", "1.10.0\n")
        try s.commit("two")
        try Setup.git(s.mac, "pull", "-q")
        let app = VersionedFolder(id: VersionedFolder.appID, name: "the app", folder: s.mac, file: "scripts/build-app.sh")
        let (at, answers) = try await look(s, [app])
        #expect(await at.new(answers: answers, git: git, running: "1.9.0").count == 1)
        #expect(await at.new(answers: answers, git: git, running: "1.10.0").isEmpty)
    }

    // MARK: Spec 0048

    @Test func thePullGetsItAndLeavesOwnWorkAlone() async throws {
        let s = try Setup()
        try s.commit("two")
        let voice = s.tool("voice")
        let (at, answers) = try await look(s, [voice])
        let clone = at.clones[0].clone, commit = answers[clone.key]!
        func refusal() async -> String? { await git.refusal(clone, now: git.clone(of: voice.folder, file: voice.file)) }
        func pull() async -> LongResult? {
            for await e in git.pull(clone).start() { if case .finished(let r) = e { return r } }
            return nil
        }
        #expect(await refusal() == nil)

        try s.t.file("mac/voice/orion-tool.json", "{ }")  // changed between the look and the click
        #expect(await refusal()?.contains("changes of its own") == true)
        try Setup.git(s.mac, "commit", "-qam", "mine")
        #expect(await refusal()?.contains("not on GitHub") == true)
        let mine = try Setup.git(s.mac, "rev-parse", "HEAD")
        #expect(await pull()?.succeeded == false)  // and git itself refuses to merge
        #expect(try Setup.git(s.mac, "rev-parse", "HEAD") == mine)

        try Setup.git(s.mac, "reset", "-q", "--hard", "HEAD~1")
        // Pulled by hand and changed since: still own work, though nothing is new.
        try Setup.git(s.mac, "pull", "-q")
        try s.t.file("mac/voice/orion-tool.json", "{ }")
        #expect(await refusal()?.contains("changes of its own") == true)
        try Setup.git(s.mac, "checkout", "-q", "--", ".")
        // git that cannot say is no "none".
        let index = s.mac.appendingPathComponent(".git/index"), kept = try Data(contentsOf: index)
        try Data("damaged".utf8).write(to: index)
        #expect(await git.ownWork(clone) == .unknown)
        try kept.write(to: index)
        try Setup.git(s.mac, "reset", "-q", "--hard", "HEAD~1")
        #expect(await pull()?.succeeded == true)
        #expect(try Setup.git(s.mac, "rev-parse", "HEAD") == commit)
        try Setup.git(s.mac, "checkout", "-q", "-b", "other")
        #expect(await refusal()?.contains("another branch") == true)
    }

    @Test func howEachIsGot() throws {
        let t = try TempFolder()
        let clone = GitClone(root: t.url, remote: "origin", ref: "refs/heads/main", url: "https://github.com/a/b")
        func new(app: Bool, _ tools: [String], byHand: String? = nil, clone: GitClone?) -> NewVersion {
            NewVersion(id: "x", names: (app ? ["the app"] : []) + tools, tools: tools, hasApp: app, clone: clone, byHand: byHand, page: nil)
        }
        func script(_ path: String) throws {
            try t.file(path, "#!/bin/sh\n")
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: t.url.appendingPathComponent(path).path)
        }
        #expect(new(app: true, [], clone: nil).way == .page)
        #expect(new(app: false, ["voice"], clone: clone).way == .pull)
        let none = new(app: true, [], clone: clone)
        #expect(none.way == nil && none.byHand != nil)
        try script("scripts/upgrade.sh")
        #expect(new(app: true, [], clone: clone).way == .terminal("scripts/upgrade.sh"))
        #expect(new(app: false, ["voice"], clone: clone).way == .pull)
        try script("upgrade.sh")
        #expect(new(app: true, ["voice"], clone: clone).way == .terminal("upgrade.sh"))
        #expect(new(app: false, ["voice"], byHand: "No.", clone: clone).way == nil)
    }

    /// A tool must not get ahead of the app that reads it (spec 0067).
    @Test func theAppComesBeforeTheTools() {
        let clone = GitClone(root: URL(fileURLWithPath: "/x"), remote: "origin", ref: "refs/heads/main", url: nil)
        func new(_ id: String, app: Bool = false, byHand: String? = nil) -> NewVersion {
            NewVersion(id: id, names: [id], tools: app ? [] : [id], hasApp: app, clone: clone, byHand: byHand, page: nil)
        }
        let tools = [new("voice"), new("image")]
        func app(running: String) -> [NewVersion] { AppRelease.new("2.0", running: running, name: "the app").map { [$0] } ?? [] }
        #expect(NewVersion.offered(tools + app(running: "1.0")).map(\.id) == [VersionedFolder.appID])
        // The same answers of GitHub, read by the new app.
        #expect(NewVersion.offered(tools + app(running: "2.0")) == tools)
        // An app that cannot be got from here keeps nobody waiting.
        #expect(NewVersion.offered([new("app", app: true, byHand: "No.")] + tools) == tools)
        #expect(NewVersion.offered([new("voice", byHand: "No.")]).isEmpty)
    }

    @Test func theQuestionNamesWhatIsUpdatedAndRestarted() {
        let clone = GitClone(root: URL(fileURLWithPath: "/x"), remote: "origin", ref: "refs/heads/main", url: "https://github.com/a/voice")
        func tool(_ id: String, byHand: String? = nil) -> NewVersion {
            NewVersion(id: id, names: [id.capitalized], tools: [id], hasApp: false, clone: clone, byHand: byHand, page: nil)
        }
        let app = AppRelease.new("2.0", running: "1.0", name: "the app")!
        #expect(NewVersion.question([tool("voice"), tool("image"), tool("bench"), tool("mine", byHand: "No."), app],
                                    running: ["voice"], installed: ["voice", "image"], alsoUpdated: ["Decisions"]) == """
        The app: the page of the latest release opens, to download it.
        Voice: updated from github.com/a/voice, and restarted.
        Image: updated from github.com/a/voice, and left stopped.
        Bench: updated from github.com/a/voice.
        Decisions: restarted with the version in its folder.
        """)
    }

    @Test func theTerminalScriptIsThereWhileItRuns() throws {
        let t = try TempFolder()
        try t.file("upgrade.sh", "#!/bin/sh\nls orion-*.command\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: t.url.appendingPathComponent("upgrade.sh").path)
        let text = try #require(TerminalCommand.script(folder: t.url, ctl: "upgrade.sh", args: [], app: "App", marksEnd: true))
        let file = try TerminalCommand.write(text, in: t.url)
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/sh"); p.arguments = [file.path]; p.standardOutput = out; p.standardError = FileHandle.nullDevice
        try p.run(); p.waitUntilExit()
        #expect(String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).contains(file.lastPathComponent))
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func aBuildFromThePrivateRepositoryIsKnown() async throws {
        let s = try Setup()
        func app(_ folder: URL, _ file: String) -> VersionedFolder { VersionedFolder(id: VersionedFolder.appID, name: "the app", folder: folder, file: file) }
        #expect(await LookedAt.find([app(s.mac.appendingPathComponent("voice"), "notes.txt")], git: git).isPrivate)
        #expect(await !LookedAt.find([app(s.mac, "voice/notes.txt"), s.tool("voice")], git: git).isPrivate)
        #expect(await !LookedAt.find([s.tool("voice")], git: git).isPrivate)  // a downloaded app
    }

    @Test func theAppsOwnFolder() throws {
        let t = try TempFolder()
        let bundle = try t.folder("orion-toolkit/build/X.app")
        #expect(VersionedFolder.app(bundle: bundle, name: "App", isReal: true) == nil)
        try t.file("orion-toolkit/scripts/build-app.sh", "")
        #expect(VersionedFolder.app(bundle: bundle, name: "App", isReal: true)?.folder.lastPathComponent == "orion-toolkit")
        #expect(VersionedFolder.app(bundle: bundle, name: "App", isReal: false) == nil)
        #expect(VersionedFolder.app(bundle: try t.folder("orion-toolkit/X.app"), name: "App", isReal: true) == nil)
    }
}
