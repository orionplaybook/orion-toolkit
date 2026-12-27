import Foundation
import Testing
@testable import OrionKit

/// `models list --json` with the spec 0011 additions, and without them.
@Suite struct ModelsOutputTests {
    @Test func readsEngineFieldsAndFigures() throws {
        let json = """
        {"models": [{"name": "clef-flash", "kind": "decision", "default": true, "loaded": true,
                     "memory_gb": 7.13, "context_length": 4096, "busy": false,
                     "last_used": "2026-12-21T12:30:05-05:00"}],
         "figures": [{"label": "Model", "value": "7.1 GB", "help": "clef-flash is in memory."}]}
        """
        let m = try JSONDecoder().decode(ToolModels.self, from: Data(json.utf8))
        #expect(m.models[0].memoryGB == 7.13 && m.models[0].contextLength == 4096 && m.models[0].busy == false)
        #expect(ToolModels.clock(m.models[0].lastUsed) == "12:30")
        #expect(m.figures == [.init(label: "Model", value: "7.1 GB", help: "clef-flash is in memory.")])
    }

    @Test func modelFieldsBecomeMenus() throws {
        let json = """
        {"models": [{"name": "whisper", "kind": "stt", "default": true, "used_by": ["transcribe_file"]},
                    {"name": "kokoro", "kind": "tts", "default": true, "used_by": ["say"]},
                    {"name": "speakers", "kind": "speakers", "default": false, "used_by": []},
                    {"name": "any", "kind": "llm", "default": false}]}
        """
        let models = try JSONDecoder().decode(ToolModels.self, from: Data(json.utf8))
        let say = ActionForms.fields(.init(id: "say", title: "Say", args: ["say"], params: [
            .init(name: "voice", title: "Voice", type: "string"),
            .init(name: "model", title: "Model", type: "string", required: true, positional: true)]))
        let f = FormBuilder.withModels(say, models, for: "say", other: true)
        #expect(f[0] == say[0] && f[1].kind == .model(["kokoro", "any"], other: true) && f[1].required)
        #expect(FormBuilder.withModels(say, nil, for: "say", other: true) == say)
        // The choice goes as text; none chosen counts as empty.
        #expect(try FormBuilder.arguments(f, ["model": .text("kokoro")]).get()["model"]?.string == "kokoro")
        guard case .failure(let p) = FormBuilder.arguments(f, [:]) else { Issue.record("expected a problem"); return }
        #expect(p.sentences == ["Model is needed."])
        // No model fits: the field stays as it was.
        let none = ToolModels(models: models.models.filter { $0.name == "speakers" }, figures: nil)
        #expect(FormBuilder.withModels(say, none, for: "say", other: true) == say)
    }

    /// Spec 0034, with a made-up param: the app knows nothing about voices.
    @Test func aModelsOwnValuesMakeAMenu() throws {
        let json = """
        {"models": [{"name": "a", "kind": "x", "default": true, "default_for": ["paint"], "aliases": ["first"],
                     "details": {"choices": {"tone": {"named": ["mine", "both"], "own": ["a1"]}}, "anything": [1]}},
                    {"name": "b", "kind": "x", "default": false, "details": {"choices": {"tone": {"named": ["both"], "own": []}}}},
                    {"name": "c", "kind": "x", "default": false, "details": {"choices": "another shape"}},
                    {"name": "d", "kind": "x", "default": false}]}
        """
        let m = try JSONDecoder().decode(ToolModels.self, from: Data(json.utf8))
        let plain = ActionForms.fields(.init(id: "paint", title: "Paint", args: ["paint"], params: [
            .init(name: "model", title: "Model", type: "string"), .init(name: "tone", title: "Tone", type: "string"),
            .init(name: "size", title: "Size", type: "string")]))
        let f = FormBuilder.withModels(plain, m, for: "paint", other: true)
        func tone(_ model: String) -> FormField.Kind { FormBuilder.withChoices(f, m, for: "paint", ["model": .text(model)])[1].kind }
        #expect(tone("") == .ofModel(named: ["mine", "both"], own: ["a1"]) && tone("first") == tone("a"))
        #expect(tone("b") == .ofModel(named: ["both"], own: []))
        for none in ["c", "d", "typed"] { #expect(tone(none) == .text(multiline: false, path: false)) }
        #expect(FormBuilder.withChoices(f, m, for: "paint", [:])[2] == f[2])
        #expect(FormBuilder.withChoices(plain, nil, for: "paint", [:]) == plain)

        func after(_ value: String, _ model: String) -> FieldValue? {
            FormBuilder.changingModel(["tone": .text(value)], to: model, m, for: "paint")["tone"]
        }
        #expect(after("mine", "b") == nil && after("a1", "d") == nil)
        #expect(after("both", "b") == .text("both") && after("typed", "b") == .text("typed"))
        #expect(FormBuilder.changingModel([:], to: "b", m, for: "paint") == ["model": .text("b")])
        // The choice goes to the command as text.
        let chosen = FormBuilder.withChoices(f, m, for: "paint", [:])
        #expect(try FormBuilder.arguments(chosen, ["tone": .text("a1")]).get()["tone"]?.string == "a1")
    }

    @Test func noteUnderTheMenu() throws {
        let json = """
        {"models": [{"name": "z", "kind": "image", "default": true, "default_for": ["create"],
                     "description": "Best photographs. Cannot edit. (Z Turbo, Apache-2.0)"},
                    {"name": "k", "kind": "image", "default": false, "default_for": ["edit"]}]}
        """
        let m = try JSONDecoder().decode(ToolModels.self, from: Data(json.utf8))
        #expect(m.note(for: "create", chosen: "")
                == "Select a specific model to use, or keep the default (z: Best photographs. Cannot edit).")
        #expect(m.note(for: "edit", chosen: "") == "Select a specific model to use, or keep the default (k).")
        #expect(m.note(for: "create", chosen: "z") == "Best photographs. Cannot edit. (Z Turbo, Apache-2.0)")
        #expect(m.note(for: "create", chosen: "k") == nil && m.note(for: "create", chosen: "typed") == nil)
        #expect(m.note(for: "voices", chosen: "") == nil)
    }

