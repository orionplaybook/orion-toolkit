import Foundation

/// Start, stop or restart a server tool through its own `ctl` (spec 0012).
public enum ServiceAction: String, CaseIterable, Sendable {
    case start, stop, restart

    /// The toolbar icon (SF Symbol).
    public var symbol: String {
        switch self {
        case .start: return "play.fill"
        case .stop: return "stop.fill"
        case .restart: return "arrow.clockwise"
        }
    }

    /// The tooltip and accessibility label, naming the tool.
    public func help(_ tool: String) -> String {
        switch self {
        case .start: return "Start \(tool)"
        case .stop: return "Stop \(tool): apps using it lose it until it starts again"
        case .restart: return "Restart \(tool)"
        }
    }

    /// "Voice did not start."
    public func failed(_ tool: String) -> String { "\(tool) did not \(rawValue)." }

    /// Whether a status shows this command's result: running after start or restart, stopped
    /// after stop.
    public func reached(_ status: ToolStatus) -> Bool {
        self == .stop ? !status.running : status.running
    }
}

/// Which of the three icons can be clicked.
public struct ServiceAvailability: Equatable, Sendable {
    public var start = false
    public var stop = false
    public var restart = false

    public static let none = ServiceAvailability()

    /// From the last status and whether one of the commands runs now: start when installed and
    /// not running; stop when running, or when the background agent is loaded without answering
    /// (a tool stuck restarting); restart when running. Nothing before the first status, when not
    /// installed, or while a command runs.
    public init(status: ToolStatus?, busy: Bool) {
        guard let s = status, s.installed, !busy else { return }
        start = !s.running
        stop = s.running || s.service == "loaded"
        restart = s.running
    }

    init() {}

    public func allows(_ action: ServiceAction) -> Bool {
        switch action {
        case .start: return start
        case .stop: return stop
        case .restart: return restart
        }
    }
}

/// How a start, stop or restart ended.
public struct ServiceResult: Equatable, Sendable {
    public let action: ServiceAction
    public let ok: Bool
    /// One sentence when it failed: "Voice did not start."
    public let sentence: String
    /// The command's last lines of output (at most ten), shown under the sentence.
    public let lastLines: [String]
}

public enum ServiceCommand {
    /// The contract's 60 seconds for start, stop and restart, plus margin.
    public static let limit: Double = 75

    /// Runs `ctl start|stop|restart` in the tool's folder. Never throws: a failure, a missing
    /// `ctl` or the time limit become a result with a sentence. Cancelling the task stops the
    /// command with SIGTERM.
    public static func run(_ action: ServiceAction, tool: String, folder: URL, ctl: String,
                           limit: Double = limit,
                           started: (@Sendable (Int32) -> Void)? = nil) async -> ServiceResult {
        var runner = CtlRunner(folder: folder, ctl: ctl, timeout: limit)
        runner.started = started
        do {
            let out = try await runner.run([action.rawValue])
            let lines = lastLines(out.stdoutText + "\n" + out.stderrText)
            if out.exitCode == 0 { return ServiceResult(action: action, ok: true, sentence: "", lastLines: lines) }
            return ServiceResult(action: action, ok: false, sentence: action.failed(tool), lastLines: lines)
        } catch CtlError.timedOut(let s) {
            return ServiceResult(action: action, ok: false,
                                 sentence: "\(tool) did not \(action.rawValue) within \(Int(s)) seconds.",
                                 lastLines: [])
        } catch let error as CtlError {
            return ServiceResult(action: action, ok: false,
                                 sentence: "\(action.failed(tool)) \(error.sentence)", lastLines: [])
        } catch {
            return ServiceResult(action: action, ok: false,
                                 sentence: "\(action.failed(tool)) \(error.localizedDescription)", lastLines: [])
        }
    }

    /// The last `count` non-empty lines of a command's output.
    public static func lastLines(_ text: String, count: Int = 10) -> [String] {
        let lines = text.split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return Array(lines.suffix(count))
    }
}
