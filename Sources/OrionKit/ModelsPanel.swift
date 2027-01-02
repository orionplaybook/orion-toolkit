import Foundation

/// `ctl models discover --json`.
public struct ModelCandidates: Decodable, Sendable, Equatable {
    public struct Candidate: Decodable, Sendable, Equatable, Identifiable {
        public struct Details: Decodable, Sendable, Equatable {
            public let configured: Bool?
            public let downloaded: Bool?
        }
        public let repo: String
        public let kind: String
        /// The name it will have, when that is not for the user to choose.
        public let name: String?
        public let updated: String?
        public let licence: String?
        public let sizeGB: Double?
        public let supported: Bool?
        public let note: String?
        public let details: Details?
        public var id: String { repo }
        /// Its page on Hugging Face.
        public var page: URL? { URL(string: "https://huggingface.co/\(repo)") }
        enum CodingKeys: String, CodingKey {
            case repo, kind, name, updated, licence, supported, note, details
            case sizeGB = "size_gb"
        }
    }
    public let candidates: [Candidate]
}

/// The rules of the Models tab (spec 0020): who has one, what its commands are, which names are fine.
public enum ModelsPanel {
    /// MCP tools that only list models: the tab takes their place on the page.
    public static let listTools: Set<String> = ["list_models", "models"]

    public static func applies(to m: ToolManifest) -> Bool {
        m.has("models") && ["models.discover", "models.add", "models.remove", "models.default"].contains(where: m.has)
    }

    /// Chat models of an LLM engine that the tool lists but never uses are the engine's business.
    public static func shown(_ m: ToolModels) -> [ToolModels.Model] {
        m.models.filter { !($0.kind == "llm" && $0.usedBy == [] && $0.default != true) }
    }

    public static func discover(search: String, days: Int?) -> [String] {
        let text = search.trimmingCharacters(in: .whitespaces)
        // One argument each: a search that starts with "-" is not an option.
        return ["models", "discover"] + (days.map { ["--days=\($0)"] } ?? []) + (text.isEmpty ? [] : ["--search=\(text)"])
    }
    public static func add(name: String, repo: String) -> [String] { ["models", "add", name, repo] }
    public static func remove(name: String) -> [String] { ["models", "remove", name, "--yes"] }
    public static func unload(name: String) -> [String] { ["models", "unload", name] }
    /// In this Mac's memory: a linked computer's copy is not this tool's to unload.
    public static func canUnload(_ model: ToolModels.Model, _ manifest: ToolManifest) -> Bool {
        manifest.has("models.unload") && model.loaded == true && model.details?.device == nil
    }
    public static func load(name: String) -> [String] { ["models", "load", name] }
    /// Downloaded on this Mac and not in its memory; a tool that cannot tell says neither.
    public static func canLoad(_ model: ToolModels.Model, _ manifest: ToolManifest) -> Bool {
        manifest.has("models.load") && model.loaded == false && model.sizeGB != nil && model.details?.device == nil
    }
    public static func makeDefault(name: String, for use: ToolModels.Use) -> [String] {
        ["models", "default", name] + (use.use.map { ["--for", $0] } ?? [])
    }
    /// What the model could become the default for; nothing for a tool that cannot change it.
    public static func defaults(_ model: ToolModels.Model, _ manifest: ToolManifest) -> [ToolModels.Use] {
        manifest.has("models.default") ? model.canDefault ?? [] : []
    }
    /// "Default for new images and edits"; nil for a model that is no default.
    public static func defaultText(_ model: ToolModels.Model) -> String? {
        if let titles = model.defaultTitles, !titles.isEmpty { return "Default for " + titles.formatted(.list(type: .and).locale(Locale(identifier: "en_GB"))) }
        return model.default == true ? "Default" : nil
    }
    /// A model's page on Hugging Face; nil when its `repo` is not a name there.
    public static func page(_ repo: String) -> URL? {
        repo.wholeMatch(of: /[A-Za-z0-9][\w.-]*\/[A-Za-z0-9][\w.-]*/) == nil ? nil : URL(string: "https://huggingface.co/\(repo)")
    }
    public static func rename(name: String, to new: String) -> [String] { ["models", "rename", name, new] }
    public static func canRename(_ model: ToolModels.Model, _ manifest: ToolManifest) -> Bool {
        manifest.has("models.rename") && model.renamable == true
    }
    public static func engine(_ id: String) -> [String] { ["models", "engine", id] }
    /// The engines to choose from; none when there is nothing to choose (spec 0072).
    public static func engines(_ m: ToolModels?, _ manifest: ToolManifest) -> [ToolModels.Engine] {
        guard manifest.has("models.engine"), let all = m?.engines else { return [] }
        let offered = all.filter { $0.installed || $0.chosen }
        return offered.count > 1 ? offered : []
    }
    public static let clean = ["models", "clean", "--yes"]

