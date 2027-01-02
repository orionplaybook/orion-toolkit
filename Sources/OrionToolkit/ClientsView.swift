import OrionKit
import SwiftUI

/// What a level that publishes allows, in the tool's words, before it is given.
private func publishNote(_ level: ToolClients.Level?) -> String {
    [level.map { "\($0.title)." }, level?.description, "What it publishes is public, under your name."].compactMap { $0 }.joined(separator: " ")
}

/// Who may connect to a tool (spec 0076), and what each may do and with which accounts, for a tool that limits it (spec 0058).
struct ClientsView: View {
    @Environment(AppModel.self) private var model
    let entry: ToolEntry
    @Binding var adding: Bool
    @State private var removing: String?
    @State private var raising: Raising?

    private struct Raising {
        let client: String, account: String?, level: ToolClients.Level
        var title: String { account.map { "Let \(client) publish with \($0)?" } ?? "Let \(client) publish?" }
    }
    private var id: String { entry.id }

    var body: some View {
        let state = model.clients[id] ?? ClientsState()
        Card {
            HStack {
                Label("Clients", systemImage: "person.badge.key").font(.headline)
                Spacer()
                if state.busy { ProgressView().controlSize(.small) }
                Button("Add client…") { adding = true }.disabled(state.list == nil)
            }
            if let problem = state.problem ?? state.readProblem { ProblemLine(text: problem) }
            if let publishing = state.list?.publishing {
                Toggle("Agents may publish", isOn: Binding(get: { publishing.allowed }, set: { on in Task { await model.setPublishing(on, on: id) } }))
                    .toggleStyle(.switch).controlSize(.small).disabled(state.busy)
                    .help("Off: at once, no client can schedule or publish, whatever its level. On: each can do again what its level says.")
                if !publishing.allowed { ProblemLine(text: publishing.stopped) }
            }
            if let list = state.list {
                if list.clients.isEmpty { Text("No client yet.").font(.callout).foregroundStyle(.secondary) }
                ForEach(list.clients) { c in
                    Divider()
                    ClientRow(client: c, list: list, busy: state.busy,
                              setLevel: { level, account in
                                  let raises = account.map { list.startsPublishing(from: c.level(for: $0), to: level.id) } ?? list.startsPublishing(c, to: level.id)
                                  let change = Raising(client: c.name, account: account, level: level)
                                  if raises { raising = change } else { set(change) }
                              },
                              setAccounts: { choice in Task { await model.setClient(c.name, accounts: choice, on: id) } },
                              remove: c.name == AppAccess.consumer ? nil : { removing = c.name })
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .task(id: id) { await model.loadClients(id) }
        .confirmationDialog("Remove \(removing ?? "")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Remove", role: .destructive) { if let name = removing { Task { await model.removeClient(name, on: id) } } }
        } message: { Text((isOwn(removing) ? "\(entry.tool.name) made it for its own self-test. " : "") + "Its token stops working now. To connect it again, it needs a new one.") }
        .confirmationDialog(raising?.title ?? "", isPresented: Binding(get: { raising != nil }, set: { if !$0 { raising = nil } })) {
            Button("Let It Publish") {
                if let r = raising { set(r) }
            }
        } message: { Text(publishNote(raising?.level)) }
    }

    private func isOwn(_ name: String?) -> Bool { model.clients[id]?.list?.clients.first { $0.name == name }?.own == true }

    private func set(_ r: Raising) {
        Task {
            if let account = r.account { await model.setClient(r.client, account: account, level: r.level.id, on: id) }
            else { await model.setClient(r.client, level: r.level.id, on: id) }
        }
    }
}

private struct ClientRow: View {
    let client: ToolClients.Client
    let list: ToolClients
    let busy: Bool
    /// For one account, or for all.
    let setLevel: (ToolClients.Level, String?) -> Void
    let setAccounts: (ToolClients.Choice) -> Void
    let remove: (() -> Void)?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 10) { who; Spacer(minLength: 8); limits }
            VStack(alignment: .leading, spacing: 6) {
                who
                HStack(spacing: 10) { Spacer(minLength: 0); limits }
            }
        }
    }

    private var who: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(client.name).font(.body.weight(.medium)).textSelection(.enabled).lineLimit(1)
                if client.name == AppAccess.consumer { Tag(text: "This app", tint: .accentColor).help("Its access is removed in Details") }
                if client.own == true { Tag(text: "Self-test", tint: .secondary).help("The tool made it for its own self-test") }
            }
            if !dates.isEmpty { Text(dates).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
        }
    }

    private var dates: String {
        let added = Self.day(client.created).map { "added \($0)" }
        // Who used what is known only to a tool that limits its clients.
        guard list.hasLimits else { return added ?? "" }
        return [added, Self.day(client.lastUsed).map { "last used \($0)" } ?? "never used"].compactMap { $0 }.joined(separator: " · ")
    }

    private static func day(_ iso: String?) -> String? {
        ToolTokens.Consumer(name: "", created: iso).createdDate?.formatted(date: .abbreviated, time: .omitted)
    }

    private var own: [ToolClients.Account] { list.accounts(of: client) }

    /// What each account allows when they differ; else what the level means.
    private var levelHelp: String {
        if let common = list.commonLevel(of: client) { return list.levels.first { $0.id == common }?.description ?? "What it may do" }
        return own.isEmpty ? "What it may do" : own.map { "\($0.shown): \(list.title(of: client.level(for: $0.name)))" }.joined(separator: "\n")
    }

    private func levels(now: String?, account: String?) -> some View {
        ForEach(list.levels) { level in
            // A click on the level it has says "off": then there is nothing to do.
            Toggle(level.title, isOn: Binding(get: { level.id == now }, set: { on in if on { setLevel(level, account) } })).help(level.description ?? "")
        }
    }

    private var limits: some View {
        Group {
            if list.hasLevels { Menu(list.levelText(client)) {
                if list.hasLevelsByAccount(client) {
                    // Above the line: sets every account, whatever each has below it.
                    Menu("All: \(list.levelText(client))") { levels(now: list.commonLevel(of: client), account: nil) }
                    Divider()
                    ForEach(own, id: \.name) { a in
                        Menu("\(a.shown): \(list.title(of: client.level(for: a.name)))") { levels(now: client.level(for: a.name), account: a.name) }
                    }
                } else {
                    levels(now: list.commonLevel(of: client), account: nil)
                }
            }
            .help(levelHelp) }
            if list.hasLimits { Menu(list.accountsText(client)) { AccountToggles(list: list, choice: list.choice(of: client), pick: setAccounts) }
                .help(client.allAccounts ? "All \(list.accountsWord), also those added later" : client.accounts.map(list.shown).joined(separator: "\n")) }
            if let remove { Button("Remove…", action: remove) }
        }
        .controlSize(.small).fixedSize().disabled(busy)
    }
}

