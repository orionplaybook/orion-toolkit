import Foundation
import Testing
@testable import OrionKit

/// Commands opened in Terminal (spec 0028). The scripts run here in `sh`, on a stand-in tool.
struct TerminalCommandTests {
    private func run(_ url: URL) throws -> String {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = [url.path]
        p.environment = ["TERM": "dumb", "PATH": "/usr/bin:/bin"]
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    @Test func itRunsTheToolInItsFolderWhateverTheNames() throws {
        let t = try TempFolder()
        let folder = t.url.appendingPathComponent("it's a $(touch bad) \"tool\"")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let ctl = folder.appendingPathComponent("ctl")
        try "#!/bin/sh\npwd\necho \"$# $1 $2\"\n[ \"$1\" = setup ]\n".write(to: ctl, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: ctl.path)

        let script = try #require(TerminalCommand.script(folder: folder, ctl: "ctl", args: ["setup", "a b; c"], app: "The App"))
        let file = try TerminalCommand.write(script, in: t.url)
        #expect(file.pathExtension == "command")
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o700)
        let text = try run(file)
        #expect(text.contains("it's a $(touch bad) \"tool\""))
        #expect(text.contains("2 setup a b; c") && text.contains("Finished. Go back to The App"))
        #expect(!FileManager.default.fileExists(atPath: file.path))  // it removes itself
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("bad").path))

        let failing = try #require(TerminalCommand.script(folder: folder, ctl: "ctl", args: ["other"], app: "The App"))
        #expect(try run(TerminalCommand.write(failing, in: t.url)).contains("This did not finish."))
    }

    @Test func aProgramOutsideTheToolIsRefused() throws {
        let t = try TempFolder()
        #expect(TerminalCommand.script(folder: t.url, ctl: "../other", args: [], app: "A") == nil)
    }

    @Test func whatAStatusSaysAboutSetup() throws {
        func needed(_ extra: String) throws -> String? {
            try JSONDecoder().decode(ToolStatus.self, from: Data(#"{"installed": true, "running": false, "message": "m"\#(extra)}"#.utf8)).setupNeeded
        }
        #expect(try needed("") == nil)
        #expect(try needed(#", "setup_needed": null"#) == nil)
        #expect(try needed(#", "setup_needed": "LM Studio needs an API token.""#) == "LM Studio needs an API token.")
    }
}
