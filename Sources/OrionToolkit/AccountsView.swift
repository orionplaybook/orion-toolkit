import OrionKit
import SwiftUI

/// The profiles a tool reaches at an online service, under the logins they are in (spec 0057). A key is
/// typed in Terminal: the app never asks for one, receives one or shows one.
struct AccountsView: View {
    @Environment(AppModel.self) private var model
    let entry: ToolEntry
    @Binding var naming: Naming?

    private var id: String { entry.id }

    var body: some View {
        let state = model.accounts[id] ?? AccountsState()
        VStack(alignment: .leading, spacing: 18) {
            Card {
                HStack {
                    Label("Accounts", systemImage: "person.2").font(.headline)
                    Spacer()
                    if state.busy { ProgressView().controlSize(.small) }
                    if let list = state.list {
                        if !list.logins.isEmpty {
                            Button("Refresh") { Task { await model.refreshAccounts(id) } }.disabled(state.busy)
                                .help("Look for new, changed and removed accounts now")
                        }
                        Button("Add \(list.loginTitle)…") { model.openInTerminal(id, AccountsPanel.addLogin) }
                            .help("Opens Terminal, which asks for a name and the key")
                    }
                }
                if let problem = state.problem ?? state.readProblem { ProblemLine(text: problem) }
            }
            .fixedSize(horizontal: false, vertical: true)
            if let list = state.list {
                ForEach(list.logins) { login in
                    LoginCard(login: login, list: list, busy: state.busy, name: { naming = $0 },
                              ask: { change in Task { await model.askToChange(change, on: id) } },
                              setNotice: { new in Task { await model.setNotice(login, new, in: list, on: id) } },
                              refresh: { Task { await model.refreshAccounts(id, login: login.name) } },
                              newKey: { model.openInTerminal(id, AccountsPanel.newKey(login.name)) })
                }
            }
        }
        .task(id: id) { await model.loadAccounts(id) }
        .confirmationDialog(title(state.asking), isPresented: Binding(
            get: { state.asking != nil }, set: { if !$0 { model.accounts[id]?.asking = nil } }), presenting: state.asking) { asking in
            Button(button(asking), role: isNotice(asking) ? nil : .destructive) { Task {
                if let problem = await model.changeAccounts(asking.change, on: id) { model.accounts[id]?.problem = problem }
            } }
        } message: { Text($0.message) }
    }

    private func title(_ asking: AccountsState.Asking?) -> String {
        switch asking?.change {
        case .remove(let name): hides(name) ? "Hide \(shown(name))?" : "Remove \(shown(name))?"
        case .removeLogin(let name): "Remove \(name)?"
        case .notice(let name, _, _): "Change the notice of \(name)?"
        default: ""
        }
    }

    private func button(_ asking: AccountsState.Asking) -> String {
        switch asking.change {
        case .remove(let name): hides(name) ? "Hide" : "Remove"
        case .notice: "Change"
        default: "Remove"
        }
    }

    private func isNotice(_ asking: AccountsState.Asking) -> Bool { if case .notice = asking.change { true } else { false } }
    private func account(_ key: String) -> ToolAccounts.Account? { model.accounts[id]?.list?.accounts.first { $0.key == key } }
    private func hides(_ key: String) -> Bool { account(key)?.state != "gone" }
    private func shown(_ key: String) -> String { account(key)?.shown ?? key }
}

/// One login and its accounts.
private struct LoginCard: View {
    let login: ToolAccounts.Login
    let list: ToolAccounts
    let busy: Bool
    let name: (Naming) -> Void
    let ask: (AccountsPanel.Change) -> Void
    let setNotice: (ToolAccounts.Notice) -> Void
    let refresh: () -> Void
    let newKey: () -> Void

