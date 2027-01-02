import Foundation

/// `ctl accounts list --json`: the logins of an online service, and the profiles in them (spec 0057).
public struct ToolAccounts: Decodable, Sendable, Equatable {
    /// How many requests the service still allows a login, as it last said (spec 0059).
    public struct Usage: Decodable, Sendable, Equatable {
        public struct Window: Decodable, Sendable, Equatable {
            public let label: String
            public let left: Int
            public let resets: String
        }
        public let windows: [Window]
        public let low: Bool

        /// "Requests left: 147 (1 hour), 2,936 (7 days)"
        public func text(_ locale: Locale = .current) -> String? {
            guard !windows.isEmpty else { return nil }
            return "Requests left: " + windows.map {
                $0.left.formatted(.number.locale(locale)) + ($0.label.isEmpty ? "" : " (\($0.label))")
            }.joined(separator: ", ")
        }
        /// "1 hour: starts again 26 Dec 2026 at 15:08", one line each.
        public func resets(_ locale: Locale = .current, _ zone: TimeZone = .current) -> String {
            windows.compactMap { w in
                guard let date = try? Date(w.resets, strategy: .iso8601) else { return nil }
                var style = Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale)
                style.timeZone = zone
                return (w.label.isEmpty ? "Starts again " : "\(w.label): starts again ") + date.formatted(style)
            }.joined(separator: "\n")
        }
    }
    /// One account of the service, with its own key, which only the tool has.
    public struct Login: Decodable, Sendable, Equatable, Identifiable {
        public let name: String
        public let state: String
        public let plan: String?
        public let used: Int?
        public let limit: Int?
        public let problem: String?
        public let fix: String?
        public let url: String?
        public let usage: Usage?
        /// How far ahead clients must schedule: one of `notices`; nil when it cannot be read (spec 0065).
        public let notice: String?
        public var id: String { name }
        /// "Free · 2 of 3 used"
        public var figures: String? {
            let share = used.map { u in limit.map { "\(u) of \($0) used" } ?? "\(u) used" }
            let parts = [plan, share].compactMap { $0 }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        }
    }
    /// One profile, under the name that clients use; nil while it is new.
    public struct Account: Decodable, Sendable, Equatable, Identifiable {
        public let id: String
        public let name: String?
        public let proposed: String?
        public let login: String?
        public let platform: String
        public let profile: String
        public let state: String
        public let problem: String?
        public let fix: String?
        public let url: String?
        /// What clients are told about it (spec 0062).
        public let note: String?
        /// Whether the tool has notes at all: a null note is there, a missing one is not.
        public let takesNote: Bool
        public var shown: String { name ?? proposed ?? profile }
        /// What the commands know it by.
        public var key: String { name ?? id }
        /// Clients do not see it, and can be shown it: also one that needs attention and never had a name.
        public var canBeShown: Bool { state == "new" || state == "hidden" || (name == nil && state != "gone") }
        /// It has a name that clients use, or used until it went wrong.
        public var isInUse: Bool { name != nil && !canBeShown }
        public var canHaveNote: Bool { takesNote && isInUse }

        enum CodingKeys: String, CodingKey { case id, name, proposed, login, platform, profile, state, problem, fix, url, note }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            name = try c.decodeIfPresent(String.self, forKey: .name)
            proposed = try c.decodeIfPresent(String.self, forKey: .proposed)
            login = try c.decodeIfPresent(String.self, forKey: .login)
            platform = try c.decode(String.self, forKey: .platform)
            profile = try c.decode(String.self, forKey: .profile)
            state = try c.decode(String.self, forKey: .state)
            problem = try c.decodeIfPresent(String.self, forKey: .problem)
            fix = try c.decodeIfPresent(String.self, forKey: .fix)
            url = try c.decodeIfPresent(String.self, forKey: .url)
            note = try c.decodeIfPresent(String.self, forKey: .note)
            takesNote = c.contains(.note)
        }
    }
    /// A minimum notice that can be chosen for a login.
    public struct Notice: Decodable, Sendable, Equatable, Identifiable {
        public let id: String
        public let title: String
        public let minutes: Int
    }
    /// What the service calls a login: "Example account".
    public let loginTitle: String
    public let logins: [Login]
    public let accounts: [Account]
    /// The choices, shortest first; nil when the tool has no notice.
    public let notices: [Notice]?
    enum CodingKeys: String, CodingKey { case logins, accounts, notices, loginTitle = "login_title" }

    public func notice(of login: Login) -> Notice? { notices?.first { $0.id == login.notice } }

    /// The change to another notice. A shorter one asks first, and so does any when the one of now is not known.
    public func change(_ login: Login, to new: Notice) -> AccountsPanel.Change {
        .notice(login.name, new.id, asks: notice(of: login).map { new.minutes < $0.minutes } ?? true)
    }

    public func accounts(in login: Login) -> [Account] { accounts.filter { $0.login == login.name } }
}

