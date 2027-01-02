import Foundation
import OrionKit

/// A tool's Accounts tab (spec 0057), kept while the app runs.
struct AccountsState: Equatable {
    var list: ToolAccounts?
    var busy = false
    /// Why the last change failed, until the next one; and why the list could not be read, until it can.
    var problem: String?
    var readProblem: String?
    /// A change that waits for a yes, and what the tool says it will do.
    var asking: Asking?

    struct Asking: Equatable {
        let change: AccountsPanel.Change
        let message: String
    }
}

/// A tool's Clients tab (spec 0058). A new client's token is never kept here.
struct ClientsState: Equatable {
    var list: ToolClients?
    var busy = false
    var problem: String?
    var readProblem: String?
}

/// A tool's Activity tab (spec 0064).
struct ActivityState: Equatable {
    var list: ToolActivity?
    var filter = ToolActivity.Filter()
    var busy = false
    var readProblem: String?
}

extension AppModel {
    private func accountsRunner(_ id: String, timeout: Double = 30) -> CtlRunner? {
        guard let t = ready(id), AccountsPanel.hasAccounts(t.manifest) else { return nil }
        return CtlRunner(folder: t.folder, manifest: t.manifest, timeout: timeout)
    }

    private func clientsRunner(_ id: String) -> CtlRunner? {
        guard let t = ready(id), AccountsPanel.hasClients(t.manifest) else { return nil }
        return CtlRunner(folder: t.folder, manifest: t.manifest, timeout: 30)
    }

    static func sentence(_ e: Error) -> String { (e as? CtlError)?.sentence ?? e.localizedDescription }

    /// One command at a time for each list, in a task no view owns: a change waits for a reading to end
    /// and is never dropped, and leaving the page stops nothing. `busy` is for changes only.
    func inTurn<T: Sendable>(_ list: String, _ work: @escaping @MainActor () async -> T) async -> T {
        await Task { @MainActor in
            while listsInUse.contains(list) { try? await Task.sleep(for: .milliseconds(50)) }
            listsInUse.insert(list)
            defer { listsInUse.remove(list) }
            return await work()
        }.value
    }

    // MARK: Accounts (spec 0057)

    /// Reads the list again; it may have been changed in Terminal.
    func loadAccounts(_ id: String) async {
        guard let runner = accountsRunner(id) else { return }
        await inTurn("accounts:\(id)") { await self.readAccounts(id, runner) }
    }

    private func readAccounts(_ id: String, _ runner: CtlRunner) async {
        let answer: Result<ToolAccounts, Error> = await Self.run(runner, ["accounts", "list"])
        switch answer {
        case .success(let list): accounts[id, default: AccountsState()].list = list; accounts[id]?.readProblem = nil
        case .failure(let e): accounts[id, default: AccountsState()].readProblem = Self.sentence(e)
        }
    }

    private func startAccounts(_ id: String) {
        accounts[id, default: AccountsState()].busy = true
        accounts[id]?.problem = nil
        accounts[id]?.asking = nil
    }

    /// Asks the tool what a change will do; the page then asks the person.
    func askToChange(_ change: AccountsPanel.Change, on id: String) async {
        guard let runner = accountsRunner(id, timeout: 120) else { return }
        startAccounts(id)
        let answer: Result<DryRun, Error> = await inTurn("accounts:\(id)") { await Self.run(runner, change.dryRun) }
        accounts[id]?.busy = false
        switch answer {
        case .success(let d) where d.dryRun: accounts[id]?.asking = .init(change: change, message: d.message)
        case .success: accounts[id]?.problem = "The tool did not say what this would do. It may need an update."
        case .failure(let e): accounts[id]?.problem = Self.sentence(e)
        }
    }

    /// Makes a change and reads the list again. Returns why it failed, or nil.
    @discardableResult
    func changeAccounts(_ change: AccountsPanel.Change, on id: String) async -> String? {
        guard let runner = accountsRunner(id, timeout: 120) else { return "The tool is not ready." }
        startAccounts(id)
        let failure: String? = await inTurn("accounts:\(id)") {
            let answer: Result<Changed, Error> = await Self.run(runner, change.arguments)
            await self.readAccounts(id, runner)
            if case .failure(let e) = answer { return Self.sentence(e) }
            return nil
        }
        accounts[id]?.busy = false
        if failure == nil { await accountsChanged(id) }
        return failure
    }

    /// Another minimum notice; a shorter one asks first (spec 0065).
    func setNotice(_ login: ToolAccounts.Login, _ new: ToolAccounts.Notice, in list: ToolAccounts, on id: String) async {
        let change = list.change(login, to: new)
        if change.asks { await askToChange(change, on: id) }
        else if let problem = await changeAccounts(change, on: id) { accounts[id]?.problem = problem }
    }

    /// Asks the service what is new, in one login or in all.
    func refreshAccounts(_ id: String, login: String? = nil) async {
        guard let runner = accountsRunner(id, timeout: 130) else { return }
        startAccounts(id)
        let problem: String? = await inTurn("accounts:\(id)") {
            let answer: Result<AccountsRefresh, Error> = await Self.run(runner, AccountsPanel.refresh(login))
            await self.readAccounts(id, runner)
            switch answer {
            case .success(let r): return r.problem
            case .failure(let e): return Self.sentence(e)
            }
        }
        accounts[id]?.busy = false
        accounts[id]?.problem = problem
        await accountsChanged(id)
    }

