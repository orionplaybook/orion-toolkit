import Foundation

/// Where a tool stands, before any of its commands has run.
public enum ToolPresence: Sendable, Equatable {
    /// Not in any place looked at.
    case notFound(looked: [String])
    /// The folder saved in Settings is gone.
    case savedFolderMissing(String)
    /// Found, but without orion-tool.json: it does not follow the contract yet.
    case noManifest(folder: URL)
    /// Found, but its manifest cannot be used.
    case unusable(folder: URL, problem: ManifestProblem)
    /// Found and usable.
    case ready(folder: URL, manifest: ToolManifest, installed: Bool)

    public var folder: URL? {
        switch self {
        case .notFound, .savedFolderMissing: return nil
        case .noManifest(let f), .unusable(let f, _), .ready(let f, _, _): return f
        }
    }
}

/// One entry in the app's sidebar.
public struct DiscoveredTool: Sendable, Identifiable, Equatable {
    /// How its folder was found (spec 0067).
    public enum Place: String, Sendable { case chosen = "Chosen", nextToApp = "Next to the app", toolsFolder = "In the tools folder" }

    public let id: String
    public let known: KnownTool?
    public let presence: ToolPresence
    public var place: Place?

    /// The folder in use, and how it was found, for Settings.
    public var folderInUse: (path: String?, how: String) {
        switch presence {
        case .notFound: (nil, "Not on this Mac")
        case .savedFolderMissing(let path): (path, "Chosen, but it is gone")
        case .noManifest(let f), .unusable(let f, _), .ready(let f, _, _): (f.path, place?.rawValue ?? "")
        }
    }

    /// The same tool while its install has not finished: the file that says "installed" can exist
    /// long before the end (the models come after it).
    public var withUnfinishedInstall: DiscoveredTool {
        guard case .ready(let folder, let manifest, true) = presence else { return self }
        return DiscoveredTool(id: id, known: known, presence: .ready(folder: folder, manifest: manifest, installed: false), place: place)
    }

    public var name: String {
        if case .ready(_, let m, _) = presence { return m.name }
        return known?.name ?? id
    }

    public var summary: String {
        if case .ready(_, let m, _) = presence { return m.summary }
        return known?.summary ?? ""
    }

    public var manifest: ToolManifest? {
        if case .ready(_, let m, _) = presence { return m }
        return nil
    }
}

public struct ToolDiscovery: Sendable {
    /// Folders whose children are looked at, nearest first.
    public let searchRoots: [URL]
    /// Folders the user chose in Settings, by tool id. They win over the search roots.
    public let savedFolders: [String: String]
    public let catalog: [KnownTool]
    /// Where Get puts the tools (spec 0013), looked in after the folders next to the app.
    public let toolsFolder: URL?

    public init(searchRoots: [URL], savedFolders: [String: String] = [:],
                catalog: [KnownTool] = Catalog.tools, toolsFolder: URL? = nil) {
        self.searchRoots = searchRoots
        self.savedFolders = savedFolders
        self.catalog = catalog
        self.toolsFolder = toolsFolder
    }

    /// The parents of `location` up to `levels` up: for an app built at
    /// `<checkout>/build/Orion Playbook Toolkit.app`, `<checkout>`'s parent holds the tools.
    public static func roots(around location: URL, levels: Int = 4) -> [URL] {
        var roots: [URL] = []
        var current = location.standardizedFileURL
        for _ in 0..<levels {
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path { break }
            roots.append(parent)
            current = parent
        }
        return roots
    }

    public func discover() -> [DiscoveredTool] {
        let fm = FileManager.default
        var result: [DiscoveredTool] = []
        var usedFolders = Set<String>()

        for known in catalog {
            let presence: ToolPresence
            var place: DiscoveredTool.Place?
            if let saved = savedFolders[known.id] {
                place = .chosen
                let url = URL(fileURLWithPath: (saved as NSString).expandingTildeInPath)
                if !isDirectory(url) {
                    presence = .savedFolderMissing(saved)
                } else if case .ready(_, let m, _) = Self.presence(at: url), m.id != known.id {
                    presence = .unusable(folder: url, problem: .invalid([
                        "This folder holds the tool \"\(m.name)\" (\(m.id)), not \(known.name). Choose another folder."]))
                } else {
                    presence = Self.presence(at: url)
                }
            } else {
                var looked: [String] = []
                var found: URL?
                for (root, from) in searchRoots.map({ ($0, DiscoveredTool.Place.nextToApp) }) + (toolsFolder.map { [($0, .toolsFolder)] } ?? []) {
                    let candidate = root.appendingPathComponent(known.folder)
                    looked.append(candidate.path)
                    if isDirectory(candidate) { (found, place) = (candidate, from); break }
                }
                presence = found.map(Self.presence(at:)) ?? .notFound(looked: looked)
            }
            if let f = presence.folder { usedFolders.insert(f.standardizedFileURL.path) }
            result.append(DiscoveredTool(id: known.id, known: known, presence: presence, place: place))
        }

        // Tools that follow the contract but are not in the catalog: in the folders that hold the
        // known tools found (or, when none was found, the two nearest roots).
        var scanRoots: [URL] = []
        for tool in result {
            if let folder = tool.presence.folder?.deletingLastPathComponent().standardizedFileURL,
               !scanRoots.contains(where: { $0.path == folder.path }) {
                scanRoots.append(folder)
            }
        }
        if scanRoots.isEmpty { scanRoots = Array(searchRoots.prefix(2)) }
        let knownIDs = Set(catalog.map(\.id))
        var extraIDs = Set<String>()
        for root in scanRoots {
            guard let children = try? fm.contentsOfDirectory(
                at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
            else { continue }
            for child in children.sorted(by: { $0.path < $1.path }) where isDirectory(child) {
                let path = child.standardizedFileURL.path
                guard !usedFolders.contains(path),
                      fm.fileExists(atPath: child.appendingPathComponent(ToolManifest.fileName).path)
                else { continue }
                let presence = Self.presence(at: child)
                // A broken manifest is listed too, under its folder's name, so its problems show.
                let id: String
                if case .ready(_, let m, _) = presence { id = m.id } else { id = child.lastPathComponent }
                guard !knownIDs.contains(id), !extraIDs.contains(id) else { continue }
                extraIDs.insert(id)
                usedFolders.insert(path)
                result.append(DiscoveredTool(id: id, known: nil, presence: presence))
            }
        }
        return result
    }

    public static func presence(at folder: URL) -> ToolPresence {
        guard let read = ManifestReader.read(folder: folder) else { return .noManifest(folder: folder) }
        switch read {
        case .failure(let problem):
            return .unusable(folder: folder, problem: problem)
        case .success(let manifest):
            var installed = true
            if let install = manifest.install, let marker = ManifestReader.inside(folder, install.installedWhen) {
                installed = FileManager.default.fileExists(atPath: marker.path)
            }
            return .ready(folder: folder, manifest: manifest, installed: installed)
        }
    }

    private func isDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }
}