/// What a tool's own `--dry-run` says a change will do.
public struct DryRun: Decodable, Sendable, Equatable {
    public let dryRun: Bool
    public let message: String
    enum CodingKeys: String, CodingKey { case message, dryRun = "dry_run" }
}

/// `ctl refresh --json`: only what went wrong; what changed is in the new list.
public struct AccountsRefresh: Decodable, Sendable, Equatable {
    public struct Failure: Decodable, Sendable, Equatable {
        public let login: String
        public let message: String
    }
    public let failed: [Failure]
    /// "work: The key was refused.", one line each, or nil.
    public var problem: String? { failed.isEmpty ? nil : failed.map { "\($0.login): \($0.message)" }.joined(separator: "\n") }
}

/// The rules of the Accounts and Clients tabs: who has one, and the commands behind them.
public enum AccountsPanel {
    /// MCP tools that only list the accounts: the tab takes their place on the page.
    public static let listTools: Set<String> = ["list_accounts", "accounts"]

    public static func hasAccounts(_ m: ToolManifest) -> Bool { m.has("accounts") }
    public static func hasClients(_ m: ToolManifest) -> Bool { m.has("tokens") }
    /// Whether the tool says what each client may do; else its clients are only listed (spec 0076).
    public static func limitsClients(_ m: ToolManifest) -> Bool { hasClients(m) && m.has("clients") }
    public static func hasActivity(_ m: ToolManifest) -> Bool { m.has("activity") }

    /// A change; `asks` ones say first what they will do.
    public enum Change: Sendable, Equatable {
        case show(id: String, name: String)
        case rename(String, to: String)
        case note(String, text: String)
        case remove(String)
        case renameLogin(String, to: String)
        case removeLogin(String)
        case notice(String, String, asks: Bool)

        public var asks: Bool {
            switch self {
            case .remove, .removeLogin: true
            case .notice(_, _, let asks): asks
            case .show, .rename, .note, .renameLogin: false
            }
        }

        private var words: [String] {
            switch self {
            case .show(let id, let name): ["accounts", "add", id, "--as", name]
            case .rename(let old, let new): ["accounts", "rename", old, new]
            // In one word: a note may start with "-".
            case .note(let name, let text): ["accounts", "note", name, "--text=\(text)"]
            case .remove(let name): ["accounts", "remove", name]
            case .renameLogin(let old, let new): ["logins", "rename", old, new]
            case .removeLogin(let name): ["logins", "remove", name]
            case .notice(let name, let id, _): ["logins", "notice", name, id]
            }
        }
        /// Without `--json`, which the runner adds.
        public var arguments: [String] { words + (asks ? ["--yes"] : []) }
        public var dryRun: [String] { words + ["--dry-run"] }
    }

    public static func refresh(_ login: String?) -> [String] { ["refresh"] + (login.map { ["--login", $0] } ?? []) }

    /// In Terminal, because they ask for a key.
    public static let addLogin = ["logins", "add", "--names-later"]
    public static func newKey(_ login: String) -> [String] { ["logins", "key", login] }

    /// The address a tool gives to settle a problem; only `https`.
    public static func page(_ fix: String?, _ url: String?) -> URL? {
        guard fix == "open", let url, let u = URL(string: url), u.scheme?.lowercased() == "https", u.host() != nil else { return nil }
        return u
    }

