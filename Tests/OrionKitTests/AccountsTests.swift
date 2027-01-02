import Foundation
import Testing
@testable import OrionKit

/// The Accounts and Clients tabs (specs 0057 and 0058), with an invented service.
@Suite struct AccountsTests {
    static let accounts = #"""
    {"login_title": "Example account",
     "logins": [{"name": "main", "state": "ok", "plan": "Basic", "used": 4, "limit": 10, "checked": null, "problem": null, "fix": null},
                {"name": "work", "state": "attention", "problem": "The key was refused.", "fix": "key"}],
     "accounts": [
      {"id": "a1", "name": "alpha-alice", "login": "main", "platform": "Alpha", "profile": "alice", "state": "attention", "problem": "Sign in again.", "fix": "open", "url": "https://example.invalid/a"},
      {"id": "a2", "name": null, "proposed": "beta-alice", "login": "main", "platform": "Beta", "profile": "alice", "state": "new", "problem": null, "fix": null},
      {"id": "b1", "name": null, "proposed": "alpha-alice-2", "login": "work", "platform": "Alpha", "profile": "alice", "state": "new", "problem": null, "fix": null},
      {"id": "b2", "name": "alpha-bob", "login": "work", "platform": "Alpha", "profile": "bob", "state": "hidden", "problem": null, "fix": null}],
     "details": {"anything": [1]}}
    """#

    static let clients = #"""
    {"levels": [{"id": "read", "title": "Can only read", "description": "Reads.", "publishes": false}, {"id": "later", "title": "Can do a new thing", "publishes": true}],
     "accounts": [{"name": "alpha-alice", "state": "ok"}, {"name": "alpha-bob", "state": "hidden"}],
     "clients": [{"name": "agent", "level": "read", "all_accounts": false, "accounts": ["alpha-alice", "alpha-bob"], "created": "2026-12-25T15:00:00-05:00", "last_used": null},
                 {"name": "broken", "level": null, "all_accounts": true, "accounts": []}]}
    """#

    @Test func whatTheTabLists() throws {
        let t = try JSONDecoder().decode(ToolAccounts.self, from: Data(Self.accounts.utf8))
        #expect(t.loginTitle == "Example account" && t.logins.map(\.figures) == ["Basic · 4 of 10 used", nil])
        #expect(t.accounts(in: t.logins[0]).map(\.shown) == ["alpha-alice", "beta-alice"])
        #expect(t.accounts.map(\.key) == ["alpha-alice", "a2", "b1", "alpha-bob"])
        #expect(t.accounts.map(\.canBeShown) == [false, true, true, true])
        #expect(t.accounts.map(\.isInUse) == [true, false, false, false])
    }

    @Test func requestsLeft() throws {
        func usage(_ windows: String) throws -> ToolAccounts.Usage? {
            let login = #"{"name": "main", "state": "ok", "usage": \#(windows)}"#
            return try JSONDecoder().decode(ToolAccounts.Login.self, from: Data(login.utf8)).usage
        }
        let us = Locale(identifier: "en_US"), utc = try #require(TimeZone(identifier: "UTC"))
        let u = try #require(try usage(#"""
        {"low": true, "seen": "2026-12-25T15:00:00-05:00", "windows": [
          {"label": "1 hour", "left": 7, "resets": "2026-12-25T15:08:00-05:00"}, {"label": "7 days", "left": 2936, "resets": "soon"}]}
        """#))
        #expect(u.low && u.text(us) == "Requests left: 7 (1 hour), 2,936 (7 days)")
        #expect(u.resets(us, utc).hasPrefix("1 hour: starts again Dec 25, 2026") && !u.resets(us, utc).contains("7 days"))
        #expect(try usage(#"{"low": false, "windows": [{"label": "", "left": 3, "resets": ""}]}"#)?.text(us) == "Requests left: 3")
        #expect(try usage(#"{"low": false, "windows": []}"#)?.text(us) == nil)
        #expect(try usage("null") == nil)
    }

    @Test func theCommands() {
        typealias C = AccountsPanel.Change
        #expect(C.show(id: "a2", name: "beta-alice").arguments == ["accounts", "add", "a2", "--as", "beta-alice"])
        #expect(C.rename("a", to: "b").arguments == ["accounts", "rename", "a", "b"])
        #expect(C.renameLogin("a", to: "b").arguments == ["logins", "rename", "a", "b"])
        for (change, words) in [(C.remove("a"), ["accounts", "remove", "a"]), (.removeLogin("main"), ["logins", "remove", "main"])] {
            #expect(change.asks && change.dryRun == words + ["--dry-run"] && change.arguments == words + ["--yes"])
        }
        #expect(AccountsPanel.refresh(nil) == ["refresh"] && AccountsPanel.refresh("main") == ["refresh", "--login", "main"])
        #expect(AccountsPanel.addLogin == ["logins", "add", "--names-later"] && AccountsPanel.newKey("main") == ["logins", "key", "main"])
    }

    @Test func onlySafePagesOpen() {
        #expect(AccountsPanel.page("open", "https://example.invalid/a")?.host() == "example.invalid")
        for (fix, url) in [("open", "http://example.invalid"), ("open", "file:///etc/passwd"), ("open", "https:"), ("open", nil), ("key", "https://example.invalid"), (nil, nil)] {
            #expect(AccountsPanel.page(fix, url) == nil)
        }
    }

    @Test func whatIsLeftToTheTool() throws {
        #expect(AccountsPanel.nameProblem("alpha-alice") == nil)
        for bad in ["", "-x", "a b", "a,b"] { #expect(AccountsPanel.nameProblem(bad) != nil) }
        let r = try JSONDecoder().decode(AccountsRefresh.self, from: Data(#"{"new": ["x"], "changed": [], "gone": [], "failed": [{"login": "work", "code": "refused", "message": "The key was refused."}]}"#.utf8))
        #expect(r.problem == "work: The key was refused.")
    }

    @Test func whoHasTheTabs() throws {
        func manifest(_ features: [String]) throws -> ToolManifest { try JSONDecoder().decode(ToolManifest.self, from: Data(manifestJSON(features: features).utf8)) }
        let all = try manifest(["status", "config", "tokens", "accounts", "clients"]), none = try manifest(["status", "config", "tokens"])
        #expect(AccountsPanel.hasAccounts(all) && AccountsPanel.hasClients(all))
        #expect(!AccountsPanel.hasAccounts(none) && AccountsPanel.hasClients(none) && !AccountsPanel.limitsClients(none) && AccountsPanel.limitsClients(all))
        #expect(try !AccountsPanel.hasClients(manifest(["status", "config", "clients"])))
    }

    /// Decisions, Voice and Images: who has a token, and nothing to choose (spec 0076).
    @Test func clientsWithoutLimits() throws {
        let tokens = try JSONDecoder().decode(ToolTokens.self, from: Data(#"{"tokens":[{"name":"agent","created":"2026-12-20T15:00:00Z"},{"name":"test","own":true}]}"#.utf8))
        let list = ToolClients(tokens)
        #expect(list.clients.map(\.name) == ["agent", "test"] && list.clients.map { $0.own == true } == [false, true])
        #expect(!list.hasLimits && !list.hasLevels && list.publishing == nil)
    }

    @Test func aToolNamesItsAccounts() throws {
        let list = try JSONDecoder().decode(ToolClients.self, from: Data(#"""
        {"accounts_title":"sites","levels":[{"id":"read","title":"Can read","publishes":false}],"accounts":[],
         "clients":[{"name":"a","level":"read","all_accounts":true,"accounts":[]},{"name":"b","level":"read","all_accounts":false,"accounts":[]},
                    {"name":"c","level":"read","all_accounts":false,"accounts":["x","y","z"]}]}
        """#.utf8))
        #expect(list.clients.map(list.accountsText) == ["All sites", "No sites", "3 sites"])
        #expect(list.hasLimits && !list.hasLevels)
    }

    @Test func whatAClientMayDo() throws {
        let t = try JSONDecoder().decode(ToolClients.self, from: Data(Self.clients.utf8))
        #expect(t.clients.map(t.accountsText) == ["alpha-alice, alpha-bob (hidden)", "All accounts"])
        #expect(t.startsPublishing(from: "read", to: "later") && t.startsPublishing(from: nil, to: "later"))
        #expect(!t.startsPublishing(from: "later", to: "later") && !t.startsPublishing(from: "later", to: "read"))
        #expect(ToolClients.set("a", level: "read") == ["clients", "set", "a", "--level", "read"])
        #expect(ToolClients.set("a", accounts: .only([])) == ["clients", "set", "a", "--accounts="])
        let every = ["a", "b", "c"]
        #expect(ToolClients.Choice.all.toggling("b", of: every) == .only(["a", "c"]))
        #expect(ToolClients.Choice.only(["a"]).toggling("b", of: every).argument == "a,b")
        #expect(ToolClients.Choice.only(["a", "b"]).toggling("a", of: every) == .only(["b"]))
    }

    @Test func aTokenIsNeverInASentence() async throws {
        let dir = try TempFolder()
        for (body, wanted) in [(#"echo '{"name":"x","token":"zz-secret"}'"#, Result<String, ToolClients.Refusal>.success("zz-secret")),
                               (#"echo 'zz-secret'"#, .failure(.init(sentence: "The client was not added. The tool did not answer in the expected form."))),
                               (#"echo '{"token":"zz-secret"}'; exit 1"#, .failure(.init(sentence: "The client was not added. The tool did not answer in the expected form."))),
                               (#"echo '{"error":{"code":"exists","message":"There is already one."}}'; exit 1"#, .failure(.init(sentence: "There is already one.")))] {
            try dir.file("ctl", "#!/bin/sh\necho \"$*\" > args\n\(body)\n", executable: true)
            let got = await ToolClients.add("x", limits: ToolClients.limits(level: "read", accounts: .only(["a", "b"])), runner: CtlRunner(folder: dir.url, ctl: "ctl"))
            #expect(got == wanted)
            #expect(try String(contentsOf: dir.url.appendingPathComponent("args"), encoding: .utf8) == "tokens add x --level read --accounts=a,b --json\n")
        }
    }

    @Test func anAccountThatNeverHadANameCanBeAdded() throws {
        func account(_ state: String, _ name: String) throws -> ToolAccounts.Account {
            try JSONDecoder().decode(ToolAccounts.Account.self, from: Data(#"{"id":"a","name":\#(name),"login":"m","platform":"Alpha","profile":"p","state":"\#(state)"}"#.utf8))
        }
        #expect(try account("attention", "null").canBeShown && !account("attention", "\"n\"").canBeShown)
        #expect(try !account("gone", "null").canBeShown && account("attention", "\"n\"").isInUse)
    }

    /// Spec 0062.
    @Test func aNote() throws {
        func account(_ rest: String) throws -> ToolAccounts.Account {
            try JSONDecoder().decode(ToolAccounts.Account.self, from: Data(#"{"id":"a","login":"m","platform":"Alpha","profile":"p"\#(rest)}"#.utf8))
        }
        let with = try account(#","name":"x","state":"ok","note":"Mine.""#), none = try account(#","name":"x","state":"ok","note":null"#)
        #expect(with.note == "Mine." && with.canHaveNote && none.note == nil && none.canHaveNote)
        #expect(try !account(#","name":"x","state":"ok""#).canHaveNote)
        #expect(try !account(#","name":null,"proposed":"x","state":"new","note":null"#).canHaveNote)
        #expect(AccountsPanel.Change.note("x", text: "-a b").arguments == ["accounts", "note", "x", "--text=-a b"])
        #expect(AccountsPanel.Change.note("x", text: "").arguments.last == "--text=" && !AccountsPanel.Change.note("x", text: "").asks)
    }

    /// Spec 0063.
    @Test func aLevelForEachAccount() throws {
        func clients(_ client: String) throws -> (ToolClients, ToolClients.Client) {
            let t = try JSONDecoder().decode(ToolClients.self, from: Data(#"""
            {"levels": [{"id": "read", "title": "Reads", "publishes": false}, {"id": "full", "title": "Publishes", "publishes": true}],
             "accounts": [{"name": "a", "state": "ok"}, {"name": "b", "state": "ok"}], "clients": [\#(client)]}
            """#.utf8))
            return (t, t.clients[0])
        }
        let (t, c) = try clients(#"{"name":"c","level":"read","all_accounts":true,"accounts":[],"account_levels":{"b":"full"}}"#)
        #expect(c.level(for: "a") == "read" && c.level(for: "b") == "full" && t.commonLevel(of: c) == nil && t.levelText(c) == "Mixed")
        #expect(t.startsPublishing(c, to: "full") && !t.startsPublishing(c, to: "read"))
        let (o, one) = try clients(#"{"name":"c","level":"read","all_accounts":false,"accounts":["b"],"account_levels":{"b":"full"}}"#)
        #expect(o.levelText(one) == "Publishes" && o.accounts(of: one).map(\.name) == ["b"])
        let (n, broken) = try clients(#"{"name":"c","level":"full","all_accounts":true,"accounts":[],"account_levels":{"b":null}}"#)
        #expect(broken.level(for: "b") == nil && n.levelText(broken) == "Mixed" && n.title(of: nil) == "No access")
        let (l, old) = try clients(#"{"name":"c","level":"full","all_accounts":true,"accounts":[]}"#)
        #expect(old.accountLevels == nil && l.levelText(old) == "Publishes" && !l.startsPublishing(old, to: "full"))
        let (d, dead) = try clients(#"{"name":"c","level":null,"all_accounts":false,"accounts":[]}"#)
        #expect(d.levelText(dead) == "No access" && d.startsPublishing(dead, to: "full"))
        // "All" and a menu for each account, only where there is a choice between them.
        #expect(t.hasLevelsByAccount(c) && n.hasLevelsByAccount(broken))
        #expect(!o.hasLevelsByAccount(one) && !l.hasLevelsByAccount(old) && !d.hasLevelsByAccount(dead))
        #expect(ToolClients.set("c", account: "b", level: "full") == ["clients", "set", "c", "--account", "b", "--level", "full"])
    }

    /// Spec 0064.
    @Test func whatTheClientsDid() throws {
        func entry(_ result: String, _ reason: String = "null") throws -> ToolActivity.Entry {
            try JSONDecoder().decode(ToolActivity.self, from: Data(#"""
            {"since": null, "entries": [{"at": "2026-12-26T21:03:00-05:00", "client": "c", "action": "New entry", "account": null,
             "kind": "change", "result": "\#(result)", "reason": \#(reason)}]}
            """#.utf8)).entries[0]
        }
        #expect(try entry("ok").outcome == nil && entry("refused", #""Not allowed""#).outcome == "Refused: Not allowed")
        #expect(try entry("refused", #""Not allowed", "times": 9"#).outcome == "Refused 9 times: Not allowed")
        #expect(try entry("unknown").needsLook && entry("unknown").outcome == "Not known" && !entry("failed").needsLook)
        let utc = try #require(TimeZone(identifier: "UTC"))
        #expect(try entry("ok").time(Locale(identifier: "en_US"), utc).contains("Dec 27, 2026"))
        #expect(ToolActivity.Filter().arguments == ["activity", "--limit", "200"])
        #expect(ToolActivity.Filter(client: "c", account: "a", reads: true).arguments.suffix(5) == ["--client", "c", "--account", "a", "--reads"])
    }

    /// Spec 0065.
    @Test func theNoticeOfALogin() throws {
        let t = try JSONDecoder().decode(ToolAccounts.self, from: Data(#"""
        {"login_title": "Example account", "accounts": [], "notices": [{"id": "1h", "title": "1 hour", "minutes": 60}, {"id": "1d", "title": "1 day", "minutes": 1440}],
         "logins": [{"name": "a", "state": "ok", "notice": "1d"}, {"name": "b", "state": "ok", "notice": "1h"}, {"name": "c", "state": "ok", "notice": null}]}
        """#.utf8))
        let hour = t.notices![0], day = t.notices![1]
        #expect(t.logins.map { t.notice(of: $0)?.title } == ["1 day", "1 hour", nil])
        #expect(t.change(t.logins[0], to: hour) == .notice("a", "1h", asks: true) && t.change(t.logins[1], to: day) == .notice("b", "1d", asks: false))
        #expect(t.change(t.logins[2], to: day).asks)  // what it was is not known
        #expect(AccountsPanel.Change.notice("a", "1h", asks: true).arguments == ["logins", "notice", "a", "1h", "--yes"])
        #expect(AccountsPanel.Change.notice("a", "1h", asks: true).dryRun == ["logins", "notice", "a", "1h", "--dry-run"])
        #expect(AccountsPanel.Change.notice("b", "1d", asks: false).arguments == ["logins", "notice", "b", "1d"])
        #expect(try JSONDecoder().decode(ToolAccounts.self, from: Data(Self.accounts.utf8)).notices == nil)
    }

    /// Specs 0065 and 0066.
    @Test func theSwitchAndTheLevelsInBetween() throws {
        func clients(_ rest: String) throws -> ToolClients {
            try JSONDecoder().decode(ToolClients.self, from: Data(#"""
            {"levels": [{"id": "some", "title": "D", "publishes": false}, {"id": "later", "title": "S", "publishes": true}, {"id": "full", "title": "F", "publishes": true}],
             "accounts": [], "clients": []\#(rest)}
            """#.utf8))
        }
        let t = try clients("")
        #expect(t.startsPublishing(from: "some", to: "later") && t.startsPublishing(from: "later", to: "full") && t.startsPublishing(from: nil, to: "later"))
        #expect(!t.startsPublishing(from: "full", to: "later") && !t.startsPublishing(from: "full", to: "full") && !t.startsPublishing(from: "full", to: "gone"))
        #expect(t.publishing == nil && ToolClients.publishing(false) == ["clients", "pause"] && ToolClients.publishing(true) == ["clients", "resume"])
        func stopped(_ n: String) throws -> String { try #require(clients(#", "publishing": {"allowed": false, "scheduled": \#(n)}"#).publishing).stopped }
        #expect(try stopped("2").contains("Up to 2 scheduled items") && stopped("1").contains("One scheduled item"))
        #expect(try stopped("null").contains("may still go out") && stopped("0").contains("Nothing"))
    }

    /// Spec 0066.
    @Test func whatIsNews() throws {
        func entries(_ list: [(String, String)]) throws -> [ToolActivity.Entry] {
            let all = list.map { at, rest in
                #"{"at": "2026-12-26T\#(at)Z", "client": "agent", "action": "Schedule an item", "account": "alpha-alice", "kind": "change", "result": "ok", "reason": null\#(rest)}"#
            }
            return try JSONDecoder().decode(ToolActivity.self, from: Data(#"{"since": null, "entries": [\#(all.joined(separator: ","))]}"#.utf8)).entries
        }
        let pub = #", "publishes": true, "due": "2026-12-30T17:00:00+00:00""#
        let first = try entries([("10:00:05", pub), ("10:00:04", ""), ("10:00:03", pub)])
        let start = ActivityNews.Seen(at: try #require(first[2].date).addingTimeInterval(-1))
        let one = ActivityNews.new(in: first, after: start)
        #expect(one.entries.count == 2 && one.seen == .init(at: first[0].date!, count: 1))
        #expect(ActivityNews.new(in: first, after: one.seen).entries.isEmpty && ActivityNews.new(in: first, after: one.seen).seen == one.seen)
        // Another one in the same second, and an empty record.
        let more = try entries([("10:00:05", pub), ("10:00:05", pub), ("10:00:03", pub)])
        let two = ActivityNews.new(in: more, after: one.seen)
        #expect(two.entries.count == 1 && two.seen.count == 2 && ActivityNews.new(in: more, after: two.seen).entries.isEmpty)
        #expect(ActivityNews.new(in: [], after: two.seen).seen == two.seen)
        // A time still to come waits, and does not hold back the others; nor does having told up to such a time.
        let early = try #require(first[2].date).addingTimeInterval(1)
        let some = ActivityNews.new(in: first, after: start, now: early)
        #expect(some.entries.count == 1 && some.seen.at == first[2].date)
        #expect(ActivityNews.new(in: first, after: some.seen).entries.count == 1)
        let ahead = ActivityNews.new(in: [], after: .init(at: early.addingTimeInterval(9999), count: 1), now: early)
        #expect(ahead.seen == .init(at: early))

        let us = Locale(identifier: "en_US"), utc = try #require(TimeZone(identifier: "UTC"))
        let each = ActivityNews.messages(one.entries, inOne: false, us, utc)
        #expect(each.count == 2 && each[0].title == "agent: Schedule an item" && each[0].body.hasPrefix("alpha-alice · ") && each[0].body.contains("Dec 30, 2026"))
        let sum = ActivityNews.messages(one.entries, inOne: true, us, utc)
        #expect(sum == [.init(title: "Scheduled or published 2 times since you were last told", body: "agent · alpha-alice")])
        #expect(ActivityNews.messages(two.entries, inOne: true, us, utc).first?.title == "agent: Schedule an item")
        let before = try #require(first[0].date)
        #expect(first[0].dueText(us, utc, now: before)?.hasPrefix("Goes out Dec 30, 2026") == true)
        #expect(first[0].dueText(us, utc, now: before.addingTimeInterval(864_000))?.hasPrefix("Was to go out") == true && first[1].dueText() == nil)
    }

    @Test func onlyASafePageIsLinked() throws {
        func page(_ url: String) throws -> URL? {
            try JSONDecoder().decode(ToolActivity.self, from: Data(#"{"since": null, "entries": [], "page": {"title": "Open", "url": "\#(url)"}}"#.utf8)).page?.address
        }
        #expect(try page("https://example.invalid/a") != nil && page("http://example.invalid") == nil && page("file:///etc/passwd") == nil)
    }
}
