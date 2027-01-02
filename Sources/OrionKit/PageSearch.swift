import Foundation

/// Finds the page a few typed letters mean (spec 0041). It reads only what it is given.
public struct SearchPage: Sendable, Equatable, Identifiable {
    public let id: String
    /// What can be found, the heaviest first: a match in the name counts more than one in a model's name.
    let fields: [(weight: Int, words: [String])]

    public init(id: String, name: String, words: [String] = [], folder: String = "", summary: String = "",
                commands: [String] = [], models: [String] = []) {
        self.id = id
        fields = [(100, Self.split(name)), (60, words.flatMap(Self.split)), (40, Self.split(folder)),
                  (20, Self.split(summary)), (10, commands.flatMap(Self.split)), (5, models.flatMap(Self.split))]
    }

    public static func == (a: SearchPage, b: SearchPage) -> Bool {
        a.id == b.id && a.fields.elementsEqual(b.fields) { $0.weight == $1.weight && $0.words == $1.words }
    }

    /// Lower-case words without accents: "Écrire du texte-1" is ecrire, du, texte, 1.
    static func split(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).lowercased()
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// nil unless every word typed starts a word of this page.
    func score(_ typed: [String]) -> Int? {
        var total = 0
        for word in typed {
            guard let best = fields.first(where: { $0.words.contains { $0.hasPrefix(word) } }) else { return nil }
            total += best.weight
        }
        return total
    }

    /// The pages that match, best first; equal ones keep their order. Nothing typed matches nothing.
    public static func find(_ text: String, in pages: [SearchPage]) -> [SearchPage] {
        let typed = split(text)
        guard !typed.isEmpty else { return [] }
        return pages.enumerated().compactMap { i, p in p.score(typed).map { (score: $0, i: i, page: p) } }
            .sorted { ($0.score, -$0.i) > ($1.score, -$1.i) }.map(\.page)
    }
}

extension SearchPage {
    /// A tool's page. `commands` and `models` are what the app already knows of them.
    public init(tool: DiscoveredTool, commands: [String] = [], models: [String] = []) {
        self.init(id: tool.id, name: tool.name, words: tool.known?.searchWords ?? [],
                  folder: tool.presence.folder?.lastPathComponent ?? tool.known?.folder ?? "", summary: tool.summary,
                  commands: (tool.manifest?.actions ?? []).filter { $0.helps == nil }.map(\.title) + commands, models: models)
    }

    public static let lmStudio = SearchPage(id: "page:lm-studio", name: "LM Studio", words: LMStudio.searchWords)
    public static let home = SearchPage(id: "page:home", name: "Home")
}

extension LMStudio {
    static let searchWords = ["lmstudio", "llm", "engine", "language models"]
}
