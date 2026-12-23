import Foundation
import Testing
@testable import OrionKit

/// Spec 0012. Every command runs against a fake tool in a temporary folder, never a real one.
@Suite struct ServiceControlTests {
    func status(installed: Bool = true, running: Bool, service: String? = "loaded") throws -> ToolStatus {
        let svc = service.map { #", "service": "\#($0)""# } ?? ""
        let json = #"{"installed": \#(installed), "running": \#(running), "message": "m"\#(svc)}"#
        return try JSONDecoder().decode(ToolStatus.self, from: Data(json.utf8))
    }

    @Test func startWhenStoppedStopAndRestartWhenRunning() throws {
        let stopped = ServiceAvailability(status: try status(running: false, service: "not_loaded"), busy: false)
        #expect(stopped.start && !stopped.stop && !stopped.restart)
        let running = ServiceAvailability(status: try status(running: true), busy: false)
        #expect(!running.start && running.stop && running.restart)
    }

    @Test func stopOfferedWhenTheAgentIsLoadedButNotAnswering() throws {
        let stuck = ServiceAvailability(status: try status(running: false, service: "loaded"), busy: false)
        #expect(stuck.start && stuck.stop && !stuck.restart)
    }

    @Test func nothingBeforeStatusWhenNotInstalledOrWhileBusy() throws {
        #expect(ServiceAvailability(status: nil, busy: false) == .none)
        #expect(ServiceAvailability(status: try status(installed: false, running: false), busy: false) == .none)
        #expect(ServiceAvailability(status: try status(running: true), busy: true) == .none)
    }

    @Test func reachedFollowsTheAction() throws {
        #expect(ServiceAction.start.reached(try status(running: true)))
        #expect(ServiceAction.restart.reached(try status(running: true)))
        #expect(ServiceAction.stop.reached(try status(running: false)))
        #expect(!ServiceAction.stop.reached(try status(running: true)))
    }

    func fakeTool(_ script: String) throws -> (TempFolder, URL) {
        let t = try TempFolder()
        let folder = try t.folder("tool")
        try t.file("tool/fakectl", "#!/bin/sh\n" + script, executable: true)
        return (t, folder)
    }

    @Test func runsTheToolsOwnCommand() async throws {
        let (t, folder) = try fakeTool(#"echo "did $1" > ran.txt; echo "Started.""#)
        let result = await ServiceCommand.run(.start, tool: "Fake", folder: folder, ctl: "fakectl")
        #expect(result.ok && result.sentence.isEmpty)
        let ran = try String(contentsOf: folder.appendingPathComponent("ran.txt"), encoding: .utf8)
        #expect(ran.trimmingCharacters(in: .whitespacesAndNewlines) == "did start")
        _ = t
    }

    @Test func failureGivesASentenceAndTheLastTenLines() async throws {
        let (t, folder) = try fakeTool("for i in 1 2 3 4 5 6 7 8 9 10 11 12; do echo \"line $i\"; done; echo oops >&2; exit 1")
        let result = await ServiceCommand.run(.stop, tool: "Fake", folder: folder, ctl: "fakectl")
        #expect(!result.ok)
        #expect(result.sentence == "Fake did not stop.")
        #expect(result.lastLines.count == 10)
        #expect(result.lastLines.first == "line 4" && result.lastLines.last == "oops")
        _ = t
    }

    @Test func timeLimitStopsTheCommand() async throws {
        let (t, folder) = try fakeTool("sleep 30")
        let result = await ServiceCommand.run(.restart, tool: "Fake", folder: folder, ctl: "fakectl", limit: 1)
        #expect(!result.ok)
        #expect(result.sentence == "Fake did not restart within 1 seconds.")
        _ = t
    }

    @Test func missingCtlIsASentenceNotACrash() async throws {
        let t = try TempFolder()
        let folder = try t.folder("tool")
        let result = await ServiceCommand.run(.start, tool: "Fake", folder: folder, ctl: "nothere")
        #expect(!result.ok && result.sentence.hasPrefix("Fake did not start."))
    }

    @Test func reportsTheProcessID() async throws {
        let (t, folder) = try fakeTool("exit 0")
        let box = PIDBox()
        _ = await ServiceCommand.run(.start, tool: "Fake", folder: folder, ctl: "fakectl") { box.set($0) }
        #expect(box.get() > 0)
        _ = t
    }

    @Test func iconsAndWords() {
        #expect(ServiceAction.allCases.map(\.symbol) == ["play.fill", "stop.fill", "arrow.clockwise"])
        #expect(ServiceAction.stop.help("Voice") == "Stop Voice: apps using it lose it until it starts again")
    }
}

final class PIDBox: @unchecked Sendable {
    private let lock = NSLock()
    private var pid: Int32 = 0
    func set(_ p: Int32) { lock.lock(); pid = p; lock.unlock() }
    func get() -> Int32 { lock.lock(); defer { lock.unlock() }; return pid }
}
