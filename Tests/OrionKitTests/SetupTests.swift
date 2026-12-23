import Foundation
import Testing
@testable import OrionKit

/// Spec 0013. Every command runs on fake tools in temporary folders, and Get clones a local git
/// repository: nothing reaches a real tool or the network.
@Suite struct SetupTests {

    // MARK: Lines

    @Test func linesEndAtNewlineCarriageReturnOrBoth() {
        var s = LineSplitter()
        #expect(s.feed(Data("a\nb\rc\r\nd".utf8)) == ["a", "b", "c"])
        #expect(s.feed(Data("e\n".utf8)) == ["de"])
        #expect(s.flush() == [])
    }

    @Test func crThenLfAcrossTwoReadsIsOneLineEnd() {
        var s = LineSplitter()
        #expect(s.feed(Data("x\r".utf8)) == ["x"])
        #expect(s.feed(Data("\ny\n".utf8)) == ["y"])
    }

    @Test func multibyteCharacterSplitAcrossReads() {
        var s = LineSplitter()
        let bytes = Array("é\n".utf8)  // é is two bytes
        #expect(s.feed(Data(bytes[0..<1])) == [])
        #expect(s.feed(Data(bytes[1...])) == ["é"])
    }

    @Test func flushGivesTheLastLineWithoutEnd() {
        var s = LineSplitter()
        _ = s.feed(Data("tail".utf8))
        #expect(s.flush() == ["tail"])
    }

