import Foundation

// MARK: - Transport

/// Sends one HTTP request. Behind a protocol so tests never reach a real server (spec 0015).
public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionTransport: HTTPTransport {
    let session: URLSession
    public init(session: URLSession = .shared) { self.session = session }
    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw MCPError.badAnswer("not an HTTP answer") }
        return (data, http)
    }
}

// MARK: - Model

/// One MCP tool, as `tools/list` describes it.
public struct MCPTool: Sendable, Equatable, Identifiable {
    public let name: String
    public let title: String?
    public let description: String
    public let inputSchema: JSONValue
    public let readOnly: Bool
    public let destructive: Bool
    public var id: String { name }

    public init(name: String, title: String? = nil, description: String = "", inputSchema: JSONValue = .object([]),
                readOnly: Bool = false, destructive: Bool = false) {
        self.name = name; self.title = title; self.description = description
        self.inputSchema = inputSchema; self.readOnly = readOnly; self.destructive = destructive
    }

    init?(_ v: JSONValue) {
        guard let name = v["name"]?.string else { return nil }
        let a = v["annotations"]
        self.init(name: name,
                  title: v["title"]?.string ?? a?["title"]?.string,
                  description: v["description"]?.string ?? "",
                  inputSchema: v["inputSchema"] ?? .object([]),
                  readOnly: a?["readOnlyHint"]?.bool ?? false,
                  // MCP's default for a tool that is not read-only is "may be destructive"; the
                  // servers say so explicitly, so only an explicit true counts here.
                  destructive: a?["destructiveHint"]?.bool ?? false)
    }

    /// The name as a person reads it: its title, else `create_image` → "Create image".
    public var displayName: String { title ?? FormBuilder.readable(name) }

    /// Required parameter names, in the schema's order.
    public var required: [String] { inputSchema["required"]?.array?.compactMap(\.string) ?? [] }
}

public enum MCPContent: Sendable, Equatable {
    case text(String)
    case image(Data, mimeType: String)
    case other(String)
}

public struct MCPResult: Sendable, Equatable {
    public let content: [MCPContent]
    public let structured: JSONValue?
    public let isError: Bool

    public init(content: [MCPContent], structured: JSONValue? = nil, isError: Bool = false) {
        self.content = content; self.structured = structured; self.isError = isError
    }

    init(_ v: JSONValue) {
        content = (v["content"]?.array ?? []).map { c in
            switch c["type"]?.string {
            case "text": return .text(c["text"]?.string ?? "")
            case "image":
                return .image(Data(base64Encoded: c["data"]?.string ?? "") ?? Data(),
                              mimeType: c["mimeType"]?.string ?? "image/png")
            default: return .other(c["type"]?.string ?? "unknown")
            }
        }
        structured = v["structuredContent"]
        isError = v["isError"]?.bool ?? false
    }

    /// All text parts joined.
    public var text: String {
        content.compactMap { if case .text(let t) = $0 { return t }; return nil }.joined(separator: "\n")
    }

    /// The answer as JSON: the structured content, else the first text part that parses.
    public var json: JSONValue? {
        if let structured, structured.members != nil { return structured }
        for case .text(let t) in content { if let v = try? JSONValue.parse(t), v.members != nil { return v } }
        return nil
    }

    /// A tool error's message, without the "Error executing tool NAME: " that the servers' MCP library puts before it.
    public var errorText: String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let wrapper = t.range(of: #"^Error executing tool [^\s:]+: "#, options: .regularExpression) else { return t }
        return String(t[wrapper.upperBound...])
    }

    /// A tool error's code, from "[code] message" (the servers' form).
    public var errorCode: String? {
        guard isError else { return nil }
        let t = errorText
        guard t.hasPrefix("["), let end = t.firstIndex(of: "]") else { return nil }
        return String(t[t.index(after: t.startIndex)..<end])
    }
}

public enum MCPError: Error, Equatable {
    case unauthorized
    case http(Int)
    case unreachable(String)
    case rpc(code: Int, message: String)
    case badAnswer(String)

    /// One sentence for the screen. Never holds the token.
    public func sentence(tool: String) -> String {
        switch self {
        case .unauthorized: return "The app's access to \(tool) was refused: set it up again."
        case .http(let code): return "\(tool) answered with HTTP \(code)."
        case .unreachable(let why): return "\(tool) could not be reached: \(why)"
        case .rpc(_, let message): return "\(tool) refused the request: \(message)"
        case .badAnswer(let why): return "\(tool) gave an answer the app cannot read (\(why))."
        }
    }
}

// MARK: - Client

