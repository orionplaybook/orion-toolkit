import Foundation

/// What LM Studio is doing (spec 0023), read through its own `lms` command. The app never asks for
/// LM Studio's API key, reads it or keeps it, and never loads, unloads or deletes a model.
public struct LMStudio: Sendable, Equatable {
    public enum State: Sendable, Equatable {
        case notInstalled
        /// The app is there but was never opened, so `lms` is not.
        case neverOpened
        /// Installed; its server answers nobody.
        case off
        case running(port: Int?)
        /// `lms` did not answer as expected: one sentence.
        case unclear(String)
    }

    public struct Model: Sendable, Equatable, Identifiable {
        public let id: String
        public let name: String
        public let type: String?
        public let bytes: UInt64?
        public var context: Int? = nil
        public var busy: Bool? = nil
        public var lastUsed: Date? = nil
        /// Its name in LM Studio, which two copies in memory share.
        var key: String? = nil
        /// The computer it is on when that is another one (LM Link, spec 0031).
        var device: String? = nil
        /// For a model of another computer: it is in that computer's memory.
        public var isLoaded = false
    }

    /// Another computer whose models LM Studio can use through LM Link.
    public struct Computer: Sendable, Equatable, Identifiable {
        public let id: String
        public let name: String
        public let models: [Model]
        public var loaded: Int { models.count(where: \.isLoaded) }
    }

    public var state: State
    /// Of this Mac only.
    public var inMemory: [Model] = []
    public var onDisk: [Model] = []
    public var linked: [Computer] = []

    public init(state: State, inMemory: [Model] = [], onDisk: [Model] = [], linked: [Computer] = []) {
        self.state = state; self.inMemory = inMemory; self.onDisk = onDisk; self.linked = linked
    }

    public static let bundleID = "ai.elementlabs.lmstudio"
    public static let website = URL(string: "https://lmstudio.ai")!
    public static let update = "Update LM Studio to see its models here."
    /// Where `lms` is, inside the home folder. No address is given: it then listens on this Mac only.
    public static let folder = ".lmstudio"
    public static let ctl = "bin/lms"
    public static let startServer = ["server", "start"]

    public var memory: UInt64 { inMemory.reduce(0) { $0 + ($1.bytes ?? 0) } }

    /// The line on its card.
    public var headline: String {
        switch state {
        case .notInstalled: return "Not installed"
        case .neverOpened: return "Open it once to finish setting it up"
        case .off: return "Server off"
        case .unclear(let why): return why
        case .running: return "Running"
        }
    }

    /// The models in memory, in a few words; nil when that is not known.
    public var summary: String? {
        guard case .running = state else { return nil }
        let here = inMemory.isEmpty ? "No model in memory"
            : "\(inMemory.count) model\(inMemory.count == 1 ? "" : "s") in memory · " + Self.gb(memory)
        let holding = linked.filter { $0.loaded > 0 }
        guard !holding.isEmpty else { return here }
        return here + " · \(holding.reduce(0) { $0 + $1.loaded }) on \(holding.count == 1 ? "another computer" : "other computers")"
    }

    static func gb(_ b: UInt64) -> String { String(format: "%.1f GB", Double(b) / 1_073_741_824) }

    /// Reads everything. `appRunning` false: nothing is asked, because `lms` could open the app.
    public static func read(home: URL, appInstalled: Bool, appRunning: Bool, timeout: Double = 10) async -> LMStudio {
        let base = home.appendingPathComponent(folder)
        let hasCtl = FileManager.default.isExecutableFile(atPath: base.appendingPathComponent(ctl).path)
        guard hasCtl else { return LMStudio(state: appInstalled ? .neverOpened : .notInstalled) }
        if appInstalled && !appRunning { return LMStudio(state: .off) }
        let runner = CtlRunner(folder: base, ctl: ctl, timeout: timeout)
        async let server = answer(runner, ["server", "status", "--json"])
        async let ps = answer(runner, ["ps", "--json"])
        async let ls = answer(runner, ["ls", "--json"])
        async let link = answer(runner, ["link", "status", "--json"])  // the computers' names
        return make(server: await server, ps: await ps, ls: await ls, link: await link)
    }

    private static func answer(_ r: CtlRunner, _ args: [String]) async -> Any? {
        guard let out = try? await r.run(args), out.exitCode == 0 else { return nil }
        return try? JSONSerialization.jsonObject(with: out.stdout)
    }

    /// From the answers; one that is missing or not JSON is nil. Without `link` only names are missing.
    static func make(server: Any?, ps: Any?, ls: Any?, link: Any? = nil) -> LMStudio {
        guard let server = server as? [String: Any], let on = server["running"] as? Bool else {
            return LMStudio(state: .unclear(update))
        }
        guard let ls = ls as? [[String: Any]], let ps = ps as? [[String: Any]] else {
            return LMStudio(state: on ? .unclear(update) : .off)
        }
        let disk = ls.compactMap { model($0, key: "modelKey") }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        let held = ps.compactMap { model($0, key: "identifier") }
        return LMStudio(state: on ? .running(port: server["port"] as? Int) : .off,
                        inMemory: held.filter { $0.device == nil }, onDisk: disk.filter { $0.device == nil },
                        linked: computers(disk: disk, held: held, link: link as? [String: Any]))
    }

    /// The models of other computers, by computer: those in its memory with what `lms ps` says of them.
    private static func computers(disk: [Model], held: [Model], link: [String: Any]?) -> [Computer] {
        var names: [String: String] = [:]
        for peer in link?["peers"] as? [[String: Any]] ?? [] {
            if let id = peer["deviceIdentifier"] as? String, let name = peer["deviceName"] as? String { names[id] = name }
        }
        let loaded = held.filter { $0.device != nil }.map { m in var m = m; m.isLoaded = true; return m }
        let resting = disk.filter { m in m.device != nil && !loaded.contains { $0.device == m.device && $0.key == m.key } }
        return Dictionary(grouping: loaded + resting, by: { $0.device ?? "" })
            .map { id, models in
                Computer(id: id, name: names[id] ?? "Another computer",
                         models: models.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending })
            }
            .sorted { ($0.name, $0.id) < ($1.name, $1.id) }
    }

    private static func model(_ m: [String: Any], key: String) -> Model? {
        guard let id = m[key] as? String ?? m["modelKey"] as? String else { return nil }
        let status = m["status"] as? String
        return Model(id: id, name: m["displayName"] as? String ?? id, type: m["type"] as? String,
                     bytes: (m["sizeBytes"] as? NSNumber)?.uint64Value, context: m["contextLength"] as? Int,
                     busy: status.map { $0 != "idle" },
                     lastUsed: (m["lastUsedTime"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) },
                     key: m["modelKey"] as? String, device: m["deviceIdentifier"] as? String)
    }
}
