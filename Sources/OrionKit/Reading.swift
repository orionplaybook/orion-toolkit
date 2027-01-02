import Foundation

/// Results to read (spec 0079). What is in them was written by strangers: it is shown as plain text, and only web addresses become links.
public enum Reading {
    /// An `http` or `https` address with a host; anything else is never a link.
    public static func link(_ s: String?) -> URL? {
        guard let s, let u = URL(string: s), ["http", "https"].contains(u.scheme?.lowercased()), u.host()?.isEmpty == false else { return nil }
        return u
    }

    private static func line(_ v: JSONValue?) -> String? {
        let text = v?.string ?? v?.array.map { $0.compactMap(\.string).joined(separator: ", ") }
        guard let one = text?.split(whereSeparator: \.isWhitespace).joined(separator: " "), !one.isEmpty else { return nil }
        return one
    }

    /// "2026-12-31" for a full time, too.
    private static func day(_ v: JSONValue?) -> String? {
        line(v).map { $0.wholeMatch(of: /\d{4}-\d{2}-\d{2}T.*/) == nil ? $0 : String($0.prefix(10)) }
    }

    /// An answer with `results`, each with a title and an address.
    public struct Found: Sendable, Equatable {
        public struct Item: Sendable, Equatable {
            public let title: String
            public let url: URL
            /// "example.com · 2026-12-31 · A. Writer"
            public let about: String
            public let excerpt: String?
        }
        public let items: [Item]
        public let note: String?

        public static func read(_ v: JSONValue) -> Found? {
            guard let list = v["results"]?.array else { return nil }
            var items: [Item] = []
            for r in list {
                guard let title = line(r["title"]), let url = link(r["url"]?.string) else { return nil }
                let about = [line(r["site"]) ?? url.host(), day(r["published"]), line(r["authors"]), line(r["journal"])].compactMap { $0 }
                items.append(Item(title: title, url: url, about: about.joined(separator: " · "), excerpt: line(r["excerpt"])))
            }
            return Found(items: items, note: line(v["note"]))
        }
    }

    /// An answer with a document's `markdown`, or with a `summary` and its `points`.
    public struct Document: Sendable, Equatable {
        public let title: String?
        /// Where it came from, when that is not a web address.
        public let source: String?
        public let url: URL?
        public let about: String
        public let note: String?
        public let hidesOrders: Bool
        /// What is shown and copied, and the full length in bytes when that is only a part.
        public let text: String
        public let total: Int?

        public static func read(_ v: JSONValue, limit: Int = ResultSorter.textLimit) -> Document? {
            let whole: String
            if let m = v["markdown"]?.string { whole = m }
            else if let s = v["summary"]?.string, let points = v["points"]?.array {
                whole = ([s] + points.compactMap(line).map { "• " + $0 }).joined(separator: "\n\n")
            } else { return nil }
            let url = link(v["source"]?.string)
            let size = whole.utf8.count
            let shown = size <= limit ? whole : ResultSorter.start(of: whole, limit)
            return Document(title: line(v["title"]), source: url == nil ? line(v["source"]) : nil, url: url,
                            about: [line(v["author"]), day(v["published"])].compactMap { $0 }.joined(separator: " · "),
                            note: line(v["note"]), hidesOrders: v["hidden_instructions"]?.bool == true, text: shown, total: size <= limit ? nil : size)
        }
    }
}
