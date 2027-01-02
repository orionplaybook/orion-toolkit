import Foundation
import Testing
@testable import OrionKit
@testable import OrionToolkit

/// The files a field can take its text from, on a stand-in for a tool (spec 0075).
@MainActor @Suite struct FilesModelTests {
    private let model = AppModel()
    private let id = "files-test"
    private let source = ToolManifest.FileSource(list: ["notes"], extensions: ["md"], or: "url")

    private func tool(_ answer: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("orion-files-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let ctl = folder.appendingPathComponent("ctl")
        try "#!/bin/sh\necho \"$*\" >> calls\n\(answer)\n".write(to: ctl, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: ctl.path)
        let manifest = try JSONDecoder().decode(ToolManifest.self, from: Data(#"""
        {"contract": 1, "id": "files-test", "name": "Example", "summary": "A test.", "kind": "server", "repository": "https://example.invalid/x",
         "ctl": "ctl", "features": ["status"], "mcp": {"path": "/mcp", "files": {"sum.text": {"list": ["notes"], "extensions": ["md"], "or": "url"}}}}
        """#.utf8))
        model.entries = [ToolEntry(tool: DiscoveredTool(id: id, known: nil, presence: .ready(folder: folder, manifest: manifest, installed: true)), status: .notAsked)]
        return folder
    }

    @Test func theListIsRead() async throws {
        let folder = try tool(#"echo '{"files":[{"path":"/n/a.md","title":"A","detail":"today","saved":"x"}]}'"#)
        defer { try? FileManager.default.removeItem(at: folder) }
        await model.loadFiles(source, on: id)
        let state = model.toolFiles[AppModel.filesKey(id, source)]
        #expect(state?.files.map(\.path) == ["/n/a.md"] && state?.problem == nil)
        #expect(try String(contentsOf: folder.appendingPathComponent("calls"), encoding: .utf8) == "notes --limit 25 --json\n")
    }

    @Test func aListThatFailsSaysWhy() async throws {
        let folder = try tool(#"echo '{"error":{"code":"folder_unreadable","message":"The folder cannot be read."}}'; exit 1"#)
        defer { try? FileManager.default.removeItem(at: folder) }
        await model.loadFiles(source, on: id)
        let state = model.toolFiles[AppModel.filesKey(id, source)]
        #expect(state?.files.isEmpty == true && state?.problem?.contains("The folder cannot be read.") == true)
    }

    @Test func aFileThatIsGoneEndsTheRunBeforeAnythingIsSent() async throws {
        let folder = try tool("exit 1")
        defer { try? FileManager.default.removeItem(at: folder) }
        let t = MCPTool(name: "sum", inputSchema: try JSONValue.parse(#"{"properties":{"url":{"type":"string"},"text":{"type":"string"}}}"#))
        let fields = FormBuilder.withFiles(FormBuilder.fields(t.inputSchema), ["sum.text": source], for: "sum")
        model.runMCP(t, arguments: .object([.init("text", .string("/nowhere/a.md"))]), chosenPaths: [], fields: fields, on: id)
        await model.mcpTasks[id]?.value
        let run = model.mcpRuns[AppModel.runKey(id, tool: "sum")]
        #expect(run?.running == false && run?.problem == "“a.md” is no longer there. Choose another file.")
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("calls").path))
    }
}