    /// Why a typed name cannot be sent; the tool has the last word on the rest.
    public static func nameProblem(_ name: String) -> String? {
        if name.isEmpty { return "It needs a name." }
        return name.hasPrefix("-") || name.contains(where: { $0.isWhitespace || $0 == "," }) ? "A name has no spaces or commas, and does not start with “-”." : nil
    }
}

/// `ctl clients list --json`, and what `clients set` answers (spec 0058).
public struct ToolClients: Decodable, Sendable, Equatable {
    public struct Level: Decodable, Sendable, Equatable, Identifiable {
        public let id: String
        public let title: String
        public let description: String?
        public let publishes: Bool
    }
    public struct Account: Decodable, Sendable, Equatable {
        public let name: String
        public let state: String
        /// "alpha-alice (hidden)": a client limited to it cannot use it now.
        public var shown: String { ["ok", "new"].contains(state) ? name : "\(name) (\(state == "attention" ? "needs attention" : state))" }
    }
    public struct Client: Decodable, Sendable, Equatable, Identifiable {
        public let name: String
        public let level: String?
        public let allAccounts: Bool
        public let accounts: [String]
        /// The accounts whose level is not `level`; nil when the tool has one level for all (spec 0063).
        public let accountLevels: [String: String?]?
        public let created: String?
        public let lastUsed: String?
        /// The tool made it for itself, such as for its self-test (spec 0076).
        public let own: Bool?
        public var id: String { name }
        enum CodingKeys: String, CodingKey {
            case own, name, level, accounts, created, allAccounts = "all_accounts", accountLevels = "account_levels", lastUsed = "last_used"
        }
        /// Its level with one account; nil: no access.
        public func level(for account: String) -> String? { accountLevels?[account] ?? level }
    }
    /// The owner's switch over all clients (spec 0066).
    public struct Publishing: Decodable, Sendable, Equatable {
        public let allowed: Bool
        /// How many scheduled items are still to go out; nil when that is not known.
        public let scheduled: Int?
        /// Said while it is off.
        public var stopped: String {
            let items = switch scheduled {
            case 0?: "Nothing that a client scheduled is still to go out."
            case 1?: "One scheduled item may still go out. You can stop it in the service."
            case let n?: "Up to \(n) scheduled items still go out. You can stop them in the service."
            case nil: "What was scheduled before may still go out. Look in the service."
            }
            return "No client can schedule or publish now. " + items
        }
    }
    /// From the one that allows least to the one that allows most.
    public let levels: [Level]
    public let accounts: [Account]
    public let clients: [Client]
    /// Nil when the tool has no such switch.
    public let publishing: Publishing?
    /// The tool's own word for its accounts, such as "sites" (spec 0076).
    public let accountsTitle: String?
    enum CodingKeys: String, CodingKey { case levels, accounts, clients, publishing, accountsTitle = "accounts_title" }

    /// The clients of a tool that does not limit them: who has a token, and no more.
    public init(_ tokens: ToolTokens) {
        levels = []; accounts = []; publishing = nil; accountsTitle = nil
        clients = tokens.tokens.map {
            Client(name: $0.name, level: nil, allAccounts: true, accounts: [], accountLevels: nil, created: $0.created, lastUsed: nil, own: $0.own)
        }
    }
    /// Whether the tool says what each client may do. A tool that does has a level.
    public var hasLimits: Bool { !levels.isEmpty }
    /// With one level there is nothing to choose.
    public var hasLevels: Bool { levels.count > 1 }
    /// What the accounts are called: "accounts", or the tool's word.
    public var accountsWord: String { accountsTitle ?? "accounts" }

    /// Whether a new level lets a client publish more than it could before.
    public func startsPublishing(from old: String?, to new: String) -> Bool {
        guard let i = levels.firstIndex(where: { $0.id == new }), levels[i].publishes else { return false }
        return i > levels.firstIndex { $0.id == old } ?? -1
    }

    /// The accounts a client may use, whatever it may do there.
    public func accounts(of c: Client) -> [Account] { c.allAccounts ? accounts : accounts.filter { c.accounts.contains($0.name) } }

    /// Whether its accounts can have a level each: the tool must know how, and there must be more than one.
    public func hasLevelsByAccount(_ c: Client) -> Bool { c.level != nil && c.accountLevels != nil && accounts(of: c).count > 1 }

