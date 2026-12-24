import Foundation
import Testing
@testable import OrionKit

struct OldServerTests {
    private func status(running: Bool = true, version: String? = "1.0.2", details: String = #"{"running_version": "1.0.0"}"#) throws -> ToolStatus {
        let v = version.map { #", "version": "\#($0)""# } ?? ""
        return try JSONDecoder().decode(ToolStatus.self, from: Data(
            #"{"installed": true, "running": \#(running), "message": "m"\#(v), "details": \#(details)}"#.utf8))
    }

    private func old(_ s: ToolStatus?, kind: ToolManifest.Kind = .server) -> OldServer? {
        OldServer(id: "voice", name: "Voice", kind: kind, status: s)
    }

    @Test func onlyARunningServerWithTwoKnownVersionsThatDiffer() throws {
        let found = try #require(old(try status()))
        #expect(found.running == "1.0.0" && found.folder == "1.0.2")
        #expect(old(try status(details: #"{"running_version": "1.0.2"}"#)) == nil)
        #expect(old(try status(running: false)) == nil)
        #expect(try status(details: #"{"running_version": "1.0.2"}"#).runsItsFolder)
        #expect(try !status().runsItsFolder && !status(details: "{}").runsItsFolder && !status(version: nil, details: "{}").runsItsFolder)
        #expect(old(try status(version: nil)) == nil)
        #expect(old(try status(), kind: .cli) == nil)
        #expect(old(nil) == nil)
    }

    @Test(arguments: ["{}", #"{"running_version": null}"#, #"{"running_version": 3}"#, #"{"other": [1]}"#, "null"])
    func detailsWithoutAVersionAreNoError(_ details: String) throws {
        #expect(old(try status(details: details)) == nil)
    }

    @Test func theButtonNamesOneOrCountsThem() throws {
        let one = try #require(old(try status()))
        #expect(OldServer.title([one]) == "Update Voice" && OldServer.title([one, one]) == "Update 2 servers")
        #expect(OldServer.explanation([one]) == "Voice runs 1.0.0; 1.0.2 is in its folder.\nIt restarts.")
    }

    private func tool(_ t: TempFolder, service: Bool = true) throws -> (URL, ToolManifest) {
        let folder = try t.file("tool/orion-tool.json", """
        {"contract": 1, "id": "fake", "name": "Fake", "summary": "s", "kind": "server",
         "repository": "https://github.com/x/y", "ctl": "fakectl",
         "features": ["status"\(service ? #", "service""# : "")], "mcp": {"path": "/mcp"}}
        """).deletingLastPathComponent()
        try t.file("tool/fakectl", "#!/bin/sh\n", executable: true)
        return (folder, try JSONDecoder().decode(ToolManifest.self, from: Data(contentsOf: folder.appendingPathComponent("orion-tool.json"))))
    }

    @Test func itsOwnScriptElseRestartElseNothing() throws {
        let t = try TempFolder()
        let (folder, m) = try tool(t)
        let restart = try #require(OldServer.command(folder: folder, manifest: m))
        #expect(restart.executable.lastPathComponent == "fakectl" && restart.arguments == ["restart"])
        try t.file("tool/scripts/upgrade.sh", "#!/bin/sh\n", executable: true)
        let script = try #require(OldServer.command(folder: folder, manifest: m))
        #expect(script.executable.lastPathComponent == "upgrade.sh" && script.arguments == [])
        let (other, n) = try tool(try TempFolder(), service: false)
        #expect(OldServer.command(folder: other, manifest: n) == nil)
    }
}
