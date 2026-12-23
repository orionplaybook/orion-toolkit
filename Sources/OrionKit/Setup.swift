import Foundation

/// What the setup checks need to know about this Mac (spec 0013), read once by `MachineFacts.read`
/// and given to `Prerequisites.check`, so the check itself is a pure function tests can feed.
public struct MachineFacts: Sendable {
    public var macOS: OperatingSystemVersion
    /// `arm64` or `x86_64`.
    public var arch: String
    /// Programs found on the tools' `PATH`, by name, with the folder each was found in.
    public var commands: [String: String]
    /// Whether Apple's Command Line Tools (or Xcode) are installed and complete. Without them, `/usr/bin/git` and `/usr/bin/python3` only open Apple's installer.
    public var commandLineTools: Bool
    /// Free space on the tool's disk, when known.
    public var freeBytes: Int64?

    public init(macOS: OperatingSystemVersion, arch: String, commands: [String: String],
                commandLineTools: Bool, freeBytes: Int64?) {
        self.macOS = macOS
        self.arch = arch
        self.commands = commands
        self.commandLineTools = commandLineTools
        self.freeBytes = freeBytes
    }

    /// Programs in `/usr/bin` that are only stand-ins until the Command Line Tools are installed.
    public static let developerStandIns: Set<String> = ["git", "python3", "make", "clang", "cc", "swift"]

    /// Whether `name` can be run without macOS offering to install something first.
    public func has(_ name: String) -> Bool {
        guard let dir = commands[name] else { return false }
        if dir == "/usr/bin", Self.developerStandIns.contains(name) { return commandLineTools }
        return true
    }