    /// The candidates to show: of one kind when asked, those the tool cannot run last.
    public static func results(_ found: [ModelCandidates.Candidate], kind: String) -> [ModelCandidates.Candidate] {
        let shown = found.filter { kind.isEmpty || $0.kind == kind }
        return shown.filter { $0.supported != false } + shown.filter { $0.supported == false }
    }

    /// Whether the tool already has this candidate among its models.
    public static func has(_ c: ModelCandidates.Candidate, in models: ToolModels?) -> Bool {
        if let models, models.models.contains(where: { $0.repo != nil }) { return models.models.contains { $0.repo == c.repo } }
        return c.details?.configured == true
    }

    /// A short name from the repository's: "org/Flux2-Klein-4b-mflux-q6" gives "flux2-klein-4b-q6".
    public static func proposedName(_ repo: String, taken: Set<String>) -> String {
        let last = repo.split(separator: "/").last.map(String.init) ?? repo
        var name = last.lowercased().map { $0.isASCII && ($0.isLetter || $0.isNumber) ? String($0) : "-" }.joined()
        for word in ["mflux", "mlx", "gguf"] {
            name = name.split(separator: "-").filter { $0 != word }.joined(separator: "-")
        }
        name = String(name.prefix(56))
        if name.isEmpty { name = "model" }
        guard taken.contains(name) else { return name }
        return (2...).lazy.map { "\(name)-\($0)" }.first { !taken.contains($0) }!
    }

    /// Every name a new model cannot have.
    public static func taken(_ m: ToolModels?) -> Set<String> {
        Set((m?.models ?? []).flatMap { [$0.name] + ($0.aliases ?? []) })
    }

    /// Why a name cannot be used, or nil.
    public static func nameProblem(_ name: String, taken: Set<String>) -> String? {
        if name.isEmpty { return "It needs a name." }
        if taken.contains(name) { return "There is already a model with this name." }
        if name.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9_-]{0,63}/) == nil {
            return "Use letters, digits, “-” and “_”, at most 64, starting with a letter or a digit."
        }
        return nil
    }

    public static func kindTitle(_ kind: String) -> String {
        switch kind {
        case "stt": return "Speech to text"
        case "tts": return "Text to speech"
        case "speakers": return "Who is speaking"
        case "image": return "Images"
        case "upscale": return "Enlarging"
        case "decision": return "Decisions"
        case "llm": return "Chat"
        default: return kind.prefix(1).uppercased() + kind.dropFirst()
        }
    }

    /// "8.6 GB", or nil when unknown.
    public static func gb(_ size: Double?) -> String? {
        guard let size else { return nil }
        return size < 0.1 ? "under 0.1 GB" : String(format: "%.1f GB", size)
    }

    /// The reason a tool's command gave, from the last lines it printed; nil when none is there.
    public static func reason(in lines: [String], ctl: String) -> String? {
        for line in lines.reversed() {
            for lead in ["error: ", "\(ctl): "] where line.hasPrefix(lead) && !line.hasPrefix("\(ctl): note:") {
                let text = line.dropFirst(lead.count)
                return text.prefix(1).uppercased() + text.dropFirst() + (text.hasSuffix(".") ? "" : ".")
            }
        }
        return nil
    }
}
