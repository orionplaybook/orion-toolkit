import Foundation

// MARK: - Forms from input schemas (spec 0015)

public struct FormField: Sendable, Equatable, Identifiable {
    public enum Kind: Sendable, Equatable {
        /// Text; `multiline` for long text, `path` for a file path (with Choose…).
        case text(multiline: Bool, path: Bool)
        case choice([String])
        /// One of the tool's models; `other` when a name can also be typed.
        case model([String], earlier: [String] = [], other: Bool)
        /// A value the chosen model takes (spec 0034), or another one typed.
        case ofModel(named: [String], own: [String])
        /// One of the values the manifest suggests (`mcp.choices`, spec 0038), or another one typed.
        case suggested([String])
        /// The text of a file, one of those the tool lists or another one (`mcp.files`, spec 0075). Its value is the path.
        case fileText(or: String?)
        case integer(min: Double?, max: Double?)
        case number(min: Double?, max: Double?)
        case boolean
        /// A list of strings, between `min` and `max` entries.
        case list(min: Int, max: Int?, path: Bool)
        /// JSON typed by hand; `allowsText` when plain text that is not JSON goes as a string.
        case json(allowsText: Bool, schema: String)
        /// A path to write, chosen with a Save panel offering these extensions.
        case save(extensions: [String])
        /// Rows of a name and its meaning, at least two (spec 0018).
        case options
        /// Rows in order, lowest first, at least two.
        case levels
        /// Typed questions, at least one.
        case questions
    }

    public let name: String
    public let label: String
    public let help: String
    public let kind: Kind
    public let required: Bool
    public let defaultValue: JSONValue?
    /// For a path field: the file extensions the Open panel allows (empty: any file).
    public var extensions: [String] = []
    /// One of two fields of which exactly one is needed.
    public var eitherOr = false
    public var id: String { name }
    public var isFileText: Bool { if case .fileText = kind { return true }; return false }
    public var isModel: Bool { if case .model = kind { return true }; return false }
    public var isOfModel: Bool { if case .ofModel = kind { return true }; return false }
    /// Whether its help fits on one line of a column. A longer one gets the whole width: in a column it would wrap
    /// early, with the space beside it empty.
    public var hasShortHelp: Bool { help.count <= 40 }
    /// Needs the whole width of a form; the others go side by side, when their help is short.
    public var isWide: Bool {
        switch kind {
        case .text(let multiline, let path): return multiline || path
        case .list, .json, .save, .model, .ofModel, .suggested, .fileText, .options, .levels, .questions: return true
        case .choice, .integer, .number, .boolean: return false
        }
    }

    public init(name: String, label: String, help: String, kind: Kind, required: Bool, defaultValue: JSONValue?,
                extensions: [String] = []) {
        self.name = name; self.label = label; self.help = help; self.kind = kind; self.required = required
        self.defaultValue = defaultValue; self.extensions = extensions
    }
}

/// What a person has entered in a field.
public enum FieldValue: Sendable, Equatable {
    case text(String)
    case flag(Bool)
    case list([String])
    case options([OptionRow])
    case questions([Question])
}

/// A name and when it applies.
public struct OptionRow: Sendable, Equatable {
    public var name: String
    public var meaning: String
    public init(_ name: String = "", _ meaning: String = "") { self.name = name; self.meaning = meaning }
}

/// One of several questions about the same text. What another kind needs is kept, not sent.
public struct Question: Sendable, Equatable {
    public enum Kind: String, Sendable, CaseIterable {
        case yesNo = "noul", choice, score
        public var title: String {
            switch self { case .yesNo: return "Yes or no"; case .choice: return "Choice"; case .score: return "Score" }
        }
    }
    public var kind: Kind
    public var instructions: String
    public var options: [OptionRow]
    public var levels: [String]
    public init(kind: Kind = .yesNo, instructions: String = "", options: [OptionRow] = [OptionRow(), OptionRow()],
                levels: [String] = ["", ""]) {
        self.kind = kind; self.instructions = instructions; self.options = options; self.levels = levels
    }
}

