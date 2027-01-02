import Foundation

/// `ctl status --json` (docs/schemas/ctl-status.schema.json).
public struct ToolStatus: Decodable, Sendable, Equatable {
    public struct LoadedModel: Decodable, Sendable, Equatable {
        public let name: String
        public let memoryGB: Double?
        enum CodingKeys: String, CodingKey {
            case name
            case memoryGB = "memory_gb"
        }
    }

    /// A process that makes up the tool (spec 0008): its own (`tool`) or one working for it (`engine`).
    public struct Process: Decodable, Sendable, Equatable, Hashable {
        public let name: String
        public let pid: Int32
        public let role: String
        public var isEngine: Bool { role == "engine" }
    }

    /// What the tool runs on: Python, mflux, LM Studio... (spec 0026).
    public struct Part: Decodable, Sendable, Equatable {
        public let name: String
        public let version: String
    }

    public let installed: Bool
    public let running: Bool
    public let message: String
    public let url: String?
    public let service: String?
    public let version: String?
    public let memoryGB: Double?
    public let loadedModels: [LoadedModel]?
    public let processes: [Process]?
    public let runsOn: [Part]?
    /// What the tool still needs from its user and its `setup` would settle, in one sentence (spec 0028).
    public let setupNeeded: String?
    /// The actions that get an MCP tool ready and are needed now, by their id: why, in one or two sentences (spec 0080).
    public let actionNeeded: [String: String]?
    private let details: Details?
    /// The version the running server answers with; `version` is the one in its folder (spec 0045).
    public var runningVersion: String? { details?.runningVersion }
    public var runsItsFolder: Bool { running && version != nil && version == runningVersion }

    /// Free for each tool to fill: anything unexpected in it is left out, never an error.
    private struct Details: Decodable, Sendable, Equatable {
        let runningVersion: String?
        enum CodingKeys: String, CodingKey { case runningVersion = "running_version" }
        init(from decoder: Decoder) throws {
            runningVersion = try? decoder.container(keyedBy: CodingKeys.self).decode(String.self, forKey: .runningVersion)
        }
    }
    /// "Python 3.14.11 · mflux 0.24.0 · MLX 0.32.5"
    public var runsOnLine: String? {
        guard let runsOn, !runsOn.isEmpty else { return nil }
        return runsOn.prefix(4).map { "\($0.name) \($0.version)" }.joined(separator: " · ")
    }

    enum CodingKeys: String, CodingKey {
        case installed, running, message, url, service, version, processes, details
        case memoryGB = "memory_gb"
        case loadedModels = "loaded_models"
        case runsOn = "runs_on"
        case setupNeeded = "setup_needed"
        case actionNeeded = "action_needed"
    }
}

/// `ctl config --json`: only what the app shows. Settings stay with the tool.
public struct ToolConfig: Decodable, Sendable, Equatable {
    public let url: String?
    public let mcpURL: String?
    public let files: [String]
    /// Where the tool saves what it makes: for every client, and for those with their own folder.
    public struct SavesTo: Decodable, Sendable, Equatable {
        public let folder: String
        public let clients: [String: String]?
    }
    public let savesTo: SavesTo?
    /// A secret the tool needs for another program: whether it is there, never the secret.
    public struct Key: Decodable, Sendable, Equatable {
        public let name: String
        public let set: Bool
        public let file: String?
        public let problem: String?
        public let command: [String]?
    }
    public let keys: [Key]?
    enum CodingKeys: String, CodingKey {
        case url, files, keys
        case mcpURL = "mcp_url"
        case savesTo = "saves_to"
    }
    /// The folder of what is made for one client, by its token's name.
    public func folder(for client: String) -> URL? {
        (savesTo?.clients?[client] ?? savesTo?.folder).map { URL(fileURLWithPath: $0, isDirectory: true) }
    }
}

/// `ctl tokens list --json`: names only; a token is never listed.
public struct ToolTokens: Decodable, Sendable, Equatable {
    public struct Consumer: Decodable, Sendable, Equatable {
        public let name: String
        /// When it was made, as the tool wrote it (ISO 8601).
        public let created: String?
        /// The tool made it for itself, such as for its self-test (spec 0076).
        public let own: Bool?
        public init(name: String, created: String? = nil, own: Bool? = nil) { self.name = name; self.created = created; self.own = own }
        public var createdDate: Date? {
            guard let created else { return nil }
            let f = ISO8601DateFormatter()
            if let d = f.date(from: created) { return d }
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return f.date(from: created)
        }
    }
    public let tokens: [Consumer]
}

/// `ctl folders list --json`, and what `folders add` and `folders remove` answer (spec 0050).
public struct ToolFolders: Decodable, Sendable, Equatable {
    public struct Folder: Decodable, Sendable, Equatable, Identifiable {
        public let path: String
        public let removable: Bool
        public let note: String?
        public var id: String { path }
        /// "~/Recordings", as people write it.
        public func shown(home: String = NSHomeDirectory()) -> String {
            path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
        }
    }
    public let folders: [Folder]
    /// Every client without folders of its own reads these too.
    public let shared: Bool
    /// The MCP tool under whose form they are shown.
    public let usedBy: String
    /// After an add or a remove: the tool must restart to use it.
    public let changed: Bool?
    enum CodingKeys: String, CodingKey { case folders, shared, changed, usedBy = "used_by" }

