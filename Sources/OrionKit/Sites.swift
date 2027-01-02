import Foundation

/// `ctl sites list --json`, and what a change answers: the websites a tool reads with its owner's sign-in (spec 0077).
public struct ToolSites: Decodable, Sendable, Equatable {
    public struct Site: Decodable, Sendable, Equatable, Identifiable {
        public let name: String
        public let site: String
        /// `paid`, or `free` for one with a number of articles a month.
        public let account: String
        public let state: String
        public let problem: String?
        public let today: Int
        public let perDay: Int
        public let thisMonth: Int?
        public let perMonth: Int?
        public let clients: [String]
        public var id: String { name }
        enum CodingKeys: String, CodingKey {
            case name, site, account, state, problem, today, clients, perDay = "per_day", thisMonth = "this_month", perMonth = "per_month"
        }
        public var isFree: Bool { account == "free" }
        public var isSignedOut: Bool { state == "signed_out" }

        /// "2 of 40 pages today · 3 of 5 articles left this month"
        public var figures: String {
            var parts = ["\(today) of \(perDay) pages today"]
            if isFree, let perMonth { parts.append("\(max(perMonth - (thisMonth ?? 0), 0)) of \(perMonth) articles left this month") }
            return parts.joined(separator: " · ")
        }
        /// "For my-agent and notes", or that nobody may use it.
        public var clientsText: String {
            clients.isEmpty ? "No client may use it yet. Choose which ones under Clients."
                : "For " + clients.formatted(.list(type: .and).locale(Locale(identifier: "en_GB")))
        }
    }
    public let sites: [Site]
}

/// The rules of the Sites tab, and the commands behind it.
public enum SitesPanel {
    public static func applies(to m: ToolManifest) -> Bool { m.has("sites") }
    public static let list = ["sites", "list"]

    /// A change that needs no window.
    public enum Change: Sendable, Equatable {
        case account(String, perMonth: Int?)
        case signOut(String)
        case remove(String)

        /// Without `--json`, which the runner adds.
        public var arguments: [String] {
            switch self {
            case .account(let name, let perMonth): ["sites", "set", name] + kind(perMonth)
            case .signOut(let name): ["sites", "signout", name]
            case .remove(let name): ["sites", "remove", name]
            }
        }
    }

    /// A number of articles a month is what makes an account a free one.
    static func kind(_ perMonth: Int?) -> [String] { perMonth.map { ["--account", "free", "--per-month", String($0)] } ?? ["--account", "paid"] }

    /// These open the tool's own window and end when it is closed.
    public static func add(_ name: String, url: String, perMonth: Int?) -> [String] { ["sites", "add", name, url] + kind(perMonth) }
    public static func signIn(_ name: String) -> [String] { ["sites", "signin", name] }

    /// The address as it is sent: "example.com" gets its "https://". Nil when it is not one.
    public static func address(_ typed: String) -> String? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: \.isWhitespace), !text.hasPrefix("-") else { return nil }
        let full = text.contains("://") ? text : "https://" + text
        guard let u = URL(string: full), ["http", "https"].contains(u.scheme?.lowercased()), let host = u.host(), host.contains(".") else { return nil }
        return full
    }

    /// Why a new site cannot be added; the tool has the last word on the rest.
    public static func problem(name: String, url: String, taken: Set<String>) -> String? {
        if let p = AccountsPanel.nameProblem(name) { return p }
        if taken.contains(name.lowercased()) { return "There is already a site with this name." }
        return address(url) == nil ? "It needs the address of the site, such as https://example.com." : nil
    }
}
