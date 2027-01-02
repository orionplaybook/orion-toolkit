import Foundation

/// The contract versions this app understands (docs/TOOL-CONTRACT.md, "Versions").
public let supportedContracts: ClosedRange<Int> = 1...1

/// `orion-tool.json`, as docs/orion-tool.schema.json describes it.
public struct ToolManifest: Codable, Sendable, Equatable {
    public struct Install: Codable, Sendable, Equatable {
        public let script: String
        public let installedWhen: String
        enum CodingKeys: String, CodingKey {
            case script
            case installedWhen = "installed_when"
        }
    }

    public struct MCP: Codable, Sendable, Equatable {
        public let path: String
        /// What the app writes beside a form's field, by "tool.field" or "*.field"; "" for nothing.
        public let help: [String: String]?
        /// Fields left out of the forms, written the same way; they keep their default.
        public let hide: [String]?
        /// MCP tools shown in Advanced mode only.
        public let advanced: [String]?
        /// MCP tools shown after everything else.
        public let last: [String]?
        /// The form of a field, by "tool.field" or "*.field": options, levels or questions (spec 0018).
        public let forms: [String: String]?
        /// Values to pick from for a text field, by "tool.field" or "*.field"; others can be typed (spec 0038).
        public let choices: [String: [String]]?
        /// Text fields filled from a file, by "tool.field" or "*.field" (spec 0075).
        public let files: [String: FileSource]?
        /// What the switch calls an MCP tool, by its name (spec 0061).
        public let short: [String: String]?
    }

    /// Where the files for a text field come from: the command that lists them.
    public struct FileSource: Codable, Sendable, Hashable {
        public let list: [String]
        public let extensions: [String]?
        /// The field that can be filled in instead: exactly one of the two is needed.
        public let or: String?
        /// The command, for the newest files.
        public var arguments: [String] { list + ["--limit", "25"] }
    }

    public struct Requires: Codable, Sendable, Equatable {
        public let macos: String?
        public let arch: String?
        public let commands: [String]?
    }

    public struct Memory: Codable, Sendable, Equatable {
        public let typical: Double
        public let max: Double?
    }

    public struct Action: Codable, Sendable, Equatable {
        public struct Param: Codable, Sendable, Equatable {
            public let name: String
            public let title: String
            public let type: String
            public let required: Bool?
            public let positional: Bool?
            public let description: String?
            /// Allowed values, shown as a menu.
            public let choices: [String]?
            /// For `file` and `save`: the file extensions offered, without the dot.
            public let extensions: [String]?
            /// For `save`: left empty, the app gives a temporary file, to show or play the result.
            public let always: Bool?

            public init(name: String, title: String, type: String, required: Bool? = nil, positional: Bool? = nil,
                        description: String? = nil, choices: [String]? = nil, extensions: [String]? = nil,
                        always: Bool? = nil) {
                self.name = name; self.title = title; self.type = type; self.required = required
                self.positional = positional; self.description = description; self.choices = choices
                self.extensions = extensions; self.always = always
            }
        }
        public let id: String
        public let title: String
        /// What the switch calls it, when that is shorter (spec 0061).
        public let short: String?
        /// One sentence, the heading of the action's form.
        public let description: String?
        public let args: [String]
        public let long: Bool?
        public let params: [Param]?
        /// Shown in Advanced mode only.
        public let advanced: Bool?
        /// The MCP tool it gets ready: shown on that tool's page, and only while the status asks for it (spec 0080).
        public let helps: String?

        enum CodingKeys: String, CodingKey {
            case id, title, short, description, args, long, params, advanced
            case helps = "for"
        }

        public init(id: String, title: String, description: String? = nil, args: [String], long: Bool? = nil,
                    params: [Param]? = nil, advanced: Bool? = nil, short: String? = nil, helps: String? = nil) {
            self.id = id; self.title = title; self.description = description; self.args = args; self.long = long; self.params = params
            self.advanced = advanced; self.short = short; self.helps = helps
        }
    }

    public enum Kind: String, Codable, Sendable { case server, cli }

    public let contract: Int
    public let id: String
    public let name: String
    public let summary: String
    public let kind: Kind
    public let repository: String
    public let ctl: String
    public let install: Install?
    public let features: [String]
    public let mcp: MCP?
    public let requires: Requires?
    public let memoryGB: Memory?
    public let actions: [Action]?
    /// It has fields that this app does not know, and works without them (spec 0067). Not in the file.
    public var hasUnknownFields = false

    enum CodingKeys: String, CodingKey {
        case contract, id, name, summary, kind, repository, ctl, install, features, mcp, requires
        case memoryGB = "memory_gb"
        case actions
    }

    public func has(_ feature: String) -> Bool { features.contains(feature) }

    public static let fileName = "orion-tool.json"
}

/// Why a manifest cannot be used, in sentences for the user.
public enum ManifestProblem: Error, Sendable, Equatable {
    case unreadable(String)
    case contractTooNew(Int)
    case contractTooOld(Int)
    /// Fields that this app does not know, beside other problems: the tool is probably newer.
    case newer([String])
    case invalid([String])

    /// Settled by updating the app.
    public var isNewer: Bool {
        switch self {
        case .contractTooNew, .newer: true
        case .unreadable, .contractTooOld, .invalid: false
        }
    }

