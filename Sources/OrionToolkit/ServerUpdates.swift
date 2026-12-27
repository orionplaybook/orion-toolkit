import OrionKit
import SwiftUI

/// The bottom of the menu while GitHub has something newer (spec 0047), or a server runs another version than its
/// folder has (spec 0045).
struct ServerUpdates: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    /// What the question is about, kept while it is open: a click does what was shown.
    @State private var asked = AppModel.UpdatePlan()
    @State private var asking = false

    var body: some View {
        let plans = model.updatePlans, failed = model.failedUpgrades
        if model.upgrading != nil || !plans.isEmpty || !failed.isEmpty || !model.look.new.isEmpty || model.look.terminal != nil || model.look.terminalProblem != nil {
            VStack(alignment: .leading, spacing: 6) {
                Divider()
                NewVersionRow()
                if let id = model.upgrading, let entry = model.entry(id) {
                    Button { model.selection = .tool(id) } label: {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Updating \(entry.tool.name)…")
                        }
                    }
                    .buttonStyle(.plain)
                    .help("Show its output")
                } else {
                    ForEach(failed) { entry in
                        Button { model.selection = .tool(entry.id) } label: {
                            Label("\(entry.tool.name) was not updated", systemImage: "exclamationmark.triangle.fill")
                                .symbolRenderingMode(.multicolor)
                        }
                        .buttonStyle(.plain)
                        .help("Show its output")
                    }
                    if let problem = model.look.terminalProblem { WarningLine(text: problem) }
                    if model.look.terminal != nil {
                        Text("Updating in Terminal…").foregroundStyle(.secondary)
                    } else {
                        ForEach(plans, id: \.title) { plan in
                            Button {
                                if plan.asks { asked = plan; asking = true } else { model.updateAll(plan) }
                            } label: {
                                Label(plan.new.isEmpty ? String(plan.title.dropLast()) : plan.isTheApp ? "Get new version of the app" : "Get new version",
                                      systemImage: plan.new.isEmpty ? "arrow.triangle.2.circlepath" : "arrow.down.circle")
                                    .frame(maxWidth: .infinity)
                            }
                            .controlSize(.large)
                            .disabled(!plan.ids.isEmpty && plan.ids.allSatisfy { model.isBusy($0) })
                            .help(plan.help)
                        }
                    }
                }
            }
            .font(.callout)
            .padding(.horizontal, 10).padding(.bottom, 10)
            .confirmationDialog(asked.title, isPresented: $asking) {
                Button(asked.new.isEmpty ? "Update" : "Get") { model.updateAll(asked) }
                let pages = Set(asked.new.compactMap(\.page))
                if !pages.isEmpty { Button("Show What Changed") { for page in pages { openURL(page) } } }
            } message: {
                Text(asked.question)
            }
        }
    }
}

/// What GitHub has that is not on this Mac; a click shows what changed.
struct NewVersionRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL

    var body: some View {
        let new = model.look.new
        if !new.isEmpty {
            Button { for page in Set(new.compactMap(\.page)) { openURL(page) } } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Label(NewVersion.title(new), systemImage: "arrow.down.circle")
                    ForEach(new.filter { $0.byHand != nil }) { v in
                        Text("Update \(v.name) by hand. \(v.byHand ?? "")").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(new.map { "\($0.names.joined(separator: ", ")): GitHub has a newer version." }.joined(separator: "\n") + "\nClick to see what changed.")
        }
    }
}
