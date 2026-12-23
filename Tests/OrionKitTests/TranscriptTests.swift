import Foundation
import Testing
@testable import OrionKit

@Suite struct TranscriptTests {
    private func answer(_ format: String, _ words: String, more: String = "") throws -> JSONValue {
        try JSONValue.parse(#"{"job_id":"j1","status":"done","file":"team_call.m4a","audio_seconds":3725.4,"transcript":"\#(words)","download_url":"http://127.0.0.1:9/v1/transcripts/s?format=\#(format)&pause_s=3"\#(more)}"#)
    }

    @Test func aTranscriptBecomesMarkdown() throws {
        let t = try #require(TranscriptFile.read(answer("text", #"Speaker 1: Hello.\n\nSpeaker 2: Hi."#)))
        #expect(t.name == "team_call" && t.type == "md")
        #expect(t.text == "# team\\_call\n\nteam\\_call.m4a, 1:02:05\n\nSpeaker 1: Hello.\n\nSpeaker 2: Hi.\n")
        let timed = try #require(TranscriptFile.read(answer("timestamps", #"[00:00:01] One.\n[00:00:04] Two."#)))
        #expect(timed.text.hasSuffix("\n\n[00:00:01] One.\n\n[00:00:04] Two.\n"))
    }

    @Test func subtitlesStaySubtitles() throws {
        let t = try #require(TranscriptFile.read(answer("srt", #"1\n00:00:01,000 --> 00:00:02,000\nHello."#)))
        #expect(t.type == "srt" && t.text == "1\n00:00:01,000 --> 00:00:02,000\nHello.")
    }

    @Test func onlyAFinishedWholeTranscriptCanBeSaved() throws {
        #expect(TranscriptFile.read(try answer("text", "Part", more: #","next_offset":4"#)) == nil)
        #expect(TranscriptFile.read(try answer("text", "")) == nil)
        #expect(TranscriptFile.read(try JSONValue.parse(#"{"status":"running","job_id":"j1"}"#)) == nil)
        #expect(TranscriptFile.read(try JSONValue.parse(#"{"status":"done","file":"/x/a.png"}"#)) == nil)
        let parts = ResultSorter.parts(MCPResult(content: [.text(try answer("text", "Hello").text(pretty: false))]))
        #expect(parts.count == 2)
        if case .transcript = parts[0] {} else { Issue.record("no transcript to save") }
        if case .json = parts[1] {} else { Issue.record("the answer is no longer shown") }
    }

    @Test func defaultModeShowsTheWordsAndAdvancedTheJSON() throws {
        let v = try answer("text", "Speaker 1: Hello.", more: #","note":"One voice only.""#)
        let parts = ResultSorter.parts(MCPResult(content: [.text(v.text(pretty: false))]))
        let plain = ResultSorter.shown(parts, advanced: false)
        #expect(plain.count == 2 && plain[1] == .text("Speaker 1: Hello."))
        #expect(ResultSorter.shown(parts, advanced: true) == parts)
        if case .transcript(let t) = plain[0] { #expect(t.note == "One voice only.") } else { Issue.record("no transcript to save") }
        // Other answers are the same in both modes.
        let other = ResultSorter.parts(MCPResult(content: [.text(#"{"a":1}"#)]))
        #expect(ResultSorter.shown(other, advanced: false) == other)
    }

    @Test func suggestedValuesBecomeAMenu() throws {
        let schema = try JSONValue.parse(#"{"properties":{"prompt":{"type":"string"},"size":{"type":"string","default":"square"},"n":{"type":"integer"}}}"#)
        let fields = FormBuilder.withSuggestions(FormBuilder.fields(schema), ["make.size": ["square", "16:9"], "*.n": ["1"], "*.prompt": ["x"]], for: "make")
        #expect(fields[1].kind == .suggested(["square", "16:9"]) && FormBuilder.initialValue(fields[1]) == .text("square"))
        #expect(fields[0].kind == .text(multiline: true, path: false) && fields[2].kind == .integer(min: nil, max: nil))
        for typed in ["16:9", "1536x864"] {
            guard case .success(let a) = FormBuilder.arguments(fields, ["size": .text(typed)]) else { Issue.record("refused"); return }
            #expect(a["size"]?.string == typed)
        }
    }

    @Test func aLongTranscriptIsReadToItsEndInTheFormatAsked() async throws {
        let stub = MCPTests.StubTransport { _, body in
            let p = body?["params"], a = p?["arguments"]
            if p?["name"]?.string == "transcribe_file" { return MCPTests.textResult(#"{"job_id":"j1","status":"running"}"#) }
            #expect(a?["format"]?.string == "timestamps" && a?["file"] == nil && a?["wait_s"] == nil)
            switch a?["offset"]?.number {
            case nil: return MCPTests.textResult(#"{"job_id":"j1","status":"done","file":"a.m4a","transcript":"one ","next_offset":4,"next":"Only part"}"#)
            case 4: return MCPTests.textResult(#"{"job_id":"j1","status":"done","transcript":"two ","next_offset":8}"#)
            default: return MCPTests.textResult(#"{"job_id":"j1","status":"done","transcript":"three"}"#)
            }
        }
        let schema = #"{"properties":{"job_id":{},"format":{},"offset":{},"wait_s":{}},"required":["job_id"]}"#
        let tools = [MCPTool(name: "transcribe_file"), MCPTool(name: "get_transcript", inputSchema: try JSONValue.parse(schema))]
        let args = JSONValue.object([.init("file", .string("/a.m4a")), .init("format", .string("timestamps")), .init("wait_s", .number(5))])
        let r = try await MCPJobs.run(tools[0], arguments: args, tools: tools, client: MCPTests().client(stub), transport: stub,
                                      chosenPaths: [], pause: .milliseconds(1))
        #expect(r.json?["transcript"]?.string == "one two three")
        #expect(r.json?["next_offset"] == nil && r.json?["next"] == nil && r.json?["file"]?.string == "a.m4a")
    }
}
