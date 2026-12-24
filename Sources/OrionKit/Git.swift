import CryptoKit
import Foundation

/// Asks git about a clone, never the user (spec 0047): no password, no window, nothing written in the clone.
public struct Git: Sendable {
    public let program: URL
    public var timeout: Double = 15

    public init(program: URL) { self.program = program }

    /// Nil when git is missing, or is only Apple's stand-in that offers to install it.
    public init?(facts: MachineFacts) {
        guard facts.has("git"), let dir = facts.commands["git"] else { return nil }
        self.init(program: URL(fileURLWithPath: dir + "/git"))
    }

    /// git's stored sign-in is used by git itself; every way it has of asking for one is off.
    public static func environment(sshCommand: String? = nil) -> [String: String] {
        var env = CtlRunner(folder: URL(fileURLWithPath: "/"), ctl: "").environment()
        for key in env.keys where key.hasPrefix("GIT_") { env[key] = nil }  // of a git that started this program
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["GIT_ASKPASS"] = "/usr/bin/false"
        env["SSH_ASKPASS"] = "/usr/bin/false"
        env["SSH_ASKPASS_REQUIRE"] = "never"
        env["GCM_INTERACTIVE"] = "never"
        env["GIT_SSH_COMMAND"] = (sshCommand ?? "ssh") + " -oBatchMode=yes"
        env["GIT_OPTIONAL_LOCKS"] = "0"
        env["GIT_NO_LAZY_FETCH"] = "1"
        env["LC_ALL"] = "C"
        return env
    }

    func run(_ args: [String], in folder: URL, sshCommand: String? = nil) async throws -> CtlOutput {
        // A folder's own settings may name a program for git to run at every command: not this one.
        try await CtlRunner.run(program, ["-c", "core.fsmonitor=false"] + args, in: folder, environment: Self.environment(sshCommand: sshCommand), timeout: timeout)
    }

    /// The trimmed output, or nil when git says no.
    private func text(_ args: [String], in folder: URL) async -> String? {
        guard let out = try? await run(args, in: folder), out.exitCode == 0 else { return nil }
        let text = out.stdoutText.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// The clone `folder` belongs to: `file` in it must be one of the clone's own, so that a tool kept inside an
    /// unrelated repository does not count. Fails with the reason it is not looked at.
    public func clone(of folder: URL, file: String) async -> Result<GitClone, NotLookedAt> {
        guard let root = await text(["rev-parse", "--show-toplevel"], in: folder),
              await text(["ls-files", "--error-unmatch", "--", file], in: folder) != nil else { return .failure(.notAClone) }
        guard let branch = await text(["symbolic-ref", "-q", "--short", "HEAD"], in: folder),
              let remote = await text(["config", "branch.\(branch).remote"], in: folder), remote != ".",
              let ref = await text(["config", "branch.\(branch).merge"], in: folder) else { return .failure(.followsNothing) }
        let url = await text(["remote", "get-url", "--", remote], in: folder)
        let ssh = await text(["config", "core.sshCommand"], in: folder)
        return .success(GitClone(root: URL(fileURLWithPath: root), remote: remote, ref: ref, url: url, sshCommand: ssh))
    }

    /// The commit the followed branch has on the remote now. Throws a `LookFailed`.
    /// Asked from outside the clone, by its address: nothing in the clone's own settings, which may name programs to
    /// run, is used without a click.
    public func remoteCommit(_ clone: GitClone) async throws -> String {
        let out: CtlOutput
        let outside = URL(fileURLWithPath: "/")
        let ssh = await text(["config", "core.sshCommand"], in: outside)
        do { out = try await run(["ls-remote", "--", clone.address, clone.ref], in: outside, sshCommand: ssh) }
        catch let e as CtlError {
            if case .timedOut = e { throw LookFailed(sentence: "\(clone.host) did not answer.") }
            throw LookFailed(sentence: e.sentence)
        }
        guard out.exitCode == 0 else { throw LookFailed(git: out.stderrText, host: clone.host) }
        for line in out.stdoutText.split(separator: "\n") {
            let parts = line.split(separator: "\t")
            if parts.count == 2, parts[1] == clone.ref, Self.isCommit(String(parts[0])) { return String(parts[0]) }
        }
        throw LookFailed(sentence: "The branch \(clone.branch) is no longer on \(clone.host).")
    }

    /// Gets what the remote has, only when nothing has to be merged. Its output is shown as it comes.
    public func pull(_ clone: GitClone) -> LongCommand {
        var env = Self.environment(sshCommand: clone.sshCommand)
        env["GIT_NO_LAZY_FETCH"] = nil
        return LongCommand(executable: program, arguments: ["pull", "--ff-only", "--no-autostash"], folder: clone.root, environment: env)
    }

    /// Asked again just before the pull, for the folder may have changed since the look. Nil when it can be pulled.
    public func refusal(_ clone: GitClone, now: Result<GitClone, NotLookedAt>) async -> String? {
        guard case .success(let c) = now, c.key == clone.key else { return "Not updated. Its folder follows another branch than before." }
        return await ownWork(c).map { "Not updated. " + $0.sentence }
    }

    static func isCommit(_ s: String) -> Bool { s.count >= 40 && s.allSatisfy(\.isHexDigit) }

    /// Whether the clone lacks `commit`, and what of its own keeps it from being brought up to date.
    public func compare(_ clone: GitClone, with commit: String) async -> CloneState {
        guard Self.isCommit(commit), let head = await text(["rev-parse", "HEAD"], in: clone.root) else { return .current }
        if (try? await run(["merge-base", "--is-ancestor", commit, "HEAD"], in: clone.root))?.exitCode == 0 { return .current }
        return .new(from: head, own: await ownWork(clone))
    }

    /// Nil only when git has said that there is none.
    func ownWork(_ clone: GitClone) async -> OwnWork? {
        guard let status = try? await run(["status", "--porcelain", "--untracked-files=no"], in: clone.root), status.exitCode == 0 else { return .unknown }
        guard status.stdoutText.isEmpty else { return .changes }
        guard let n = await text(["rev-list", "--count", "@{upstream}..HEAD"], in: clone.root) else { return .unknown }
        return n == "0" ? nil : .commits
    }
}

/// A folder under git and the branch it follows on its remote.
public struct GitClone: Sendable, Equatable {
    public let root: URL
    public let remote: String
    public let ref: String
    public let url: String?
    public var sshCommand: String?

