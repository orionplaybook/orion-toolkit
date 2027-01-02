import Foundation
import Testing
@testable import OrionKit

/// The engine behind a tool's models (spec 0072).
@Suite struct EnginesTests {
    private func models(ollama: Bool, chosen: String = "lmstudio") throws -> ToolModels {
        try JSONDecoder().decode(ToolModels.self, from: Data("""
        {"models":[{"name":"gone","kind":"llm","default":true,"loaded":null,"size_gb":null,"problem":"LM Studio no longer has it."}],
         "engines":[{"id":"lmstudio","name":"LM Studio","installed":true,"chosen":\(chosen == "lmstudio"),"problem":"It needs a token.","command":["model-key"]},
                    {"id":"ollama","name":"Ollama","installed":\(ollama),"chosen":\(chosen == "ollama")}]}
        """.utf8))
    }
    private func manifest(_ features: [String]) throws -> ToolManifest { try JSONDecoder().decode(ToolManifest.self, from: Data(manifestJSON(features: features).utf8)) }

    @Test func theMenuIsThereOnlyForAChoice() throws {
        let m = try manifest(["status", "config", "models", "models.default", "models.engine"])
        #expect(ModelsPanel.engines(try models(ollama: false), m).isEmpty)
        #expect(ModelsPanel.engines(try models(ollama: true), m).map(\.id) == ["lmstudio", "ollama"])
        // The chosen one has been uninstalled: there must be a way back.
        #expect(ModelsPanel.engines(try models(ollama: false, chosen: "ollama"), m).count == 2)
        #expect(ModelsPanel.engines(try models(ollama: true), try manifest(["status", "config", "models", "models.default"])).isEmpty)
        #expect(ModelsPanel.engines(nil, m).isEmpty && ModelsPanel.engine("ollama") == ["models", "engine", "ollama"])
    }

    @Test func whatIsWrongIsRead() throws {
        let m = try models(ollama: true)
        #expect(m.engine?.problem == "It needs a token." && m.engine?.command == ["model-key"])
        #expect(ModelsPanel.shown(m).first?.problem == "LM Studio no longer has it.")
    }
}