    /// The file that says "installed" is there long before the install ends.
    @Test func anUnfinishedInstallIsNotAnInstalledTool() throws {
        let t = try TempFolder()
        let manifest = try JSONDecoder().decode(ToolManifest.self, from: Data(#"{"contract": 1, "id": "a", "name": "A", "summary": "s", "kind": "cli", "repository": "https://x.test", "ctl": "ctl", "features": ["status"]}"#.utf8))
        let tool = DiscoveredTool(id: "a", known: nil, presence: .ready(folder: t.url, manifest: manifest, installed: true))
        #expect(tool.withUnfinishedInstall.presence == .ready(folder: t.url, manifest: manifest, installed: false))
        let missing = DiscoveredTool(id: "a", known: nil, presence: .notFound(looked: []))
        #expect(missing.withUnfinishedInstall == missing)
    }

    @Test func aNewerDownloadFigureTakesThePlaceOfTheLast() {
        #expect(DownloadProgress.fraction("  43% of 9.1 GB") == 0.43)
        for other in ["43%", "Model 1 of 3: a/b", "143% of 9.1 GB", "about 43% of 9.1 GB", ""] {
            #expect(DownloadProgress.fraction(other) == nil)
        }
        var lines: [String] = []
        for l in ["Model 1 of 2: a", "  1% of 2.0 GB", "  9% of 2.0 GB", "  ok (2.0 GB)", "  5% of 3.0 GB"] {
            DownloadProgress.append(l, to: &lines)
        }
        #expect(lines == ["Model 1 of 2: a", "  9% of 2.0 GB", "  ok (2.0 GB)", "  5% of 3.0 GB"])
    }

    // MARK: Long commands

    func script(_ t: TempFolder, _ body: String) throws -> URL {
        try t.file("tool/run.sh", "#!/bin/sh\n" + body, executable: true)
    }

    func collect(_ command: LongCommand, limit: Double? = nil, onStart: ((LongCommand) -> Void)? = nil)
        async -> (lines: [String], result: LongResult?) {
        var lines: [String] = []
        var result: LongResult?
        let events = command.start(limit: limit)
        onStart?(command)
        for await event in events {
            switch event {
            case .line(let l): lines.append(l)
            case .finished(let r): result = r
            }
        }
        return (lines, result)
    }

    @Test func outputComesLineByLineInOrder() async throws {
        let t = try TempFolder()
        let s = try script(t, "echo one; echo two >&2; printf 'three'; exit 3")
        let (lines, result) = await collect(LongCommand(executable: s, arguments: [], folder: s.deletingLastPathComponent()))
        #expect(lines == ["one", "two", "three"])
        #expect(result == LongResult(exitCode: 3, stopped: false, timedOut: false, couldNotStart: nil))
    }

    @Test func runsWithNoColorAndTheToolsPath() async throws {
        let t = try TempFolder()
        let s = try script(t, #"echo "NO_COLOR=$NO_COLOR"; case ":$PATH:" in *:/opt/homebrew/bin:*) echo brew-path;; esac; pwd"#)
        let folder = s.deletingLastPathComponent()
        let (lines, result) = await collect(LongCommand(executable: s, arguments: [], folder: folder))
        #expect(lines.prefix(2) == ["NO_COLOR=1", "brew-path"])
        #expect(lines.last.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }
                == folder.resolvingSymlinksInPath().path)
        #expect(result?.succeeded == true)
    }

    @Test func stopSendsSigtermAndTheCommandEndsCleanly() async throws {
        let t = try TempFolder()
        let s = try script(t, "trap 'echo bye; exit 0' TERM; echo started; while true; do sleep 0.1; done")
        let command = LongCommand(executable: s, arguments: [], folder: s.deletingLastPathComponent())
        let events = command.start()
        var lines: [String] = []
        var result: LongResult?
        for await event in events {
            switch event {
            case .line(let l):
                lines.append(l)
                if l == "started" { command.stop() }
            case .finished(let r): result = r
            }
        }
        #expect(lines == ["started", "bye"])
        #expect(result?.stopped == true && result?.timedOut == false)
    }

    @Test func aCommandIgnoringSigtermIsKilledAfterTheGrace() async throws {
        let t = try TempFolder()
        let s = try script(t, "trap '' TERM; echo started; while true; do sleep 0.1; done")
        let command = LongCommand(executable: s, arguments: [], folder: s.deletingLastPathComponent(), grace: 0.5)
        let start = Date()
        var result: LongResult?
        for await event in command.start() {
            if case .line("started") = event { command.stop() }
            if case .finished(let r) = event { result = r }
        }
        #expect(result?.stopped == true)
        #expect(Date().timeIntervalSince(start) < 5)
    }

    @Test func theTimeLimitStopsItAsTimedOut() async throws {
        let t = try TempFolder()
        let s = try script(t, "sleep 30")
        let (_, result) = await collect(LongCommand(executable: s, arguments: [], folder: s.deletingLastPathComponent(), grace: 0.5),
                                        limit: 0.5)
        #expect(result?.timedOut == true && result?.stopped == false && result?.succeeded == false)
    }

    @Test func aMissingExecutableIsASentence() async throws {
        let t = try TempFolder()
        let (_, result) = await collect(LongCommand(executable: t.url.appendingPathComponent("nothere"),
                                                    arguments: [], folder: t.url))
        #expect(result?.exitCode == nil && result?.couldNotStart != nil)
    }

    // MARK: Prerequisites

    func facts(macOS: Int = 26, arch: String = "arm64", commands: [String: String] = [:],
               clt: Bool = true, free: Int64? = 50_000_000_000) -> MachineFacts {
        MachineFacts(macOS: OperatingSystemVersion(majorVersion: macOS, minorVersion: 0, patchVersion: 0),
                     arch: arch, commands: commands, commandLineTools: clt, freeBytes: free)
    }

    func requires(_ json: String) throws -> ToolManifest.Requires {
        try JSONDecoder().decode(ToolManifest.Requires.self, from: Data(json.utf8))
    }

    @Test func everythingMet() throws {
        let r = try requires(#"{"macos": "14.0", "arch": "arm64", "commands": ["ffmpeg"]}"#)
        let list = Prerequisites.check(r, facts: facts(commands: ["ffmpeg": "/opt/homebrew/bin"]))
        #expect(list.map(\.id) == ["macos", "arch", "command-line-tools", "command.ffmpeg", "disk"])
        #expect(list.allSatisfy { $0.met })
        #expect(Prerequisites.firstProblem(list) == nil)
    }

    @Test func oldMacosAndIntelAreNamed() throws {
        let r = try requires(#"{"macos": "26.1", "arch": "arm64"}"#)
        let list = Prerequisites.check(r, facts: facts(macOS: 26, arch: "x86_64"))
        #expect(list.filter { !$0.met }.map(\.id) == ["macos", "arch"])
        #expect(Prerequisites.firstProblem(list) == "Missing first: macOS 26.1 or later")
    }

    @Test func aMissingCommandGetsBrewOrTheWayToBrew() throws {
        let r = try requires(#"{"commands": ["ffmpeg"]}"#)
        let withBrew = Prerequisites.check(r, facts: facts(commands: ["brew": "/opt/homebrew/bin"]))
        #expect(withBrew[1].met == false && withBrew[1].command == "brew install ffmpeg")
        #expect(withBrew[1].link?.host == "ffmpeg.org")
        let noBrew = Prerequisites.check(r, facts: facts())
        #expect(noBrew[1].link?.host == "brew.sh")
    }

    @Test func gitInUsrBinNeedsTheCommandLineTools() throws {
        let r = try requires(#"{"commands": ["git"]}"#)
        let without = Prerequisites.check(r, facts: facts(commands: ["git": "/usr/bin"], clt: false))
        #expect(without[1].met == false && without[1].command == "xcode-select --install")
        let with = Prerequisites.check(r, facts: facts(commands: ["git": "/usr/bin"], clt: true))
        #expect(with[1].met)
        let homebrewGit = Prerequisites.check(r, facts: facts(commands: ["git": "/opt/homebrew/bin"], clt: false))
        #expect(homebrewGit[1].met)
    }

    /// Spec 0021: whatever the manifest lists, an install waits for them.
    @Test func everyInstallNeedsTheCommandLineTools() throws {
        for r in [nil, try requires(#"{"arch": "arm64"}"#)] {
            #expect(Prerequisites.firstProblem(Prerequisites.check(r, facts: facts(clt: false))) == "Missing first: Apple's Command Line Tools")
        }
        let t = try TempFolder()
        #expect(!CommandLineTools.complete(at: "") && !CommandLineTools.complete(at: t.url.path))
        try t.file("usr/bin/git", "", executable: true)
        #expect(!CommandLineTools.complete(at: t.url.path))  // Apple's installer is half-way
        try t.file("usr/bin/python3", "", executable: true)
        #expect(CommandLineTools.complete(at: t.url.path))
    }

    @Test func tooLittleFreeSpace() {
        let list = Prerequisites.check(nil, facts: facts(free: 3_000_000_000))
        #expect(list.map(\.id) == ["command-line-tools", "disk"] && list[1].met == false)
        #expect(list[1].fix == "Only 3 GB free on this disk. Free some space first.")
    }

    // MARK: Install

    func fakeTool(_ t: TempFolder, install: String) throws -> (URL, ToolManifest) {
        let folder = try t.folder("fake-tool")
        try t.file("fake-tool/orion-tool.json", manifestJSON())
        try t.file("fake-tool/fakectl", "#!/bin/sh\necho ok\n", executable: true)
        try t.file("fake-tool/scripts/install.sh", "#!/bin/sh\n" + install, executable: true)
        guard case .ready(_, let m, _) = ToolDiscovery.presence(at: folder) else {
            Issue.record("fake tool not ready"); throw CancellationError()
        }
        return (folder, m)
    }

    @Test func installRunsTheScriptAndInstalledWhenDecides() async throws {
        let t = try TempFolder()
        let (folder, m) = try fakeTool(t, install: "echo installing; mkdir -p .venv && touch .venv/ok")
        #expect(!InstallTool.isInstalled(folder: folder, manifest: m))
        #expect(InstallTool.problem(folder: folder, manifest: m, prerequisites: []) == nil)
        let (lines, result) = await collect(try #require(InstallTool.command(folder: folder, manifest: m)))
        #expect(lines == ["installing"] && result?.succeeded == true)
        #expect(InstallTool.isInstalled(folder: folder, manifest: m))
    }

    @Test func exitZeroWithoutTheMarkerIsNotInstalled() async throws {
        let t = try TempFolder()
        let (folder, m) = try fakeTool(t, install: "exit 0")
        _ = await collect(try #require(InstallTool.command(folder: folder, manifest: m)))
        #expect(!InstallTool.isInstalled(folder: folder, manifest: m))
    }

    @Test func installGreyedOutForAMissingScriptOrPrerequisite() throws {
        let t = try TempFolder()
        let (folder, m) = try fakeTool(t, install: "exit 0")
        let missing = Prerequisite(id: "command.ffmpeg", title: "`ffmpeg`", met: false, fix: "x", command: nil, link: nil)
        #expect(InstallTool.problem(folder: folder, manifest: m, prerequisites: [missing]) == "Missing first: ffmpeg")
        try FileManager.default.removeItem(at: folder.appendingPathComponent("scripts/install.sh"))
        #expect(InstallTool.problem(folder: folder, manifest: m, prerequisites: [])
                == "scripts/install.sh is missing or cannot be run.")
    }

    // MARK: Get

    func git(_ args: [String], in folder: URL) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = ["git", "-c", "user.name=test", "-c", "user.email=test@example.invalid",
                       "-c", "init.defaultBranch=main"] + args
        p.currentDirectoryURL = folder
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        if p.terminationStatus != 0 { throw CocoaError(.fileWriteUnknown) }
    }

    @Test func getClonesALocalRepositoryIntoTheToolsFolder() async throws {
        let real = MachineFacts.read(commands: [], folder: nil)
        try #require(real.has("git"), "git is needed for this test")
        let t = try TempFolder()
        let source = try t.folder("source")
        try t.file("source/orion-tool.json", manifestJSON())
        try git(["init", "-q"], in: source)
        try git(["add", "."], in: source)
        try git(["commit", "-q", "-m", "first"], in: source)
        try git(["clone", "-q", "--bare", "source", "remote.git"], in: t.url)
        let known = KnownTool(id: "fake", name: "Fake", folder: "fake-tool",
                              repository: t.url.appendingPathComponent("remote"), summary: "", symbol: "star")
        let toolsFolder = try t.folder("tools")
        #expect(GetTool.problem(known, toolsFolder: toolsFolder, facts: real) == nil)
        let (_, result) = await collect(try #require(GetTool.command(known, toolsFolder: toolsFolder, facts: real)))
        #expect(result?.succeeded == true)
        let target = GetTool.target(known, in: toolsFolder)
        #expect(FileManager.default.fileExists(atPath: target.appendingPathComponent("orion-tool.json").path))
        #expect(GetTool.problem(known, toolsFolder: toolsFolder, facts: real) == "\(target.path) already exists.")
        // And discovery finds it there.
        let tools = ToolDiscovery(searchRoots: [], catalog: [known], toolsFolder: toolsFolder).discover()
        guard case .ready(let folder, _, _) = tools[0].presence else { Issue.record("not found"); return }
        #expect(folder.standardizedFileURL.path == target.standardizedFileURL.path)
    }

    @Test func getNeedsGit() {
        let known = KnownTool(id: "fake", name: "Fake", folder: "fake-tool",
                              repository: URL(string: "https://example.invalid/fake")!, summary: "", symbol: "star")
        let noGit = facts(commands: ["git": "/usr/bin"], clt: false)
        #expect(GetTool.problem(known, toolsFolder: URL(fileURLWithPath: NSTemporaryDirectory()), facts: noGit)?
            .hasPrefix("git is missing") == true)
        #expect(GetTool.command(known, toolsFolder: URL(fileURLWithPath: "/x"), facts: facts()) == nil)
    }

    @Test func foldersNextToTheAppWinOverTheToolsFolder() throws {
        let t = try TempFolder()
        try t.file("near/fake-tool/orion-tool.json", manifestJSON())
        try t.file("tools/fake-tool/orion-tool.json", manifestJSON())
        let known = KnownTool(id: "fake", name: "Fake", folder: "fake-tool",
                              repository: URL(string: "https://example.invalid/fake")!, summary: "", symbol: "star")
        let tools = ToolDiscovery(searchRoots: [t.url.appendingPathComponent("near")], catalog: [known],
                                  toolsFolder: t.url.appendingPathComponent("tools")).discover()
        #expect(tools[0].presence.folder?.path.contains("/near/") == true)
    }
}
