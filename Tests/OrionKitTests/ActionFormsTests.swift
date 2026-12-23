import Foundation
import Testing
@testable import OrionKit

/// Spec 0015, Part 2: manifest actions as forms and `ctl` arguments.
@Suite struct ActionFormsTests {
    typealias P = ToolManifest.Action.Param

    let say = ToolManifest.Action(id: "say", title: "Speak text", args: ["say"], params: [
        P(name: "text", title: "Text", type: "string", required: true, positional: true),
        P(name: "voice", title: "Voice", type: "string"),
        P(name: "speed", title: "Speed", type: "number"),
        P(name: "format", title: "Format", type: "string", choices: ["mp3", "wav"]),
        P(name: "play", title: "Play", type: "boolean"),
        P(name: "output", title: "Save as", type: "save", extensions: ["mp3", "wav"]),
    ])

    @Test func fieldsFromParams() {
        let f = ActionForms.fields(say)
        #expect(f.map(\.name) == ["text", "voice", "speed", "format", "play", "output"])
        #expect(f[0].kind == .text(multiline: true, path: false) && f[0].required)
        #expect(f[1].kind == .text(multiline: false, path: false) && !f[1].required)
        #expect(f[2].kind == .number(min: nil, max: nil))
        #expect(f[3].kind == .choice(["mp3", "wav"]))
        #expect(f[4].kind == .boolean)
        #expect(f[5].kind == .save(extensions: ["mp3", "wav"]))
        let file = ActionForms.fields(.init(id: "x", title: "X", args: [], params: [
            P(name: "input", title: "Input", type: "file", extensions: ["png"])]))
        #expect(file[0].kind == .text(multiline: false, path: true) && file[0].extensions == ["png"])
    }

    @Test func argumentsInOrder() throws {
        let args = try ActionForms.arguments(say, [
            "text": .text("Hello there"), "voice": .text(" nova "), "speed": .text("1,5"),
            "play": .flag(true), "output": .text("/tmp/x.mp3"),
        ]).get()
        #expect(args == ["say", "--voice", "nova", "--speed", "1.5", "--play", "--output", "/tmp/x.mp3", "Hello there"])
        // Empty options are left out; a whole number has no ".0".
        let plain = try ActionForms.arguments(say, ["text": .text("Hi"), "speed": .text("2")]).get()
        #expect(plain == ["say", "--speed", "2", "Hi"])
        // A positional value that looks like an option comes after "--".
        #expect(try ActionForms.arguments(say, ["text": .text("-5 degrees")]).get() == ["say", "--", "-5 degrees"])
        #expect(try ActionForms.arguments(.init(id: "unload", title: "Unload", args: ["unload"]), [:]).get() == ["unload"])
    }

    @Test func problemsStopTheRun() {
        guard case .failure(let p) = ActionForms.arguments(say, ["speed": .text("fast")]) else {
            Issue.record("expected problems"); return
        }
        #expect(p.sentences == ["Text is needed.", "Speed: a number."])
    }

    @Test func aTemporaryFileWhenNoneIsNamed() {
        let folder = URL(fileURLWithPath: "/tmp/results")
        let speak = ToolManifest.Action(id: "say", title: "Say", args: ["say"], params: [
            P(name: "output", title: "Save as", type: "save", extensions: ["mp3", "wav"], always: true)])
        let (values, file) = ActionForms.withTemporaryFile(speak, ["output": .text(" ")], in: folder)
        #expect(file?.deletingLastPathComponent().path == folder.path && file?.pathExtension == "mp3")
        #expect(ActionForms.savedFile(speak, values) == file)
        // One the person named is kept, and a param that does not ask for it gets none.
        #expect(ActionForms.withTemporaryFile(speak, ["output": .text("/tmp/a.wav")], in: folder).file == nil)
        #expect(ActionForms.withTemporaryFile(say, [:], in: folder).file == nil)
    }

    @Test func savedFile() {
        #expect(ActionForms.savedFile(say, ["output": .text(" /tmp/a.wav ")]) == URL(fileURLWithPath: "/tmp/a.wav"))
        #expect(ActionForms.savedFile(say, ["output": .text("")]) == nil)
        #expect(ActionForms.savedFile(say, [:]) == nil)
    }

    @Test func manifestShapeAcceptsFileAndSave() throws {
        func problems(_ param: String) throws -> [String] {
            let json = #"{"contract":1,"id":"x","name":"X","summary":"S","kind":"server","repository":"https://e.com","ctl":"xctl","features":["status","config"],"actions":[{"id":"a","title":"A","args":["a"],"params":["# + param + #"]}]}"#
            return ManifestShape.problems(try JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any])
        }
        #expect(try problems(#"{"name":"out","title":"Out","type":"save","extensions":["mp3"]}"#).isEmpty)
        #expect(try problems(#"{"name":"in","title":"In","type":"file"}"#).isEmpty)
        #expect(try problems(#"{"name":"in","title":"In","type":"folder"}"#)
            == ["actions[0].params[0].type: should be string, integer, number, boolean, file or save"])
        #expect(try problems(#"{"name":"in","title":"In","type":"file","extensions":[]}"#)
            == ["actions[0].params[0].extensions: should be a non-empty array of strings"])
    }
}
