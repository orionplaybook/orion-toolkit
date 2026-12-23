import Foundation
import Testing
@testable import OrionKit

@Suite struct DiscoveryTests {
    let catalog = [
        KnownTool(id: "fake", name: "Fake", folder: "fake-tool",
                  repository: URL(string: "https://example.invalid/fake-tool")!,
                  summary: "A fake tool.", symbol: "star"),
        KnownTool(id: "absent", name: "Absent", folder: "absent-tool",
                  repository: URL(string: "https://example.invalid/absent-tool")!,
                  summary: "Not there.", symbol: "star"),
    ]

    @Test func rootsAreTheParents() {
        let roots = ToolDiscovery.roots(around: URL(fileURLWithPath: "/a/b/c/build/App.app"))
        #expect(roots.map(\.path) == ["/a/b/c/build", "/a/b/c", "/a/b", "/a"])
    }

    @Test func findsKnownToolsNextToTheApp() throws {
        let t = try TempFolder()
        defer { withExtendedLifetime(t) {} }
        // <root>/app/build/App.app and <root>/fake-tool
        try t.folder("app/build/App.app")
        try t.folder("fake-tool/scripts")
        try t.file("fake-tool/orion-tool.json", manifestJSON())
        let roots = ToolDiscovery.roots(around: t.url.appendingPathComponent("app/build/App.app"))
        let tools = ToolDiscovery(searchRoots: roots, catalog: catalog).discover()
        #expect(tools.map(\.id) == ["fake", "absent"])
        guard case .ready(let folder, let m, let installed) = tools[0].presence else {
            Issue.record("expected ready: \(tools[0].presence)"); return
        }
        #expect(folder.lastPathComponent == "fake-tool")
        #expect(m.id == "fake")
        #expect(installed == false)
        guard case .notFound(let looked) = tools[1].presence else { Issue.record("expected notFound"); return }
        #expect(looked.allSatisfy { $0.hasSuffix("/absent-tool") })
    }

    @Test func installedFollowsTheMarker() throws {
        let t = try TempFolder()
        defer { withExtendedLifetime(t) {} }
        try t.file("fake-tool/orion-tool.json", manifestJSON())
        try t.file("fake-tool/.venv/ok", "")
        let tools = ToolDiscovery(searchRoots: [t.url], catalog: catalog).discover()
        guard case .ready(_, _, let installed) = tools[0].presence else { Issue.record("not ready"); return }
        #expect(installed)
    }

    @Test func toolWithoutManifest() throws {
        let t = try TempFolder()
        defer { withExtendedLifetime(t) {} }
        try t.folder("fake-tool")
        let tools = ToolDiscovery(searchRoots: [t.url], catalog: catalog).discover()
        guard case .noManifest = tools[0].presence else { Issue.record("expected noManifest"); return }
    }

    @Test func savedFolderWins() throws {
        let t = try TempFolder()
        defer { withExtendedLifetime(t) {} }
        try t.file("fake-tool/orion-tool.json", manifestJSON())
        let elsewhere = try t.folder("elsewhere/my-fake")
        try t.file("elsewhere/my-fake/orion-tool.json", manifestJSON())
        let tools = ToolDiscovery(searchRoots: [t.url], savedFolders: ["fake": elsewhere.path],
                                  catalog: catalog).discover()
        #expect(tools[0].presence.folder?.lastPathComponent == "my-fake")
    }

    @Test func savedFolderMissing() throws {
        let t = try TempFolder()
        defer { withExtendedLifetime(t) {} }
        let gone = t.url.appendingPathComponent("gone").path
        let tools = ToolDiscovery(searchRoots: [t.url], savedFolders: ["fake": gone], catalog: catalog).discover()
        #expect(tools[0].presence == .savedFolderMissing(gone))
    }

    @Test func unknownToolsWithAManifestAreListed() throws {
        let t = try TempFolder()
        defer { withExtendedLifetime(t) {} }
        try t.file("new-tool/orion-tool.json", manifestJSON(id: "newone"))
        try t.folder("not-a-tool")
        let tools = ToolDiscovery(searchRoots: [t.url], catalog: catalog).discover()
        #expect(tools.map(\.id) == ["fake", "absent", "newone"])
        #expect(tools[2].known == nil)
    }

    @Test func unknownToolsAreFoundInTheRealLayout() throws {
        let t = try TempFolder()
        defer { withExtendedLifetime(t) {} }
        // <root>/app/build/App.app, <root>/fake-tool (known), <root>/new-tool and <root>/broken-tool (unknown)
        try t.folder("app/build/App.app")
        try t.file("fake-tool/orion-tool.json", manifestJSON())
        try t.file("new-tool/orion-tool.json", manifestJSON(id: "newone"))
        try t.file("broken-tool/orion-tool.json", "{ not json")
        let roots = ToolDiscovery.roots(around: t.url.appendingPathComponent("app/build/App.app"))
        let tools = ToolDiscovery(searchRoots: roots, catalog: catalog).discover()
        #expect(tools.map(\.id) == ["fake", "absent", "broken-tool", "newone"])
        guard case .unusable = tools[2].presence else { Issue.record("broken one should be unusable"); return }
    }

    @Test func savedFolderHoldingAnotherTool() throws {
        let t = try TempFolder()
        defer { withExtendedLifetime(t) {} }
        let other = try t.folder("other")
        try t.file("other/orion-tool.json", manifestJSON(id: "image"))
        let tools = ToolDiscovery(searchRoots: [t.url], savedFolders: ["fake": other.path], catalog: catalog).discover()
        guard case .unusable(_, .invalid(let problems)) = tools[0].presence else {
            Issue.record("expected unusable: \(tools[0].presence)"); return
        }
        #expect(problems.first?.contains("holds the tool") == true)
    }

    @Test func toolThreeLevelsUpIsFound() throws {
        let t = try TempFolder()
        defer { withExtendedLifetime(t) {} }
        try t.folder("a/b/c/App.app")
        try t.file("fake-tool/orion-tool.json", manifestJSON())
        let roots = ToolDiscovery.roots(around: t.url.appendingPathComponent("a/b/c/App.app"))
        let tools = ToolDiscovery(searchRoots: roots, catalog: catalog).discover()
        #expect(tools[0].presence.folder?.lastPathComponent == "fake-tool")
    }
}