    @Test func helpFromTheManifest() {
        let f = ["size", "wait_s", "seed"].map {
            FormField(name: $0, label: $0, help: "for agents", kind: .boolean, required: false, defaultValue: nil) }
        let help = ["make.size": "In pixels.", "*.size": "Any.", "*.wait_s": ""]
        #expect(FormBuilder.withHelp(f, help, for: "make").map(\.help) == ["In pixels.", "", "for agents"])
        #expect(FormBuilder.withHelp(f, help, for: "edit").map(\.help) == ["Any.", "", "for agents"])
        #expect(FormBuilder.withHelp(f, nil, for: "make") == f)
    }

    @Test func earlierModelsAreAGroupOfTheirOwn() throws {
        let json = """
        {"models": [{"name": "now", "kind": "llm", "default": false}],
         "earlier": [{"name": "before", "used_by": ["show"]}]}
        """
        let m = try JSONDecoder().decode(ToolModels.self, from: Data(json.utf8))
        let f = [FormField(name: "model", label: "Model", help: "", kind: .text(multiline: false, path: false),
                           required: false, defaultValue: nil)]
        #expect(FormBuilder.withModels(f, m, for: "show", other: true)[0].kind == .model(["now"], earlier: ["before"], other: true))
        #expect(FormBuilder.withModels(f, m, for: "run", other: true)[0].kind == .model(["now"], other: true))
        // Nothing there now: the earlier ones still make a menu.
        let gone = ToolModels(models: [], figures: nil, earlier: m.earlier)
        #expect(FormBuilder.withModels(f, gone, for: "show", other: true)[0].kind == .model([], earlier: ["before"], other: true))
    }

    @Test func whatEachModeShows() {
        func f(_ n: String, _ k: FormField.Kind, required: Bool = false) -> FormField {
            FormField(name: n, label: n, help: "", kind: k, required: required, defaultValue: nil) }
        let all = [f("seed", .boolean), f("model", .model(["a"], other: false)), f("prompt", .boolean, required: true), f("id", .boolean)]
        let d = FormBuilder.shown(all, advanced: false), a = FormBuilder.shown(all, advanced: true)
        #expect(d.main.map(\.name) == ["prompt"] && d.options.isEmpty)
        #expect(a.main.map(\.name) == ["prompt", "model"] && a.options.map(\.name) == ["seed", "id"])
        // Hidden for one tool or for all; a required field cannot be.
        #expect(FormBuilder.without(["make.id", "*.prompt"], all, for: "make").map(\.name) == ["seed", "model", "prompt"])
        #expect(FormBuilder.without(["make.id"], all, for: "edit") == all && FormBuilder.without(nil, all, for: "make") == all)
    }

    @Test func shortNames() {
        #expect(FormBuilder.shortNames(["Create image", "Edit image", "Upscale image", "List models", "Unload model"])
                == ["Create", "Edit", "Upscale", "List models", "Unload model"])
        #expect(FormBuilder.shortNames(["Transcribe file", "List recordings", "List models", "Speak text", "List voices"])
                == ["Transcribe file", "List recordings", "List models", "Speak text", "List voices"])
        // Never two buttons with the same name.
        #expect(FormBuilder.shortNames(["Edit image", "Make image", "Edit"]) == ["Edit image", "Make image", "Edit"])
    }

    @Test func theNamesAToolGivesItselfInTheSwitch() {
        #expect(FormBuilder.switchNames(["Get Long Report Name", "Create image", "Edit image"], given: ["Report", nil, nil])
                == ["Report", "Create", "Edit"])
        // Never two buttons with the same name.
        #expect(FormBuilder.switchNames(["List models", "Models"], given: ["Models", nil]) == ["List models", "Models"])
    }

    @Test func firstSentences() {
        let a = FormBuilder.firstSentence("Make a new image,\non this Mac. Saves it.\nModels:\n- z")
        #expect(a.first == "Make a new image, on this Mac." && a.rest == "Saves it.\nModels:\n- z")
        let b = FormBuilder.firstSentence("Unload the model")
        #expect(b.first == "Unload the model" && b.rest.isEmpty)
        let c = FormBuilder.firstSentence("Ask one question about the state, e.g. a yes or no. More.")
        #expect(c.first == "Ask one question about the state, e.g. a yes or no." && c.rest == "More.")
        let long = String(repeating: "and so on ", count: 12)
        let d = FormBuilder.firstSentence("Recordings the server may read: \(long)to the end. More.")
        #expect(d.first == "Recordings the server may read." && d.rest == "\(long)to the end. More.")
    }

    @Test func olderAnswersStillRead() throws {
        let json = #"{"models": [{"name": "kokoro", "kind": "tts", "default": true, "loaded": false}]}"#
        let m = try JSONDecoder().decode(ToolModels.self, from: Data(json.utf8))
        #expect(m.figures == nil && m.models[0].contextLength == nil)
        #expect(ToolModels.clock(nil) == nil && ToolModels.clock("12:30") == nil)
    }
}
