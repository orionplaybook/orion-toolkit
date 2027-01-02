import Foundation

/// `ctl settings list --json`, and what `set` and `reset` answer (spec 0078).
public struct ToolSettings: Decodable, Sendable, Equatable {
    public enum Value: Decodable, Sendable, Equatable {
        case text(String), flag(Bool), number(Int), list([String])

        public init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let b = try? c.decode(Bool.self) { self = .flag(b) }
            else if let n = try? c.decode(Int.self) { self = .number(n) }
            else if let l = try? c.decode([String].self) { self = .list(l) }
            else { self = .text(try c.decode(String.self)) }
        }
        /// As a form's field holds it: a number is typed, so it is text.
        public var field: FieldValue {
            switch self {
            case .text(let s): .text(s)
            case .flag(let b): .flag(b)
            case .number(let n): .text(String(n))
            case .list(let l): .list(l.isEmpty ? [""] : l)
            }
        }
    }
    public struct Setting: Decodable, Sendable, Equatable, Identifiable {
        public let id: String
        public let group: String
        public let title: String
        public let help: String
        public let type: String
        public let value: Value
        public let `default`: Value
        public let choices: [String]?
        public let min: Int?
        public let advanced: Bool?
        public var isChanged: Bool { value != self.default }

        public var isFolder: Bool { type == "folder" }
        /// Shown and changed with the same field as a form's; nil for a type this app does not know.
        public var field: FormField? {
            let kind: FormField.Kind
            switch type {
            case "boolean": kind = .boolean
            case "integer": kind = .integer(min: min.map(Double.init), max: nil)
            case "choice": kind = .choice(choices ?? [])
            case "text": kind = choices.map { .suggested($0) } ?? .text(multiline: false, path: false)
            case "folder": kind = .text(multiline: false, path: false)
            case "list": kind = .list(min: 0, max: nil, path: false)
            default: return nil
            }
            return FormField(name: id, label: title, help: help, kind: kind, required: true, defaultValue: nil)
        }
        /// These are changed by the click itself; what is typed waits for Save.
        public var changesAtOnce: Bool { type == "boolean" || type == "choice" }
    }
    public let settings: [Setting]

    /// What a mode shows, under its groups, in the tool's order.
    public func groups(advanced: Bool) -> [(title: String, settings: [Setting])] {
        var out: [(title: String, settings: [Setting])] = []
        for s in settings where s.field != nil && (advanced || s.advanced != true) {
            if let i = out.firstIndex(where: { $0.title == s.group }) { out[i].settings.append(s) } else { out.append((s.group, [s])) }
        }
        return out
    }

    public static func applies(to m: ToolManifest) -> Bool { m.has("settings") }
    public static let list = ["settings", "list"]
    public static func reset(_ id: String) -> [String] { ["settings", "reset", id] }
    /// In one word: a value may start with "-".
    public static func set(_ id: String, _ value: FieldValue) -> [String]? {
        argument(value).map { ["settings", "set", id, "--value=\($0)"] }
    }
    static func argument(_ value: FieldValue) -> String? {
        switch value {
        case .text(let s): return s.trimmingCharacters(in: .whitespacesAndNewlines)
        case .flag(let b): return b ? "true" : "false"
        case .list(let l):
            let items = l.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            return JSONValue.array(items.map(JSONValue.string)).text(pretty: false)
        case .options, .questions: return nil
        }
    }
    /// Whether what is in the field is another value than the one the tool has.
    public static func differs(_ draft: FieldValue, from value: Value) -> Bool { argument(draft) != argument(value.field) }
}