    public init(root: URL, remote: String, ref: String, url: String?, sshCommand: String? = nil) {
        (self.root, self.remote, self.ref, self.url, self.sshCommand) = (root, remote, ref, url, sshCommand)
    }

    /// What was found is kept under this: another branch or remote is another question.
    /// A hash, because it is saved and an address may hold a password.
    public var key: String {
        SHA256.hash(data: Data([root.path, remote, ref, url ?? ""].joined(separator: "\0").utf8)).map { String(format: "%02x", $0) }.joined()
    }
    /// The remote for a git that runs outside the clone.
    var address: String {
        let a = url ?? remote
        return a.contains(":") || a.hasPrefix("/") ? a : root.appendingPathComponent(a).standardizedFileURL.path
    }
    public var branch: String { ref.hasPrefix("refs/heads/") ? String(ref.dropFirst(11)) : ref }
    public var host: String { webPage?.host() ?? "The remote" }

    /// Its page on the web, without any name or password the address holds; nil for a folder or an unknown form.
    public var webPage: URL? {
        guard var s = url else { return nil }
        if s.hasSuffix(".git") { s.removeLast(4) }
        if !s.contains("://"), let at = s.firstIndex(of: "@"), let colon = s[at...].firstIndex(of: ":") {
            s = "https://" + s[s.index(after: at)..<colon] + "/" + s[s.index(after: colon)...]  // git@host:owner/name
        }
        guard let parts = URLComponents(string: s), ["https", "http", "ssh"].contains(parts.scheme), let host = parts.host else { return nil }
        var page = URLComponents()
        (page.scheme, page.host, page.path) = ("https", host, parts.path)
        return page.url
    }

    /// What changed between two commits, on GitHub.
    public func changes(from: String, to: String) -> URL? {
        guard let page = webPage, page.host() == "github.com" else { return nil }
        return page.appendingPathComponent("compare/\(from)...\(to)")
    }
}

public enum CloneState: Sendable, Equatable {
    case current
    case new(from: String, own: OwnWork?)
}

/// Work in a clone that is not on its remote: it is never pulled over.
public enum OwnWork: Sendable, Equatable {
    case changes, commits, unknown
    public var sentence: String {
        switch self {
        case .changes: return "Its folder has changes of its own."
        case .commits: return "Its folder has commits that are not on GitHub."
        case .unknown: return "git could not say whether its folder has changes of its own."
        }
    }
}

/// Why a folder is not looked at.
public enum NotLookedAt: Error, Sendable, Equatable {
    case notAClone, followsNothing, noGit
    public var sentence: String {
        switch self {
        case .notAClone: return "not a git clone"
        case .followsNothing: return "its branch follows none on a remote"
        case .noGit: return "git is not installed"
        }
    }
}

/// Why a look did not work, in one sentence.
public struct LookFailed: Error, Sendable, Equatable {
    public let sentence: String
    public init(sentence: String) { self.sentence = sentence }

    init(git message: String, host: String) {
        let m = message.lowercased()
        if m.contains("could not resolve host") || m.contains("could not resolve hostname") || m.contains("failed to connect")
            || m.contains("couldn't connect") || m.contains("network is") {
            sentence = "\(host) could not be reached."
        } else if m.contains("authentication") || m.contains("could not read username") || m.contains("could not read password")
                    || m.contains("permission denied") || m.contains("not found") {
            sentence = "\(host) refused: git is not signed in there, or has no access."
        } else {
            sentence = "git could not ask \(host)."  // its own text may hold an address with a password
        }
    }
}