    /// Reads the facts: the named programs on the tools' PATH, and free space where `folder` is.
    public static func read(commands names: [String], folder: URL?) -> MachineFacts {
        let fm = FileManager.default
        var found: [String: String] = [:]
        let dirs = CtlRunner.toolPath().split(separator: ":").map(String.init)
        for name in Set(names + ["brew", "git"]) {
            for dir in dirs where fm.isExecutableFile(atPath: dir + "/" + name) {
                found[name] = dir
                break
            }
        }
        var free: Int64?
        if let folder {
            var probe = folder
            while !fm.fileExists(atPath: probe.path), probe.path != "/" { probe.deleteLastPathComponent() }
            free = (try? probe.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
                .volumeAvailableCapacityForImportantUsage
        }
        return MachineFacts(macOS: ProcessInfo.processInfo.operatingSystemVersion,
                            arch: machineArch(), commands: found,
                            commandLineTools: commandLineToolsInstalled(), freeBytes: free)
    }

    static func machineArch() -> String {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    static func commandLineToolsInstalled() -> Bool {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
        p.arguments = ["-p"]
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return false }
        let path = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        return p.terminationStatus == 0 && CommandLineTools.complete(at: path.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

/// Apple's Command Line Tools (spec 0021): the tools' own installers need their git, python3 and compiler.
public enum CommandLineTools {
    /// The folder can exist before Apple's installer is done, so the programs themselves are looked for.
    static func complete(at folder: String) -> Bool {
        !folder.isEmpty && ["git", "python3"].allSatisfy { FileManager.default.isExecutableFile(atPath: "\(folder)/usr/bin/\($0)") }
    }

    /// Opens Apple's own installer, which asks the user; false when it did not open.
    public static func openInstaller() -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
        p.arguments = ["--install"]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }
}

/// One thing a tool needs, met or not, with how to fix it.
public struct Prerequisite: Sendable, Equatable, Identifiable {
    /// Apple's Command Line Tools: the app offers a button for these instead of a command.
    public static let commandLineTools = "command-line-tools"
    public let id: String
    public let title: String
    public let met: Bool
    /// One sentence when not met.
    public let fix: String?
    /// A command to copy, when one fixes it.
    public let command: String?
    /// A page to read, when one helps.
    public let link: URL?
}

public enum Prerequisites {
    public static let minimumFreeBytes: Int64 = 10_000_000_000

    /// What installing a tool needs (`requires` in its manifest, Apple's Command Line Tools and free
    /// space), checked against `facts`.
    public static func check(_ requires: ToolManifest.Requires?, facts: MachineFacts,
                             minimumFree: Int64 = minimumFreeBytes) -> [Prerequisite] {
        var list: [Prerequisite] = []
        if let wanted = requires?.macos, let need = version(wanted) {
            let have = facts.macOS
            let ok = (have.majorVersion, have.minorVersion) >= (need.majorVersion, need.minorVersion)
            list.append(Prerequisite(
                id: "macos", title: "macOS \(wanted) or later", met: ok,
                fix: ok ? nil : "This Mac has macOS \(have.majorVersion).\(have.minorVersion). Update it in System Settings, General, Software Update.",
                command: nil, link: nil))
        }
        if let arch = requires?.arch, arch != "any" {
            let ok = facts.arch == arch
            list.append(Prerequisite(
                id: "arch", title: arch == "arm64" ? "A Mac with Apple silicon" : "Architecture \(arch)", met: ok,
                fix: ok ? nil : "It runs only on \(arch == "arm64" ? "a Mac with Apple silicon (M1 or later)" : arch).",
                command: nil, link: nil))
        }
        list.append(Prerequisite(
            id: Prerequisite.commandLineTools, title: "Apple's Command Line Tools", met: facts.commandLineTools,
            fix: facts.commandLineTools ? nil : "A free download from Apple, needed to install the tools.",
            command: nil, link: nil))
        for name in requires?.commands ?? [] {
            let ok = facts.has(name)
            list.append(Prerequisite(id: "command." + name, title: "`\(name)`", met: ok,
                                     fix: ok ? nil : commandFix(name, facts: facts).sentence,
                                     command: ok ? nil : commandFix(name, facts: facts).command,
                                     link: ok ? nil : commandFix(name, facts: facts).link))
        }
        if let free = facts.freeBytes {
            let ok = free >= minimumFree
            let gb = { (b: Int64) in String(format: "%.0f GB", Double(b) / 1e9) }
            list.append(Prerequisite(id: "disk", title: "\(gb(minimumFree)) free", met: ok,
                                     fix: ok ? nil : "Only \(gb(free)) free on this disk. Free some space first.",
                                     command: nil, link: nil))
        }
        return list
    }

    /// The first one not met, for a greyed-out button's tooltip.
    public static func firstProblem(_ list: [Prerequisite]) -> String? {
        list.first { !$0.met }.map { "Missing first: \($0.title.replacingOccurrences(of: "`", with: ""))" }
    }

    static func commandFix(_ name: String, facts: MachineFacts) -> (sentence: String, command: String?, link: URL?) {
        if MachineFacts.developerStandIns.contains(name) {
            return ("\(name) comes with Apple's Command Line Tools. Install them with:", "xcode-select --install",
                    URL(string: "https://developer.apple.com/xcode/resources/"))
        }
        let pages: [String: String] = [
            "ffmpeg": "https://ffmpeg.org", "uv": "https://docs.astral.sh/uv/",
            "curl": "https://curl.se", "lms": "https://lmstudio.ai",
        ]
        let page = pages[name].flatMap(URL.init(string:))
        if facts.has("brew") {
            return ("\(name) is not on this Mac. Install it with Homebrew:", "brew install \(name)", page)
        }
        return ("\(name) is not on this Mac. Install Homebrew first (brew.sh), then run:", "brew install \(name)",
                URL(string: "https://brew.sh"))
    }

    static func version(_ text: String) -> OperatingSystemVersion? {
        let parts = text.split(separator: ".").compactMap { Int($0) }
        guard let major = parts.first else { return nil }
        return OperatingSystemVersion(majorVersion: major, minorVersion: parts.count > 1 ? parts[1] : 0, patchVersion: 0)
    }
}

/// Getting a tool: `git clone` of its public repository into the tools folder (spec 0013).
public enum GetTool {
    /// The tools folder offered the first time: `~/Developer/Orion Playbook`.
    public static var defaultToolsFolder: URL {
        URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Developer/Orion Playbook")
    }

    /// Where `known` goes in `toolsFolder`.
    public static func target(_ known: KnownTool, in toolsFolder: URL) -> URL {
        toolsFolder.appendingPathComponent(known.folder)
    }

    /// Why Get cannot run now, or nil when it can.
    public static func problem(_ known: KnownTool, toolsFolder: URL, facts: MachineFacts) -> String? {
        if !facts.has("git") { return "git is missing: install Apple's Command Line Tools first (xcode-select --install)." }
        let fm = FileManager.default
        let target = target(known, in: toolsFolder)
        if fm.fileExists(atPath: target.path) { return "\(target.path) already exists." }
        var probe = toolsFolder
        while !fm.fileExists(atPath: probe.path), probe.path != "/" { probe.deleteLastPathComponent() }
        if !fm.isWritableFile(atPath: probe.path) { return "\(probe.path) cannot be written to." }
        return nil
    }

    /// The command that clones it, for a `LongCommand`.
    public static func command(_ known: KnownTool, toolsFolder: URL, facts: MachineFacts) -> LongCommand? {
        guard let dir = facts.commands["git"] else { return nil }
        let target = target(known, in: toolsFolder)
        return LongCommand(executable: URL(fileURLWithPath: dir + "/git"),
                           arguments: ["clone", "--progress", known.repository.absoluteString + ".git", target.path],
                           folder: toolsFolder)
    }
}

/// Installing a found tool: its own install script (spec 0013).
public enum InstallTool {
    /// Why Install cannot run now, or nil when it can.
    public static func problem(folder: URL, manifest: ToolManifest, prerequisites: [Prerequisite]) -> String? {
        guard let install = manifest.install else { return "It names no install script." }
        guard let script = ManifestReader.inside(folder, install.script) else {
            return "\(install.script) leads outside the tool's folder."
        }
        if !FileManager.default.isExecutableFile(atPath: script.path) {
            return "\(install.script) is missing or cannot be run."
        }
        return Prerequisites.firstProblem(prerequisites)
    }

    public static func command(folder: URL, manifest: ToolManifest) -> LongCommand? {
        guard let install = manifest.install, let script = ManifestReader.inside(folder, install.script) else { return nil }
        return LongCommand(executable: script, arguments: [], folder: folder)
    }

    /// Installed is decided by `installed_when` alone, as everywhere in the app.
    public static func isInstalled(folder: URL, manifest: ToolManifest) -> Bool {
        guard let path = manifest.install?.installedWhen,
              let url = ManifestReader.inside(folder, path) else { return manifest.install == nil }
        return FileManager.default.fileExists(atPath: url.path)
    }
}
