import Foundation
import Security

/// Where the app keeps its own token for each tool (spec 0014). Behind a protocol so tests never
/// touch the real Keychain.
public protocol TokenStore: Sendable {
    /// Whether a token is kept for the tool, without reading it.
    func has(_ toolID: String) throws -> Bool
    func save(_ token: String, for toolID: String) throws
    func delete(_ toolID: String) throws
    /// The token, to send with a request (spec 0015); nil when none is kept.
    func read(_ toolID: String) throws -> String?
}

public struct KeychainError: Error, Equatable {
    public let status: OSStatus
    public var sentence: String { "The Keychain did not allow it." }
}

/// For every copy that is not the real app: forgotten when it ends (spec 0049).
public final class MemoryTokenStore: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [String: String] = [:]
    public func has(_ toolID: String) throws -> Bool { lock.withLock { tokens[toolID] != nil } }
    public func save(_ token: String, for toolID: String) throws { lock.withLock { tokens[toolID] = token } }
    public func delete(_ toolID: String) throws { lock.withLock { tokens[toolID] = nil } }
    public func read(_ toolID: String) throws -> String? { lock.withLock { tokens[toolID] } }
}

/// Only the real app, by its bundle id, uses the Keychain and its own name on the servers. A test copy, or the
/// program started without its app, must never read or replace what the real one keeps (spec 0049).
public enum AppIdentity {
    public static let bundleID = "com.orionplaybook.toolkit"

    public static func isReal(_ id: String? = Bundle.main.bundleIdentifier) -> Bool { id == bundleID }

    public static func tokenStore(for id: String? = Bundle.main.bundleIdentifier) -> TokenStore {
        isReal(id) ? KeychainTokenStore() : MemoryTokenStore()
    }

    static func consumer(for id: String?) -> String { isReal(id) ? "orion-toolkit" : "orion-toolkit-test" }
}

/// The login Keychain: a generic password per tool, service `com.orionplaybook.toolkit.token`,
/// account the tool's id, kept on this Mac only.
public struct KeychainTokenStore: TokenStore {
    public static let service = "com.orionplaybook.toolkit.token"
    public let service: String

    /// Not public: the app gets its store from `AppIdentity`.
    init(service: String = KeychainTokenStore.service) { self.service = service }

    private func query(_ toolID: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: toolID]
    }

    public func has(_ toolID: String) throws -> Bool {
        var q = query(toolID)
        q[kSecReturnAttributes as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        let status = SecItemCopyMatching(q as CFDictionary, nil)
        if status == errSecItemNotFound { return false }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        return true
    }

    public func save(_ token: String, for toolID: String) throws {
        let data = Data(token.utf8)
        let update = SecItemUpdate(query(toolID) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else { throw KeychainError(status: update) }
        var add = query(toolID)
        add[kSecValueData as String] = data
        add[kSecAttrLabel as String] = "Orion Playbook Toolkit: \(toolID) token"
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    public func read(_ toolID: String) throws -> String? {
        var q = query(toolID)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = out as? Data else { throw KeychainError(status: status) }
        return String(data: data, encoding: .utf8)
    }

    public func delete(_ toolID: String) throws {
        let status = SecItemDelete(query(toolID) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }
}

/// Whether the app can reach a tool with its own token.
public enum AccessState: Equatable, Sendable {
    case none
    case granted(since: Date?)
    /// Listed on the tool but no token here (a new Mac, a cleared Keychain).
    case lostHere
    /// A token here, but the tool no longer lists the app (revoked from Terminal).
    case revokedThere
}

public enum AppAccess {
    /// The app's consumer name on every tool.
    public static let consumer = AppIdentity.consumer(for: Bundle.main.bundleIdentifier)

    public static func state(listed: [ToolTokens.Consumer], hasToken: Bool) -> AccessState {
        let mine = listed.first { $0.name == consumer }
        switch (mine, hasToken) {
        case (let c?, true): return .granted(since: c.createdDate)
        case (nil, false): return .none
        case (_?, false): return .lostHere
        case (nil, true): return .revokedThere
        }
    }

    /// How a give, set-up-again or remove ended: nil when it worked, else one sentence.
    public typealias Outcome = String?

    /// Runs `tokens add orion-toolkit --json` and keeps the token. The command's output may hold
    /// the token, so it is never put into a sentence: only the tool's own error message is.
    public static func give(tool: String, toolID: String, runner: CtlRunner, store: TokenStore) async -> Outcome {
        let failed = "The app could not get access to \(tool)."
        let output: CtlOutput
        do { output = try await runner.run(["tokens", "add", consumer, "--json"]) }
        catch let e as CtlError { return "\(failed) \(e.sentence)" }
        catch { return failed }
        let object = (try? JSONSerialization.jsonObject(with: output.stdout)) as? [String: Any]
        if let error = object?["error"] as? [String: Any] {
            if error["code"] as? String == "exists" {
                return "\(failed) It already has a token named \(consumer): set it up again instead."
            }
            return [failed, error["message"] as? String].compactMap { $0 }.joined(separator: " ")
        }
        guard output.exitCode == 0, let token = object?["token"] as? String, !token.isEmpty else {
            return "\(failed) It did not answer in the expected form."
        }
        do {
            try store.save(token, for: toolID)
        } catch {
            // Nobody would hold this token: take it back.
            _ = try? await runner.run(["tokens", "revoke", consumer])
            return "\(failed) \((error as? KeychainError)?.sentence ?? error.localizedDescription)"
        }
        return nil
    }

    /// Revokes the app's token on the tool (when listed) and forgets it here.
    public static func remove(tool: String, toolID: String, listed: Bool, runner: CtlRunner, store: TokenStore) async -> Outcome {
        if listed, let why = await revoke(tool: tool, runner: runner) { return why }
        do { try store.delete(toolID) }
        catch { return "The app's token for \(tool) could not be forgotten. \((error as? KeychainError)?.sentence ?? "")" }
        return nil
    }

    /// Replaces the app's access: revoke (when listed), then give.
    public static func setUpAgain(tool: String, toolID: String, listed: Bool, runner: CtlRunner, store: TokenStore) async -> Outcome {
        if listed, let why = await revoke(tool: tool, runner: runner) { return why }
        return await give(tool: tool, toolID: toolID, runner: runner, store: store)
    }

    static func revoke(tool: String, runner: CtlRunner) async -> Outcome {
        do {
            let out = try await runner.run(["tokens", "revoke", consumer])
            if out.exitCode == 0 { return nil }
            let line = out.stderrText.split(separator: "\n").first.map(String.init) ?? ""
            return "The app's access to \(tool) could not be removed." + (line.isEmpty ? "" : " \(line)")
        } catch {
            return "The app's access to \(tool) could not be removed. \((error as? CtlError)?.sentence ?? "")"
        }
    }
}