/// A client for a tool's MCP endpoint over HTTP: each request is a POST of one JSON-RPC message
/// with the app's token; the answer is JSON or a short event stream (spec 0015).
public struct MCPClient: Sendable {
    public static let protocolVersion = "2025-06-18"
    public let url: URL
    let token: String
    let transport: HTTPTransport
    let listTimeout: TimeInterval
    let callTimeout: TimeInterval

    public init(url: URL, token: String, transport: HTTPTransport = URLSessionTransport(),
                listTimeout: TimeInterval = 10, callTimeout: TimeInterval = 120) {
        self.url = url; self.token = token; self.transport = transport
        self.listTimeout = listTimeout; self.callTimeout = callTimeout
    }

    /// `initialize`, then every page of `tools/list`.
    public func listTools() async throws -> [MCPTool] {
        _ = try await request("initialize", .object([
            .init("protocolVersion", .string(Self.protocolVersion)),
            .init("capabilities", .object([])),
            .init("clientInfo", .object([.init("name", .string("orion-toolkit")), .init("version", .string("1"))])),
        ]), timeout: listTimeout)
        var tools: [MCPTool] = []
        var cursor: String?
        repeat {
            let params: JSONValue = cursor.map { .object([.init("cursor", .string($0))]) } ?? .object([])
            let page = try await request("tools/list", params, timeout: listTimeout)
            tools += (page["tools"]?.array ?? []).compactMap(MCPTool.init)
            cursor = page["nextCursor"]?.string
        } while cursor != nil && tools.count < 1000
        return tools
    }

    public func call(_ name: String, arguments: JSONValue) async throws -> MCPResult {
        let r = try await request("tools/call", .object([.init("name", .string(name)), .init("arguments", arguments)]),
                                  timeout: callTimeout)
        return MCPResult(r)
    }

    func request(_ method: String, _ params: JSONValue, timeout: TimeInterval) async throws -> JSONValue {
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        req.setValue(Self.protocolVersion, forHTTPHeaderField: "MCP-Protocol-Version")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.httpBody = JSONValue.object([
            .init("jsonrpc", .string("2.0")), .init("id", .number(1)),
            .init("method", .string(method)), .init("params", params),
        ]).data
        let data: Data, response: HTTPURLResponse
        do { (data, response) = try await transport.send(req) }
        catch is CancellationError { throw CancellationError() }
        catch let e as MCPError { throw e }
        catch let e as URLError where e.code == .cancelled { throw CancellationError() }
        catch { throw MCPError.unreachable(error.localizedDescription) }
        if response.statusCode == 401 || response.statusCode == 403 { throw MCPError.unauthorized }
        guard (200..<300).contains(response.statusCode) else { throw MCPError.http(response.statusCode) }
        let body = try Self.message(data, contentType: response.value(forHTTPHeaderField: "Content-Type") ?? "")
        if let e = body["error"] {
            throw MCPError.rpc(code: Int(e["code"]?.number ?? 0), message: e["message"]?.string ?? "unknown error")
        }
        guard let result = body["result"] else { throw MCPError.badAnswer("no result") }
        return result
    }

    /// The JSON-RPC message in a body: the JSON itself, or the last `data:` event of a stream.
    static func message(_ data: Data, contentType: String) throws -> JSONValue {
        if contentType.contains("text/event-stream") {
            // "\r\n" is one Character in Swift, so line ends are made plain "\n" first.
            let text = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\r\n", with: "\n")
            var events: [String] = [], current: [String] = []
            for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
                let l = line
                if l.isEmpty { if !current.isEmpty { events.append(current.joined(separator: "\n")); current = [] } }
                else if l.hasPrefix("data:") { current.append(String(l.dropFirst(5)).trimmingCharacters(in: .whitespaces)) }
            }
            if !current.isEmpty { events.append(current.joined(separator: "\n")) }
            for e in events.reversed() {
                if let v = try? JSONValue.parse(e), v["result"] != nil || v["error"] != nil { return v }
            }
            throw MCPError.badAnswer("no message in the event stream")
        }
        do { return try JSONValue.parse(data) }
        catch { throw MCPError.badAnswer("not JSON") }
    }
}

// MARK: - Jobs and uploads

public enum MCPJobs {
    /// A running job in an answer: its id and status, while the status is not `done`.
    public static func running(_ result: MCPResult) -> (id: String, status: String, note: String?)? {
        guard !result.isError, let j = result.json, let id = j["job_id"]?.string,
              let status = j["status"]?.string, status != "done" else { return nil }
        return (id, status, j["next"]?.string ?? j["progress"]?.string)
    }

