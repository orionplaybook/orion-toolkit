import Foundation
import Testing
@testable import OrionKit

/// Spec 0014. A fake `ctl` keeps its tokens in a text file in a temporary folder, and tokens are
/// kept in memory: no test reads or writes the real Keychain or a real tool's tokens.
@Suite struct AppAccessTests {

    final class MemoryStore: TokenStore, @unchecked Sendable {
        private let lock = NSLock()
        private var items: [String: String] = [:]
        var failSave = false
        func has(_ id: String) throws -> Bool { lock.withLock { items[id] != nil } }
        func save(_ token: String, for id: String) throws {
            if failSave { throw KeychainError(status: -25293) }
            lock.withLock { items[id] = token }
        }
        func delete(_ id: String) throws { _ = lock.withLock { items.removeValue(forKey: id) } }
        func token(_ id: String) -> String? { lock.withLock { items[id] } }
        func read(_ id: String) throws -> String? { token(id) }
    }

    /// A fake ctl: `tokens add NAME --json`, `tokens list --json`, `tokens revoke NAME`, with the
    /// names in tokens.txt. `add` refuses a name that exists, with code `exists`.
    static let fakeCtl = #"""
    #!/bin/sh
    f=tokens.txt; touch $f
    case "$1 $2" in
      "tokens add")
        if grep -qx "$3" $f; then echo '{"error": {"code": "exists", "message": "A token named '"$3"' exists."}}'; exit 1; fi
        echo "$3" >> $f; echo '{"name": "'"$3"'", "token": "secret-'"$3"'-42"}' ;;
      "tokens list")
        printf '{"tokens": ['; sep=""; while read n; do printf '%s{"name": "%s", "created": "2026-12-21T10:00:00Z"}' "$sep" "$n"; sep=", "; done < $f; echo ']}' ;;
      "tokens revoke")
        grep -qx "$3" $f || { echo "no token named '$3'" >&2; exit 1; }
        grep -vx "$3" $f > $f.new; mv $f.new $f ;;
    esac
    """#

    func tool(_ t: TempFolder, names: [String] = ["claude-desktop", "notes-app"]) throws -> CtlRunner {
        let folder = try t.folder("tool")
        try t.file("tool/fakectl", Self.fakeCtl, executable: true)
        try t.file("tool/tokens.txt", names.map { $0 + "\n" }.joined())
        return CtlRunner(folder: folder, ctl: "fakectl")
    }

    func listed(_ runner: CtlRunner) async throws -> [String] {
        try await runner.runJSON(["tokens", "list"], as: ToolTokens.self).tokens.map(\.name)
    }

    /// Spec 0049.
    @Test func onlyTheRealAppUsesTheKeychain() throws {
        #expect(AppIdentity.tokenStore(for: "com.orionplaybook.toolkit") is KeychainTokenStore)
        #expect(AppIdentity.consumer(for: "com.orionplaybook.toolkit") == "orion-toolkit")
        for other in ["com.orionplaybook.toolkit.test", "com.apple.dt.xctest.tool", "", nil] {
            #expect(AppIdentity.tokenStore(for: other) is MemoryTokenStore)
            #expect(AppIdentity.consumer(for: other) == "orion-toolkit-test")
        }
        let store = AppIdentity.tokenStore(for: nil)
        try store.save("a", for: "voice")
        #expect(try store.has("voice") && store.read("voice") == "a" && store.read("image") == nil)
        try store.delete("voice")
        #expect(try !store.has("voice"))
    }

    @Test func stateFromTheListAndTheKeychain() {
        let mine = ToolTokens.Consumer(name: AppAccess.consumer, created: "2026-12-21T10:00:00Z")
        let other = ToolTokens.Consumer(name: "notes-app")
        #expect(AppAccess.state(listed: [other], hasToken: false) == .none)
        #expect(AppAccess.state(listed: [other, mine], hasToken: true) == .granted(since: mine.createdDate))
        #expect(AppAccess.state(listed: [mine], hasToken: false) == .lostHere)
        #expect(AppAccess.state(listed: [other], hasToken: true) == .revokedThere)
        #expect(mine.createdDate != nil)
    }

    @Test func giveAddsTheTokenAndKeepsIt() async throws {
        let t = try TempFolder()
        let runner = try tool(t)
        let store = MemoryStore()
        let outcome = await AppAccess.give(tool: "Fake", toolID: "fake", runner: runner, store: store)
        #expect(outcome == nil)
        #expect(store.token("fake") == "secret-\(AppAccess.consumer)-42")
        #expect(try await listed(runner) == ["claude-desktop", "notes-app", AppAccess.consumer])
    }

    @Test func anExistingNameIsReportedWithoutTheOutput() async throws {
        let t = try TempFolder()
        let runner = try tool(t, names: [AppAccess.consumer])
        let outcome = await AppAccess.give(tool: "Fake", toolID: "fake", runner: runner, store: MemoryStore())
        #expect(outcome == "The app could not get access to Fake. It already has a token named \(AppAccess.consumer): set it up again instead.")
    }

    @Test func aKeychainRefusalTakesTheTokenBack() async throws {
        let t = try TempFolder()
        let runner = try tool(t)
        let store = MemoryStore()
        store.failSave = true
        let outcome = await AppAccess.give(tool: "Fake", toolID: "fake", runner: runner, store: store)
        #expect(outcome == "The app could not get access to Fake. The Keychain did not allow it.")
        #expect(try await listed(runner) == ["claude-desktop", "notes-app"])
    }

    @Test func badOutputNeverReachesTheSentence() async throws {
        let t = try TempFolder()
        let folder = try t.folder("tool")
        try t.file("tool/fakectl", "#!/bin/sh\necho 'token=secret-leak-99'\n", executable: true)
        let outcome = await AppAccess.give(tool: "Fake", toolID: "fake",
                                           runner: CtlRunner(folder: folder, ctl: "fakectl"), store: MemoryStore())
        #expect(outcome == "The app could not get access to Fake. It did not answer in the expected form.")
        #expect(outcome?.contains("secret") == false)
    }

    @Test func setUpAgainReplacesOnlyTheAppsToken() async throws {
        let t = try TempFolder()
        let runner = try tool(t, names: ["claude-desktop", AppAccess.consumer])
        let store = MemoryStore()
        let outcome = await AppAccess.setUpAgain(tool: "Fake", toolID: "fake", listed: true, runner: runner, store: store)
        #expect(outcome == nil)
        #expect(store.token("fake") != nil)
        #expect(try await listed(runner) == ["claude-desktop", AppAccess.consumer])
    }

    @Test func removeRevokesAndForgets() async throws {
        let t = try TempFolder()
        let runner = try tool(t)
        let store = MemoryStore()
        _ = await AppAccess.give(tool: "Fake", toolID: "fake", runner: runner, store: store)
        let outcome = await AppAccess.remove(tool: "Fake", toolID: "fake", listed: true, runner: runner, store: store)
        #expect(outcome == nil)
        #expect(store.token("fake") == nil)
        #expect(try await listed(runner) == ["claude-desktop", "notes-app"])
    }

    @Test func removeWhenRevokedThereOnlyForgets() async throws {
        let t = try TempFolder()
        let runner = try tool(t)
        let store = MemoryStore()
        try store.save("old", for: "fake")
        let outcome = await AppAccess.remove(tool: "Fake", toolID: "fake", listed: false, runner: runner, store: store)
        #expect(outcome == nil && store.token("fake") == nil)
        #expect(try await listed(runner) == ["claude-desktop", "notes-app"])
    }

    @Test func aFailedRevokeSaysSoAndKeepsTheToken() async throws {
        let t = try TempFolder()
        let runner = try tool(t)
        let store = MemoryStore()
        try store.save("old", for: "fake")
        // Listed is claimed but the tool has no such name: revoke fails.
        let outcome = await AppAccess.remove(tool: "Fake", toolID: "fake", listed: true, runner: runner, store: store)
        #expect(outcome == "The app's access to Fake could not be removed. no token named '\(AppAccess.consumer)'")
        #expect(store.token("fake") == "old")
    }
}
