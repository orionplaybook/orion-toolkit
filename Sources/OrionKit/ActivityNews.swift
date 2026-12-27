import Foundation

/// What the owner hears of: a client that scheduled or published something (spec 0066). Only names and times.
public enum ActivityNews {
    /// How far the entries were told: the time of the last one, and how many had that same second.
    public struct Seen: Codable, Sendable, Equatable {
        public var at: Date
        public var count: Int
        public init(at: Date, count: Int = 0) { (self.at, self.count) = (at, count) }
        /// Nothing before now is news.
        public static func now(_ date: Date = Date()) -> Seen { Seen(at: Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down))) }
    }

    public struct Message: Sendable, Equatable {
        public let title: String
        public let body: String
    }

    /// More than this at once are told in one message.
    public static let mostAtOnce = 5

    /// The entries that were not told yet, newest first, and how far it is then. A time still to come, from a clock that was
    /// wrong, waits until then, and does not hold back the others.
    public static func new(in entries: [ToolActivity.Entry], after told: Seen, now: Date = Date()) -> (entries: [ToolActivity.Entry], seen: Seen) {
        let seen = told.at > now ? .now(now) : told
        let dated = entries.compactMap { e in e.publishes == true ? e.date.map { (entry: e, date: $0) } : nil }.filter { $0.date <= now }
        let later = dated.filter { $0.date > seen.at }
        let same = dated.filter { $0.date == seen.at }
        let news = (later + same.prefix(max(0, same.count - seen.count))).map(\.entry)
        guard let last = later.map(\.date).max() else { return (news, Seen(at: seen.at, count: max(seen.count, same.count))) }
        return (news, Seen(at: last, count: later.count { $0.date == last }))
    }

    /// One message for each, oldest first; or one for all of them, when they are many, or after the app was closed or could not show any.
    public static func messages(_ news: [ToolActivity.Entry], inOne: Bool, _ locale: Locale = .current, _ zone: TimeZone = .current) -> [Message] {
        if inOne, news.count > 1 {
            let clients = Set(news.map(\.client)).sorted(), accounts = Set(news.compactMap(\.account)).sorted()
            return [Message(title: "Scheduled or published \(news.count) times since you were last told",
                            body: clients.joined(separator: ", ") + (accounts.isEmpty ? "" : " · " + accounts.joined(separator: ", ")))]
        }
        return news.reversed().map { e in
            Message(title: "\(e.client): \(e.action)",
                    body: [e.account, e.dueText(locale, zone), e.outcome].compactMap { $0 }.joined(separator: " · "))
        }
    }
}