/// All accounts, or some of them.
private struct AccountToggles: View {
    let list: ToolClients
    let choice: ToolClients.Choice
    let pick: (ToolClients.Choice) -> Void

    var body: some View {
        let every = list.accounts.map(\.name)
        Toggle("All \(list.accountsWord)", isOn: Binding(get: { choice == .all }, set: { pick($0 ? .all : .only([])) }))
        Divider()
        ForEach(list.accounts, id: \.name) { a in
            Toggle(a.shown, isOn: Binding(get: { choice.has(a.name) }, set: { _ in pick(choice.toggling(a.name, of: every)) }))
        }
    }
}

/// Asks for a new client's name and limits, then shows its token, once.
struct AddClientSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let entry: ToolEntry
    let list: ToolClients
    @State private var name = ""
    @State private var level = ""
    @State private var choice = ToolClients.Choice.all
    @State private var refused: String?
    @State private var working = false
    @State private var asking = false
    /// Only here, and gone with the sheet.
    @State private var token: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let token { made(token) } else { form }
        }
        .padding(20)
        .frame(width: 460)
        .interactiveDismissDisabled(working || token != nil)
        .confirmationDialog("Let \(name) publish?", isPresented: $asking) {
            Button("Let It Publish") { add() }
        } message: { Text(publishNote(list.levels.first { $0.id == level })) }
        // With one level, its accounts are all that limits a client: it starts with none.
        .onAppear { if list.levels.count == 1 { choice = .only([]) } }
        .onAppear { level = list.levels.first { !$0.publishes }?.id ?? list.levels.first?.id ?? "" }
        .task { if model.details[entry.id] == nil { await model.loadDetails(entry.id) } }
    }

    @ViewBuilder private var form: some View {
        let problem = refused ?? (name.isEmpty ? nil : AccountsPanel.nameProblem(name))
        Text("Add a client to \(entry.tool.name)").font(.headline)
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 10) {
            GridRow {
                Text("Name")
                TextField("Name", text: $name).textFieldStyle(.roundedBorder).labelsHidden().onSubmit(send).onChange(of: name) { refused = nil }
            }
            if list.hasLevels { GridRow {
                Text("Level")
                VStack(alignment: .leading, spacing: 4) {
                    Picker("Level", selection: $level) { ForEach(list.levels) { Text($0.title).tag($0.id) } }.labelsHidden().fixedSize()
                    if let about = list.levels.first(where: { $0.id == level })?.description {
                        Text(about).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            } }
            if list.hasLimits { GridRow {
                Text(list.accountsWord.prefix(1).uppercased() + list.accountsWord.dropFirst())
                VStack(alignment: .leading, spacing: 4) {
                    AccountToggles(list: list, choice: choice) { choice = $0 }
                    if !list.hasLevels, let about = list.levels.first?.description {
                        Text(about).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.checkbox)
            } }
        }
        .disabled(working)
        if let problem { Text(problem).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
        HStack {
            Spacer()
            Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction).disabled(working)
            Button("Add", action: send).keyboardShortcut(.defaultAction).disabled(!canSend)
        }
    }

    @ViewBuilder private func made(_ token: String) -> some View {
        Text("\(name) is added").font(.headline)
        Text("Its token is shown only now. Copy it before you close this.").font(.callout)
        CopyableCommand(text: token)
        if let address = model.details[entry.id]?.config?.mcpURL {
            Text("The address to connect to").font(.callout)
            CopyableCommand(text: address)
        }
        HStack {
            Spacer()
            Button("Close") { dismiss() }.keyboardShortcut(.defaultAction)
        }
    }

    private var canSend: Bool { !working && (!level.isEmpty || !list.hasLimits) && AccountsPanel.nameProblem(name) == nil }

    private func send() {
        guard canSend else { return }
        if list.startsPublishing(from: nil, to: level) { asking = true } else { add() }
    }

    private func add() {
        guard canSend else { return }
        working = true
        Task {
            switch await model.addClient(name, limits: list.hasLimits ? ToolClients.limits(level: level, accounts: choice) : [], on: entry.id) {
            case .success(let made): token = made
            case .failure(let why): refused = why.sentence
            }
            working = false
        }
    }
}
