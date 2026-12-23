import Foundation
import Testing
@testable import OrionKit

@Suite struct CtlRunnerTests {
    func runner(_ script: String, timeout: Double = 15) throws -> (TempFolder, CtlRunner) {
        let t = try TempFolder()
        let folder = try t.folder("tool")
        try t.file("tool/fakectl", "#!/bin/sh\n" + script, executable: true)
        return (t, CtlRunner(folder: folder, ctl: "fakectl", timeout: timeout))
    }

    @Test func decodesStatus() async throws {
        let (t, r) = try runner(#"echo '{"installed": true, "running": false, "message": "Stopped.", "url": "http://127.0.0.1:1"}'"#)
        let s: ToolStatus = try await r.runJSON(["status"])
        #expect(s.installed && !s.running && s.message == "Stopped.")
        _ = t
    }

    @Test func runsWithTheContractsEnvironment() async throws {
        let (t, r) = try runner(#"printf '%s|%s|%s|' "$NO_COLOR" "$PWD" "$*"; case "$PATH" in *"/.local/bin"*) echo path;; esac"#)
        let out = try await r.run(["status", "--json"])
        let parts = out.stdoutText.split(separator: "|").map(String.init)
        #expect(parts[0] == "1")
        #expect(parts[1].hasSuffix("/tool"))
        #expect(parts[2] == "status --json")
        #expect(parts[3].trimmingCharacters(in: .whitespacesAndNewlines) == "path")
        _ = t
    }

    @Test func errorObjectBecomesToolError() async throws {
        let (t, r) = try runner(#"echo '{"error": {"code": "not_running", "message": "Start it first."}}'; exit 1"#)
        await #expect(throws: CtlError.toolError(code: "not_running", message: "Start it first.")) {
            let _: ToolStatus = try await r.runJSON(["status"])
        }
        _ = t
    }

    @Test func textIsNotJSON() async throws {
        let (t, r) = try runner("echo 'service: not answering'")
        await #expect(throws: CtlError.notJSON(firstLine: "service: not answering")) {
            let _: ToolStatus = try await r.runJSON(["status"])
        }
        _ = t
    }

    @Test func missingFieldIsUnexpectedShape() async throws {
        let (t, r) = try runner(#"echo '{"installed": true}'"#)
        do {
            let _: ToolStatus = try await r.runJSON(["status"])
            Issue.record("should have thrown")
        } catch let error as CtlError {
            guard case .unexpectedShape(let what) = error else { Issue.record("\(error)"); return }
            #expect(what.contains("missing"))
        }
        _ = t
    }

    @Test func badExitWithoutOutput() async throws {
        let (t, r) = try runner("echo 'environment missing' >&2; exit 1")
        await #expect(throws: CtlError.badExit(code: 1, detail: "environment missing")) {
            let _: ToolStatus = try await r.runJSON(["status"])
        }
        _ = t
    }

    @Test func childProcessesDoNotHoldItOpen() async throws {
        let (t, r) = try runner("sleep 20 & wait", timeout: 1)
        let start = Date()
        await #expect(throws: CtlError.timedOut(seconds: 1)) { _ = try await r.run(["status"]) }
        #expect(Date().timeIntervalSince(start) < 8)
        _ = t
    }

    @Test func emptyOutputWithExitZero() async throws {
        let (t, r) = try runner("exit 0")
        await #expect(throws: CtlError.notJSON(firstLine: "")) { let _: ToolStatus = try await r.runJSON(["status"]) }
        #expect(CtlError.notJSON(firstLine: "").sentence == "The tool printed nothing. It may need an update.")
        _ = t
    }

    @Test func hangingCommandTimesOut() async throws {
        let (t, r) = try runner("sleep 30", timeout: 1)
        let start = Date()
        await #expect(throws: CtlError.timedOut(seconds: 1)) {
            _ = try await r.run(["status"])
        }
        #expect(Date().timeIntervalSince(start) < 8)
        _ = t
    }

    @Test func largeOutputDoesNotBlock() async throws {
        let (t, r) = try runner("head -c 300000 /dev/zero")
        let out = try await r.run([])
        #expect(out.stdout.count == 300000)
        _ = t
    }

    @Test func toolPathPutsInstallPlacesFirst() {
        let p = CtlRunner.toolPath(home: "/Users/x", inherited: "/usr/bin:/custom/bin")
        #expect(p.hasPrefix("/Users/x/.local/bin:/opt/homebrew/bin:"))
        #expect(p.hasSuffix(":/custom/bin"))
        #expect(p.components(separatedBy: "/usr/bin:").count == 2)
    }
}
