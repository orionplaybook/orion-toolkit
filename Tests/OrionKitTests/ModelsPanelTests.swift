import Foundation
import Testing
@testable import OrionKit

private func models(_ json: String) throws -> ToolModels { try JSONDecoder().decode(ToolModels.self, from: Data(json.utf8)) }
private func candidates(_ json: String) throws -> [ModelCandidates.Candidate] {
    try JSONDecoder().decode(ModelCandidates.self, from: Data(json.utf8)).candidates
}
private func manifest(_ features: [String]) throws -> ToolManifest {
    try JSONDecoder().decode(ToolManifest.self, from: Data(manifestJSON(features: features).utf8))
}

/// The Models tab (spec 0020).
@Suite struct ModelsPanelTests {
    let list = """
    {"models": [{"name": "z-image", "kind": "image", "default": true, "repo": "org/z", "licence": "mit", "size_gb": 11.2,
                 "aliases": ["z"], "removable": false},
                {"name": "ernie", "kind": "image", "default": false, "repo": "org/ernie", "removable": true}],
     "unused": [{"repo": "org/old", "size_gb": 3.5}]}
    """

    @Test func readsTheNewFields() throws {
        let m = try models(list)
        #expect(m.models[0].repo == "org/z" && m.models[0].removable == false && m.models[1].removable == true)
        #expect(m.unused == [.init(repo: "org/old", sizeGB: 3.5)])
        // A tool that says nothing about them still works, and offers no removal.
        let old = try models(#"{"models": [{"name": "a", "kind": "stt", "default": true}]}"#)
        #expect(old.unused == nil && old.models[0].removable == nil)
    }

    @Test func onlyAToolThatCanChangeItsModelsHasTheTab() throws {
        #expect(ModelsPanel.applies(to: try manifest(["status", "models", "models.remove"])))
        #expect(ModelsPanel.applies(to: try manifest(["status", "models", "models.default"])))
        #expect(!ModelsPanel.applies(to: try manifest(["status", "models"])))
        #expect(!ModelsPanel.applies(to: try manifest(["status", "models.add"])))
    }

    @Test func chatModelsTheToolNeverUsesAreLeftOut() throws {
        let m = try models("""
        {"models": [{"name": "clef", "kind": "decision", "default": true, "used_by": ["decide"]},
                    {"name": "chat", "kind": "llm", "default": false, "used_by": []},
                    {"name": "chat2", "kind": "llm", "default": false},
                    {"name": "main", "kind": "llm", "default": true, "used_by": []}]}
        """)
        #expect(ModelsPanel.shown(m).map(\.name) == ["clef", "chat2", "main"])
    }

    @Test func theCommands() {
        #expect(ModelsPanel.discover(search: "  ", days: nil) == ["models", "discover"])
        #expect(ModelsPanel.discover(search: "--yes", days: 30) == ["models", "discover", "--days=30", "--search=--yes"])
        #expect(ModelsPanel.add(name: "a", repo: "o/r") == ["models", "add", "a", "o/r"])
        #expect(ModelsPanel.remove(name: "a") == ["models", "remove", "a", "--yes"])
        #expect(ModelsPanel.clean == ["models", "clean", "--yes"])
    }

    @Test func onlyAModelInThisMacsMemoryCanBeUnloaded() throws {
        let m = try models("""
        {"models": [{"name": "here", "kind": "decision", "default": true, "loaded": true, "details": {"other": 1}},
                    {"name": "there", "kind": "decision", "default": false, "loaded": true, "details": {"device": "Desk Mac"}},
                    {"name": "out", "kind": "decision", "default": false, "loaded": false},
                    {"name": "unknown", "kind": "decision", "default": false}]}
        """)
        let can = try manifest(["status", "models", "models.unload"]), cannot = try manifest(["status", "models", "models.remove"])
        #expect(m.models.filter { ModelsPanel.canUnload($0, can) }.map(\.name) == ["here"])
        #expect(!m.models.contains { ModelsPanel.canUnload($0, cannot) })
        #expect(ModelsPanel.unload(name: "a") == ["models", "unload", "a"])
    }

    @Test func onlyADownloadedModelOutOfMemoryCanBeLoaded() throws {
        let m = try models("""
        {"models": [{"name": "in", "kind": "tts", "default": true, "loaded": true, "size_gb": 1},
                    {"name": "out", "kind": "tts", "default": false, "loaded": false, "size_gb": 1},
                    {"name": "there", "kind": "tts", "default": false, "loaded": false, "size_gb": 1, "details": {"device": "Desk Mac"}},
                    {"name": "missing", "kind": "tts", "default": false, "loaded": false},
                    {"name": "stopped", "kind": "tts", "default": false, "loaded": null, "size_gb": 1}]}
        """)
        let can = try manifest(["status", "models", "models.load"]), cannot = try manifest(["status", "models", "models.unload"])
        #expect(m.models.filter { ModelsPanel.canLoad($0, can) }.map(\.name) == ["out"])
        #expect(!m.models.contains { ModelsPanel.canLoad($0, cannot) })
        #expect(ModelsPanel.load(name: "a") == ["models", "load", "a"])
    }

    /// Spec 0052.
    @Test func whatIsTheDefaultForWhatAndWhatCanBeAdded() throws {
        let m = try models("""
        {"models": [{"name": "a", "kind": "image", "default": true, "default_titles": ["new images"], "repo": "org/A-q8", "revision": "abc"},
                    {"name": "b", "kind": "image", "default": false, "default_titles": ["new images", "edits"]},
                    {"name": "c", "kind": "tts", "default": true}, {"name": "d", "kind": "tts", "default": false, "default_titles": []}],
         "available": [{"name": "up", "repo": "org/Up", "kind": "upscale", "size_gb": 7.3, "licence": null, "note": "Enlarges."}]}
        """)
        #expect(m.models.map(ModelsPanel.defaultText) == ["Default for new images", "Default for new images and edits", "Default", nil])
        #expect(m.models[0].revision == "abc" && m.available?.map(\.name) == ["up"] && m.available?[0].sizeGB == 7.3)
        #expect(ModelsPanel.page("org/A-q8")?.absoluteString == "https://huggingface.co/org/A-q8")
        #expect(ModelsPanel.page("/opt/a/model") == nil && ModelsPanel.page("plain") == nil)
        #expect(try models(#"{"models": []}"#).available == nil)
    }

    /// Spec 0039.
    @Test func renamingAndTheDefault() throws {
        let m = try models("""
        {"models": [{"name": "main", "kind": "image", "default": true, "renamable": false, "can_default": []},
                    {"name": "mine", "kind": "image", "default": false, "renamable": true,
                     "can_default": [{"for": "create", "title": "new images"}, {"for": "edit", "title": "edits"}]},
                    {"name": "talk", "kind": "tts", "default": false, "can_default": [{"title": "speech"}]},
                    {"name": "older", "kind": "tts", "default": false}]}
        """)
        let can = try manifest(["status", "models", "models.default", "models.rename"]), cannot = try manifest(["status", "models"])
        #expect(m.models.filter { ModelsPanel.canRename($0, can) }.map(\.name) == ["mine"])
        #expect(m.models.map { ModelsPanel.defaults($0, can).map(\.title) } == [[], ["new images", "edits"], ["speech"], []])
        #expect(!m.models.contains { ModelsPanel.canRename($0, cannot) || !ModelsPanel.defaults($0, cannot).isEmpty })
        #expect(ModelsPanel.rename(name: "a", to: "b") == ["models", "rename", "a", "b"])
        #expect(ModelsPanel.makeDefault(name: "a", for: .init(use: "edit", title: "edits")) == ["models", "default", "a", "--for", "edit"])
        #expect(ModelsPanel.makeDefault(name: "a", for: .init(use: nil, title: "speech")) == ["models", "default", "a"])
    }

    @Test func names() throws {
        #expect(ModelsPanel.proposedName("org/Flux2-Klein-4b-mflux-q6", taken: []) == "flux2-klein-4b-q6")
        #expect(ModelsPanel.proposedName("org/Qwen3.5_TTS-GGUF", taken: []) == "qwen3-5-tts")
        #expect(ModelsPanel.proposedName("org/mlx", taken: []) == "model")
        #expect(ModelsPanel.proposedName("org/a", taken: ["a", "a-2"]) == "a-3")
        #expect(ModelsPanel.taken(try models(list)) == ["z-image", "z", "ernie"])
        #expect(ModelsPanel.nameProblem("fine_1-a", taken: []) == nil)
        for bad in ["", "-a", "a b", "a/b", "é", String(repeating: "a", count: 65)] {
            #expect(ModelsPanel.nameProblem(bad, taken: []) != nil, "\(bad)")
        }
        #expect(ModelsPanel.nameProblem("z", taken: ["z"]) == "There is already a model with this name.")
        // Whatever the repository is called, the proposed name can be used.
        for repo in ["o/--", "o/é-x", "o/" + String(repeating: "long-", count: 30), "o/_x"] {
            #expect(ModelsPanel.nameProblem(ModelsPanel.proposedName(repo, taken: []), taken: []) == nil, "\(repo)")
        }
    }

    @Test func whatIsAlreadyThere() throws {
        let c = try candidates("""
        {"candidates": [{"repo": "org/ernie", "kind": "image", "details": {"configured": true}},
                        {"repo": "org/new", "kind": "image", "supported": false, "size_gb": 0.05},
                        {"repo": "org/gone", "kind": "image", "details": {"configured": true}}]}
        """)
        let m = try models(list)
        #expect(c.map { ModelsPanel.has($0, in: m) } == [true, false, false])  // the list knows better than an older search
        #expect(c.map { ModelsPanel.has($0, in: nil) } == [true, false, true])
        #expect(c[1].supported == false && ModelsPanel.gb(c[1].sizeGB) == "under 0.1 GB" && ModelsPanel.gb(nil) == nil)
        #expect(c[0].page?.absoluteString == "https://huggingface.co/org/ernie")
    }

    @Test func whatTheToolCannotRunComesLast() throws {
        let c = try candidates("""
        {"candidates": [{"repo": "o/no", "kind": "image", "supported": false}, {"repo": "o/yes", "kind": "image", "supported": true},
                        {"repo": "o/maybe", "kind": "tts"}]}
        """)
        #expect(ModelsPanel.results(c, kind: "").map(\.repo) == ["o/yes", "o/maybe", "o/no"])
        #expect(ModelsPanel.results(c, kind: "image").map(\.repo) == ["o/yes", "o/no"])
    }

    @Test func theReasonIsTheToolsOwnSentence() {
        #expect(ModelsPanel.reason(in: ["Downloading", "fakectl: note: slow", "error: not enough space"], ctl: "fakectl") == "Not enough space.")
        #expect(ModelsPanel.reason(in: ["fakectl: it is the default model.", ""], ctl: "fakectl") == "It is the default model.")
        #expect(ModelsPanel.reason(in: ["Downloading"], ctl: "fakectl") == nil)
    }
}

/// Updates and the weekly update (spec 0024).
@Suite struct UpdatesTests {
    @Test func versionsAToolRunsOnAndThoseItsUpdatesLeaveAlone() throws {
        func status(_ extra: String) throws -> ToolStatus {
            try JSONDecoder().decode(ToolStatus.self, from: Data(#"{"installed": true, "running": false, "message": "Stopped."\#(extra)}"#.utf8))
        }
        #expect(try status("").runsOnLine == nil)
        #expect(try status(#", "runs_on": []"#).runsOnLine == nil)
        #expect(try status(#", "runs_on": [{"name": "Python", "version": "3.14.11"}, {"name": "MLX", "version": "0.32.5"}]"#).runsOnLine
                == "Python 3.14.11 · MLX 0.32.5")

        let python = #"{"what": "runtime", "name": "Python", "current": "3.14.11", "available": "3.15.3", "released": "2026-12-12"}"#
        let spacy = #"{"what": "package", "name": "spacy", "available": "4.0.1"}"#
        func held(_ items: String) throws -> [HeldVersion]? {
            try JSONDecoder().decode(AutoUpdate.self, from: Data(#"{"enabled": false, "held": [\#(items)]}"#.utf8)).held
        }
        #expect(HeldVersion.sentence(nil) == nil)
        #expect(HeldVersion.sentence(try held("")) == nil)
        #expect(HeldVersion.sentence(try held(python)) == "Python 3.15.3 is available")
        #expect(HeldVersion.sentence(try held(python + "," + spacy)) == "Python 3.15.3 and spacy 4.0.1 are available")
        let check = try JSONDecoder().decode(UpdateCheck.self, from: Data(#"{"changes": [], "waiting": [], "held": [\#(python)]}"#.utf8))
        #expect(check.held?.count == 1 && check.upToDate)
        // A tool that says nothing about it.
        #expect(try JSONDecoder().decode(AutoUpdate.self, from: Data(#"{"enabled": false}"#.utf8)).held == nil)
    }

    @Test func whatACheckSays() throws {
        let c = try JSONDecoder().decode(UpdateCheck.self, from: Data("""
        {"changes": [{"what": "package", "name": "mlx", "old": "0.40.0", "new": "0.41.0", "released": "2026-12-01"},
                     {"what": "model", "name": "org/m", "old": "0123456789abcdef", "new": "fedcba9876543210"},
                     {"what": "package", "name": "a", "old": null, "new": "1.0"},
                     {"what": "package", "name": "b", "old": "1.0", "new": null}], "waiting": []}
        """.utf8))
        #expect(c.changes.map(\.versions) == ["0.40.0 → 0.41.0", "01234567 → fedcba98", "new, 1.0", "removed"])
        #expect(!c.upToDate)
        #expect(UpdateCheck(changes: [], waiting: c.changes, problems: nil, note: nil).upToDate)
        #expect(!UpdateCheck(changes: [], waiting: [], problems: ["no network"], note: nil).upToDate)
    }

    @Test func howTheLastUpdateEnded() throws {
        func last(_ result: String, _ extra: String = "") throws -> AutoUpdate.Last {
            let j = #"{"enabled": true, "weekday": "sun", "time": "03:00", "last": {"finished": "2026-12-20T03:04:05-05:00", "result": "\#(result)", "ok": true\#(extra)}}"#
            return try #require(try JSONDecoder().decode(AutoUpdate.self, from: Data(j.utf8)).last)
        }
        #expect(try last("updated", #", "changed": 1"#).sentence == "Updated, 1 change")
        #expect(try last("rolled-back").sentence == "Failed; the previous versions are back")
        #expect(try last("something-new").sentence == "Something new")
        #expect(try last("updated").date == ISO8601DateFormatter().date(from: "2026-12-20T08:04:05Z"))
        #expect(AutoUpdate.enable(weekday: "mon", time: "04:30") == ["autoupdate", "enable", "--weekday", "mon", "--time", "04:30"])
    }

    /// Going back to the version before the last update (spec 0027).
    @Test func whatGoingBackDoes() throws {
        func previous(_ extra: String) throws -> AutoUpdate.Previous? {
            try JSONDecoder().decode(AutoUpdate.self, from: Data(#"{"enabled": true\#(extra)}"#.utf8)).previous
        }
        #expect(try previous("") == nil)
        #expect(try previous(#", "previous": null"#) == nil)
        let older = try #require(try previous(#", "previous": {"saved": "2026-12-22T12:00:00-05:00", "newer": false, "changed": 14}"#))
        #expect(older.action == "Go back")
        let effect = older.effect(on: "Voice", weekly: true)
        #expect(effect.hasPrefix("14 versions change back to what they were before the update of ") && effect.contains("Voice restarts"))
        #expect(effect.contains("weekly update is turned off"))
        #expect(!older.effect(on: "Voice", weekly: false).contains("weekly"))
        let newer = try #require(try previous(#", "previous": {"saved": "2026-12-22T12:00:00-05:00", "newer": true, "changed": 1}"#))
        #expect(newer.action == "Return to newer version" && newer.effect(on: "Voice", weekly: false).hasPrefix("1 version changes, to those you left on "))
        #expect(AutoUpdate.back == ["update", "--back"])
    }

    /// An update that is stopped puts everything back first; it is never killed (spec 0024).
    @Test func aStoppedUpdateIsGivenAllTheTimeItNeeds() async throws {
        let t = try TempFolder()
        let ctl = try t.file("ctl", """
        #!/bin/sh
        trap 'sleep 2; echo restored; exit 130' TERM
        echo ready
        while :; do sleep 0.1; done
        """, executable: true)
        for (grace, restored) in [(nil, true), (0.3, false)] as [(Double?, Bool)] {
            let command = LongCommand(executable: ctl, arguments: [], folder: t.url, grace: grace)
            var lines: [String] = [], result: LongResult?
            for await event in command.start() {
                switch event {
                case .line(let l): lines.append(l); if l == "ready" { command.stop() }
                case .finished(let r): result = r
                }
            }
            #expect(lines.contains("restored") == restored && result?.stopped == true)
        }
    }
}

/// LM Studio through a fake `lms` (spec 0023).
@Suite struct LMStudioTests {
    func fake(_ t: TempFolder, server: String, ps: String = "[]", ls: String = "[]", link: String = "") throws {
        try t.file(".lmstudio/bin/lms", """
        #!/bin/sh
        echo "$*" >> "$(dirname "$0")/calls"
        case "$1" in
          server) echo '\(server)' ;;
          ps) echo '\(ps)' ;;
          ls) echo '\(ls)' ;;
          link) echo '\(link)' ;;
        esac
        """, executable: true)
    }
    let ps = #"[{"type":"llm","modelKey":"g/a","identifier":"g/a","displayName":"A","sizeBytes":1073741824,"contextLength":4096,"status":"idle","lastUsedTime":1797960278046},{"modelKey":"g/a","identifier":"g/a:2","status":"generating","sizeBytes":1073741824}]"#
    let ls = #"[{"type":"llm","modelKey":"g/b","displayName":"b","sizeBytes":5},{"type":"decision","modelKey":"g/a","displayName":"A","sizeBytes":1073741824}]"#

    @Test func notThereOrNeverOpened() async throws {
        let t = try TempFolder()
        #expect(await LMStudio.read(home: t.url, appInstalled: false, appRunning: false).state == .notInstalled)
        #expect(await LMStudio.read(home: t.url, appInstalled: true, appRunning: false).state == .neverOpened)
    }

    @Test func runningWithItsModels() async throws {
        let t = try TempFolder()
        try fake(t, server: #"{"running":true,"port":1234}"#, ps: ps, ls: ls)
        let s = await LMStudio.read(home: t.url, appInstalled: true, appRunning: true)
        #expect(s.state == .running(port: 1234))
        #expect(s.inMemory.map(\.id) == ["g/a", "g/a:2"] && s.inMemory.map(\.busy) == [false, true])
        #expect(s.onDisk.map(\.name) == ["A", "b"])
        #expect(s.summary == "2 models in memory · 2.0 GB" && s.headline == "Running")
        // Only questions were asked.
        let calls = try String(contentsOf: t.url.appendingPathComponent(".lmstudio/bin/calls"), encoding: .utf8)
        #expect(Set(calls.split(separator: "\n")) == ["server status --json", "ps --json", "ls --json", "link status --json"])
    }

    /// Spec 0031: nothing in this Mac's memory, three of the other computer's four models in its own.
    @Test func modelsOfALinkedComputerAreItsOwn() async throws {
        func m(_ key: String, _ device: String?, _ more: String = "") -> String {
            #"{"modelKey":"\#(key)","displayName":"\#(key)","sizeBytes":1073741824,"deviceIdentifier":\#(device.map { "\"\($0)\"" } ?? "null")\#(more)}"#
        }
        let ls = "[" + [m("clef", nil), m("big", nil), m("embed", nil), m("clef", "d1"), m("small", "d1"), m("mini", "d1"), m("embed", "d1")].joined(separator: ",") + "]"
        let ps = "[" + ["small", "mini", "embed"].map { m($0, "d1", #","identifier":"\#($0)","status":"idle""#) }.joined(separator: ",") + "]"
        let link = #"{"deviceIdentifier":"d0","deviceName":"Laptop","peers":[{"deviceIdentifier":"d1","deviceName":"Desk Mac"},{"deviceIdentifier":"d2","deviceName":"Phone"}]}"#
        let t = try TempFolder()
        try fake(t, server: #"{"running":true,"port":1}"#, ps: ps, ls: ls, link: link)
        let s = await LMStudio.read(home: t.url, appInstalled: true, appRunning: true)
        #expect(s.inMemory.isEmpty && s.memory == 0 && s.onDisk.map(\.name) == ["big", "clef", "embed"])
        #expect(s.linked.map(\.name) == ["Desk Mac"])
        #expect(s.linked[0].models.map(\.name) == ["clef", "embed", "mini", "small"])
        #expect(s.linked[0].models.map(\.isLoaded) == [false, true, true, true])
        #expect(s.summary == "No model in memory · 3 on another computer")
        // An `lms` that does not know the names.
        try fake(t, server: #"{"running":true,"port":1}"#, ps: ps, ls: ls, link: "error: unknown command")
        let old = await LMStudio.read(home: t.url, appInstalled: true, appRunning: true)
        #expect(old.linked.map(\.name) == ["Another computer"] && old.onDisk == s.onDisk)
    }

    @Test func offStillListsWhatIsOnTheDisk() async throws {
        let t = try TempFolder()
        try fake(t, server: #"{"running":false}"#, ls: ls)
        let s = await LMStudio.read(home: t.url, appInstalled: true, appRunning: true)
        #expect(s.state == .off && s.onDisk.count == 2 && s.summary == nil)
    }

    /// `lms` can open the app by itself, so it is not run while the app is closed.
    @Test func nothingIsRunWhileTheAppIsClosed() async throws {
        let t = try TempFolder()
        try fake(t, server: #"{"running":true}"#)
        #expect(await LMStudio.read(home: t.url, appInstalled: true, appRunning: false).state == .off)
        #expect(!FileManager.default.fileExists(atPath: t.url.appendingPathComponent(".lmstudio/bin/calls").path))
    }

    @Test func anOlderLMStudioThatHasNoJSON() async throws {
        let t = try TempFolder()
        try fake(t, server: "The server is running on port 1234.")
        #expect(await LMStudio.read(home: t.url, appInstalled: true, appRunning: true).state == .unclear(LMStudio.update))
        try fake(t, server: #"{"running":true,"port":1234}"#, ps: "No models", ls: "No models")
        #expect(await LMStudio.read(home: t.url, appInstalled: true, appRunning: true).state == .unclear(LMStudio.update))
    }
}
