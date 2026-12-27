import AppKit
import SwiftUI
import Testing
@testable import OrionKit
@testable import OrionToolkit

/// The dot says whether the app can use a tool (spec 0051).
@MainActor @Suite struct SummaryTests {
    private func entry(running: Bool, features: String = #""status", "tokens", "folders""#, more: String = "") throws -> ToolEntry {
        let manifest = try JSONDecoder().decode(ToolManifest.self, from: Data(#"""
        {"contract": 1, "id": "dot-test", "name": "Dot", "summary": "A test.", "kind": "server", "repository": "https://example.invalid/x",
         "ctl": "ctl", "features": [\#(features)], "install": {"script": "ctl", "installed_when": "ctl"}}
        """#.utf8))
        let status = try JSONDecoder().decode(ToolStatus.self, from: Data(#"""
        {"installed": true, "running": \#(running), "service": "running", "message": "The tool's own line."\#(more)}
        """#.utf8))
        return ToolEntry(tool: DiscoveredTool(id: "dot-test", known: nil, presence: .ready(folder: URL(fileURLWithPath: "/nowhere"), manifest: manifest, installed: true)),
                         status: .loaded(status))
    }

    @Test func orangeOnlyWhenThereIsSomethingToDo() throws {
        let on = try entry(running: true)
        for state in [AccessState.none, .lostHere, .revokedThere] {
            let s = ToolSummary(entry: on, installing: false, access: state)
            #expect(s.level == .attention && s.headline == (state == .none ? NoAccess.headline : "Running, but this app's access was lost"))
            #expect(StateLevel.worst([.good, s.level]) == .attention)
        }
        #expect(ToolSummary(entry: on, installing: false, access: .granted(since: nil)).level == .good)
        #expect(ToolSummary(entry: on, installing: false, access: nil).level == .good)
        let off = ToolSummary(entry: try entry(running: false), installing: false, access: AccessState.none)
        #expect(off.level == .attention && off.headline == "The tool's own line.")
        #expect(ToolSummary(entry: try entry(running: true, features: #""status""#), installing: false, access: AccessState.none).level == .good)
    }

    @Test func theModelPassesOnWhatItKnowsOfTheAccess() throws {
        let model = AppModel(), on = try entry(running: true)
        #expect(model.summary(on).level == .good)
        model.access["dot-test"] = AccessInfo(consumers: [], hasToken: false)
        #expect(model.summary(on).level == .attention)
    }

    /// The button at the bottom of the menu: the app alone while it has a new version (spec 0067).
    @Test func theButtonIsAboutTheAppFirst() throws {
        let model = AppModel()
        let clone = GitClone(root: URL(fileURLWithPath: "/nowhere"), remote: "origin", ref: "refs/heads/main", url: nil)
        let tool = NewVersion(id: "x", names: ["Dot"], tools: ["dot-test"], hasApp: false, clone: clone, byHand: nil, page: nil)
        let app = try #require(AppRelease.new("2.0", running: "1.0", name: "the app"))
        model.look.new = [tool, app]
        let first = try #require(model.updatePlans.first)
        #expect(model.updatePlans.count == 1 && first.new == [app] && first.isTheApp && first.ids.isEmpty)
        #expect(first.title == "Get the new version of the app?")
        #expect(first.question.hasSuffix("The tools have new versions too. The new app offers them."))
        model.look.new = [app]
        #expect(model.updatePlans.first?.question.contains("The tools have") == false)
        model.look.new = [tool]
        #expect(model.updatePlans.map(\.new) == [[tool]] && model.updatePlans.first?.isTheApp == false)
        // A server that runs an old version has a button of its own while the app waits, and shares it with the tools.
        model.entries = [try entry(running: true, more: #", "version": "1.1", "details": {"running_version": "1.0"}"#)]
        let other = NewVersion(id: "y", names: ["Other"], tools: ["other"], hasApp: false, clone: clone, byHand: nil, page: nil)
        model.look.new = [app]
        #expect(model.updatePlans.map(\.new) == [[app], []] && model.updatePlans.map(\.old) == [[], ["dot-test"]])
        model.look.new = [other]
        #expect(model.updatePlans.map(\.new) == [[other]] && model.updatePlans.map(\.old) == [["dot-test"]])
        model.look.new = []
        #expect(model.updatePlans.map(\.old) == [["dot-test"]])
        model.entries = []
        #expect(model.updatePlans.isEmpty)
    }

    @Test func aToolThatIsAheadOfTheAppIsOrange() {
        func summary(_ problem: ManifestProblem) -> ToolSummary {
            ToolSummary(entry: ToolEntry(tool: DiscoveredTool(id: "dot-test", known: nil, presence: .unusable(folder: URL(fileURLWithPath: "/nowhere"), problem: problem))),
                        installing: false)
        }
        let newer = summary(.newer(["colour: unknown field"]))
        #expect(newer.level == .attention && newer.headline == "Needs a newer version of this app")
        #expect(summary(.invalid(["id: missing (required)"])).level == .problem)
    }

    /// A command started while the statuses are read again, after another one, keeps its box.
    @Test func aCommandThatEndedClearsOnlyItsOwnBox() {
        let model = AppModel()
        let first = LongRun(kind: .install, lines: [], running: false, failure: nil)
        let second = LongRun(kind: .install, lines: [], running: true, failure: nil)
        model.longRuns["dot-test"] = second
        model.clearLong("dot-test", run: first.id)
        #expect(model.longRuns["dot-test"] == second)
        model.longRuns["dot-test"] = first
        model.clearLong("dot-test", run: first.id)
        #expect(model.longRuns["dot-test"] == nil)
        let failed = LongRun(kind: .install, lines: [], running: false, failure: "It failed.")
        model.longRuns["dot-test"] = failed
        model.clearLong("dot-test", run: failed.id)
        #expect(model.longRuns["dot-test"] == failed)
    }

    /// The words about access never given are the same for every tool, and not those of a problem (spec 0060).
    @Test func theWordsAboutAccessAreTheSameForEveryTool() {
        #expect(NoAccess.tab("One").replacingOccurrences(of: "One", with: "Two") == NoAccess.tab("Two"))
        #expect(NoAccess.tab("One") != MCPProblem.noToken.sentence("One"))
    }
}
