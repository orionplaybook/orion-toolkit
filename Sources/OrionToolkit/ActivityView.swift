import OrionKit
import SwiftUI

/// What a tool's clients did, and what was refused (spec 0064).
struct ActivityView: View {
    @Environment(AppModel.self) private var model
    let entry: ToolEntry

    private var id: String { entry.id }

    var body: some View {
        let state = model.activity[id] ?? ActivityState()
        Card {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { title(state); Spacer(minLength: 8); filters(state) }
                VStack(alignment: .leading, spacing: 8) {
                    HStack { title(state); Spacer(minLength: 0) }
                    HStack(spacing: 10) { Spacer(minLength: 0); filters(state) }
                }
            }
            if let problem = state.readProblem { ProblemLine(text: problem) }
            if model.tellsNews, model.newsAllowed == false {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    ProblemLine(text: "macOS does not let this app notify you when a client schedules or publishes.")
                    Spacer(minLength: 8)
                    Button("Open System Settings…") { Notifier.openSystemSettings() }.controlSize(.small)
                }
            }
            if let list = state.list {
                if list.entries.isEmpty {
                    Text("Nothing to show. What is done in the service itself is not listed here.").font(.callout).foregroundStyle(.secondary)
                }
                // Lazy: 200 rows, in the page's own scroll view.
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(list.entries.enumerated()), id: \.offset) { _, e in
                        Divider()
                        ActivityRow(entry: e, page: list.page)
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .task(id: id) {
            // The names to filter by.
            async let list: Void = model.loadActivity(id)
            async let clients: Void = model.loadClients(id)
            _ = await (list, clients)
        }
    }

    @ViewBuilder private func title(_ state: ActivityState) -> some View {
        Label("Activity", systemImage: "clock.arrow.circlepath").font(.headline)
        if state.busy { ProgressView().controlSize(.small) }
    }

    private func filters(_ state: ActivityState) -> some View {
        let known = model.clients[id]?.list
        return Group {
            Toggle("Show reads", isOn: Binding(get: { state.filter.reads }, set: { v in load { $0.reads = v } })).toggleStyle(.checkbox)
                .help("Also the requests that only read")
            if let known {
                pick("All clients", known.clients.map(\.name), state.filter.client) { v in load { $0.client = v } }
                pick("All accounts", known.accounts.map(\.name), state.filter.account) { v in load { $0.account = v } }
            }
            Button("Refresh") { load { _ in } }
        }
        .controlSize(.small).fixedSize()
    }

    private func pick(_ all: String, _ names: [String], _ now: String?, _ set: @escaping (String?) -> Void) -> some View {
        Menu(now ?? all) {
            Toggle(all, isOn: Binding(get: { now == nil }, set: { _ in set(nil) }))
            Divider()
            ForEach(names, id: \.self) { n in Toggle(n, isOn: Binding(get: { now == n }, set: { _ in set(n) })) }
        }
    }

    private func load(_ change: (inout ToolActivity.Filter) -> Void) {
        var filter = model.activity[id]?.filter ?? .init()
        change(&filter)
        Task { await model.loadActivity(id, filter) }
    }
}

private struct ActivityRow: View {
    let entry: ToolActivity.Entry
    let page: ToolActivity.Page?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(entry.action).font(.body.weight(.medium)).lineLimit(1)
                if let account = entry.account { Text(account).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(account) }
                Spacer(minLength: 8)
                Text(entry.time()).font(.callout).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).fixedSize()
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(entry.client).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if let outcome = entry.outcome {
                    if entry.needsLook { Label(outcome, systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor).font(.caption) }
                    else { Text(outcome).font(.caption).foregroundStyle(.orange) }
                }
                if let due = entry.dueText() { Text(due).font(.caption).foregroundStyle(.secondary) }
                if entry.publishes == true, let page, let address = page.address {
                    Spacer(minLength: 8)
                    Link(page.title, destination: address).font(.caption).help(address.absoluteString)
                }
            }
        }
        .textSelection(.enabled)
        .accessibilityElement(children: entry.publishes == true ? .contain : .combine)  // the link stays reachable
    }
}
