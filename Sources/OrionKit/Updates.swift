import Foundation

/// Newer than what the tool has, but never installed by its updates: someone decides and tests it (spec 0026).
public struct HeldVersion: Decodable, Sendable, Equatable {
    public let what: String
    public let name: String
    public let current: String?
    public let available: String
    public let released: String?

    /// "Python 3.15.3 is available", or nil when there is nothing to say.
    public static func sentence(_ held: [HeldVersion]?) -> String? {
        guard let held, !held.isEmpty else { return nil }
        let names = held.map { "\($0.name) \($0.available)" }
        if names.count == 1 { return names[0] + " is available" }
        return names.dropLast().joined(separator: ", ") + " and \(names[names.count - 1]) are available"
    }
}

/// `ctl update --check --json` (spec 0024).
public struct UpdateCheck: Decodable, Sendable, Equatable {
    public struct Change: Decodable, Sendable, Equatable, Hashable {
        public let what: String
        public let name: String
        public let old: String?
        public let new: String?
        public let released: String?

        /// "0.40.0 → 0.41.0"; a model's commit is cut to what tells it apart.
        public var versions: String {
            func short(_ v: String?) -> String? { v.map { what == "model" ? String($0.prefix(8)) : $0 } }
            switch (short(old), short(new)) {
            case (let o?, let n?): return "\(o) → \(n)"
            case (nil, let n?): return "new, \(n)"
            case (_, nil): return "removed"
            }
        }
    }
    public let changes: [Change]
    public let waiting: [Change]
    public let problems: [String]?
    public let note: String?
    public var held: [HeldVersion]?
    public var upToDate: Bool { changes.isEmpty && (problems ?? []).isEmpty && note == nil }
}

/// `ctl autoupdate status --json`: the weekly update, and how the last update ended.
public struct AutoUpdate: Decodable, Sendable, Equatable {
    public struct Last: Decodable, Sendable, Equatable {
        public let finished: String
        public let result: String
        public let ok: Bool
        public let changed: Int?
        public let error: String?

        /// "Updated, 3 changes", "Rolled back": the tool's word, in a sentence.
        public var sentence: String {
            switch result {
            case "updated": return "Updated" + (changed.map { ", \($0) change\($0 == 1 ? "" : "s")" } ?? "")
            case "up-to-date": return "Nothing to update"
            case "rolled-back": return "Failed; the previous versions are back"
            case "went-back": return "Went back to the other version"
            case "interrupted": return "Stopped before anything changed"
            default: return result.prefix(1).uppercased() + result.dropFirst().replacingOccurrences(of: "-", with: " ")
            }
        }
        public var date: Date? { AutoUpdate.date(finished) }
    }

    static func date(_ text: String) -> Date? {
        if let d = ISO8601DateFormatter().date(from: text) { return d }
        // Without a time zone it is this Mac's time.
        let local = DateFormatter()
        local.locale = Locale(identifier: "en_US_POSIX")
        local.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return local.date(from: String(text.prefix(19)))
    }
    public let enabled: Bool
    public let weekday: String?
    public let time: String?
    public let last: Last?
    /// The version `update --back` returns to (spec 0027).
    public struct Previous: Decodable, Sendable, Equatable {
        public let saved: String
        /// It is the newer one, left by going back.
        public let newer: Bool?
        public let changed: Int?

        public var action: String { newer == true ? "Return to newer version" : "Go back" }

        /// What going there changes, for the question before it.
        public func effect(on tool: String, weekly: Bool) -> String {
            let day = AutoUpdate.date(saved)?.formatted(date: .long, time: .omitted) ?? String(saved.prefix(10))
            let what = changed.map { $0 == 1 ? "1 version changes" : "\($0) versions change" } ?? "Its versions change"
            var out = newer == true ? "\(what), to those you left on \(day)." : "\(what) back to what they were before the update of \(day)."
            out += " Your models stay, and \(tool) restarts."
            if weekly { out += " The weekly update is turned off: it would install the latest versions again." }
            return out
        }
    }
    public var previous: Previous?
    /// What the last update found.
    public var held: [HeldVersion]?

    public static let days = [("mon", "Monday"), ("tue", "Tuesday"), ("wed", "Wednesday"), ("thu", "Thursday"),
                              ("fri", "Friday"), ("sat", "Saturday"), ("sun", "Sunday")]
    public static func enable(weekday: String, time: String) -> [String] {
        ["autoupdate", "enable", "--weekday", weekday, "--time", time]
    }
    public static let disable = ["autoupdate", "disable"]
    public static let back = ["update", "--back"]
}