    /// The tool that follows a job: the one whose only required parameter is `job_id`.
    public static func follower(in tools: [MCPTool]) -> MCPTool? {
        tools.first { $0.required == ["job_id"] }
    }

    /// A tool the app calls on its own (following a job, sending a file), not one a person picks.
    public static func isHelper(_ tool: MCPTool, in tools: [MCPTool]) -> Bool {
        tool.name == "prepare_upload" || tool.name == follower(in: tools)?.name
    }

    /// The error codes that mean "the server cannot read that path".
    public static let unreadable: Set<String> = ["path_not_allowed", "file_unreadable"]

    /// Uploads `path` through the server's `prepare_upload` and returns the value to pass instead:
    /// asks for a one-time link, then PUTs the file to it.
    public static func upload(path: String, client: MCPClient, transport: HTTPTransport) async throws -> String {
        let r = try await client.call("prepare_upload", arguments: .object([.init("path", .string(path))]))
        guard !r.isError, let j = r.json, let link = j["upload_url"]?.string, let url = URL(string: link),
              let file = j["file"]?.string
        else { throw MCPError.badAnswer(r.isError ? r.errorText : "no upload_url") }
        var req = URLRequest(url: url, timeoutInterval: 600)
        req.httpMethod = "PUT"
        req.httpBody = try Data(contentsOf: URL(fileURLWithPath: path))
        let (_, response) = try await transport.send(req)
        guard (200..<300).contains(response.statusCode) else { throw MCPError.http(response.statusCode) }
        return file
    }

    /// Runs one tool to its end: when the server cannot read a path the user chose and offers
    /// `prepare_upload`, uploads it and runs the call again, once; then, while the answer is a
    /// running job, follows it with the job tool, telling `progress` each step. A transcript or a
    /// document that comes in parts is read to its end.
    public static func run(_ tool: MCPTool, arguments: JSONValue, tools: [MCPTool], client: MCPClient,
                           transport: HTTPTransport, chosenPaths: [String], pause: Duration = .seconds(1),
                           progress: @Sendable (String) -> Void = { _ in }) async throws -> MCPResult {
        var result = try await client.call(tool.name, arguments: arguments)
        if let code = result.errorCode, unreadable.contains(code), tools.contains(where: { $0.name == "prepare_upload" }) {
            var args = arguments
            let used = chosenPaths.filter { arguments.replacingStrings($0, with: "\u{0}") != arguments }
            if !used.isEmpty {
                for path in used {
                    progress("Sending \(URL(fileURLWithPath: path).lastPathComponent) to the server…")
                    let value = try await upload(path: path, client: client, transport: transport)
                    args = args.replacingStrings(path, with: value)
                }
                result = try await client.call(tool.name, arguments: args)
            }
        }
        guard let next = follower(in: tools), next.name != tool.name || running(result) != nil else { return result }
        // What was asked of the first tool holds for the job tool too, such as a transcript's format.
        let taken = Set((next.inputSchema["properties"]?.members ?? []).map(\.key)).subtracting(["job_id", "wait_s", "offset"])
        let kept = (arguments.members ?? []).filter { taken.contains($0.key) }
        while let job = running(result) {
            try Task.checkCancellation()
            progress(job.note ?? "Still working (\(job.status))…")
            try await Task.sleep(for: pause)
            result = try await client.call(next.name, arguments: .object([.init("job_id", .string(job.id))] + kept))
        }
        return try await allPages(result) { id, offset in
            try await client.call(next.name, arguments: .object([.init("job_id", .string(id)), .init("offset", .number(offset))] + kept))
        }
    }

    /// The answer with its whole text, when it held only the first part of it.
    static func allPages(_ first: MCPResult, more: (String, Double) async throws -> MCPResult) async throws -> MCPResult {
        guard !first.isError, let start = first.json, let id = start["job_id"]?.string,
              let key = ["transcript", "markdown"].first(where: { start[$0]?.string != nil }), var text = start[key]?.string, var offset = start["next_offset"]?.number else { return first }
        while true {
            try Task.checkCancellation()
            let page = try await more(id, offset)
            if page.isError { return page }
            guard let j = page.json, let part = j[key]?.string else { throw MCPError.badAnswer("a part of the text is missing") }
            text += part
            guard let next = j["next_offset"]?.number else { break }
            guard next > offset else { throw MCPError.badAnswer("the text's parts do not follow each other") }
            offset = next
        }
        let whole = JSONValue.object((start.members ?? []).filter { !["next_offset", "next"].contains($0.key) })
            .setting(key, .string(text))
        return MCPResult(content: [.text(whole.text(pretty: false))], structured: whole)
    }
}
