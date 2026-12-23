import Foundation

/// A temporary folder for one test, removed afterwards. Tests only ever work inside one.
final class TempFolder {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("orion-kit-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    @discardableResult
    func folder(_ path: String) throws -> URL {
        let u = url.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    @discardableResult
    func file(_ path: String, _ text: String, executable: Bool = false) throws -> URL {
        let u = url.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try text.write(to: u, atomically: true, encoding: .utf8)
        if executable {
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: u.path)
        }
        return u
    }
}

func manifestJSON(id: String = "fake", kind: String = "server", ctl: String = "fakectl",
                  contract: Int = 1, features: [String] = ["status", "config"],
                  install: Bool = true, extra: String = "") -> String {
    let installPart = install
        ? #", "install": {"script": "scripts/install.sh", "installed_when": ".venv/ok"}"# : ""
    let mcp = kind == "server" ? #", "mcp": {"path": "/mcp"}"# : ""
    let feats = features.map { "\"\($0)\"" }.joined(separator: ", ")
    return """
    {"contract": \(contract), "id": "\(id)", "name": "Fake", "summary": "A fake tool.",
     "kind": "\(kind)", "repository": "https://example.invalid/fake", "ctl": "\(ctl)",
     "features": [\(feats)]\(installPart)\(mcp)\(extra)}
    """
}
