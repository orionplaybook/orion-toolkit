import Foundation

/// How often the app looks for new versions on GitHub (spec 0047).
public enum LookEvery: String, CaseIterable, Identifiable, Sendable {
    case day, week, month, never
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .day: return "Every day"
        case .week: return "Every week"
        case .month: return "Every month"
        case .never: return "Never"
        }
    }
    static let oneDay: Double = 86400
    var seconds: Double? {
        switch self {
        case .day: return Self.oneDay
        case .week: return 7 * Self.oneDay
        case .month: return 30 * Self.oneDay
        case .never: return nil
        }
    }

    /// Whether to look now. `failed` is the last look when it did not work: it does not count, and is tried again when
    /// the app starts or a day later.
    public func isDue(last: Date?, failed: Date?, starting: Bool, now: Date = Date()) -> Bool {
        guard let seconds else { return false }
        func since(_ d: Date) -> Double { let s = now.timeIntervalSince(d); return s < 0 ? .infinity : s }  // the clock was set back
        if let last, since(last) < seconds { return false }
        if !starting, let failed, since(failed) < Self.oneDay { return false }
        return true
    }
}

/// Something with a place of its own to come from: the app or a tool.
public struct VersionedFolder: Sendable, Equatable {
    public let id: String
    public let name: String
    public let folder: URL
    /// A file of its own that git must know.
    public let file: String
    public init(id: String, name: String, folder: URL, file: String) { (self.id, self.name, self.folder, self.file) = (id, name, folder, file) }

    public static let appID = "the app"

    /// The app's own checkout, when it runs from its `build` folder.
    /// Not a test copy's: getting that one would close and replace the real app.
    public static func app(bundle: URL, name: String, isReal: Bool = AppIdentity.isReal()) -> VersionedFolder? {
        guard isReal else { return nil }
        let build = bundle.standardizedFileURL.deletingLastPathComponent()
        let folder = build.deletingLastPathComponent()
        guard build.lastPathComponent == "build",
              FileManager.default.fileExists(atPath: folder.appendingPathComponent("scripts/build-app.sh").path) else { return nil }
        return VersionedFolder(id: appID, name: name, folder: folder, file: "scripts/build-app.sh")
    }
}

/// One thing GitHub has a newer version of: a clone, with all the tools in it, or the downloaded app.
public struct NewVersion: Sendable, Equatable, Identifiable {
    public let id: String
    public let names: [String]
    /// The tools in it, by id.
    public let tools: [String]
    public let hasApp: Bool
    /// Nil for the downloaded app.
    public let clone: GitClone?
    /// Why the app cannot get it, in one sentence.
    public let byHand: String?
    /// The page that shows what changed.
    public let page: URL?
    /// How a click gets it; nil when it is to be done by hand.
    public let way: Way?

    public init(id: String, names: [String], tools: [String], hasApp: Bool, clone: GitClone?, byHand: String?, page: URL?) {
        (self.id, self.names, self.tools, self.hasApp, self.clone, self.page) = (id, names, tools, hasApp, clone, page)
        way = byHand == nil ? Way.find(clone: clone, hasApp: hasApp, tools: tools) : nil
        self.byHand = byHand ?? (way == nil ? "It has no update script." : nil)
    }

    /// Spec 0048.
    public enum Way: Sendable, Equatable {
        /// The downloaded app: its release page.
        case page
        /// A script of the clone, by its path in it, in Terminal: it may replace the app that starts it.
        case terminal(String)
        /// `git pull --ff-only`, then each tool's own update.
        case pull

        static func find(clone: GitClone?, hasApp: Bool, tools: [String]) -> Way? {
            guard let clone else { return .page }
            func has(_ script: String) -> Bool {
                ManifestReader.inside(clone.root, script).map { FileManager.default.isExecutableFile(atPath: $0.path) } ?? false
            }
            if has("upgrade.sh") { return .terminal("upgrade.sh") }
            guard hasApp else { return .pull }
            return tools.isEmpty && has(OldServer.script) ? .terminal(OldServer.script) : nil
        }
    }

    /// What a click does, for the question before it: the app first, a line for each.
    /// `running` and `installed` are ids of tools.
    public static func question(_ all: [NewVersion], running: Set<String>, installed: Set<String>, alsoUpdated: [String]) -> String {
        var lines: [String] = []
        for v in all.filter({ $0.way != nil }).sorted(by: { $0.hasApp && !$1.hasApp }) {
            switch v.way {
            case .page: lines.append("The app: the page of the latest release opens, to download it.")
            case .terminal:
                let from = v.clone?.webPage.map { " from \($0.host() ?? "")\($0.path)" } ?? ""
                lines.append("\(v.names.joined(separator: ", ").capitalizedFirst): Terminal opens, gets it\(from) and updates what is installed."
                             + (v.hasApp ? " The app closes and opens again." : "") + (running.isDisjoint(with: v.tools) ? "" : " Running servers restart."))
            case .pull:
                let from = v.clone?.webPage.map { "\($0.host() ?? "")\($0.path)" } ?? "its remote"
                for (id, name) in zip(v.tools, v.names) {
                    lines.append("\(name): updated from \(from)" + (running.contains(id) ? ", and restarted." : installed.contains(id) ? ", and left stopped." : "."))
                }
            case nil: break
            }
        }
        lines += alsoUpdated.map { "\($0): restarted with the version in its folder." }
        return lines.joined(separator: "\n")
    }

