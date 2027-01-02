import OrionKit
import SwiftUI

/// The websites a tool reads with its owner's sign-in (spec 0077). Signing in happens in the tool's own window: the app
/// never sees a password or a session.
struct SitesView: View {
    @Environment(AppModel.self) private var model
    let entry: ToolEntry
    @State private var adding = false
    @State private var asking: SitesPanel.Change?
    @State private var limiting: ToolSites.Site?

    private var id: String { entry.id }

    var body: some View {
        let state = model.sites[id] ?? SitesState()
        let busy = state.busy || model.isBusy(id)
        VStack(alignment: .leading, spacing: 18) {
            Card {
                HStack {
                    Label("Sites", systemImage: "globe").font(.headline)
                    Spacer()
                    if state.busy { ProgressView().controlSize(.small) }
                    Button("Add site…") { adding = true }.disabled(busy || state.list == nil)
                }
                if let problem = state.problem ?? state.readProblem { ProblemLine(text: problem) }
                if let list = state.list {
                    if list.sites.isEmpty {
                        Text("No site yet. Add one to read its articles for subscribers.").font(.callout).foregroundStyle(.secondary)
                    }
                    ForEach(list.sites) { site in
                        Divider()
                        SiteRow(site: site, busy: busy,
                                signIn: { model.signIn(SitesPanel.signIn(site.name), name: site.name, on: id) },
                                setPaid: { change(.account(site.name, perMonth: nil)) }, setFree: { limiting = site }, ask: { asking = $0 })
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            if let run = model.longRuns[id], run.kind == .signIn {
                Card { LongRunBox(run: run, title: "Waiting until you have signed in and closed the window") { model.stopLong(id) } close: { model.closeLong(id) } }
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .task(id: id) { await model.loadSites(id) }
        .sheet(isPresented: $adding) { AddSiteSheet(entry: entry, taken: Set((state.list?.sites ?? []).map(\.name))) }
        .sheet(item: $limiting) { FreeAccountSheet(site: $0) { name, n in change(.account(name, perMonth: n)) } }
        .confirmationDialog(title, isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), presenting: asking) { c in
            Button(isRemoval(c) ? "Remove" : "Sign Out", role: .destructive) { change(c) }
        } message: { c in
            Text(isRemoval(c) ? "Its sign-in is deleted from this Mac, and no client can use it any more. To have it back, add it and sign in again."
                 : "Its sign-in is deleted from this Mac. The site stays in the list, and you can sign in again.")
        }
    }

    private var title: String {
        switch asking {
        case .remove(let name): "Remove \(name)?"
        case .signOut(let name): "Sign out of \(name)?"
        default: ""
        }
    }
    private func isRemoval(_ c: SitesPanel.Change) -> Bool { if case .remove = c { true } else { false } }
    private func change(_ c: SitesPanel.Change) { Task { await model.changeSite(c, on: id) } }
}

private struct SiteRow: View {
    let site: ToolSites.Site
    let busy: Bool
    let signIn: () -> Void
    let setPaid: () -> Void
    let setFree: () -> Void
    let ask: (SitesPanel.Change) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) { title; Spacer(minLength: 8); buttons }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) { title; Spacer(minLength: 0) }
                    HStack(spacing: 8) { Spacer(minLength: 0); buttons }
                }
            }
            if let problem = site.problem { ProblemLine(text: problem) }
            Text(site.figures).font(.callout).foregroundStyle(.secondary)
            Text(site.clientsText).font(.callout).foregroundStyle(site.clients.isEmpty ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var title: some View {
        Text(site.name).font(.body.weight(.medium)).textSelection(.enabled).lineLimit(1)
        Text(site.site).font(.callout).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(1)
        switch site.state {
        case "ok": Tag(text: "Signed in", tint: .green)
        case "attention": Tag(text: "Needs attention", tint: .orange)
        case "resting": Tag(text: "Resting", tint: .secondary).help("Nothing more is read from it for now")
        case "signed_out": Tag(text: "Signed out", tint: .secondary)
        default: EmptyView()
        }
    }

    private var buttons: some View {
        Group {
            Menu(site.isFree ? "Free account" : "Paid account") {
                Toggle("Paid account", isOn: Binding(get: { !site.isFree }, set: { _ in if site.isFree { setPaid() } }))
                Toggle("Free account…", isOn: Binding(get: { site.isFree }, set: { _ in setFree() }))
            }
            .fixedSize()
            .help("A free account is read only until its articles for the month are used")
            Button("Remove…") { ask(.remove(site.name)) }
            if !site.isSignedOut { Button("Sign out…") { ask(.signOut(site.name)) } }
            Button(site.isSignedOut ? "Sign in…" : "Sign in again…", action: signIn).help("Opens a window with the site")
        }
        .controlSize(.small).disabled(busy)
    }
}

/// How many articles a month a free account may read.
private struct PerMonth: View {
    @Binding var count: Int
    var body: some View {
        Stepper(value: $count, in: 1...100) { Text("\(count) articles a month").monospacedDigit() }.fixedSize()
    }
}

private struct FreeAccountSheet: View {
    @Environment(\.dismiss) private var dismiss
    let site: ToolSites.Site
    let done: (String, Int) -> Void
    @State private var perMonth: Int

    init(site: ToolSites.Site, done: @escaping (String, Int) -> Void) {
        self.site = site; self.done = done
        _perMonth = State(initialValue: site.perMonth ?? 3)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Free account at \(site.name)").font(.headline)
            PerMonth(count: $perMonth)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { done(site.name, perMonth); dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 360)
    }
}

/// Asks for a new site, then opens the tool's window to sign in.
struct AddSiteSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let entry: ToolEntry
    let taken: Set<String>
    @State private var url = ""
    @State private var name = ""
    @State private var free = false
    @State private var perMonth = 3

    var body: some View {
        let problem = SitesPanel.problem(name: name, url: url, taken: taken)
        VStack(alignment: .leading, spacing: 12) {
            Text("Add a site to \(entry.tool.name)").font(.headline)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text("Address")
                    TextField("Address", text: $url, prompt: Text(verbatim: "https://example.com")).textFieldStyle(.roundedBorder).labelsHidden()
                }
                GridRow {
                    Text("Short name")
                    TextField("Short name", text: $name, prompt: Text("example")).textFieldStyle(.roundedBorder).labelsHidden().onSubmit(send)
                }
                GridRow {
                    Text("Account")
                    VStack(alignment: .leading, spacing: 8) {
                        Picker("Account", selection: $free) { Text("Paid").tag(false); Text("Free").tag(true) }
                            .pickerStyle(.segmented).labelsHidden().fixedSize()
                        if free { PerMonth(count: $perMonth) }
                    }
                }
            }
            if let problem, !name.isEmpty, !url.isEmpty { Text(problem).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            Text("A window opens with the site. Sign in there, then close it.").font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Sign In…", action: send).keyboardShortcut(.defaultAction).disabled(problem != nil)
            }
        }
        .padding(20).frame(width: 460)
    }

    private func send() {
        guard SitesPanel.problem(name: name, url: url, taken: taken) == nil, let address = SitesPanel.address(url) else { return }
        model.signIn(SitesPanel.add(name, url: address, perMonth: free ? perMonth : nil), name: name, on: entry.id)
        dismiss()
    }
}
