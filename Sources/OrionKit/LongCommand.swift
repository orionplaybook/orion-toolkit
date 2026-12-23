import Foundation

/// Splits a command's output into lines as it arrives: `\n`, `\r` and `\r\n` each end one line,
/// so a progress bar redrawn with `\r` gives one line per redraw instead of one endless line.
public struct LineSplitter: Sendable {
    private var pending = Data()
    private var lastWasCR = false

    public init() {}

    public mutating func feed(_ data: Data) -> [String] {
        var lines: [String] = []
        for byte in data {
            if byte == 0x0A, lastWasCR { lastWasCR = false; continue }  // the \n of \r\n
            lastWasCR = byte == 0x0D
            if byte == 0x0A || byte == 0x0D {
                lines.append(String(decoding: pending, as: UTF8.self))
                pending.removeAll(keepingCapacity: true)
            } else {
                pending.append(byte)
            }
        }
        return lines
    }

    /// What is left after the last line end, when the output closes.
    public mutating func flush() -> [String] {
        defer { pending.removeAll() }
        return pending.isEmpty ? [] : [String(decoding: pending, as: UTF8.self)]
    }
}

/// How a long command ended.
public struct LongResult: Sendable, Equatable {
    /// The exit code, or nil when it could not start.
    public let exitCode: Int32?
    /// Stopped by `stop()` (the user's Stop, or the app quitting).
    public let stopped: Bool
    /// Stopped because it ran past its time limit.
    public let timedOut: Bool
    /// Why it could not start, when it could not.
    public let couldNotStart: String?

    public var succeeded: Bool { exitCode == 0 && !stopped && !timedOut }
}

/// One event of a long command: a line of its output (standard output and error together, in
/// the order they came), then its end.
public enum LongEvent: Sendable, Equatable {
    case line(String)
    case finished(LongResult)
}

/// A command that may run for minutes (get, install, self-test: spec 0013), with its output read
/// line by line as it comes and a Stop that sends SIGTERM, then SIGKILL after a grace period.
public final class LongCommand: @unchecked Sendable {
    public let executable: URL
    public let arguments: [String]
    public let folder: URL
    public let environment: [String: String]
    /// Seconds between SIGTERM and SIGKILL: the contract gives a stopped command 10. Nil: never
    /// SIGKILL, for an update, which puts the previous versions back before it ends (spec 0024).
    public let grace: Double?

    private let lock = NSLock()
    private var process: Process?
    private var stopRequested = false
    private var limitReached = false

    public init(executable: URL, arguments: [String], folder: URL,
                environment: [String: String] = CtlRunner(folder: URL(fileURLWithPath: "/"), ctl: "").environment(),
                grace: Double? = 10) {
        self.executable = executable
        self.arguments = arguments
        self.folder = folder
        self.environment = environment
        self.grace = grace
    }

    /// The process id once it runs.
    public var pid: Int32? { lock.withLock { process.map(\.processIdentifier) } }

    /// Starts the command. The stream gives its lines, then `.finished`, then ends.
    /// `limit`: seconds after which it is stopped as with `stop()`, and reported as timed out.
    public func start(limit: Double? = nil) -> AsyncStream<LongEvent> {
        AsyncStream { continuation in
            let process = Process()
            process.executableURL = executable
            process.arguments = arguments
            process.currentDirectoryURL = folder
            process.environment = environment
            process.standardInput = FileHandle.nullDevice
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe

            let reader = pipe.fileHandleForReading
            let splitter = Mutex(LineSplitter())
            let readDone = DispatchSemaphore(value: 0)
            reader.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty {
                    handle.readabilityHandler = nil
                    for line in splitter.withLock({ $0.flush() }) { continuation.yield(.line(line)) }
                    readDone.signal()
                    return
                }
                for line in splitter.withLock({ $0.feed(data) }) { continuation.yield(.line(line)) }
            }
            process.terminationHandler = { [weak self] p in
                // The pipe closes once every process holding it has gone; wait a little for the
                // last lines, but not for a child that keeps the pipe open.
                _ = readDone.wait(timeout: .now() + 2)
                reader.readabilityHandler = nil
                let (stopped, timedOut) = self?.lock.withLock { (self?.stopRequested ?? false, self?.limitReached ?? false) } ?? (false, false)
                continuation.yield(.finished(LongResult(exitCode: p.terminationStatus, stopped: stopped && !timedOut,
                                                        timedOut: timedOut, couldNotStart: nil)))
                continuation.finish()
            }
            do {
                try process.run()
            } catch {
                reader.readabilityHandler = nil
                continuation.yield(.finished(LongResult(exitCode: nil, stopped: false, timedOut: false,
                                                        couldNotStart: error.localizedDescription)))
                continuation.finish()
                return
            }
            lock.withLock { self.process = process }
            if let limit {
                DispatchQueue.global().asyncAfter(deadline: .now() + limit) { [weak self] in
                    guard let self, process.isRunning else { return }
                    self.lock.withLock { self.limitReached = true }
                    self.stop()
                }
            }
        }
    }

    /// SIGTERM, then SIGKILL if it is still running after the grace period.
    public func stop() {
        let process: Process? = lock.withLock {
            stopRequested = true
            return self.process
        }
        guard let process, process.isRunning else { return }
        let pid = process.processIdentifier
        kill(pid, SIGTERM)
        guard let grace else { return }
        DispatchQueue.global().asyncAfter(deadline: .now() + grace) {
            if process.isRunning { kill(pid, SIGKILL) }
        }
    }
}

/// A small lock around a value, for state shared with Foundation's callback queues.
final class Mutex<Value>: @unchecked Sendable {
    private var value: Value
    private let lock = NSLock()
    init(_ value: Value) { self.value = value }
    func withLock<T>(_ body: (inout Value) -> T) -> T { lock.withLock { body(&value) } }
}