    public var sentences: [String] {
        switch self {
        case .unreadable(let why):
            return ["orion-tool.json cannot be read: \(why)"]
        case .contractTooNew(let v):
            return ["This tool follows contract \(v); this app knows up to \(supportedContracts.upperBound). Update the app."]
        case .contractTooOld(let v):
            return ["This tool follows contract \(v); this app needs at least \(supportedContracts.lowerBound). Update this tool."]
        case .newer(let list):
            return ["This tool seems to be made for a newer version of this app. Update the app."] + list
        case .invalid(let list):
            return list
        }
    }
}

public enum ManifestReader {
    /// Reads and checks the manifest in `folder`. Returns nil when there is no manifest.
    public static func read(folder: URL) -> Result<ToolManifest, ManifestProblem>? {
        let url = folder.appendingPathComponent(ToolManifest.fileName)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data: Data
        do { data = try Data(contentsOf: url) } catch {
            return .failure(.unreadable(error.localizedDescription))
        }
        // Read the contract version first, so a newer contract is reported as such and not as
        // a list of fields this app does not know.
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let contract = object["contract"] as? Int {
            if contract > supportedContracts.upperBound { return .failure(.contractTooNew(contract)) }
            if contract < supportedContracts.lowerBound { return .failure(.contractTooOld(contract)) }
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .failure(.invalid(["orion-tool.json must hold one JSON object"]))
        }
        // Every problem the schema would find, not only the first one decoding meets.
        let shapeProblems = ManifestShape.problems(object)
        let unknown = shapeProblems.contains(where: ManifestShape.isUnknownField)
        func failure(_ list: [String]) -> Result<ToolManifest, ManifestProblem> { .failure(unknown ? .newer(list) : .invalid(list)) }
        if !shapeProblems.allSatisfy(ManifestShape.isUnknownField) { return failure(shapeProblems) }
        var manifest: ToolManifest
        do {
            manifest = try JSONDecoder().decode(ToolManifest.self, from: data)
        } catch {
            return failure(shapeProblems + [describe(error)])
        }
        manifest.hasUnknownFields = unknown
        let problems = check(manifest, folder: folder)
        return problems.isEmpty ? .success(manifest) : failure(shapeProblems + problems)
    }

    /// The contract's rules that decoding alone does not enforce.
    public static func check(_ m: ToolManifest, folder: URL) -> [String] {
        var problems: [String] = []
        if !m.features.contains("status") { problems.append("features: must include \"status\"") }
        if m.kind == .server && !m.features.contains("config") {
            problems.append("features: a server must include \"config\"")
        }
        if m.kind == .cli && m.mcp != nil { problems.append("kind: a cli tool has no mcp") }
        if m.mcp == nil, let a = m.actions?.first(where: { $0.helps != nil }) { problems.append("actions: \(a.id) has \"for\", which needs mcp") }
        if m.kind == .cli && m.features.contains("service") {
            problems.append("kind: a cli tool has no service")
        }
        if m.features.contains(where: { $0.hasPrefix("models.") }) && !m.features.contains("models") {
            problems.append("features: models.discover, models.add, models.remove, models.load, models.unload, models.default and models.rename need \"models\" too")
        }
        let ctl = inside(folder, m.ctl)
        if ctl == nil { problems.append("ctl: \(m.ctl) leads outside the tool's folder") }
        if let install = m.install {
            let script = inside(folder, install.script)
            if script == nil { problems.append("install.script: \(install.script) leads outside the tool's folder") }
            if inside(folder, install.installedWhen) == nil {
                problems.append("install.installed_when: \(install.installedWhen) leads outside the tool's folder")
            }
            if let ctl, let script, ctl == script {
                problems.append("ctl: \(m.ctl) is the install script; ctl must be its own command")
            }
        }
        return problems
    }

    /// The file `relative` names inside `folder`, after following links; nil if it leaves it.
    public static func inside(_ folder: URL, _ relative: String) -> URL? {
        if relative.isEmpty || relative.hasPrefix("/") { return nil }
        let base = folder.resolvingSymlinksInPath().standardizedFileURL
        let target = base.appendingPathComponent(relative).resolvingSymlinksInPath().standardizedFileURL
        let basePath = base.path.hasSuffix("/") ? base.path : base.path + "/"
        return target.path.hasPrefix(basePath) ? target : nil
    }

    static func describe(_ error: Error) -> String {
        guard let e = error as? DecodingError else { return error.localizedDescription }
        func path(_ c: [CodingKey]) -> String {
            c.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".")
                .replacingOccurrences(of: ".[", with: "[")
        }
        switch e {
        case .keyNotFound(let key, let ctx):
            let p = path(ctx.codingPath + [key])
            return "\(p): missing (required)"
        case .typeMismatch(_, let ctx), .valueNotFound(_, let ctx):
            return "\(path(ctx.codingPath)): has the wrong type"
        case .dataCorrupted(let ctx):
            let p = path(ctx.codingPath)
            return p.isEmpty ? "not valid JSON" : "\(p): has a value this app does not accept"
        @unknown default:
            return error.localizedDescription
        }
    }
}
