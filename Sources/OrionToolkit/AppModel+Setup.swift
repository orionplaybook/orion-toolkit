import AppKit
import OrionKit

/// Commands that ask questions, opened in Terminal (spec 0028).
extension AppModel {
    /// Opens a Terminal window running `ctl args`; coming back to the app reads the tool again.
    func openInTerminal(_ id: String, _ args: [String]) {
        guard let t = ready(id) else { return }
        do {
            guard let script = TerminalCommand.script(folder: t.folder, ctl: t.manifest.ctl, args: args, app: "Orion Playbook Toolkit"),
                  let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal")
            else { throw CocoaError(.fileNoSuchFile) }
            let file = try TerminalCommand.write(script)
            inTerminal.insert(id)
            terminalProblems[id] = nil
            NSWorkspace.shared.open([file], withApplicationAt: terminal, configuration: .init()) { _, error in
                guard let why = error?.localizedDescription else { return }
                Task { @MainActor in self.terminalFailed(id, args, why) }
            }
        } catch {
            terminalFailed(id, args, error.localizedDescription)
        }
    }

    private func terminalFailed(_ id: String, _ args: [String], _ why: String) {
        inTerminal.remove(id)
        let ctl = entry(id)?.tool.manifest?.ctl ?? ""
        terminalProblems[id] = "Terminal did not open: \(why) In the tool's folder, run ./\(([ctl] + args).joined(separator: " "))"
    }

    /// The app is in front again: what was answered in Terminal may have changed the tool.
    func cameBack() {
        Task { await compareAgain() }  // a pull by hand
        readAccountsAgain()
        guard !inTerminal.isEmpty else { return }
        let ids = inTerminal
        Task {
            await refresh()
            for id in ids {
                refreshModelsSoon(only: id)
                if details[id] != nil { await loadDetails(id) }
                // Still needed: it may be half-way, with the window open, so look again next time.
                if entry(id)?.loadedStatus?.setupNeeded == nil { inTerminal.remove(id) }
            }
        }
    }
}
