import Foundation

/// A tool the app knows by name, so it can say where to get it before it is found.
/// A tool that follows the contract but is not listed here is still found (see `ToolDiscovery`);
/// listing it only adds the "not found" help and a fixed place in the sidebar.
public struct KnownTool: Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    /// The folder name the tool is cloned as, looked for next to the app's own checkout.
    public let folder: String
    public let repository: URL
    public let summary: String
    /// An SF Symbol name for the sidebar.
    public let symbol: String

    public init(id: String, name: String, folder: String, repository: URL, summary: String,
                symbol: String) {
        self.id = id
        self.name = name
        self.folder = folder
        self.repository = repository
        self.summary = summary
        self.symbol = symbol
    }

    /// The command that clones it into `parent`.
    public func cloneCommand(into parent: String = "..") -> String {
        "git clone \(repository.absoluteString).git \(parent)/\(folder)"
    }
}

public enum Catalog {
    public static let tools: [KnownTool] = [
        KnownTool(
            id: "voice", name: "Voice", folder: "tts-stt-voice-server",
            repository: URL(string: "https://github.com/orionplaybook/tts-stt-voice-server")!,
            summary: "Speech to text and text to speech, on this Mac.",
            symbol: "waveform"),
        KnownTool(
            id: "image", name: "Images", folder: "image-gen-server",
            repository: URL(string: "https://github.com/orionplaybook/image-gen-server")!,
            summary: "Make, edit and enlarge images on this Mac, with local models.",
            symbol: "photo.on.rectangle.angled"),
        KnownTool(
            id: "decision", name: "Decisions", folder: "decision-mcp-server",
            repository: URL(string: "https://github.com/orionplaybook/decision-mcp-server")!,
            summary: "Yes/no, choice and score judgements by a local model in LM Studio or Ollama.",
            symbol: "arrow.triangle.branch"),
        KnownTool(
            id: "benchmark", name: "Benchmark", folder: "benchmark-local-llms",
            repository: URL(string: "https://github.com/orionplaybook/benchmark-local-llms")!,
            summary: "Measures how fast your local LLMs run in LM Studio, Ollama or oMLX.",
            symbol: "speedometer"),
    ]

    public static func tool(id: String) -> KnownTool? { tools.first { $0.id == id } }
}
