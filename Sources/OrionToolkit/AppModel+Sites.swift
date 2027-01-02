import Foundation
import OrionKit

/// A tool's Sites tab (spec 0077), kept while the app runs.
struct SitesState: Equatable {
    var list: ToolSites?
    var busy = false
    /// Why the last change failed, until the next one; and why the list could not be read, until it can.
    var problem: String?
    var readProblem: String?
}

/// A tool's Settings tab (spec 0078).
struct ToolSettingsState: Equatable {
    var list: ToolSettings?
    /// The setting being changed.
    var changing: String?
    /// Why a setting was refused, by its id, until it is changed again.
    var problems: [String: String] = [:]
    var readProblem: String?
}

extension AppModel {
    // MARK: Sites (spec 0077)

    private func sitesRunner(_ id: String) -> CtlRunner? {
        guard let t = ready(id), SitesPanel.applies(to: t.manifest) else { return nil }
        return CtlRunner(folder: t.folder, manifest: t.manifest, timeout: 30)
    }

    func loadSites(_ id: String) async {
        guard let runner = sitesRunner(id) else { return }
        await inTurn("sites:\(id)") {
            let answer: Result<ToolSites, Error> = await Self.run(runner, SitesPanel.list)
            switch answer {
            case .success(let list): self.sites[id, default: SitesState()].list = list; self.sites[id]?.readProblem = nil
            case .failure(let e): self.sites[id, default: SitesState()].readProblem = Self.sentence(e)
            }
        }
    }

    /// Each change answers the new list.
    func changeSite(_ change: SitesPanel.Change, on id: String) async {
        guard let runner = sitesRunner(id) else { return }
        sites[id, default: SitesState()].busy = true
        sites[id]?.problem = nil
        let answer: Result<ToolSites, Error> = await inTurn("sites:\(id)") {
            let answer: Result<ToolSites, Error> = await Self.run(runner, change.arguments)
            if case .success(let list) = answer { self.sites[id]?.list = list }
            return answer
        }
        sites[id]?.busy = false
        if case .failure(let e) = answer { sites[id]?.problem = Self.sentence(e) }
        else if clients[id] != nil { await loadClients(id) }
    }

    /// The person signs in, in the tool's own window; the command ends when it is closed.
    @discardableResult
    func signIn(_ args: [String], name: String, on id: String) -> Task<Void, Never>? {
        guard !isBusy(id), let t = ready(id), SitesPanel.applies(to: t.manifest), let ctl = ManifestReader.inside(t.folder, t.manifest.ctl) else { return nil }
        sites[id, default: SitesState()].problem = nil
        let ctlName = t.manifest.ctl
        return runLong(LongCommand(executable: ctl, arguments: args, folder: t.folder), kind: .signIn, id: id) { [weak self] result in
            guard let self else { return nil }
            Task {
                await self.loadSites(id)
                if self.clients[id] != nil { await self.loadClients(id) }
            }
            return result.succeeded ? nil : ModelsPanel.reason(in: self.longRuns[id]?.lines ?? [], ctl: ctlName) ?? "The sign-in to \(name) did not work."
        }
    }

    // MARK: Settings of a tool (spec 0078)

    private func settingsRunner(_ id: String) -> CtlRunner? {
        guard let t = ready(id), ToolSettings.applies(to: t.manifest) else { return nil }
        return CtlRunner(folder: t.folder, manifest: t.manifest, timeout: 30)
    }

    func loadSettings(_ id: String) async {
        guard let runner = settingsRunner(id) else { return }
        await inTurn("settings:\(id)") {
            let answer: Result<ToolSettings, Error> = await Self.run(runner, ToolSettings.list)
            switch answer {
            case .success(let list): self.toolSettings[id, default: ToolSettingsState()].list = list; self.toolSettings[id]?.readProblem = nil
            case .failure(let e): self.toolSettings[id, default: ToolSettingsState()].readProblem = Self.sentence(e)
            }
        }
    }

    /// Another value, or the default for `nil`. False when the tool refused it: the reason is then at the setting.
    @discardableResult
    func changeSetting(_ setting: String, to value: FieldValue?, on id: String) async -> Bool {
        guard let runner = settingsRunner(id), let args = value.map({ ToolSettings.set(setting, $0) }) ?? ToolSettings.reset(setting) else { return false }
        toolSettings[id, default: ToolSettingsState()].changing = setting
        toolSettings[id]?.problems[setting] = nil
        let answer: Result<ToolSettings, Error> = await inTurn("settings:\(id)") { await Self.run(runner, args) }
        toolSettings[id]?.changing = nil
        switch answer {
        case .success(let list):
            let old = toolSettings[id]?.list
            toolSettings[id]?.list = list
            if old != list, entry(id)?.loadedStatus?.running == true { needsRestart.insert(id) }
            return true
        case .failure(let e):
            toolSettings[id]?.problems[setting] = Self.sentence(e)
            return false
        }
    }
}