public enum FormBuilder {
    /// The forms a manifest can name for a field (`mcp.forms`).
    static let forms: Set<String> = ["options", "levels", "questions"]

    /// The fields with the forms the manifest names for them.
    public static func withForms(_ fields: [FormField], _ forms: [String: String]?, for tool: String) -> [FormField] {
        guard let forms else { return fields }
        return fields.map { f in
            let kind: FormField.Kind
            switch forms["\(tool).\(f.name)"] ?? forms["*.\(f.name)"] {
            case "options": kind = .options
            case "levels": kind = .levels
            case "questions": kind = .questions
            default: return f
            }
            return FormField(name: f.name, label: f.label, help: f.help, kind: kind, required: f.required,
                             defaultValue: f.defaultValue)
        }
    }

    /// The text fields with the values the manifest suggests for them, as a menu.
    public static func withSuggestions(_ fields: [FormField], _ choices: [String: [String]]?, for tool: String) -> [FormField] {
        guard let choices else { return fields }
        return fields.map { f in
            guard let values = choices["\(tool).\(f.name)"] ?? choices["*.\(f.name)"], !values.isEmpty,
                  case .text(multiline: false, path: false) = f.kind else { return f }
            return FormField(name: f.name, label: f.label, help: f.help, kind: .suggested(values), required: f.required,
                             defaultValue: f.defaultValue)
        }
    }

    /// The text fields that the manifest fills from a file (`mcp.files`). Goes last: it marks the field to fill in instead.
    public static func withFiles(_ fields: [FormField], _ files: [String: ToolManifest.FileSource]?, for tool: String) -> [FormField] {
        guard let files else { return fields }
        var out = fields
        for (i, f) in fields.enumerated() {
            guard let source = files["\(tool).\(f.name)"] ?? files["*.\(f.name)"], case .text = f.kind else { continue }
            let other = source.or.flatMap { or in fields.firstIndex { $0.name == or && $0.name != f.name && !$0.required } }
            out[i] = FormField(name: f.name, label: f.label, help: f.help, kind: .fileText(or: f.required ? nil : other.map { fields[$0].name }),
                               required: f.required, defaultValue: nil, extensions: source.extensions ?? [])
            if let other, !f.required { out[i].eitherOr = true; out[other].eitherOr = true }
        }
        return out
    }

    /// `create_image` → "Create image"; `wait_s` → "Wait(s)".
    public static func readable(_ name: String) -> String {
        var n = name
        var unit = ""
        if n.hasSuffix("_s") { n.removeLast(2); unit = "(s)" }
        let words = n.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst() + unit
    }

    /// The fields with a text field named `model` turned into a menu of the models that fit
    /// `user`, an MCP tool or action. Unchanged while the models are not known.
    public static func withModels(_ fields: [FormField], _ models: ToolModels?, for user: String, other: Bool)
        -> [FormField] {
        guard let models else { return fields }
        let names = models.names(for: user), earlier = models.earlierNames(for: user)
        guard !(names.isEmpty && earlier.isEmpty) else { return fields }
        return fields.map { f in
            guard f.name == "model", case .text = f.kind else { return f }
            return FormField(name: f.name, label: f.label, help: f.help, kind: .model(names, earlier: earlier, other: other),
                             required: f.required, defaultValue: f.defaultValue)
        }
    }

    /// The fields with the text fields that have known values for the chosen model turned into menus.
    public static func withChoices(_ fields: [FormField], _ models: ToolModels?, for user: String, _ values: [String: FieldValue])
        -> [FormField] {
        guard let models, fields.contains(where: \.isModel) else { return fields }
        let choices = models.choices(for: user, chosen: text(values["model"]))
        return fields.map { f in
            guard let c = choices[f.name], case .text(_, path: false) = f.kind else { return f }
            return FormField(name: f.name, label: f.label, help: f.help, kind: .ofModel(named: c.named, own: c.own),
                             required: f.required, defaultValue: f.defaultValue)
        }
    }