    /// The level of all its accounts, or nil when they differ or it has no access.
    public func commonLevel(of c: Client) -> String? {
        let every = Set(accounts(of: c).map { c.level(for: $0.name) })
        return every.count > 1 ? nil : every.first ?? c.level
    }
    /// What its level menu says: "Can only read", "Mixed" or "No access".
    public func levelText(_ c: Client) -> String {
        if Set(accounts(of: c).map { c.level(for: $0.name) }).count > 1 { return "Mixed" }
        return title(of: commonLevel(of: c))
    }
    public func title(of level: String?) -> String { levels.first { $0.id == level }?.title ?? "No access" }

    /// Whether setting one level for all lets it publish with an account where it could not before.
    public func startsPublishing(_ c: Client, to new: String) -> Bool {
        ([c.level] + accounts(of: c).map { c.level(for: $0.name) }).contains { startsPublishing(from: $0, to: new) }
    }

    /// The accounts of a client in words.
    public func accountsText(_ c: Client) -> String {
        if c.allAccounts { return "All \(accountsWord)" }
        if c.accounts.isEmpty { return "No \(accountsWord)" }
        return c.accounts.count > 2 ? "\(c.accounts.count) \(accountsWord)" : c.accounts.map(shown).joined(separator: ", ")
    }
    public func shown(_ name: String) -> String { accounts.first { $0.name == name }?.shown ?? name }

    /// Which accounts a client may use; `all` has those added later too.
    public enum Choice: Sendable, Equatable {
        case all, only([String])
        public var argument: String {
            switch self {
            case .all: "all"
            case .only(let names): names.joined(separator: ",")
            }
        }
        public func has(_ name: String) -> Bool {
            switch self {
            case .all: true
            case .only(let names): names.contains(name)
            }
        }
        /// One account more or less; one less than all is a list of the others.
        public func toggling(_ name: String, of every: [String]) -> Choice {
            switch self {
            case .all: .only(every.filter { $0 != name })
            case .only(let names): .only(names.contains(name) ? names.filter { $0 != name } : names + [name])
            }
        }
    }
    public func choice(of c: Client) -> Choice { c.allAccounts ? .all : .only(c.accounts) }

    public static let list = ["clients", "list"]
    public static func set(_ name: String, level: String) -> [String] { ["clients", "set", name, "--level", level] }
    public static func set(_ name: String, account: String, level: String) -> [String] {
        ["clients", "set", name, "--account", account, "--level", level]
    }
    public static func set(_ name: String, accounts: Choice) -> [String] { ["clients", "set", name, "--accounts=\(accounts.argument)"] }
    public static func publishing(_ allowed: Bool) -> [String] { ["clients", allowed ? "resume" : "pause"] }
    /// For a new client: what it may do, and with which accounts.
    public static func limits(level: String, accounts: Choice) -> [String] { ["--level", level, "--accounts=\(accounts.argument)"] }
    public static func revoke(_ name: String) -> [String] { ["tokens", "revoke", name] }

    /// A new client's token, to be shown once, or why there is none. The output may hold the token, so
    /// it is never put into a sentence: only the tool's own error message is.
    public static func add(_ name: String, limits: [String], runner: CtlRunner) async -> Result<String, Refusal> {
        let failed = "The client was not added."
        let output: CtlOutput
        do { output = try await runner.run(["tokens", "add", name] + limits + ["--json"]) }
        catch let e as CtlError { return .failure(Refusal(sentence: "\(failed) \(e.sentence)")) }
        catch { return .failure(Refusal(sentence: failed)) }
        let object = (try? JSONSerialization.jsonObject(with: output.stdout)) as? [String: Any]
        if let error = object?["error"] as? [String: Any] {
            return .failure(Refusal(sentence: error["message"] as? String ?? failed))
        }
        guard output.exitCode == 0, let token = object?["token"] as? String, !token.isEmpty else {
            return .failure(Refusal(sentence: "\(failed) The tool did not answer in the expected form."))
        }
        return .success(token)
    }
    public struct Refusal: Error, Sendable, Equatable {
        public let sentence: String
        public init(sentence: String) { self.sentence = sentence }
    }
}
