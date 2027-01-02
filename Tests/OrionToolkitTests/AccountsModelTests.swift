import AppKit
import SwiftUI
import Testing
@testable import OrionKit
@testable import OrionToolkit

/// The Accounts and Clients tabs on a stand-in for a tool (specs 0057 and 0058). It notes every command it gets.
@MainActor @Suite struct AccountsModelTests {
    private let folder: URL
    private let model = AppModel()

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("orion-accounts-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try #"""
        #!/bin/sh
        echo "$*" >> calls
        case "$*" in
          "accounts list --json") echo '{"login_title":"Example account","logins":[{"name":"main","state":"ok","problem":null,"fix":null}],"accounts":[{"id":"a1","name":"alpha-alice","login":"main","platform":"Alpha","profile":"alice","state":"ok","problem":null,"fix":null}]}' ;;
          *"--dry-run --json") echo '{"dry_run":true,"message":"One item there will be published anyway."}' ;;
          "accounts rename alpha-alice taken --json") echo '{"error":{"code":"taken","message":"There is already an account \"taken\"."}}'; exit 1 ;;
          "refresh --json") echo '{"new":[],"changed":[],"gone":[],"failed":[{"login":"main","message":"The key was refused."}]}' ;;
          "clients list --json"|"clients set "*|"clients pause --json"|"clients resume --json") echo '{"levels":[{"id":"read","title":"Can only read","publishes":false},{"id":"full","title":"Can publish","publishes":true}],"accounts":[],"clients":[{"name":"agent","level":"read","all_accounts":true,"accounts":[]}]}' ;;
          "activity --limit 200 --reads --json") echo '{"since":null,"entries":[{"at":"2026-12-26T21:03:00Z","client":"agent","action":"List items","account":null,"kind":"read","result":"ok","reason":null}]}' ;;
          "activity --limit 200 --json") echo '{"since":null,"entries":[]}' ;;
          "activity --published --limit 200 --json") if [ -f news ]; then cat news; else echo '{"since":null,"entries":[]}'; fi ;;
          "tokens add "*) echo '{"name":"new","token":"zz-secret"}' ;;
          "tokens list --json") echo '{"tokens":[]}' ;;
          "tokens revoke stuck") echo "ctl: it is locked" >&2; exit 1 ;;
          *) echo '{"name":"x"}' ;;
        esac
        """#.write(to: folder.appendingPathComponent("ctl"), atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.appendingPathComponent("ctl").path)
        model.entries = [try entry(features: #""status", "tokens", "accounts", "clients", "activity""#)]
    }

    private func entry(features: String) throws -> ToolEntry {
        let manifest = try JSONDecoder().decode(ToolManifest.self, from: Data(#"""
        {"contract": 1, "id": "accounts-test", "name": "Example", "summary": "A test.", "kind": "cli", "repository": "https://example.invalid/x",
         "ctl": "ctl", "features": [\#(features)]}
        """#.utf8))
        return ToolEntry(tool: DiscoveredTool(id: "accounts-test", known: nil, presence: .ready(folder: folder, manifest: manifest, installed: true)), status: .notAsked)
    }

    private let id = "accounts-test"
    private var calls: [String] { ((try? String(contentsOf: folder.appendingPathComponent("calls"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init) }

    @Test func nothingIsRemovedOrMovedBeforeTheToolHasSaidWhatHappens() async {
        await model.loadAccounts(id)
        #expect(model.accounts[id]?.list?.accounts.count == 1)
        await model.askToChange(.remove("alpha-alice"), on: id)
        #expect(model.accounts[id]?.asking == .init(change: .remove("alpha-alice"), message: "One item there will be published anyway."))
        #expect(calls == ["accounts list --json", "accounts remove alpha-alice --dry-run --json"])
        #expect(await model.changeAccounts(.remove("alpha-alice"), on: id) == nil)
        #expect(calls.contains("accounts remove alpha-alice --yes --json") && model.accounts[id]?.asking == nil)
        try? FileManager.default.removeItem(at: folder)
    }

    @Test func aRefusedNameComesBackToItsField() async {
        #expect(await model.changeAccounts(.rename("alpha-alice", to: "taken"), on: id) == "There is already an account \"taken\".")
        #expect(model.accounts[id]?.problem == nil && model.accounts[id]?.busy == false)
        await model.refreshAccounts(id)
        #expect(model.accounts[id]?.problem == "main: The key was refused." && model.accounts[id]?.list != nil)
        try? FileManager.default.removeItem(at: folder)
    }

    @Test func aNewTokenIsNotKept() async {
        await model.loadClients(id)
        #expect(await model.addClient("new", limits: ToolClients.limits(level: "read", accounts: .all), on: id) == .success("zz-secret"))
        #expect(calls.contains("tokens add new --level read --accounts=all --json"))
        #expect(!"\(model.clients)\(model.access)".contains("zz-secret"))
        await model.setClient("agent", level: "full", on: id)
        #expect(calls.contains("clients set agent --level full --json"))
        try? FileManager.default.removeItem(at: folder)
    }

    @Test func theAppsOwnAccessIsNotRemovedHere() async {
        await model.removeClient(AppAccess.consumer, on: id)
        #expect(calls.isEmpty)
        await model.removeClient("stuck", on: id)
        #expect(model.clients[id]?.problem == "It is locked.")
        await model.removeClient("agent", on: id)
        #expect(calls.contains("tokens revoke agent") && model.clients[id]?.problem == nil)
        try? FileManager.default.removeItem(at: folder)
    }

    @Test func aToolWithoutTheFeaturesIsNeverAsked() async throws {
        model.entries = [try entry(features: #""status""#)]
        await model.loadAccounts(id)
        await model.loadClients(id)
        await model.askToChange(.removeLogin("main"), on: id)
        #expect(calls.isEmpty && model.accounts.isEmpty && model.clients.isEmpty)
        try? FileManager.default.removeItem(at: folder)
    }

    @Test func aChangeWaitsForAReadingAndAnErrorOutlivesOne() async {
        async let reading: Void = model.loadClients(id)
        async let change: Void = model.setClient("agent", level: "full", on: id)
        async let removal: Void = model.removeClient("stuck", on: id)
        _ = await (reading, change, removal)
        #expect(calls.contains("clients set agent --level full --json") && calls.contains("tokens revoke stuck"))
        await model.removeClient("stuck", on: id)
        await model.loadClients(id)
        #expect(model.clients[id]?.problem == "It is locked." && model.clients[id]?.busy == false)
        await model.refreshAccounts(id)
        await model.loadAccounts(id)
        #expect(model.accounts[id]?.problem == "main: The key was refused.")
        try? FileManager.default.removeItem(at: folder)
    }

    @Test func leavingThePageDoesNotStopAReading() async {
        let page = Task { await model.loadAccounts(id) }
        page.cancel()
        await page.value
        #expect(model.accounts[id]?.list != nil && model.accounts[id]?.readProblem == nil)
        try? FileManager.default.removeItem(at: folder)
    }

    @Test func oneAccountGetsALevelAndANote() async {
        await model.setClient("agent", account: "alpha-alice", level: "full", on: id)
        #expect(calls.contains("clients set agent --account alpha-alice --level full --json"))
        #expect(await model.changeAccounts(.note("alpha-alice", text: "My own"), on: id) == nil)
        #expect(calls.contains("accounts note alpha-alice --text=My own --json"))
        try? FileManager.default.removeItem(at: folder)
    }

    @Test func theActivityThatIsShownIsOfTheLastFilter() async {
        async let first: Void = model.loadActivity(id)
        async let second: Void = model.loadActivity(id, .init(reads: true))
        _ = await (first, second)
        #expect(model.activity[id]?.list?.entries.map(\.action) == ["List items"] && model.activity[id]?.busy == false)
        await model.loadActivity(id)
        #expect(model.activity[id]?.filter.reads == true && calls.last == "activity --limit 200 --reads --json")
        try? FileManager.default.removeItem(at: folder)
    }

    @Test func aShorterNoticeAsksAndALongerOneDoesNot() async throws {
        let list = try JSONDecoder().decode(ToolAccounts.self, from: Data(#"""
        {"login_title":"E","accounts":[],"logins":[{"name":"main","state":"ok","notice":"3h"}],
         "notices":[{"id":"1h","title":"1 hour","minutes":60},{"id":"3h","title":"3 hours","minutes":180},{"id":"1d","title":"1 day","minutes":1440}]}
        """#.utf8))
        await model.setNotice(list.logins[0], list.notices![2], in: list, on: id)
        #expect(calls.contains("logins notice main 1d --json") && model.accounts[id]?.asking == nil)
        await model.setNotice(list.logins[0], list.notices![0], in: list, on: id)
        #expect(calls.contains("logins notice main 1h --dry-run --json") && !calls.contains { $0.contains("1h --yes") })
        #expect(model.accounts[id]?.asking?.change == .notice("main", "1h", asks: true))
        try? FileManager.default.removeItem(at: folder)
    }

    @Test func theSwitchRunsItsCommand() async {
        await model.setPublishing(false, on: id)
        await model.setPublishing(true, on: id)
        #expect(calls == ["clients pause --json", "clients resume --json"] && model.clients[id]?.list != nil && model.clients[id]?.busy == false)
        try? FileManager.default.removeItem(at: folder)
    }

    private final class Shown: Notifying {
        var opened: ((String) -> Void)?
        var messages: [ActivityNews.Message] = []
        var asked = 0
        var allows = false
        var answers = true
        func allowed() async -> Bool {
            asked += 1
            while !answers { try? await Task.sleep(for: .milliseconds(5)) }
            return allows
        }
        func show(_ message: ActivityNews.Message, tool: String) { messages.append(message) }
    }

    /// Everything about notifications in one test: it is the only one that writes this setting.
    @Test func theOwnerHearsOfWhatIsNew() async throws {
        let shown = Shown(), keys = ["tellsNews", "newsSeen"]
        func forget() { for k in keys { model.lookDefaults.removeObject(forKey: k) } }
        func record(_ times: [String]) throws {
            let all = times.map { #"{"at":"2026-01-01T\#($0)Z","client":"agent","action":"Schedule an item","account":"alpha-alice","kind":"change","result":"ok","reason":null,"publishes":true}"# }
            try #"{"since":null,"entries":[\#(all.joined(separator: ","))]}"#.write(to: folder.appendingPathComponent("news"), atomically: true, encoding: .utf8)
        }
        forget()
        defer { forget(); try? FileManager.default.removeItem(at: folder) }
        await model.readNews()
        #expect(calls.isEmpty && model.notifier == nil)  // tests and test copies have no notifications
        model.notifier = shown
        AppModel.newsPatience = 0.02
        defer { AppModel.newsPatience = 3 }
        try record(["10:00:00"])
        shown.answers = false  // the question of macOS is still open: the Activity tab says so
        let asking = Task { await model.readNews() }
        for _ in 0..<400 where model.newsAllowed == nil { try await Task.sleep(for: .milliseconds(5)) }
        #expect(model.newsAllowed == false && shown.messages.isEmpty)
        shown.answers = true
        await asking.value
        shown.asked = 0
        await model.readNews()  // macOS does not allow it yet, so nothing counts as told
        #expect(shown.messages.isEmpty && shown.asked == 1 && model.newsAllowed == false && model.lookDefaults.data(forKey: "newsSeen") != nil)
        // Told up to before the entries: those of a time still to come would wait.
        let old = ActivityNews.Seen(at: try Date("2025-12-31T00:00:00Z", strategy: .iso8601))
        model.lookDefaults.set(try JSONEncoder().encode([id: old]), forKey: "newsSeen")
        shown.allows = true
        await model.readNews()
        await model.readNews()
        #expect(shown.messages.map(\.title) == ["agent: Schedule an item"])
        try record(["10:00:03", "10:00:02", "10:00:00"])
        model.newsRead = []  // the app was closed meanwhile
        await model.readNews()
        #expect(shown.messages.last?.title == "Scheduled or published 2 times since you were last told" && shown.messages.count == 2)
        try record((4...9).reversed().map { "10:00:0\($0)" })  // many at once, while the app is open
        await model.readNews()
        #expect(shown.messages.last?.title == "Scheduled or published 6 times since you were last told" && shown.messages.count == 3)
        let before = calls.count
        model.tellsNews = false
        await model.readNews()
        #expect(calls.count == before && model.lookDefaults.data(forKey: "newsSeen") == nil && model.newsTimer == nil)
        model.openActivity(id)
        #expect(model.selection == .tool(id) && model.mcpSelected[id] == "activity")
    }
}