    /// The values once `model` is another one: what was picked for the model before, and the new one
    /// does not have, is left out. A name that was typed stays.
    public static func changingModel(_ values: [String: FieldValue], to model: String, _ models: ToolModels?, for user: String)
        -> [String: FieldValue] {
        var new = values
        new["model"] = .text(model)
        guard let models else { return new }
        let after = models.choices(for: user, chosen: model)
        for (name, before) in models.choices(for: user, chosen: text(values["model"])) {
            let value = text(values[name])
            if before.all.contains(value), after[name]?.all.contains(value) != true { new[name] = nil }
        }
        return new
    }

    private static func text(_ v: FieldValue?) -> String {
        if case .text(let s)? = v { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        return ""
    }

    /// The fields with the manifest's own help texts (`mcp.help`) in place of the schema's.
    public static func withHelp(_ fields: [FormField], _ help: [String: String]?, for tool: String) -> [FormField] {
        guard let help else { return fields }
        return fields.map { f in
            guard let text = help["\(tool).\(f.name)"] ?? help["*.\(f.name)"] else { return f }
            return FormField(name: f.name, label: f.label, help: text, kind: f.kind, required: f.required,
                             defaultValue: f.defaultValue, extensions: f.extensions)
        }
    }

    /// The fields without those the manifest leaves out (`mcp.hide`). A required one always stays.
    public static func without(_ hidden: [String]?, _ fields: [FormField], for tool: String) -> [FormField] {
        let hidden = Set(hidden ?? [])
        return fields.filter { $0.required || !(hidden.contains("\(tool).\($0.name)") || hidden.contains("*.\($0.name)")) }
    }

    /// What a form asks for. Default mode: only what is required, or one of two that are, so that everything else keeps the
    /// tool's defaults. Advanced mode: all of it, the required fields first, then the model.
    public static func shown(_ fields: [FormField], advanced: Bool) -> (main: [FormField], options: [FormField]) {
        let main = fields.filter { $0.required || $0.eitherOr }
        guard advanced else { return (main, []) }
        let rest = fields.filter { !$0.required && !$0.eitherOr }
        return (main + rest.filter(\.isModel), rest.filter { !$0.isModel })
    }

    /// Short names for buttons side by side: a second word that several two-word names share says
    /// nothing there. "Create image", "Edit image", "List models" → "Create", "Edit", "List models".
    public static func shortNames(_ names: [String]) -> [String] {
        let words = names.map { $0.split(separator: " ").map(String.init) }
        let shared = Dictionary(grouping: words.filter { $0.count == 2 }, by: { $0[1] })
            .filter { _, w in w.count > 1 && !["model", "models"].contains { $0 == w[0][1] } }
        let short = zip(names, words).map { name, w in w.count == 2 && shared[w[1]] != nil ? w[0] : name }
        return Set(short).count == names.count ? short : names
    }

    /// The names in a switch: the ones a tool gives itself, else as above. Never two that are the same (spec 0061).
    public static func switchNames(_ names: [String], given: [String?]) -> [String] {
        let short = zip(shortNames(names), given).map { $1 ?? $0 }
        return Set(short).count == names.count ? short : names
    }

    /// A long description as its first sentence, also when it runs over several lines, and the rest.
    /// A sentence too long for a heading ends at its colon instead.
    public static func firstSentence(_ text: String) -> (first: String, rest: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var end = t.range(of: "\n\n")?.lowerBound ?? t.endIndex
        let from = t.index(t.startIndex, offsetBy: 20, limitedBy: end) ?? end
        if let r = t.range(of: #"(?<!e\.g|i\.e)\.\s"#, options: .regularExpression, range: from..<end) {
            end = t.index(after: r.lowerBound)
        }
        var first = String(t[..<end]), restStart = end
        if first.count > 120, let r = t.range(of: #":\s"#, options: .regularExpression, range: from..<end) {
            first = t[..<r.lowerBound] + "."
            restStart = r.upperBound
        }
        return (first.replacingOccurrences(of: "\n", with: " "),
                String(t[restStart...]).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// The field of a tool that takes an image file, if it has one: what "Edit" on an image fills in.
    public static func imageField(_ tool: MCPTool) -> FormField? {
        fields(tool.inputSchema).first { f in
            guard ["image", "images"].contains(f.name) else { return false }
            switch f.kind { case .text(_, true), .list(_, _, true): return true; default: return false }
        }
    }

    static let longText: Set<String> = ["prompt", "text", "state", "instructions"]
    static let pathNames: Set<String> = ["file", "files", "path", "image", "images"]

    /// The fields of an input schema, in its order.
    public static func fields(_ schema: JSONValue) -> [FormField] {
        let required = Set(schema["required"]?.array?.compactMap(\.string) ?? [])
        return (schema["properties"]?.members ?? []).map { m in
            field(m.key, m.value, required: required.contains(m.key), defs: schema["$defs"])
        }
    }

    static func field(_ name: String, _ raw: JSONValue, required: Bool, defs: JSONValue?) -> FormField {
        let s = resolve(raw, defs)
        let help = s["description"]?.string ?? raw["description"]?.string ?? ""
        // Pydantic's automatic titles ("Wait S") read worse than the name made readable.
        let automatic = name.split(separator: "_").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        let label = s["title"]?.string.flatMap { $0 == automatic ? nil : $0 } ?? readable(name)
        let path = pathNames.contains(name) || help.lowercased().contains("path")
        var kind: FormField.Kind

        // Optional values: anyOf [X, null] is X, left empty.
        var options = (s["anyOf"] ?? s["oneOf"])?.array?.map { resolve($0, defs) } ?? []
        options.removeAll { $0["type"]?.string == "null" }
        let t = options.count == 1 ? options[0] : s
        let types = options.count > 1 ? options.compactMap { $0["type"]?.string } : [t["type"]?.string].compactMap { $0 }

        if options.count > 1 {
            kind = .json(allowsText: types.contains("string"), schema: raw.text(pretty: true))
        } else if let e = t["enum"]?.array?.compactMap(\.string), !e.isEmpty {
            kind = .choice(e)
        } else {
            switch types.first {
            case "string":
                let long = longText.contains(name) || (t["maxLength"]?.number ?? 0) > 200
                kind = .text(multiline: long, path: path && !long)
            case "integer": kind = .integer(min: t["minimum"]?.number, max: t["maximum"]?.number)
            case "number": kind = .number(min: t["minimum"]?.number ?? t["exclusiveMinimum"]?.number,
                                          max: t["maximum"]?.number)
            case "boolean": kind = .boolean
            case "array" where t["items"].map({ resolve($0, defs)["type"]?.string == "string" }) == true
                && t["items"].map({ resolve($0, defs)["enum"] == nil }) == true:
                kind = .list(min: Int(t["minItems"]?.number ?? 0), max: t["maxItems"].flatMap { $0.number }.map(Int.init),
                             path: path)
            default:
                kind = .json(allowsText: false, schema: raw.text(pretty: true))
            }
        }
        let def = s["default"] ?? raw["default"]
        return FormField(name: name, label: label, help: help, kind: kind, required: required,
                         defaultValue: def.flatMap { $0.isNull ? nil : $0 })
    }

    /// Follows a `$ref` to `#/$defs/Name`.
    static func resolve(_ v: JSONValue, _ defs: JSONValue?) -> JSONValue {
        guard let ref = v["$ref"]?.string, ref.hasPrefix("#/$defs/"), let d = defs?[String(ref.dropFirst(8))]
        else { return v }
        return d
    }

    /// What a field shows before anything is typed: its default.
    public static func initialValue(_ f: FormField) -> FieldValue {
        switch f.kind {
        case .boolean: return .flag(f.defaultValue?.bool ?? false)
        case .list(let min, _, _):
            let items = f.defaultValue?.array?.compactMap(\.string) ?? []
            return .list(items.isEmpty ? Array(repeating: "", count: Swift.max(min, 1)) : items)
        case .options: return .options([OptionRow(), OptionRow()])
        case .levels: return .list(["", ""])
        case .questions: return .questions([Question()])
        case .json:
            guard let d = f.defaultValue else { return .text("") }
            return .text(d.string ?? d.text(pretty: true))
        default:
            guard let d = f.defaultValue else { return .text("") }
            if let s = d.string { return .text(s) }
            return .text(d.text())
        }
    }

    /// The arguments for a call, or the problems that stop it, one sentence each.
    public static func arguments(_ fields: [FormField], _ values: [String: FieldValue]) -> Result<JSONValue, Problems> {
        var members: [JSONValue.Member] = []
        var problems: [String] = []
        for f in fields {
            let v = values[f.name] ?? initialValue(f)
            switch (f.kind, v) {
            case (.boolean, .flag(let b)):
                members.append(.init(f.name, .bool(b)))
            case (.list(let min, let max, _), .list(let items)):
                let kept = items.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                if kept.isEmpty {
                    if f.required { problems.append("\(f.label) is needed.") }
                    continue
                }
                if kept.count < min { problems.append("\(f.label): at least \(min).") }
                if let max, kept.count > max { problems.append("\(f.label): at most \(max).") }
                members.append(.init(f.name, .array(kept.map(JSONValue.string))))
            case (.options, .options(let rows)):
                switch options(rows, f.label) {
                case .failure(let p): problems += p.sentences
                case .success(let v): if let v { members.append(.init(f.name, v)) } else if f.required { problems.append(f.label + " are needed: at least two.") }
                }
            case (.levels, .list(let rows)):
                switch levels(rows, f.label) {
                case .failure(let p): problems += p.sentences
                case .success(let v): if let v { members.append(.init(f.name, v)) } else if f.required { problems.append(f.label + " are needed: at least two.") }
                }
            case (.questions, .questions(let list)):
                switch questions(list) {
                case .failure(let p): problems += p.sentences
                case .success(let v): members.append(.init(f.name, v))
                }
            case (_, .text(let raw)):
                let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if text.isEmpty {
                    if f.required { problems.append("\(f.label) is needed.") }
                    continue
                }
                switch f.kind {
                case .integer(let lo, let hi):
                    guard let n = Int(text) else { problems.append("\(f.label): a whole number."); continue }
                    if let p = bounds(f.label, Double(n), lo, hi) { problems.append(p); continue }
                    members.append(.init(f.name, .number(Double(n))))
                case .number(let lo, let hi):
                    guard let n = Double(text.replacingOccurrences(of: ",", with: ".")) else {
                        problems.append("\(f.label): a number."); continue
                    }
                    if let p = bounds(f.label, n, lo, hi) { problems.append(p); continue }
                    members.append(.init(f.name, .number(n)))
                case .json(let allowsText, _):
                    do {
                        let v = try JSONValue.parse(text)
                        // Text that happens to be JSON ("42", "true") is still text.
                        let whole = v.members != nil || v.array != nil
                        members.append(.init(f.name, allowsText && !whole ? .string(raw) : v))
                    }
                    catch let e as JSONValue.ParseError {
                        if allowsText { members.append(.init(f.name, .string(raw))) }
                        else { problems.append("\(f.label): not valid JSON (\(e.description)).") }
                    } catch { problems.append("\(f.label): not valid JSON.") }
                default:
                    members.append(.init(f.name, .string(f.kind == .text(multiline: true, path: false) ? raw : text)))
                }
            default:
                continue
            }
        }
        for f in fields {
            guard case .fileText(let or?) = f.kind, let other = fields.first(where: { $0.name == or }) else { continue }
            let given = members.filter { $0.key == f.name || $0.key == or }.count
            if given == 0 { problems.append("Fill in “\(other.label)” or choose a file.") }
            if given == 2 { problems.append("Use “\(other.label)” or a file, not both.") }
        }
        return problems.isEmpty ? .success(.object(members)) : .failure(Problems(sentences: problems))
    }

    /// Rows as an object of strings; nil when all are empty.
    static func options(_ rows: [OptionRow], _ label: String) -> Result<JSONValue?, Problems> {
        let kept = rows.map { OptionRow(trimmed($0.name), trimmed($0.meaning)) }.filter { !($0.name.isEmpty && $0.meaning.isEmpty) }
        guard !kept.isEmpty else { return .success(nil) }
        if kept.contains(where: \.name.isEmpty) { return .failure(Problems(sentences: ["\(label): one has no name."])) }
        if let r = kept.first(where: \.meaning.isEmpty) {
            return .failure(Problems(sentences: ["\(label): say when “\(r.name)” applies."]))
        }
        var seen = Set<String>()
        if let twice = kept.first(where: { !seen.insert($0.name).inserted }) {
            return .failure(Problems(sentences: ["\(label): “\(twice.name)” is there twice."]))
        }
        guard kept.count > 1 else { return .failure(Problems(sentences: ["\(label): at least two."])) }
        return .success(.object(kept.map { .init($0.name, .string($0.meaning)) }))
    }

    static func levels(_ rows: [String], _ label: String) -> Result<JSONValue?, Problems> {
        let kept = rows.map(trimmed).filter { !$0.isEmpty }
        guard !kept.isEmpty else { return .success(nil) }
        guard kept.count > 1 else { return .failure(Problems(sentences: ["\(label): at least two."])) }
        return .success(.array(kept.map(JSONValue.string)))
    }

    /// Questions keyed `q1`, `q2`… in their order; the first problem of the first question that has one.
    static func questions(_ list: [Question]) -> Result<JSONValue, Problems> {
        var members: [JSONValue.Member] = []
        for (i, q) in list.enumerated() {
            func fail(_ s: String) -> Result<JSONValue, Problems> {
                .failure(Problems(sentences: [list.count > 1 ? "Question \(i + 1): \(s.prefix(1).lowercased() + s.dropFirst())" : s]))
            }
            let text = trimmed(q.instructions)
            if text.isEmpty { return fail("Say what to decide.") }
            var m: [JSONValue.Member] = [.init("type", .string(q.kind.rawValue)), .init("instructions", .string(text))]
            let criteria: Result<JSONValue?, Problems>
            switch q.kind {
            case .yesNo: criteria = .success(nil)
            case .choice: criteria = options(q.options, "Options")
            case .score: criteria = levels(q.levels, "Levels")
            }
            switch criteria {
            case .failure(let p): return fail(p.sentences[0])
            case .success(let v?): m.append(.init("criteria", v))
            case .success(nil): if q.kind != .yesNo { return fail(q.kind == .choice ? "Options are needed: at least two." : "Levels are needed: at least two.") }
            }
            members.append(.init("q\(i + 1)", .object(m)))
        }
        return .success(.object(members))
    }

    private static func trimmed(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }

    public struct Problems: Error, Equatable { public let sentences: [String] }

    static func bounds(_ label: String, _ n: Double, _ lo: Double?, _ hi: Double?) -> String? {
        func show(_ d: Double) -> String { d.rounded() == d ? String(Int64(d)) : String(d) }
        if let lo, n < lo { return "\(label): at least \(show(lo))." }
        if let hi, n > hi { return "\(label): at most \(show(hi))." }
        return nil
    }
}

// MARK: - Results by type

public enum ResultPart: Sendable, Equatable {
    case text(String)
    /// Indented JSON.
    case json(String)
    case image(Data)
    /// A file the answer names that exists on this Mac.
    case file(URL, FileKind)
    case error(String)
    /// A decision model's answers, with the whole answer as JSON (spec 0018).
    case answers([Answer], note: String, json: String)
    /// A finished transcript, to save as a file (spec 0037); its text is shown by the part after it.
    case transcript(TranscriptFile)
    /// A list with links, or a document (spec 0079); the part after it is the whole answer as JSON.
    case found(Reading.Found)
    case document(Reading.Document)
    /// Text cut to the limit, with its full length.
    case cut(shown: String, total: Int)

    public enum FileKind: Sendable, Equatable { case image, audio, other }
}

public enum ResultSorter {
    public static let textLimit = 1_000_000
    public static let imageLimit = 20_000_000

    /// The parts to show for an answer, in order: an error, then each content part, then the
    /// files it names that exist.
    public static func parts(_ r: MCPResult, fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) })
        -> [ResultPart] {
        if r.isError { return [.error(r.errorText.isEmpty ? "The tool reported an error." : r.errorText)] }
        var out: [ResultPart] = []
        var files: [String] = []
        for c in r.content {
            switch c {
            case .text(let t):
                if let v = try? JSONValue.parse(t), v.members != nil || v.array != nil {
                    files += paths(in: v)
                    if let t = TranscriptFile.read(v) { out.append(.transcript(t)) } else if let r = reading(v) { out.append(r) }
                    out.append(answers(v) ?? limited(v.text(pretty: true), json: true))
                } else {
                    out.append(limited(t, json: false))
                }
            case .image(let data, _):
                out.append(data.count > imageLimit
                           ? .text("Image too large to show (\(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file))).")
                           : .image(data))
            case .other(let type):
                out.append(.text("(\(type) content, not shown)"))
            }
        }
        if let s = r.structured, s.members != nil, !r.content.contains(where: { if case .text = $0 { return true }; return false }) {
            files += paths(in: s)
            if let t = TranscriptFile.read(s) { out.append(.transcript(t)) } else if let r = reading(s) { out.append(r) }
            out.append(answers(s) ?? limited(s.text(pretty: true), json: true))
        }
        var seen = Set<String>()
        for p in files where p.hasPrefix("/") && fileExists(p) && seen.insert(p).inserted {
            out.append(.file(URL(fileURLWithPath: p), kind(of: p)))
        }
        // A saved picture is shown from its file: the server's small preview of it adds nothing.
        if out.contains(where: { if case .file(_, .image) = $0 { return true }; return false }) {
            out.removeAll { if case .image = $0 { return true }; return false }
        }
        return out
    }

    static func reading(_ v: JSONValue) -> ResultPart? {
        guard Answer.read(v) == nil else { return nil }
        return Reading.Found.read(v).map(ResultPart.found) ?? Reading.Document.read(v).map(ResultPart.document)
    }

    /// What a mode shows of an answer: Default has a transcript's words in place of its JSON (spec 0038), and a list or
    /// a document without its JSON (spec 0079).
    public static func shown(_ parts: [ResultPart], advanced: Bool) -> [ResultPart] {
        guard !advanced else { return parts }
        var out: [ResultPart] = [], transcript: TranscriptFile?, skip = false
        for p in parts {
            if skip { skip = false; continue }
            if let t = transcript {
                transcript = nil
                out.append(limited(t.words, json: false))  // in place of the JSON, which always follows
                continue
            }
            switch p {
            case .transcript(let t): transcript = t
            case .found, .document: skip = true
            default: break
            }
            out.append(p)
        }
        return out
    }

    static func answers(_ v: JSONValue) -> ResultPart? {
        guard let list = Answer.read(v) else { return nil }
        return .answers(list, note: Answer.note(v), json: v.text(pretty: true))
    }

    static func limited(_ s: String, json: Bool) -> ResultPart {
        if s.utf8.count <= textLimit { return json ? .json(s) : .text(s) }
        return .cut(shown: start(of: s, textLimit), total: s.utf8.count)
    }

    static func start(of s: String, _ bytes: Int) -> String { String(s.utf8.prefix(bytes)) ?? String(s.prefix(bytes / 4)) }

    /// Every string under a `file` or `files` key, at any depth.
    static func paths(in v: JSONValue) -> [String] {
        switch v {
        case .object(let m):
            return m.flatMap { member -> [String] in
                if member.key == "file" || member.key == "files" {
                    if let s = member.value.string { return [s] }
                    if let a = member.value.array { return a.compactMap(\.string) }
                }
                return paths(in: member.value)
            }
        case .array(let a): return a.flatMap(paths(in:))
        default: return []
        }
    }

    public static func kind(of path: String) -> ResultPart.FileKind {
        switch URL(fileURLWithPath: path).pathExtension.lowercased() {
        case "png", "jpg", "jpeg", "webp", "gif", "heic", "tiff": return .image
        case "mp3", "wav", "m4a", "aac", "flac", "ogg", "opus", "aiff", "caf": return .audio
        default: return .other
        }
    }
}
