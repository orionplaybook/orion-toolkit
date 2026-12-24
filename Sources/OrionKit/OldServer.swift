import Foundation

/// A server that runs another version than the one in its folder (spec 0045).
public struct OldServer: Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let running: String
    public let folder: String

    /// Nil unless it is a server that runs and both versions are known and differ.
    public init?(id: String, name: String, kind: ToolManifest.Kind, status: ToolStatus?) {
        guard kind == .server, let status, status.running,
              let folder = status.version, let running = status.runningVersion, folder != running else { return nil }
        (self.id, self.name, self.running, self.folder) = (id, name, running, folder)
    }

    /// "Update Voice", "Update 2 servers"
    public static func title(_ servers: [OldServer]) -> String {
        title(servers.map(\.name))
    }
    public static func title(_ names: [String]) -> String {
        names.count == 1 ? "Update \(names[0])" : "Update \(names.count) servers"
    }

    /// One line per server, for the button's tooltip.
    public static func explanation(_ servers: [OldServer]) -> String {
        servers.map { "\($0.name) runs \($0.running); \($0.folder) is in its folder." }.joined(separator: "\n")
            + "\n" + (servers.count == 1 ? "It restarts." : "They restart, one after the other.")
    }

    static let script = "scripts/upgrade.sh"

    /// The tool's own upgrade script, or `ctl restart` for a server without one; nil when it has neither.
    /// A server that is not running has only its script, which leaves it stopped (spec 0048).
    public static func command(folder: URL, manifest: ToolManifest, running: Bool = true) -> LongCommand? {
        if let script = ManifestReader.inside(folder, script),
           FileManager.default.isExecutableFile(atPath: script.path) {
            return LongCommand(executable: script, arguments: [], folder: folder)
        }
        guard running, manifest.has("service"), let ctl = ManifestReader.inside(folder, manifest.ctl) else { return nil }
        return LongCommand(executable: ctl, arguments: ["restart"], folder: folder)
    }
}
