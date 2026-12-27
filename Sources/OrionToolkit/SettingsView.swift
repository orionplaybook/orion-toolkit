import OrionKit
import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralSettings() }
            Tab("Tools", systemImage: "shippingbox") { ToolFolderSettings() }
        }
        .frame(minWidth: 560, maxWidth: .infinity, minHeight: 320, maxHeight: .infinity)
        .background(ResizableWindow(name: "settings"))
    }
}

/// macOS gives a Settings window no edge to drag, whatever its content allows (spec 0053). The size
/// and place are kept under `name`.
struct ResizableWindow: NSViewRepresentable {
    let name: String?

    final class Probe: NSView {
        var name: String?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            window.styleMask.insert(.resizable)
            if let name { window.setFrameAutosaveName(name) }
        }
    }

    func makeNSView(context: Context) -> Probe {
        let view = Probe()
        view.name = name
        return view
    }
    func updateNSView(_ view: Probe, context: Context) {}
}

/// Appearance and how often figures and status are read (spec 0010).
struct GeneralSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Section("Appearance") {
                Picker("Appearance", selection: $model.appearance) {
                    ForEach(Appearance.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            Section {
                Picker("Mac figures (memory, CPU, GPU)", selection: $model.systemRate) {
                    ForEach(Rate.systemChoices) { Text($0.title).tag($0) }
                }
                Picker("Tool status", selection: $model.statusRate) {
                    ForEach(Rate.statusChoices) { Text($0.title).tag($0) }
                }
            } header: {
                Text("Refresh")
            } footer: {
                Text("⌘R reads everything at once, whatever is chosen here. Mac figures are read from the system, without asking the tools.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if model.entries.contains(where: { $0.tool.manifest.map(AccountsPanel.hasActivity) == true }) {
                Section {
                    Toggle("Notify me when a client schedules or publishes", isOn: $model.tellsNews)
                } header: {
                    Text("Notifications")
                } footer: {
                    Text("Says which client, which account and when, never what was written. The app must be open.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            LookSettings()
        }
        .formStyle(.grouped)
        .padding(.vertical, 8)
    }
}

/// When the app looks for new versions on GitHub, and what the last look found (spec 0047).
struct LookSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Section {
            Picker("Look for new versions on GitHub", selection: $model.lookEvery) {
                ForEach(LookEvery.allCases) { Text($0.title).tag($0) }
            }
            LabeledContent {
                HStack {
                    if model.look.looking { ProgressView().controlSize(.small) }
                    Button("Check Now") { model.lookNow() }.disabled(model.look.looking)
                }
            } label: {
                Text(result)
                Text(when)
            }
        } header: {
            HStack(spacing: 6) {
                Text("New versions")
                if model.look.isPrivate {
                    Tag(text: "Private", tint: .orange).help("This app was built in the private repository, which is the one that is asked.")
                }
            }
        } footer: {
            if !model.look.not.isEmpty {
                Text("Not looked at: \(model.look.not.joined(separator: "; ")).")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var result: String {
        let look = model.look
        if look.looking { return "Looking…" }
        if let problem = look.problem { return problem }
        if !look.new.isEmpty { return NewVersion.title(look.new) }
        return look.last == nil ? "Not looked yet" : "Nothing new"
    }

    private var when: String {
        let look = model.look
        guard let last = look.last else { return look.failed == nil ? "" : "No look has worked yet" }
        return "Last looked \(last.formatted(date: .abbreviated, time: .shortened))"
    }
}

struct ToolFolderSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            Section {
                LabeledContent("Tools folder") {
                    HStack {
                        Text(model.toolsFolder?.path ?? "Not chosen yet")
                            .font(.callout.monospaced())
                            .foregroundStyle(model.toolsFolder == nil ? .secondary : .primary)
                            .lineLimit(1).truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button("Choose…") {
                            if let path = chooseFolder(prompt: "Use This Folder") {
                                model.setToolsFolder(URL(fileURLWithPath: path))
                            }
                        }
                        if model.toolsFolder != nil { Button("Reset") { model.setToolsFolder(nil) } }
                    }
                }
            } footer: {
                Text("Where \"Get\" puts a tool that is not on this Mac, each in its own folder. The app also looks for the tools there.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            AccessSettings()
            Section {
                ForEach(Catalog.tools.sorted { $0.name < $1.name }) { ToolFolderRow(tool: $0) }
            } header: {
                Text("Where each tool is")
            } footer: {
                Text("By default the app looks for each tool next to its own checkout, then in the tools folder. Choose a folder to use another place.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(.vertical, 8)
    }
}

/// The app's own access on every server, removable one by one or all at once (spec 0014).
struct AccessSettings: View {
    @Environment(AppModel.self) private var model
    @State private var confirmOne: String?
    @State private var confirmAll = false

    var body: some View {
        let tools = model.tokenTools
        Section {
            if tools.isEmpty {
                Text("No installed server takes tokens.").foregroundStyle(.secondary)
            }
            ForEach(tools) { e in
                let info = model.access[e.id]
                LabeledContent {
                    HStack {
                        AccessLine(info: info, tool: e.tool.name).font(.callout)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if info?.busy == true { ProgressView().controlSize(.small) }
                        if Self.removable(info) {
                            Button("Remove") { confirmOne = e.id }.disabled(info?.busy == true)
                        }
                    }
                } label: {
                    Label(e.tool.name, systemImage: e.tool.known?.symbol ?? "shippingbox")
                }
                .task { await model.loadAccess(e.id) }
            }
        } header: {
            HStack {
                Text("App access")
                Spacer()
                if tools.contains(where: { Self.removable(model.access[$0.id]) }) {
                    Button("Remove All") { confirmAll = true }.controlSize(.small)
                }
            }
        } footer: {
            Text("The app's own token on each server, kept in your Keychain. Give it access from a server's details. Removing it changes nothing for other apps.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .confirmationDialog("Remove the app's access to \(confirmOne.flatMap { model.entry($0)?.tool.name } ?? "")?",
                            isPresented: Binding(get: { confirmOne != nil }, set: { if !$0 { confirmOne = nil } })) {
            Button("Remove Access", role: .destructive) {
                if let id = confirmOne { Task { await model.changeAccess(.remove, id) } }
            }
        } message: {
            Text("Its token is revoked on the server and removed from your Keychain. Other apps keep their access.")
        }
        .confirmationDialog("Remove the app's access to every server?", isPresented: $confirmAll) {
            Button("Remove All", role: .destructive) { Task { await model.removeAllAccess() } }
        } message: {
            Text("The app's token is revoked on each server and removed from your Keychain. Other apps keep their access.")
        }
    }

    static func removable(_ info: AccessInfo?) -> Bool {
        info?.hasToken == true || info?.consumers?.contains { $0.name == AppAccess.consumer } == true
    }
}

/// One tool, and below it the folder in use: the same form for every tool, whatever the length of the path (spec 0067).
private struct ToolFolderRow: View {
    @Environment(AppModel.self) private var model
    let tool: KnownTool

    var body: some View {
        let use = model.entry(tool.id)?.tool.folderInUse ?? (path: nil, how: "Looking…")
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                // Symbols differ in width; the names start at the same place.
                Image(systemName: tool.symbol).frame(width: 20)
                Text(tool.name)
                Spacer()
                if use.path != nil { Text(use.how).font(.callout).foregroundStyle(.secondary) }
            }
            HStack {
                Text(use.path ?? use.how)
                    .font(use.path == nil ? .callout : .callout.monospaced())
                    .foregroundStyle(use.path == nil ? .secondary : .primary)
                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(use.path ?? "")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Choose…") {
                    if let path = chooseFolder(prompt: "Use This Folder") { model.setFolder(path, for: tool.id) }
                }
                if model.entry(tool.id)?.tool.place == .chosen { Button("Reset") { model.setFolder(nil, for: tool.id) } }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
