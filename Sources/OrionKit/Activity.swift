import Foundation

/// `ctl activity --json`: what a tool's clients did, newest first, as the tool words it (spec 0064).
public struct ToolActivity: Decodable, Sendable, Equatable {
    public struct Entry: Decodable, Sendable, Equatable {
        public let at: String
        public let client: String
        public let action: String
        public let account: String?
        public let kind: String
        public let result: String
        public let reason: String?
        /// How often the same refusal or failure came, when more than once.
        public let times: Int?
        /// When what was scheduled goes out (spec 0066).
        public let due: String?
        /// Something is or will be public because of it, or may be.
        public let publishes: Bool?

        public var date: Date? { try? Date(at, strategy: .iso8601) }

        /// "26 Dec 2026 at 21:03"
        public func time(_ locale: Locale = .current, _ zone: TimeZone = .current) -> String {
            date.map { Self.words($0, locale, zone) } ?? at
        }
        /// "Goes out 30 Dec 2026 at 12:00", or "Was to go out ..." once that is past: nobody asked the service since.
        public func dueText(_ locale: Locale = .current, _ zone: TimeZone = .current, now: Date = Date()) -> String? {
            guard let due, let date = try? Date(due, strategy: .iso8601) else { return nil }
            return (date > now ? "Goes out " : "Was to go out ") + Self.words(date, locale, zone)
        }
        private static func words(_ date: Date, _ locale: Locale, _ zone: TimeZone) -> String {
            var style = Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale)
            style.timeZone = zone
            return date.formatted(style)
        }
        /// Nothing for what worked; else the state and the reason. A word this app does not know is shown as it is.
        public var outcome: String? {
            let word = switch result {
            case "ok": nil as String?
            case "refused": "Refused"
            case "failed": "Failed"
            case "unknown": "Not known"
            default: result.capitalized
            }
            return word.map { w in times.map { "\(w) \($0) times" } ?? w }.map { w in reason.map { "\(w): \($0)" } ?? w }
        }
        /// It may or may not have happened, so someone has to look.
        public var needsLook: Bool { result == "unknown" }
    }
    public let since: String?
    public let entries: [Entry]
    /// The service's own page, where a scheduled item can be changed or stopped.
    public struct Page: Decodable, Sendable, Equatable {
        public let title: String
        public let url: String
        public var address: URL? { AccountsPanel.page("open", url) }
    }
    public let page: Page?

    /// Only what scheduled or published something: other changes never push one out of the answer.
    public static let published = ["activity", "--published", "--limit", "200"]

    /// What the list is limited to. The tool does the limiting, so that the newest that fit are all there.
    public struct Filter: Sendable, Equatable {
        public var client: String?
        public var account: String?
        public var reads = false
        public init(client: String? = nil, account: String? = nil, reads: Bool = false) {
            (self.client, self.account, self.reads) = (client, account, reads)
        }
        public var arguments: [String] {
            ["activity", "--limit", "200"] + (client.map { ["--client", $0] } ?? []) + (account.map { ["--account", $0] } ?? [])
                + (reads ? ["--reads"] : [])
        }
    }
}
