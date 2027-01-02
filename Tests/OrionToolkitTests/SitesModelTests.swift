import AppKit
import Testing
@testable import OrionKit
@testable import OrionToolkit

/// The Sites, Settings and plain Clients tabs on a stand-in for a tool (specs 0076 to 0078). It notes every command it gets.
@MainActor @Suite struct SitesModelTests {
    private let folder: URL
    private let model = AppModel()
    private let id = "sites-test"

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("orion-sites-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try #"""
        #!/bin/sh
        echo "$*" >> calls
        site() { echo "{\"sites\":[{\"name\":\"paper\",\"site\":\"paper.example\",\"account\":\"paid\",\"state\":\"$1\",\"problem\":null,\"today\":0,\"per_day\":40,\"clients\":[]}]}"; }
        setting() { echo "{\"settings\":[{\"id\":\"a.n\",\"group\":\"A\",\"title\":\"N\",\"help\":\"\",\"type\":\"integer\",\"value\":$1,\"default\":1}]}"; }
        case "$*" in
          "sites list --json") site ok ;;
          "sites signout paper --json") site signed_out ;;
          "sites remove "*) echo '{"error":{"code":"busy","message":"A page is being read."}}'; exit 1 ;;
          "settings list --json"|"settings reset a.n --json") setting 1 ;;
          "settings set a.n --value=2 --json") setting 2 ;;
          "settings set "*) echo '{"error":{"code":"bad","message":"It must be 1 or more."}}'; exit 1 ;;
          "sites add x "*) echo "A window opens."; echo "ctl: The address is not right." >&2; exit 1 ;;
          "tokens list --json") echo '{"tokens":[{"name":"agent","created":"2026-12-20T15:00:00Z"}]}' ;;
          "tokens add "*) echo '{"name":"new","token":"zz-secret"}' ;;
          *) echo '{}' ;;
        esac
        """#.write(to: folder.appendingPathComponent("ctl"), atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.appendingPathComponent("ctl").path)
        try use(#""status", "tokens", "sites", "settings""#)
    }

    private func use(_ features: String) throws {
        let manifest = try JSONDecoder().decode(ToolManifest.self, from: Data(#"""
        {"contract": 1, "id": "sites-test", "name": "Example", "summary": "A test.", "kind": "cli", "repository": "https://example.invalid/x",
         "ctl": "ctl", "features": [\#(features)]}
        """#.utf8))
        model.entries = [ToolEntry(tool: DiscoveredTool(id: id, known: nil, presence: .ready(folder: folder, manifest: manifest, installed: true)), status: .notAsked)]
    }

    private var calls: [String] { ((try? String(contentsOf: folder.appendingPathComponent("calls"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init) }
    private func clean() { try? FileManager.default.removeItem(at: folder) }

    @Test func aChangeAnswersTheNewList() async {
        await model.loadSites(id)
        #expect(model.sites[id]?.list?.sites.first?.state == "ok")
        await model.changeSite(.signOut("paper"), on: id)
        #expect(model.sites[id]?.list?.sites.first?.isSignedOut == true && model.sites[id]?.problem == nil)
        await model.changeSite(.remove("paper"), on: id)
        #expect(model.sites[id]?.problem == "A page is being read." && model.sites[id]?.busy == false && model.sites[id]?.list?.sites.count == 1)
        clean()
    }

    @Test func aFailedSignInSaysWhy() async {
        await model.signIn(["sites", "add", "x", "https://x.example", "--account", "paid"], name: "x", on: id)?.value
        #expect(model.longRuns[id]?.failure == "The address is not right." && model.longRuns[id]?.running == false)
        clean()
    }

    @Test func aRefusedSettingKeepsItsValue() async {
        await model.loadSettings(id)
        #expect(await model.changeSetting("a.n", to: .text("0"), on: id) == false)
        #expect(model.toolSettings[id]?.problems["a.n"] == "It must be 1 or more." && model.toolSettings[id]?.list?.settings.first?.value == .number(1))
        #expect(await model.changeSetting("a.n", to: .text("2"), on: id))
        #expect(model.toolSettings[id]?.problems["a.n"] == nil && model.toolSettings[id]?.list?.settings.first?.value == .number(2))
        #expect(await model.changeSetting("a.n", to: nil, on: id))
        #expect(calls.last == "settings reset a.n --json" && model.toolSettings[id]?.changing == nil)
        // Nothing runs, so there is nothing to restart.
        #expect(!model.needsRestart.contains(id))
        clean()
    }

    @Test func aToolWithTokensAloneHasClients() async {
        await model.loadClients(id)
        #expect(model.clients[id]?.list?.clients.map(\.name) == ["agent"] && calls == ["tokens list --json"])
        #expect(await model.addClient("new", on: id) == .success("zz-secret"))
        #expect(calls.contains("tokens add new --json") && !"\(model.clients)".contains("zz-secret"))
        clean()
    }

    @Test func aToolWithoutTheFeaturesIsNotAsked() async throws {
        try use(#""status""#)
        await model.loadSites(id); await model.loadSettings(id); await model.loadClients(id)
        await model.changeSite(.remove("paper"), on: id)
        #expect(model.signIn(["sites", "signin", "paper"], name: "paper", on: id) == nil)
        #expect(await model.changeSetting("a.n", to: nil, on: id) == false)
        #expect(calls.isEmpty)
        clean()
    }
}
