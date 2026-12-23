import OrionKit
import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var model

    private let columns = [GridItem(.adaptive(minimum: Layout.cardWidth), spacing: 16)]

    var body: some View {
        StableScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Subtitle(text: "Your local tools for speech, images, decisions and benchmarks, all running on this Mac.")
                SystemRow()
                LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
                    ForEach(model.entries) { entry in
                        Button { model.selection = .tool(entry.id) } label: {
                            ToolCard(entry: entry, load: model.loads[entry.id], figures: model.models[entry.id]?.figures ?? [])
                        }
                        .buttonStyle(.plain)
                    }
                    Button { model.selection = .lmStudio } label: { LMStudioCard(studio: model.lmStudio) }
                        .buttonStyle(.plain)
                }
                if model.entries.isEmpty && !model.refreshing {
                    ContentUnavailableView("No tools yet", systemImage: "shippingbox",
                                           description: Text("Refresh to look for them."))
                }
                footer
            }
            .padding(.bottom, 24).padding(.top, 4)  // same gap above and below the subtitle
        }
        // The title bar keeps one look, as on the tool pages: no background that comes and goes
        // with the mouse or the scroll position.
    }

    /// When things were read and how often, in one line (it replaced the line in the system box).
    private var footer: some View {
        var tools = "Tools checked " + (model.lastRefresh?.formatted(date: .omitted, time: .shortened) ?? "—")
        tools += model.statusRate.seconds == nil ? ", by hand" : ", updated every \(model.statusRate.title)"
        let mac = model.systemRate.seconds == nil
            ? "Mac figures read by hand" : "Mac figures updated every \(model.systemRate.title)"
        return Text([tools, mac, "⌘R to check now"].joined(separator: " · "))
            .font(.footnote).foregroundStyle(.tertiary)
    }
}

/// The whole Mac: memory, CPU, GPU, swap, heat (spec 0009).
struct SystemRow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let s = model.system
        Group {
            // A grid, not a row: the figures wrap when the window is narrow instead of
            // pushing the sidebar out of view.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 16, alignment: .topLeading)],
                      alignment: .leading, spacing: 12) {
                let used = Fmt.gbOf(s?.memoryUsed, s?.memoryTotal)
                Figure(label: "Memory used", value: used.value, small: used.small)
                // Memory pressure colours the free memory; the tooltip says why.
                Figure(label: "Memory free", value: Fmt.gb(s?.memoryAvailable),
                       tint: s?.pressure == .normal ? nil : s?.pressure?.color)
                    .help(s?.pressure.map(\.explanation) ?? "")
                Figure(label: "LLM Memory", value: model.llmMemory.map { Fmt.gb($0) } ?? "—")
                    .help(model.llmEngines.isEmpty ? "No local LLM engine reported by the tools."
                          : "Memory used now by \(model.llmEngines.joined(separator: ", ")), models included.")
                Figure(label: "CPU", value: Fmt.percent(s?.cpu))
                Figure(label: "GPU", value: Fmt.percent(s?.gpu))
                let swap = Fmt.gbOf(s?.swapUsed, s?.swapTotal)
                Figure(label: "Swap", value: swap.value, small: swap.small)
                let disk = Fmt.gbOf(s?.diskFree, s?.diskTotal)
                Figure(label: "Disk free", value: disk.value, small: disk.small)
                Figure(label: "Heat", value: s.map { Fmt.thermal($0.thermal) } ?? "—",
                       tint: s.map { $0.thermal == .nominal ? nil : .orange } ?? nil)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }
}

struct ToolCard: View {
    @Environment(AppModel.self) private var model
    let entry: ToolEntry
    let load: ToolLoad?
    /// The tool's own figures from `models list` (spec 0011).
    let figures: [ToolModels.Figure]

    var body: some View {
        let summary = ToolSummary(entry: entry, installing: model.isInstalling(entry.id))
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: entry.tool.known?.symbol ?? "shippingbox")
                    .font(.title2).foregroundStyle(.tint).frame(width: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.tool.name).font(.headline)
                    Text(entry.tool.summary).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    StateDot(entry: entry)
                    Text(summary.headline).font(.callout).lineLimit(1).truncationMode(.tail)
                }
                Text(Fmt.load(load, figures: figures) ?? "—").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help(figures.compactMap(\.help).joined(separator: "\n"))
                    .lineLimit(1).padding(.leading, 14)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 132, maxHeight: 132, alignment: .topLeading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .help(summary.headline)
    }
}