    /// What a click gets now. The app comes first and alone, with the tools of its own clone: a tool must not get ahead of
    /// the app that reads it. The new app offers the others (spec 0067).
    public static func offered(_ all: [NewVersion]) -> [NewVersion] {
        let can = all.filter { $0.way != nil }
        return can.first(where: \.hasApp).map { [$0] } ?? can
    }

    public var name: String { names.count == 1 ? names[0] : "the toolkit" }

    /// "New version of Voice", "3 new versions"
    public static func title(_ all: [NewVersion]) -> String {
        all.count == 1 ? "New version of \(all[0].name)" : "\(all.count) new versions"
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// Clones with the folders in each, and the folders that are not looked at.
public struct LookedAt: Sendable, Equatable {
    public var clones: [(clone: GitClone, folders: [VersionedFolder])] = []
    public var not: [(name: String, why: NotLookedAt)] = []

    public static func == (a: LookedAt, b: LookedAt) -> Bool {
        a.clones.elementsEqual(b.clones) { $0 == $1 } && a.not.elementsEqual(b.not) { $0 == $1 }
    }

    /// Folders that share a clone are one question.
    public static func find(_ folders: [VersionedFolder], git: Git?) async -> LookedAt {
        var found = LookedAt()
        for f in folders {
            guard let git else { found.not.append((f.name, .noGit)); continue }
            switch await git.clone(of: f.folder, file: f.file) {
            case .failure(let why): found.not.append((f.name, why))
            case .success(let c):
                if let i = found.clones.firstIndex(where: { $0.clone.key == c.key }) { found.clones[i].folders.append(f) }
                else { found.clones.append((c, [f])) }
            }
        }
        return found
    }

    /// Whether the app was built in the private repository, where it is one folder among the tools. A clone of the public
    /// one, or of a copy of it, has the app at its top.
    public var isPrivate: Bool {
        clones.contains { clone, folders in
            folders.contains { f in
                f.id == VersionedFolder.appID && f.folder.resolvingSymlinksInPath().path != clone.root.resolvingSymlinksInPath().path
            }
        }
    }

    /// The clones that lack the commit their remote had at the last look (`answers`, by the clone's key).
    /// Asks nobody: right after an update by hand, nothing is new.
    public func new(answers: [String: String], git: Git, running: String = "") async -> [NewVersion] {
        var all: [NewVersion] = []
        for (clone, folders) in clones {
            guard let commit = answers[clone.key] else { continue }
            var from = commit, own: OwnWork?
            if case .new(let head, let work) = await git.compare(clone, with: commit) { (from, own) = (head, work) }
            // Pulled, but the app was not built since, or that failed.
            else if let app = folders.first(where: { $0.id == VersionedFolder.appID }),
                    let version = try? String(contentsOf: app.folder.appendingPathComponent("VERSION"), encoding: .utf8),
                    AppRelease.isNewer(version.trimmingCharacters(in: .whitespacesAndNewlines), than: running) { own = await git.ownWork(clone) }
            else { continue }
            let tools = folders.filter { $0.id != VersionedFolder.appID }
            all.append(NewVersion(id: clone.key, names: folders.map(\.name), tools: tools.map(\.id), hasApp: tools.count < folders.count,
                                  clone: clone, byHand: own?.sentence, page: from == commit ? nil : clone.changes(from: from, to: commit)))
        }
        return all
    }
}

/// The latest release of the app, for one that was downloaded.
public enum AppRelease {
    public static let page = URL(string: "https://github.com/orionplaybook/orion-toolkit/releases/latest")!

    /// The release's version from where its "latest" page leads: `…/releases/tag/v1.2.0`.
    public static func version(location: String?) -> String? {
        guard let location, let range = location.range(of: "/releases/tag/v") else { return nil }
        let v = String(location[range.upperBound...])
        return numbers(v) == nil ? nil : v
    }

    static func numbers(_ v: String) -> [Int]? {
        let parts = v.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        return parts.isEmpty || parts.contains(nil) ? nil : parts.compactMap { $0 }
    }

    /// By number: 1.10 is newer than 1.9. False when either is not a version.
    public static func isNewer(_ a: String, than b: String) -> Bool {
        guard var x = numbers(a), var y = numbers(b) else { return false }
        while x.count < y.count { x.append(0) }
        while y.count < x.count { y.append(0) }
        return y.lexicographicallyPrecedes(x)
    }

    /// Asks for the page and does not follow it. It says nothing of this Mac: no cookies, a plain name.
    public static func latest() async throws -> String {
        final class Stay: NSObject, URLSessionTaskDelegate {
            func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse,
                            newRequest: URLRequest) async -> URLRequest? { nil }
        }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 15
        config.httpAdditionalHeaders = ["User-Agent": "orion-toolkit", "Accept-Language": "en"]
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: page)
        request.httpMethod = "HEAD"
        guard let (_, answer) = try? await session.data(for: request, delegate: Stay()) else {
            throw LookFailed(sentence: "github.com could not be reached.")
        }
        guard let v = version(location: (answer as? HTTPURLResponse)?.value(forHTTPHeaderField: "Location")) else {
            throw LookFailed(sentence: "github.com did not say which release is the latest.")
        }
        return v
    }

    public static func new(_ latest: String, running: String, name: String) -> NewVersion? {
        guard isNewer(latest, than: running) else { return nil }
        return NewVersion(id: VersionedFolder.appID, names: [name], tools: [], hasApp: true, clone: nil, byHand: nil, page: page)
    }
}
