import Foundation
import Testing
@testable import OrionKit

/// A text field filled from a file (spec 0075).
@Suite struct FileTextTests {
    private let schema = #"{"properties":{"url":{"type":"string","title":"Address","default":""},"clipping":{"type":"string","title":"Or a clipping","default":""},"language":{"type":"string","default":""}}}"#
    private func fields(_ source: String = #"{"list":["clippings"],"extensions":["md"],"or":"url"}"#, schema: String? = nil) throws -> [FormField] {
        let s = try JSONDecoder().decode(ToolManifest.FileSource.self, from: Data(source.utf8))
        return FormBuilder.withFiles(FormBuilder.fields(try JSONValue.parse(schema ?? self.schema)), ["sum.clipping": s], for: "sum")
    }
    private func file(_ data: Data) throws -> String {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("orion-file-text-\(UUID().uuidString).md")
        try data.write(to: url)
        return url.path
    }

    @Test func bothFieldsAreShownInDefaultModeToo() throws {
        let f = try fields()
        #expect(f[1].kind == .fileText(or: "url") && f[1].extensions == ["md"])
        #expect(FormBuilder.shown(f, advanced: false).main.map(\.name) == ["url", "clipping"])
        let all = FormBuilder.shown(f, advanced: true)
        #expect(all.main.map(\.name) == ["url", "clipping"] && all.options.map(\.name) == ["language"])
        // Another tool's fields stay as they are.
        let s = ToolManifest.FileSource(list: ["x"], extensions: nil, or: nil)
        let own = FormBuilder.fields(try JSONValue.parse(schema))
        #expect(FormBuilder.withFiles(own, ["other.clipping": s], for: "sum") == own)
        #expect(FormBuilder.withFiles(own, nil, for: "sum") == own)
    }

    @Test func exactlyOneOfTheTwo() throws {
        let f = try fields()
        func problems(_ v: [String: FieldValue]) -> [String] {
            if case .failure(let p) = FormBuilder.arguments(f, v) { return p.sentences }
            return []
        }
        #expect(problems([:]) == ["Fill in “Address” or choose a file."])
        #expect(problems(["url": .text("https://a"), "clipping": .text("/a.md")]) == ["Use “Address” or a file, not both."])
        #expect(problems(["url": .text("https://a")]).isEmpty && problems(["clipping": .text("/a.md")]).isEmpty)
    }

    @Test func aFieldAloneIsNotTiedToAnother() throws {
        let alone = try fields(#"{"list":["clippings"]}"#)
        #expect(alone[1].kind == .fileText(or: nil) && !alone[0].eitherOr && FormBuilder.shown(alone, advanced: false).main.isEmpty)
        #expect(try fields(#"{"list":["clippings"],"or":"missing"}"#)[1].kind == .fileText(or: nil))
    }

    @Test func theTextGoesInPlaceOfThePath() throws {
        let path = try file(Data("# Été\n".utf8)), f = try fields()
        defer { try? FileManager.default.removeItem(atPath: path) }
        guard case .success(let a) = FormBuilder.arguments(f, ["clipping": .text(path), "language": .text("/tmp")]) else { Issue.record("refused"); return }
        guard case .success(let sent) = ToolFiles.withTexts(f, a) else { Issue.record("not read"); return }
        #expect(sent["clipping"]?.string == "# Été\n" && sent["language"]?.string == "/tmp" && sent["url"] == nil)
    }

    @Test func aFileThatCannotBeUsedSaysWhy() throws {
        func why(_ path: String) -> String { if case .failure(let p) = ToolFiles.text(of: path) { return p.sentence }; return "" }
        #expect(why("/nowhere/a.md") == "“a.md” is no longer there. Choose another file.")
        #expect(why(NSTemporaryDirectory()).hasSuffix("is a folder."))
        for (data, end) in [(Data(" \n".utf8), "is empty."), (Data([0xff, 0xfe, 0x00]), "is not a text file."),
                            (Data(count: ToolFiles.limit + 1), "is too large: at most 4 MB.")] {
            let path = try file(data)
            defer { try? FileManager.default.removeItem(atPath: path) }
            #expect(why(path).hasSuffix(end))
        }
    }

    @Test func namesInTheMenu() throws {
        let json = #"{"files":[{"path":"/a.md","title":"Same","detail":"d"},{"path":"/b.md","title":"Same","detail":"d"},{"path":"/c.md","title":"Two\nlines","saved":"x"},{"path":"/d.md","title":"\#(String(repeating: "x", count: 90))"}]}"#
        let names = ToolFiles.names(try JSONDecoder().decode(ToolFiles.self, from: Data(json.utf8)).files)
        #expect(names["/a.md"] == "Same  –  d  –  a.md" && names["/b.md"] == "Same  –  d  –  b.md" && names["/c.md"] == "Two lines")
        #expect(names["/d.md"]?.count == 70)
    }

    @Test func theCommand() {
        #expect(ToolManifest.FileSource(list: ["notes", "list"], extensions: nil, or: nil).arguments == ["notes", "list", "--limit", "25"])
    }
}
