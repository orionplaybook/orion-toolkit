import Foundation
import Testing
@testable import OrionKit

/// Spec 0015, Part 1. The HTTP layer is a stub: no test reaches a real server.
@Suite struct MCPTests {

    /// Answers each request from a handler and keeps every request it saw.
    final class StubTransport: HTTPTransport, @unchecked Sendable {
        private let lock = NSLock()
        private var seen: [URLRequest] = []
        let handler: @Sendable (URLRequest, JSONValue?) -> (Int, String, String)

        init(_ handler: @escaping @Sendable (URLRequest, JSONValue?) -> (Int, String, String)) { self.handler = handler }

        var requests: [URLRequest] { lock.withLock { seen } }
        var methods: [String] { requests.compactMap { r in r.httpBody.flatMap { try? JSONValue.parse($0) }?["method"]?.string } }

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            lock.withLock { seen.append(request) }
            let body = request.httpBody.flatMap { try? JSONValue.parse($0) }
            let (status, type, text) = handler(request, body)
            let r = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil,
                                    headerFields: ["Content-Type": type])!
            return (Data(text.utf8), r)
        }
    }

    static func rpc(_ result: String) -> (Int, String, String) {
        (200, "application/json", #"{"jsonrpc":"2.0","id":1,"result":"# + result + "}")
    }

    static func textResult(_ text: String, error: Bool = false) -> (Int, String, String) {
        rpc(#"{"content":[{"type":"text","text":"# + JSONValue.quote(text) + #"}],"isError":"# + (error ? "true" : "false") + "}")
    }

    static let createImageSchema = #"""
    {"type":"object","properties":{
      "prompt":{"type":"string","description":"What to draw."},
      "size":{"type":"string","default":"square","description":"square, landscape..."},
      "count":{"type":"integer","minimum":1,"maximum":4,"default":1,"title":"Count"},
      "model":{"anyOf":[{"type":"string"},{"type":"null"}],"default":null,"description":"Model name."},
      "seed":{"anyOf":[{"type":"integer"},{"type":"null"}],"default":null},
      "preview":{"type":"boolean","default":true},
      "wait_s":{"type":"number","minimum":0,"default":45,"title":"Wait S"},
      "format":{"type":"string","enum":["text","srt","json"],"default":"text"},
      "images":{"type":"array","items":{"type":"string"},"minItems":1,"maxItems":4,"description":"Source images."},
      "state":{"anyOf":[{"type":"string"},{"type":"object"},{"type":"array","items":{}}]},
      "criteria":{"type":"object","additionalProperties":{"type":"string"}}
    },"required":["prompt","images"]}
    """#

    func client(_ t: StubTransport) -> MCPClient {
        MCPClient(url: URL(string: "http://127.0.0.1:9/mcp")!, token: "secret-token-42", transport: t)
    }

    // MARK: JSON

    @Test func jsonKeepsOrderAndRoundTrips() throws {
        let v = try JSONValue.parse(#"{"z":1,"a":[true,null,"é\n\u00e9\ud83d\ude00"],"m":{"x":-2.5e1}}"#)
        #expect(v.members?.map(\.key) == ["z", "a", "m"])
        #expect(v["a"]?.array?[2].string == "é\né😀")
        #expect(v["m"]?["x"]?.number == -25)
        #expect(try JSONValue.parse(v.text()) == v)
        #expect(try JSONValue.parse(v.text(pretty: true)) == v)
        #expect(JSONValue.number(3).text() == "3")
        #expect(throws: JSONValue.ParseError.self) { try JSONValue.parse(#"{"a":}"#) }
        #expect(throws: JSONValue.ParseError.self) { try JSONValue.parse("[1] x") }
    }

    // MARK: Forms

    @Test func fieldsFollowTheSchema() throws {
        let fields = FormBuilder.fields(try JSONValue.parse(Self.createImageSchema))
        #expect(fields.map(\.name) == ["prompt", "size", "count", "model", "seed", "preview", "wait_s",
                                       "format", "images", "state", "criteria"])
        func kind(_ n: String) -> FormField.Kind? { fields.first { $0.name == n }?.kind }
        #expect(kind("prompt") == .text(multiline: true, path: false))
        #expect(kind("size") == .text(multiline: false, path: false))
        #expect(kind("count") == .integer(min: 1, max: 4))
        #expect(kind("model") == .text(multiline: false, path: false))
        #expect(kind("seed") == .integer(min: nil, max: nil))
        #expect(kind("preview") == .boolean)
        #expect(kind("wait_s") == .number(min: 0, max: nil))
        #expect(kind("format") == .choice(["text", "srt", "json"]))
        #expect(kind("images") == .list(min: 1, max: 4, path: true))
        if case .json(let allowsText, _)? = kind("state") { #expect(allowsText) } else { Issue.record("state") }
        if case .json(let allowsText, _)? = kind("criteria") { #expect(!allowsText) } else { Issue.record("criteria") }
        #expect(fields.first { $0.name == "wait_s" }?.label == "Wait(s)")
        #expect(fields.filter(\.required).map(\.name) == ["prompt", "images"])
        #expect(fields.first { $0.name == "model" }?.defaultValue == nil)
        #expect(FormBuilder.initialValue(fields.first { $0.name == "size" }!) == .text("square"))
        #expect(FormBuilder.initialValue(fields.first { $0.name == "preview" }!) == .flag(true))
        #expect(FormBuilder.initialValue(fields.first { $0.name == "images" }!) == .list([""]))
    }

    @Test func argumentsFromValues() throws {
        let fields = FormBuilder.fields(try JSONValue.parse(Self.createImageSchema))
        // Nothing typed: the required fields are named.
        guard case .failure(let p) = FormBuilder.arguments(fields, [:]) else { Issue.record("expected problems"); return }
        #expect(p.sentences == ["Prompt is needed.", "Images is needed."])

        let ok = FormBuilder.arguments(fields, [
            "prompt": .text("A lighthouse\n at dusk"), "count": .text("2"), "seed": .text(""),
            "images": .list([" /a.png ", "", "/b.png"]), "state": .text("plain words"),
            "criteria": .text(#"{"yes":"it is"}"#), "preview": .flag(false),
        ])
        let args = try ok.get()
        #expect(args.members?.map(\.key) == ["prompt", "size", "count", "preview", "wait_s", "format", "images",
                                             "state", "criteria"])
        #expect(args["prompt"]?.string == "A lighthouse\n at dusk")
        #expect(args["count"]?.number == 2)
        #expect(args["images"] == .array([.string("/a.png"), .string("/b.png")]))
        #expect(args["state"]?.string == "plain words")
        #expect(args["criteria"]?["yes"]?.string == "it is")
        #expect(args["preview"]?.bool == false)

        let bad = FormBuilder.arguments(fields, [
            "prompt": .text("x"), "images": .list(["/a", "/b", "/c", "/d", "/e"]), "count": .text("9"),
            "wait_s": .text("soon"), "criteria": .text("{nope"),
        ])
        guard case .failure(let b) = bad else { Issue.record("expected problems"); return }
        #expect(b.sentences.contains("Count: at most 4."))
        #expect(b.sentences.contains("Wait(s): a number."))
        #expect(b.sentences.contains("Images: at most 4."))
        #expect(b.sentences.contains { $0.hasPrefix("Criteria: not valid JSON") })
    }

    // MARK: Client

    @Test func listsToolsWithTheTokenAcrossPages() async throws {
        let t = StubTransport { _, body in
            switch body?["method"]?.string {
            case "initialize": return Self.rpc(#"{"protocolVersion":"2025-06-18","capabilities":{}}"#)
            case "tools/list" where body?["params"]?["cursor"] == nil:
                return Self.rpc(#"{"tools":[{"name":"create_image","description":"Draw.","inputSchema":{"type":"object"},"annotations":{"readOnlyHint":false,"destructiveHint":false}}],"nextCursor":"p2"}"#)
            default:
                return Self.rpc(#"{"tools":[{"name":"get_image","inputSchema":{"type":"object","properties":{"job_id":{"type":"string"}},"required":["job_id"]},"annotations":{"readOnlyHint":true}},{"name":"wipe","annotations":{"destructiveHint":true}}]}"#)
            }
        }
        let tools = try await client(t).listTools()
        #expect(tools.map(\.name) == ["create_image", "get_image", "wipe"])
        #expect(tools[0].displayName == "Create image" && !tools[0].readOnly && !tools[0].destructive)
        #expect(tools[1].readOnly && tools[2].destructive)
        #expect(t.methods == ["initialize", "tools/list", "tools/list"])
        #expect(t.requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer secret-token-42" })
        #expect(t.requests.allSatisfy { $0.httpMethod == "POST" })
        #expect(MCPJobs.follower(in: tools)?.name == "get_image")
        #expect(tools.filter { MCPJobs.isHelper($0, in: tools) }.map(\.name) == ["get_image"])
        #expect(MCPJobs.isHelper(MCPTool(name: "prepare_upload"), in: []))
    }

    @Test func refusalsAndErrorsNeverHoldTheToken() async throws {
        let refused = StubTransport { _, _ in (401, "application/json", #"{"error":"no"}"#) }
        await #expect(throws: MCPError.unauthorized) { try await client(refused).listTools() }
        #expect(!MCPError.unauthorized.sentence(tool: "Images").contains("secret"))
        #expect(MCPError.unauthorized.sentence(tool: "Images") == "The app's access to Images was refused: set it up again.")

        let rpcError = StubTransport { _, _ in (200, "application/json", #"{"jsonrpc":"2.0","id":1,"error":{"code":-32602,"message":"bad params"}}"#) }
        await #expect(throws: MCPError.rpc(code: -32602, message: "bad params")) {
            _ = try await client(rpcError).call("x", arguments: .object([]))
        }
        let down = StubTransport { _, _ in (503, "text/plain", "down") }
        await #expect(throws: MCPError.http(503)) { _ = try await client(down).call("x", arguments: .object([])) }
    }

    @Test func readsAnEventStreamAnswer() async throws {
        let t = StubTransport { _, _ in
            (200, "text/event-stream", "event: message\r\ndata: {\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{\"content\":[{\"type\":\"text\",\"text\":\"hi\"}]}}\r\n\r\n")
        }
        let r = try await client(t).call("hello", arguments: .object([]))
        #expect(r.text == "hi" && !r.isError)
    }

    // MARK: Results

    @Test func resultsByType() throws {
        let t = try TempFolder()
        let picture = try t.file("out/cat.png", "png")
        let png = Data([0x89, 0x50, 0x4E, 0x47])
        let r = MCPResult(content: [
            .text(#"{"job_id":"j1","status":"done","images":[{"file":"\#(picture.path)"},{"file":"/nowhere/gone.png"}]}"#),
            .image(png, mimeType: "image/jpeg"),
            .text("plain words"),
        ])
        let parts = ResultSorter.parts(r)
        // The preview is left out: the saved picture is shown from its file.
        #expect(parts.count == 3)
        if case .json(let s) = parts[0] { #expect(s.contains("\n  \"job_id\": \"j1\"")) } else { Issue.record("json") }
        #expect(parts[1] == .text("plain words"))
        #expect(parts[2] == .file(picture, .image))
        // With no saved picture, the preview stays.
        #expect(ResultSorter.parts(MCPResult(content: [.image(png, mimeType: "image/jpeg")])) == [.image(png)])
        #expect(ResultSorter.kind(of: "/x/talk.wav") == .audio)

        let failed = MCPResult(content: [.text("[path_not_allowed] cannot read /x")], isError: true)
        #expect(ResultSorter.parts(failed) == [.error("[path_not_allowed] cannot read /x")])
        #expect(failed.errorCode == "path_not_allowed")
        // As the servers really send it: their MCP library names the tool first.
        let wrapped = MCPResult(content: [.text("Error executing tool edit_image: [path_not_allowed] cannot read /x")], isError: true)
        #expect(ResultSorter.parts(wrapped) == ResultSorter.parts(failed) && wrapped.errorCode == "path_not_allowed")
        #expect(MCPResult(content: [.text("Error executing tool edit_image")], isError: true).errorCode == nil)

        let big = String(repeating: "a", count: ResultSorter.textLimit + 10)
        if case .cut(let shown, let total) = ResultSorter.parts(MCPResult(content: [.text(big)]))[0] {
            #expect(shown.utf8.count == ResultSorter.textLimit && total == ResultSorter.textLimit + 10)
        } else { Issue.record("cut") }
    }

    // MARK: Jobs and uploads

    @Test func followsARunningJobToTheEnd() async throws {
        let calls = StubCounter()
        let t = StubTransport { _, body in
            let name = body?["params"]?["name"]?.string
            if name == "create_image" { return Self.textResult(#"{"job_id":"j9","status":"running","next":"Still being made."}"#) }
            #expect(body?["params"]?["arguments"]?["job_id"]?.string == "j9")
            return calls.next() < 2
                ? Self.textResult(#"{"job_id":"j9","status":"running","progress":"image 1 of 1, step 3 of 8"}"#)
                : Self.textResult(#"{"job_id":"j9","status":"done"}"#)
        }
        let tools = [MCPTool(name: "create_image"),
                     MCPTool(name: "get_image", inputSchema: try JSONValue.parse(#"{"properties":{"job_id":{"type":"string"}},"required":["job_id"]}"#))]
        let notes = NoteBox()
        let r = try await MCPJobs.run(tools[0], arguments: .object([]), tools: tools, client: client(t), transport: t,
                                      chosenPaths: [], pause: .milliseconds(1)) { notes.add($0) }
        #expect(r.json?["status"]?.string == "done")
        #expect(notes.all == ["Still being made.", "image 1 of 1, step 3 of 8", "image 1 of 1, step 3 of 8"])
    }

    @Test func uploadsAPathTheServerCannotRead() async throws {
        let t = try TempFolder()
        let source = try t.file("in/photo.png", "pixels")
        let stub = StubTransport { request, body in
            if request.httpMethod == "PUT" {
                #expect(request.url?.absoluteString == "http://127.0.0.1:9/v1/uploads/u1")
                #expect(request.httpBody == Data("pixels".utf8))
                #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
                return (200, "application/json", "{}")
            }
            let p = body?["params"]
            switch p?["name"]?.string {
            case "prepare_upload":
                return Self.textResult(#"{"upload_url":"http://127.0.0.1:9/v1/uploads/u1","file":"upload:u1"}"#)
            default:
                return p?["arguments"]?["images"]?.array?.first?.string == "upload:u1"
                    ? Self.textResult(#"{"status":"done"}"#)
                    : Self.textResult("Error executing tool edit_image: [path_not_allowed] cannot read it", error: true)
            }
        }
        let tools = [MCPTool(name: "edit_image"), MCPTool(name: "prepare_upload")]
        let args = JSONValue.object([.init("prompt", .string("brighter")), .init("images", .array([.string(source.path)]))])
        let r = try await MCPJobs.run(tools[0], arguments: args, tools: tools, client: client(stub), transport: stub,
                                      chosenPaths: [source.path])
        #expect(r.json?["status"]?.string == "done")
        #expect(stub.requests.filter { $0.httpMethod == "PUT" }.count == 1)
    }

    final class StubCounter: @unchecked Sendable {
        private let lock = NSLock(); private var n = 0
        func next() -> Int { lock.withLock { defer { n += 1 }; return n } }
    }

    final class NoteBox: @unchecked Sendable {
        private let lock = NSLock(); private var notes: [String] = []
        func add(_ s: String) { lock.withLock { notes.append(s) } }
        var all: [String] { lock.withLock { notes } }
    }
}