    public enum Change: Sendable, Equatable { case add(String), remove(String) }

    /// The command that lists them, or changes them first, as the app's own token name sees them.
    public static func arguments(_ change: Change? = nil, client: String = AppAccess.consumer) -> [String] {
        switch change {
        case nil: ["folders", "list", "--client", client, "--json"]
        case .add(let p): ["folders", "add", p, "--client", client, "--json"]
        case .remove(let p): ["folders", "remove", p, "--client", client, "--json"]
        }
    }
}

/// What the list command of `mcp.files` answers: files whose text can fill a field (spec 0075).
public struct ToolFiles: Decodable, Sendable, Equatable {
    public struct File: Decodable, Sendable, Equatable, Identifiable {
        public let path: String
        public let title: String
        public let detail: String?
        public var id: String { path }
    }
    public let files: [File]

    /// Most a file may have. The contract asks servers to accept that much.
    public static let limit = 4_000_000

    /// One line for each file in the menu, by its path; the file's name too where two would read the same.
    public static func names(_ files: [File]) -> [String: String] {
        let lines = files.map { f in
            let title = oneLine(f.title)
            return [title.count > 70 ? title.prefix(69) + "…" : title, oneLine(f.detail ?? "")].filter { !$0.isEmpty }.joined(separator: "  –  ")
        }
        let count = Dictionary(grouping: lines, by: { $0 }).mapValues(\.count)
        return Dictionary(zip(files, lines).map { f, l in
            (f.path, count[l]! > 1 ? "\(l)  –  \((f.path as NSString).lastPathComponent)" : l)
        }, uniquingKeysWith: { a, _ in a })
    }

    private static func oneLine(_ s: String) -> String {
        s.components(separatedBy: CharacterSet.whitespacesAndNewlines.union(.controlCharacters)).filter { !$0.isEmpty }.joined(separator: " ")
    }

    public struct Problem: Error, Equatable, Sendable { public let sentence: String }

    /// The arguments with the text of each chosen file in place of its path.
    public static func withTexts(_ fields: [FormField], _ arguments: JSONValue) -> Result<JSONValue, Problem> {
        let names = Set(fields.filter(\.isFileText).map(\.name))
        var members: [JSONValue.Member] = []
        for m in arguments.members ?? [] {
            guard names.contains(m.key), let path = m.value.string else { members.append(m); continue }
            switch text(of: path) {
            case .failure(let p): return .failure(p)
            case .success(let t): members.append(.init(m.key, .string(t)))
            }
        }
        return .success(.object(members))
    }

    static func text(of path: String) -> Result<String, Problem> {
        let name = (path as NSString).lastPathComponent
        func no(_ why: String) -> Result<String, Problem> { .failure(Problem(sentence: "“\(name)” \(why)")) }
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) else { return no("is no longer there. Choose another file.") }
        guard !isFolder.boolValue else { return no("is a folder.") }
        let size = (try? FileManager.default.attributesOfItem(atPath: (path as NSString).resolvingSymlinksInPath)[.size] as? Int) ?? 0
        guard size <= limit else { return no("is too large: at most \(limit / 1_000_000) MB.") }
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
            return no("could not be read. macOS may not allow this app to read its folder: see Privacy & Security in System Settings.")
        }
        guard let text = String(data: data, encoding: .utf8) else { return no("is not a text file.") }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return no("is empty.") }
        return .success(text)
    }
}

