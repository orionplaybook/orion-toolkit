import Foundation

/// A command of a tool that asks questions, run in a Terminal window (spec 0028): what is typed there,
/// a key of another program say, goes to the tool and never through the app.
public enum TerminalCommand {
    /// The script the window runs, or nil when `ctl` leads outside the tool's folder. With `marksEnd` its file is there
    /// for as long as it runs.
    public static func script(folder: URL, ctl: String, args: [String], app: String, marksEnd: Bool = false) -> String? {
        guard let program = ManifestReader.inside(folder, ctl) else { return nil }
        let command = ([program.path] + args).map(quoted).joined(separator: " ")
        return """
        #!/bin/sh
        \(marksEnd ? "trap 'rm -f \"$0\"' EXIT" : "rm -f \"$0\"")
        clear
        cd \(quoted(folder.path)) || exit 1
        if \(command); then
          printf '\\nFinished. Go back to %s; this window can be closed.\\n' \(quoted(app))
        else
          printf '\\nThis did not finish. Try again from %s; this window can be closed.\\n' \(quoted(app))
        fi

        """
    }

    /// One word for the shell, whatever it holds.
    static func quoted(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// Writes the script where only this user can read it; Terminal opens `.command` files by running them.
    public static func write(_ script: String, in folder: URL = FileManager.default.temporaryDirectory) throws -> URL {
        let url = folder.appendingPathComponent("orion-\(UUID().uuidString).command")
        guard FileManager.default.createFile(atPath: url.path, contents: Data(script.utf8), attributes: [.posixPermissions: 0o700])
        else { throw CocoaError(.fileWriteUnknown) }
        return url
    }
}