    var body: some View {
        let accounts = list.accounts(in: login)
        Card {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) { title; Spacer(minLength: 8); buttons }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) { title; Spacer(minLength: 0) }
                    HStack(spacing: 8) { Spacer(minLength: 0); buttons }
                }
            }
            if let problem = login.problem {
                Problem(text: problem, page: AccountsPanel.page(login.fix, login.url), key: login.fix == "key" ? newKey : nil)
            }
            if let usage = login.usage, let text = usage.text() {
                Text(text).font(.callout).foregroundStyle(.secondary).help(usage.resets())
            }
            if accounts.isEmpty { Text("No accounts in it yet.").font(.callout).foregroundStyle(.secondary) }
            ForEach(accounts) { a in
                Divider()
                AccountRow(account: a, busy: busy, name: name, ask: ask)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var title: some View {
        Text(login.name).font(.headline).textSelection(.enabled).lineLimit(1)
        if let figures = login.figures { Text(figures).font(.callout).foregroundStyle(.secondary).lineLimit(1) }
        if login.state == "attention" { Tag(text: "Needs attention", tint: .orange) }
        if login.usage?.low == true { Tag(text: "Few requests left", tint: .orange) }
    }

    private var buttons: some View {
        Group {
            if let choices = list.notices {
                let now = list.notice(of: login)
                Menu("Notice: \(now?.title ?? "not known")") {
                    ForEach(choices) { n in Toggle(n.title, isOn: Binding(get: { n == now }, set: { on in if on { setNotice(n) } })) }
                }
                .fixedSize()
                .help("How far ahead a client must schedule, when its level only lets it schedule: your time to stop it")
            }
            Button("Remove…") { ask(.removeLogin(login.name)) }
            Button("Rename…") { name(.login(login.name)) }
            // When its key is refused, the button is beside the problem.
            if login.fix != "key" { Button("New key…", action: newKey).help("Opens Terminal, which asks for the key") }
            Button("Refresh", action: refresh).help("Look for changes in \(login.name) only")
        }
        .controlSize(.small).disabled(busy)
    }
}

/// One profile: the name clients use, where it is, and what can be done with it.
private struct AccountRow: View {
    let account: ToolAccounts.Account
    let busy: Bool
    let name: (Naming) -> Void
    let ask: (AccountsPanel.Change) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) { title; Spacer(minLength: 8); buttons }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) { title; Spacer(minLength: 0) }
                    HStack(spacing: 8) { Spacer(minLength: 0); buttons }
                }
            }
            if let note = account.note, account.isInUse {
                Text(note).font(.callout).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            if let problem = account.problem { Problem(text: problem, page: AccountsPanel.page(account.fix, account.url)) }
        }
    }

    @ViewBuilder private var title: some View {
        Text(account.shown).font(.body.weight(.medium)).italic(account.canBeShown).textSelection(.enabled).lineLimit(1)
            .foregroundStyle(account.canBeShown ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
        Text("\(account.platform) · \(account.profile)").font(.callout).italic(account.canBeShown).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(1)
        switch account.state {
        case "new": Tag(text: "New", tint: .accentColor).help("Not used here yet: clients do not see it")
        case "hidden": Tag(text: "Hidden", tint: .secondary).help("Clients do not see it")
        case "attention": Tag(text: "Needs attention", tint: .orange)
        case "gone": Tag(text: "Gone", tint: .orange)
        default: EmptyView()
        }
    }

    private var buttons: some View {
        Group {
            switch account.state {
            case _ where account.canBeShown:
                Button(account.state != "hidden" ? "Use here…" : "Show again…") { name(.show(id: account.id, name: account.shown, again: account.state == "hidden")) }
                    .help("Lets clients see it, under a name that you choose")
            default:
                Button(account.state == "gone" ? "Remove…" : "Hide…") { ask(.remove(account.key)) }
                if let old = account.name {
                    if account.state != "gone" { Button("Rename…") { name(.account(old)) } }
                    if account.canHaveNote {
                        Button("Note…") { name(.note(old, text: account.note ?? "")) }.help("Tell clients whose account it is and how to use it")
                    }
                }
            }
        }
        .controlSize(.small).disabled(busy)
    }
}