    /// The status, the clients' lists and the forms name the accounts too.
    private func accountsChanged(_ id: String) async {
        refreshSoon()
        if clients[id] != nil { await loadClients(id) }
        await readFormsAgain(id)
    }

    /// What a tool offers depends on its accounts and on what the app may do.
    private func readFormsAgain(_ id: String) async {
        if entry(id)?.loadedStatus?.running == true, mcpTools[id]?.tools != nil { await loadMCPTools(id) }
    }

    /// Every list that was shown, when the app is in front again: a key is typed in Terminal.
    func readAccountsAgain() {
        for id in accounts.keys { Task { await loadAccounts(id) } }
        for id in clients.keys { Task { await loadClients(id) } }
        for id in sites.keys { Task { await loadSites(id) } }
        for id in toolSettings.keys { Task { await loadSettings(id) } }
        for id in activity.keys { Task { await loadActivity(id) } }
    }

    // MARK: Activity (spec 0064)

    /// Reads the list, with another filter if one is given. An answer to a filter that has changed since is dropped.
    func loadActivity(_ id: String, _ filter: ToolActivity.Filter? = nil) async {
        guard let t = ready(id), AccountsPanel.hasActivity(t.manifest) else { return }
        let runner = CtlRunner(folder: t.folder, manifest: t.manifest, timeout: 30)
        if let filter { activity[id, default: ActivityState()].filter = filter }
        activity[id, default: ActivityState()].busy = true
        await inTurn("activity:\(id)") {
            let asked = self.activity[id]?.filter ?? .init()
            let answer: Result<ToolActivity, Error> = await Self.run(runner, asked.arguments)
            guard self.activity[id]?.filter == asked else { return }
            switch answer {
            case .success(let list): self.activity[id]?.list = list; self.activity[id]?.readProblem = nil
            case .failure(let e): self.activity[id]?.readProblem = Self.sentence(e)
            }
            self.activity[id]?.busy = false
        }
    }

    // MARK: Clients (spec 0058)

    func loadClients(_ id: String) async {
        guard let runner = clientsRunner(id) else { return }
        let limits = ready(id).map { AccountsPanel.limitsClients($0.manifest) } == true
        await inTurn("clients:\(id)") {
            let answer: Result<ToolClients, Error> = limits ? await Self.run(runner, ToolClients.list)
                : await Self.run(runner, ["tokens", "list"]).map { (t: ToolTokens) in ToolClients(t) }
            switch answer {
            case .success(let list): self.clients[id, default: ClientsState()].list = list; self.clients[id]?.readProblem = nil
            case .failure(let e): self.clients[id, default: ClientsState()].readProblem = Self.sentence(e)
            }
        }
    }

    private func startClients(_ id: String) {
        clients[id, default: ClientsState()].busy = true
        clients[id]?.problem = nil
    }

    /// The owner's switch over all clients (spec 0066).
    func setPublishing(_ allowed: Bool, on id: String) async {
        await changeClients(ToolClients.publishing(allowed), on: id, changesTheApp: true)
    }

    func setClient(_ name: String, level: String, on id: String) async {
        await changeClients(ToolClients.set(name, level: level), on: id, changesTheApp: name == AppAccess.consumer)
    }

    func setClient(_ name: String, account: String, level: String, on id: String) async {
        await changeClients(ToolClients.set(name, account: account, level: level), on: id, changesTheApp: name == AppAccess.consumer)
    }

    func setClient(_ name: String, accounts: ToolClients.Choice, on id: String) async {
        await changeClients(ToolClients.set(name, accounts: accounts), on: id, changesTheApp: name == AppAccess.consumer)
    }

    /// `clients set`, `pause` and `resume` answer the whole list.
    private func changeClients(_ args: [String], on id: String, changesTheApp: Bool) async {
        guard let runner = clientsRunner(id) else { return }
        startClients(id)
        let answer: Result<ToolClients, Error> = await inTurn("clients:\(id)") {
            let answer: Result<ToolClients, Error> = await Self.run(runner, args)
            if case .success(let list) = answer { self.clients[id]?.list = list }
            return answer
        }
        clients[id]?.busy = false
        if case .failure(let e) = answer { clients[id]?.problem = Self.sentence(e) }
        else if changesTheApp { await readFormsAgain(id) }
    }

    func removeClient(_ name: String, on id: String) async {
        // The app's own access has its own way out, in Details.
        guard name != AppAccess.consumer, let runner = clientsRunner(id) else { return }
        startClients(id)
        let problem: String? = await inTurn("clients:\(id)") {
            do {
                let out = try await runner.run(ToolClients.revoke(name))
                if out.exitCode == 0 { return nil }
                return ModelsPanel.reason(in: out.stderrText.split(separator: "\n").map(String.init), ctl: runner.ctl) ?? "\(name) was not removed."
            } catch { return Self.sentence(error) }
        }
        clients[id]?.busy = false
        clients[id]?.problem = problem
        if problem == nil { await clientsChanged(id) }
    }

    /// The new client's token goes to the sheet that shows it, and nowhere else.
    func addClient(_ name: String, limits: [String] = [], on id: String) async -> Result<String, ToolClients.Refusal> {
        guard let runner = clientsRunner(id) else { return .failure(.init(sentence: "The client was not added.")) }
        let answer = await inTurn("clients:\(id)") { await ToolClients.add(name, limits: limits, runner: runner) }
        if case .success = answer { Task { await clientsChanged(id) } }
        return answer
    }

    private func clientsChanged(_ id: String) async {
        await loadClients(id)
        await loadAccess(id)
    }

    private struct Changed: Decodable { let name: String }
}