/// `ctl models list --json`.
public struct ToolModels: Decodable, Sendable, Equatable {
    public struct Model: Decodable, Sendable, Equatable {
        public let name: String
        public let kind: String
        public let `default`: Bool?
        public let loaded: Bool?
        public let sizeGB: Double?
        /// For a model in memory: the memory it takes now, and how it is loaded (spec 0011).
        public let memoryGB: Double?
        public let contextLength: Int?
        public let busy: Bool?
        public let lastUsed: String?
        /// The MCP tools and actions whose `model` this model can be; nil: all of them.
        public let usedBy: [String]?
        /// Those among them that use this model when none is given.
        public let defaultFor: [String]?
        /// What the model is good for, in the tool's words.
        public let description: String?
        /// Where it came from on Hugging Face, its licence, and its other names (spec 0020).
        public let repo: String?
        public let revision: String?
        public let licence: String?
        public let aliases: [String]?
        /// `models remove` can take it out; never true for a default model.
        public let removable: Bool?
        /// `models rename` can give it another name; and what `models default` can make it the default for (spec 0039).
        public let renamable: Bool?
        public let canDefault: [Use]?
        /// What it is the default for now, in the same words (spec 0052).
        public let defaultTitles: [String]?
        public let details: Details?
        /// What is wrong with it, such as a default that the engine no longer has (spec 0072).
        public let problem: String?
        enum CodingKeys: String, CodingKey {
            case problem, details, name, kind, loaded, busy, `default`, repo, revision, licence, aliases, removable, renamable
            case sizeGB = "size_gb", memoryGB = "memory_gb", contextLength = "context_length", lastUsed = "last_used"
            case usedBy = "used_by", defaultFor = "default_for", description
            case canDefault = "can_default", defaultTitles = "default_titles"
        }
    }
    /// An LLM engine that the tool can use (spec 0072).
    public struct Engine: Decodable, Sendable, Equatable, Identifiable {
        public let id: String
        public let name: String
        public let installed: Bool
        public let chosen: Bool
        public let problem: String?
        /// The `ctl` words that settle the problem, in Terminal.
        public let command: [String]?
    }
    /// One thing a model can be the default for: "transcription", "new images"...
    public struct Use: Decodable, Sendable, Equatable, Hashable {
        /// Given back to the tool as `--for`; nil when it has one default for this kind.
        public let use: String?
        public let title: String
        enum CodingKeys: String, CodingKey { case use = "for", title }
    }
    /// Of a model's `details`, which hold anything a tool likes, the two keys the app knows. Another
    /// shape under that name counts as absent, never as an unreadable list of models.
    public struct Details: Decodable, Sendable, Equatable {
        /// By the name of a text param of the actions: the values this model takes (spec 0034).
        public let choices: [String: Choices]?
        /// The other computer that has the model, when this Mac does not (spec 0032).
        public let device: String?
        enum CodingKeys: String, CodingKey { case choices, device }
        public init(from decoder: Decoder) throws {
            let box = try? decoder.container(keyedBy: CodingKeys.self)
            choices = try? box?.decode([String: Choices].self, forKey: .choices)
            device = try? box?.decode(String.self, forKey: .device)
        }
    }
    public struct Choices: Decodable, Sendable, Equatable {
        /// Set up by the user, and those the model comes with.
        public let named: [String]
        public let own: [String]
        public var all: [String] { named + own }
    }
    /// One of the tool's own figures, shown on its card and page as the tool words it.
    public struct Figure: Decodable, Sendable, Equatable, Hashable {
        public let label: String
        public let value: String
        public let help: String?
    }
    /// A model that is no longer there, which some commands still take.
    public struct Earlier: Decodable, Sendable, Equatable {
        public let name: String
        public let usedBy: [String]?
        enum CodingKeys: String, CodingKey {
            case name
            case usedBy = "used_by"
        }
    }
    /// A download no model uses any more: what `models clean` deletes.
    public struct Unused: Decodable, Sendable, Equatable {
        public let repo: String
        public let sizeGB: Double?
        enum CodingKeys: String, CodingKey { case repo, sizeGB = "size_gb" }
    }
    public let models: [Model]
    public let figures: [Figure]?
    public var earlier: [Earlier]? = nil
    public var unused: [Unused]? = nil
    /// Models that come with the tool and are not installed (spec 0052).
    public var available: [ModelCandidates.Candidate]? = nil
    /// The models are those of the chosen one; nil for a tool that runs its models itself.
    public var engines: [Engine]? = nil
    public var engine: Engine? { engines?.first(where: \.chosen) }

    /// The names of the models a tool or action takes, in the tool's order.
    public func names(for user: String) -> [String] {
        models.filter { $0.usedBy?.contains(user) ?? true }.map(\.name)
    }

    /// The names of the models no longer there that a tool or action still takes.
    public func earlierNames(for user: String) -> [String] {
        (earlier ?? []).filter { $0.usedBy?.contains(user) ?? true }.map(\.name)
    }

    /// What the chosen model takes for the other params; for `chosen` empty, the default model.
    public func choices(for user: String, chosen: String) -> [String: Choices] {
        let m = chosen.isEmpty ? models.first { $0.defaultFor?.contains(user) == true }
            : models.first { $0.name == chosen } ?? models.first { $0.aliases?.contains(chosen) == true }
        return m?.details?.choices ?? [:]
    }

    /// The line under a model menu: the chosen model's note, or for the default (`chosen` empty)
    /// which model that is. nil when the tool does not say, or the name is not one of its models.
    public func note(for user: String, chosen: String) -> String? {
        if !chosen.isEmpty { return models.first { $0.name == chosen }?.description }
        guard let m = models.first(where: { $0.defaultFor?.contains(user) == true }) else { return nil }
        // Without a last "(name, licence)" and its full stop, as the note is itself in parentheses.
        var about = m.description?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        about = about.replacing(/\s*\([^()]*\)$/, with: "")
        if about.hasSuffix(".") { about.removeLast() }
        return "Select a specific model to use, or keep the default (\(m.name)\(about.isEmpty ? "" : ": " + about))."
    }

    /// The time in `last_used` as "12:30", or nil.
    public static func clock(_ iso: String?) -> String? {
        guard let iso, iso.count >= 16, iso[iso.index(iso.startIndex, offsetBy: 10)] == "T" else { return nil }
        return String(iso.dropFirst(11).prefix(5))
    }
}
