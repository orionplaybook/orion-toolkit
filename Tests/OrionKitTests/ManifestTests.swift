import Foundation
import Testing
@testable import OrionKit

@Suite struct ManifestTests {
    @Test func anActionThatGetsAnMCPToolReady() throws {
        let json = #"{"id": "find", "title": "Find it", "args": ["find"], "for": "search"}"#
        #expect(try JSONDecoder().decode(ToolManifest.Action.self, from: Data(json.utf8)).helps == "search")
        let status = #"{"installed": true, "running": true, "message": "Running.", "action_needed": {"find": "Nothing answers."}}"#
        #expect(try JSONDecoder().decode(ToolStatus.self, from: Data(status.utf8)).actionNeeded == ["find": "Nothing answers."])
    }

    @Test func readsAGoodManifest() throws {
        let t = try TempFolder()
        defer { withExtendedLifetime(t) {} }
        let tool = try t.folder("tool")
        try t.file("tool/orion-tool.json", manifestJSON())
        let result = try #require(ManifestReader.read(folder: tool))
        let m = try result.get()
        #expect(m.id == "fake")
        #expect(m.kind == .server)
        #expect(m.install?.installedWhen == ".venv/ok")
        #expect(m.has("config"))
    }

    @Test func noManifestIsNil() throws {
        let t = try TempFolder()
        defer { withExtendedLifetime(t) {} }
        #expect(ManifestReader.read(folder: try t.folder("tool")) == nil)
    }

    @Test func newerAndOlderContracts() throws {
        let t = try TempFolder()
        defer { withExtendedLifetime(t) {} }
        let tool = try t.folder("tool")
        try t.file("tool/orion-tool.json", manifestJSON(contract: 7) + "")
        #expect(ManifestReader.read(folder: tool) == .failure(.contractTooNew(7)))
        try t.file("tool/orion-tool.json", manifestJSON(contract: 0))
        #expect(ManifestReader.read(folder: tool) == .failure(.contractTooOld(0)))
    }

    @Test func missingFieldIsNamed() throws {
        let t = try TempFolder()
        defer { withExtendedLifetime(t) {} }
        let tool = try t.folder("tool")
        try t.file("tool/orion-tool.json", #"{"contract": 1, "id": "x"}"#)
        guard case .failure(.invalid(let problems))? = ManifestReader.read(folder: tool) else {
            Issue.record("expected invalid"); return
        }
        #expect(problems.contains("name: missing (required)"), "\(problems)")
        #expect(problems.contains("ctl: missing (required)"), "\(problems)")
    }

    /// A tool newer than the app works without what the app does not know (spec 0067).
    @Test func unknownFieldsAreLeftOut() throws {
        let t = try TempFolder()
        defer { withExtendedLifetime(t) {} }
        let tool = try t.folder("tool")
        func read(_ json: String) throws -> Result<ToolManifest, ManifestProblem>? {
            try t.file("tool/orion-tool.json", json)
            return ManifestReader.read(folder: tool)
        }
        #expect(try read(manifestJSON())?.get().hasUnknownFields == false)
        let newer = #", "colour": "blue", "actions": [{"id": "go", "title": "Go", "args": ["go"], "icon": "star"}]"#
        let m = try #require(try read(manifestJSON(extra: newer))).get()
        #expect(m.hasUnknownFields && m.id == "fake" && m.actions?.first?.id == "go")
        // Beside another problem, of the shape or between fields, the app is what to update first.
        for json in [manifestJSON(id: "Bad Id", extra: newer), manifestJSON(features: ["config"], extra: newer)] {
            guard case .failure(let problem)? = try read(json), case .newer(let list) = problem else { Issue.record("expected newer"); continue }
            #expect(problem.isNewer && problem.sentences.first?.contains("Update the app") == true)
            #expect(list.contains("colour: unknown field") && list.contains { !$0.hasSuffix("unknown field") })
        }
        guard case .failure(.invalid)? = try read(manifestJSON(id: "Bad Id")) else { Issue.record("expected invalid"); return }
        #expect(!ManifestProblem.invalid([]).isNewer && ManifestProblem.contractTooNew(9).isNewer)
    }

    @Test func rulesBetweenFields() throws {
        let t = try TempFolder()
        defer { withExtendedLifetime(t) {} }
        let tool = try t.folder("tool")
        let cases: [(String, String)] = [
            (manifestJSON(features: ["config"]), "features: must include \"status\""),
            (manifestJSON(features: ["status"]), "features: a server must include \"config\""),
            (manifestJSON(kind: "cli", features: ["status", "service"]), "kind: a cli tool has no service"),
            (manifestJSON(features: ["status", "config", "models.add"]), "features: models.discover, models.add, models.remove, models.load, models.unload, models.default and models.rename need \"models\" too"),
            (manifestJSON(id: "Bad Id"), "id: \"Bad Id\" has the wrong form"),
            (manifestJSON(ctl: "../other/ctl"), "ctl: \"../other/ctl\" has the wrong form"),
            (manifestJSON(ctl: "scripts/install.sh"), "ctl: scripts/install.sh is the install script; ctl must be its own command"),
        ]
        for (json, message) in cases {
            try t.file("tool/orion-tool.json", json)
            guard case .failure(.invalid(let problems))? = ManifestReader.read(folder: tool) else {
                Issue.record("expected invalid for \(message)"); continue
            }
            #expect(problems.contains(message), "\(problems)")
        }
    }

    @Test func linkLeadingOutsideIsRefused() throws {
        let t = try TempFolder()
        defer { withExtendedLifetime(t) {} }
        let tool = try t.folder("tool")
        try FileManager.default.createSymbolicLink(
            at: tool.appendingPathComponent("outside"), withDestinationURL: URL(fileURLWithPath: "/bin/echo"))
        #expect(ManifestReader.inside(tool, "outside") == nil)
        #expect(ManifestReader.inside(tool, "/bin/echo") == nil)
        #expect(ManifestReader.inside(tool, "a/../../x") == nil)
        #expect(ManifestReader.inside(tool, "fakectl") != nil)
    }
}
