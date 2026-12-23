import Foundation
import Testing
@testable import OrionKit

@Suite struct ManifestTests {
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
