import Foundation

/// The result of one ctl command.
public struct CtlOutput: Sendable {
    public let exitCode: Int32
    public let stdout: Data
    public let stderr: Data
    public let seconds: Double

    public var stdoutText: String { String(decoding: stdout, as: UTF8.self) }
    public var stderrText: String { String(decoding: stderr, as: UTF8.self) }
}

/// What can go wrong running a ctl command, each with a sentence for the user.
public enum CtlError: Error, Sendable, Equatable {
    case couldNotStart(String)
    case timedOut(seconds: Double)
    case toolError(code: String, message: String)
    case notJSON(firstLine: String)
    case badExit(code: Int32, detail: String)
    case unexpectedShape(String)

    public var sentence: String {
        switch self {
        case .couldNotStart(let why): return "The command could not start: \(why)"
        case .timedOut(let s): return "The command did not answer within \(Int(s)) seconds."
        case .toolError(_, let message): return message
        case .notJSON(let line):
            return line.isEmpty
                ? "The tool printed nothing. It may need an update."
                : "The tool did not answer in the expected form (it printed \"\(line)\"). It may need an update."
        case .badExit(let code, let detail):
            return detail.isEmpty ? "The command failed (exit \(code))." : "The command failed (exit \(code)): \(detail)"
        case .unexpectedShape(let what): return "The tool's answer is missing something: \(what). It may need an update."
        }
    }
}

/// Runs a tool's ctl the way docs/TOOL-CONTRACT.md says: no terminal, NO_COLOR=1, a PATH with
/// the usual install places, the tool's folder as working folder, and a time limit.
public struct CtlRunner: Sendable {
    public let folder: URL
    public let ctl: String
    public var timeout: Double
    /// Told the process id once the command has started (so the app can stop it on quit).
    public var started: (@Sendable (Int32) -> Void)?

    public init(folder: URL, ctl: String, timeout: Double = 15) {
        self.folder = folder
        self.ctl = ctl
        self.timeout = timeout
    }

    public init(folder: URL, manifest: ToolManifest, timeout: Double = 15) {
        self.init(folder: folder, ctl: manifest.ctl, timeout: timeout)
    }

    /// PATH for the tools: their usual install places first, then what the app was given.
    public static func toolPath(home: String = NSHomeDirectory(),
                                inherited: String? = ProcessInfo.processInfo.environment["PATH"]) -> String {
        var parts = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin",
                     "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        for p in (inherited ?? "").split(separator: ":").map(String.init) where !parts.contains(p) && !p.isEmpty {
            parts.append(p)
        }
        return parts.joined(separator: ":")
    }

    public func environment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["NO_COLOR"] = "1"
        env["PATH"] = Self.toolPath()
        env.removeValue(forKey: "TERM")
        return env
    }

    /// Runs `ctl args...` and returns its output, or throws `.couldNotStart` / `.timedOut`.
    public func run(_ args: [String]) async throws -> CtlOutput {
        guard let executable = ManifestReader.inside(folder, ctl) else {
            throw CtlError.couldNotStart("\(ctl) leads outside the tool's folder")
        }
        return try await Self.run(executable, args, in: folder, environment: environment(), timeout: timeout, started: started)
    }

    /// Runs any program the same way.
    static func run(_ executable: URL, _ args: [String], in folder: URL, environment: [String: String],
                    timeout: Double, started: (@Sendable (Int32) -> Void)? = nil) async throws -> CtlOutput {
        let process = Process()
        process.executableURL = executable
        process.arguments = args
        process.currentDirectoryURL = folder
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err

        let start = Date()
        let finished = AsyncStream<Void>.makeStream()
        process.terminationHandler = { _ in finished.continuation.yield(); finished.continuation.finish() }
        do { try process.run() } catch { throw CtlError.couldNotStart(error.localizedDescription) }
        started?(process.processIdentifier)

        // Read both pipes while the command runs, so a large output cannot block it.
        async let outData = Task.detached { out.fileHandleForReading.readDataToEndOfFile() }.value
        async let errData = Task.detached { err.fileHandleForReading.readDataToEndOfFile() }.value

        let limit = timeout
        let timedOut = await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                for await _ in finished.stream {}
                return false
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(limit))
                return true
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
        if timedOut || Task.isCancelled {
            let cancelled = !timedOut
            process.terminate()  // SIGTERM, as the contract asks commands to handle
            // Wait up to 3 s off the cancelled task, so a cancellation cannot make this spin.
            let pid = process.processIdentifier
            await Task.detached {
                let deadline = Date().addingTimeInterval(3)
                while process.isRunning && Date() < deadline { usleep(50_000) }
                if process.isRunning { kill(pid, SIGKILL) }
            }.value
            try? out.fileHandleForReading.close()
            try? err.fileHandleForReading.close()
            _ = await (outData, errData)
            if cancelled { throw CancellationError() }
            throw CtlError.timedOut(seconds: limit)
        }
        process.waitUntilExit()
        let (o, e) = await (outData, errData)
        return CtlOutput(exitCode: process.terminationStatus, stdout: o, stderr: e,
                         seconds: Date().timeIntervalSince(start))
    }

    /// Runs `ctl args... --json` and decodes its one JSON object as `T`.
    public func runJSON<T: Decodable>(_ args: [String], as type: T.Type = T.self) async throws -> T {
        let output = try await run(args + ["--json"])
        return try Self.decode(output, as: type)
    }

    /// The contract's rules for --json output, separate from running so they can be tested.
    public static func decode<T: Decodable>(_ output: CtlOutput, as type: T.Type = T.self) throws -> T {
        let text = output.stdoutText.trimmingCharacters(in: .whitespacesAndNewlines)
        let firstErr = output.stderrText.split(separator: "\n").first.map(String.init) ?? ""
        guard !text.isEmpty else {
            if output.exitCode == 0 { throw CtlError.notJSON(firstLine: "") }
            throw CtlError.badExit(code: output.exitCode, detail: String(firstErr.prefix(200)))
        }
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            let first = text.split(separator: "\n").first.map(String.init) ?? ""
            throw CtlError.notJSON(firstLine: String(first.prefix(120)))
        }
        if let error = object["error"] as? [String: Any] {
            throw CtlError.toolError(code: error["code"] as? String ?? "error",
                                     message: error["message"] as? String ?? "The tool reported an error.")
        }
        guard output.exitCode == 0 else {
            throw CtlError.badExit(code: output.exitCode, detail: String(firstErr.prefix(200)))
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw CtlError.unexpectedShape(ManifestReader.describe(error))
        }
    }
}