/// What is wrong, with the one button that settles it.
private struct Problem: View {
    let text: String
    let page: URL?
    var key: (() -> Void)?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            ProblemLine(text: text)
            Spacer(minLength: 8)
            if let page { Link("Open the page", destination: page).font(.callout).help(page.absoluteString) }
            if let key { Button("New key…", action: key).controlSize(.small).help("Opens Terminal, which asks for the key") }
        }
    }
}

struct ProblemLine: View {
    let text: String
    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor).font(.callout)
            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
    }
}

/// What a name is being asked for.
enum Naming: Identifiable, Equatable {
    case show(id: String, name: String, again: Bool)
    case account(String)
    case login(String)
    case note(String, text: String)

    var id: String {
        switch self {
        case .show(let id, _, _): "show:\(id)"
        case .account(let name): "account:\(name)"
        case .login(let name): "login:\(name)"
        case .note(let name, _): "note:\(name)"
        }
    }
    var old: String {
        switch self {
        case .show(_, let name, _): name
        case .account(let name), .login(let name): name
        case .note(_, let text): text
        }
    }
    var title: String {
        switch self {
        case .show(_, let name, let again): again ? "Show \(name) again" : "Use \(name) here"
        case .account(let name), .login(let name): "Rename \(name)"
        case .note(let name, _): "Note on \(name)"
        }
    }
    var button: String {
        switch self {
        case .show(_, _, let again): again ? "Show" : "Use here"
        case .note: "Save"
        default: "Rename"
        }
    }
    var note: String {
        switch self {
        case .show: "The name clients use."
        case .account(let name): "Clients that use “\(name)” must then use the new name. What they may do stays."
        case .login: "Only you see this name."
        case .note: "Optional. Every client that may use the account reads it: whose it is, and how to write for it."
        }
    }
    /// Renaming to the same name is nothing to do; showing under the proposed one is.
    var needsNewName: Bool { if case .show = self { false } else { true } }
    func change(_ name: String) -> AccountsPanel.Change {
        switch self {
        case .show(let id, _, _): .show(id: id, name: name)
        case .account(let old): .rename(old, to: name)
        case .login(let old): .renameLogin(old, to: name)
        case .note(let account, _): .note(account, text: name)
        }
    }
    /// A note is free text, and may be empty; a name is neither.
    var isNote: Bool { if case .note = self { true } else { false } }
    func problem(_ text: String) -> String? { isNote ? nil : AccountsPanel.nameProblem(text) }
}

/// Asks for a name, and stays open with the reason when the tool refuses it.
struct NameSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let entry: ToolEntry
    let naming: Naming
    @State private var name = ""
    @State private var refused: String?
    @State private var working = false

    var body: some View {
        let problem = refused ?? naming.problem(name)
        VStack(alignment: .leading, spacing: 12) {
            Text(naming.title).font(.headline)
            TextField(naming.isNote ? "Note" : "Name", text: $name, axis: naming.isNote ? .vertical : .horizontal)
                .lineLimit(naming.isNote ? 3...6 : 1...1)
                .textFieldStyle(.roundedBorder).labelsHidden().onSubmit(send).disabled(working)
                .onChange(of: name) { refused = nil }
            Text(problem ?? naming.note).font(.caption)
                .foregroundStyle(problem == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction).disabled(working)
                Button(naming.button, action: send).keyboardShortcut(.defaultAction).disabled(!canSend)
            }
        }
        .padding(20)
        .frame(width: 420)
        .interactiveDismissDisabled(working)
        .onAppear { name = naming.old }
    }

    private var canSend: Bool {
        !working && naming.problem(name) == nil && !(naming.needsNewName && name == naming.old) && model.accounts[entry.id]?.busy != true
    }

    private func send() {
        guard canSend else { return }
        working = true
        Task {
            refused = await model.changeAccounts(naming.change(name), on: entry.id)
            working = false
            if refused == nil { dismiss() }
        }
    }
}
