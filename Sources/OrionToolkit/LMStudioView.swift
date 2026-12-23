import OrionKit
import SwiftUI

/// LM Studio's dot: green running, orange when a step is left, grey when it is not there.
struct LMStudioDot: View {
    let studio: LMStudio?
    var body: some View {
        Circle().fill(color).frame(width: 8, height: 8).help(studio?.headline ?? "Checking…")
    }
    private var color: Color {
        switch studio?.state {
        case .running?: return .green
        case .notInstalled?, nil: return .secondary.opacity(0.5)
        default: return .orange
        }
    }
}

/// LM Studio among the tools on Home (spec 0023).
struct LMStudioCard: View {
    let studio: LMStudio?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: LMStudioApp.symbol).font(.title2).foregroundStyle(.tint).frame(width: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text("LM Studio").font(.headline)
                    Text("Runs the language models that Decisions and Benchmark use.")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    LMStudioDot(studio: studio)
                    Text(studio?.headline ?? "Checking…").font(.callout).lineLimit(1)
                }
                Text(studio?.summary ?? "—").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .lineLimit(1).padding(.leading, 14)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 132, maxHeight: 132, alignment: .topLeading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
        .contentShape(RoundedRectangle(cornerRadius: 12))
    }
}

/// Its page: the next step, then the models in memory and on the disk.
struct LMStudioView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let studio = model.lmStudio
        let run = model.longRuns[AppModel.lmStudioID]
        StableScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Subtitle(text: "The language models that Decisions and Benchmark use. They are managed in LM Studio.")
                Card {
                    HStack(spacing: 10) {
                        LMStudioDot(studio: studio)
                        Text(headline(studio)).textSelection(.enabled)
                        Spacer()
                        switch studio?.state {
                        case .notInstalled?:
                            Link("Get LM Studio", destination: LMStudio.website).buttonStyle(.borderedProminent)
                        case .off?:
                            Button("Start the server") { model.startLMStudioServer() }
                                .buttonStyle(.borderedProminent).disabled(run?.running == true)
                            Button("Open LM Studio") { LMStudioApp.open() }
                        case nil: ProgressView().controlSize(.small)
                        default: Button("Open LM Studio") { LMStudioApp.open() }
                        }
                    }
                    if let run { LongRunBox(run: run, title: "Starting LM Studio's server") { model.stopLong(AppModel.lmStudioID) } close: { model.closeLong(AppModel.lmStudioID) } }
                }
                if let studio, case .running = studio.state {
                    ModelList(title: "In memory", symbol: "memorychip", models: studio.inMemory, total: studio.memory, empty: "No model is in memory.")
                }
                if let studio, !studio.onDisk.isEmpty {
                    ModelList(title: "On this Mac", symbol: "internaldrive", models: studio.onDisk,
                              total: studio.onDisk.reduce(0) { $0 + ($1.bytes ?? 0) }, empty: "")
                }
                ForEach(studio?.linked ?? []) { c in
                    ModelList(title: "On \(c.name)", symbol: "network", models: c.models, total: nil, empty: "")
                }
            }
            .padding(.bottom, 24).padding(.top, 5)
        }
    }

    private func headline(_ s: LMStudio?) -> String {
        if case .running(let port?)? = s?.state { return "Its server runs on port \(String(port))." }
        return s?.headline ?? "Checking…"
    }

    struct ModelList: View {
        let title: String
        let symbol: String
        let models: [LMStudio.Model]
        /// nil: not shown, as for another computer.
        let total: UInt64?
        let empty: String

        var body: some View {
            Card {
                HStack {
                    Label(title, systemImage: symbol).font(.headline)
                    Spacer()
                    if models.count > 1, let total { Text(Fmt.gb(total)).font(.callout.monospacedDigit()).foregroundStyle(.secondary) }
                }
                if models.isEmpty { Text(empty).foregroundStyle(.secondary) }
                ForEach(models) { m in
                    if m.id != models.first?.id { Divider() }
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(m.name).lineLimit(1).help(m.id)
                        if let t = m.type, t != "llm" { Text(t.capitalized).font(.callout).foregroundStyle(.secondary) }
                        Spacer(minLength: 8)
                        Text(Self.about(m)).font(.callout.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
        }

        static func about(_ m: LMStudio.Model) -> String {
            var parts: [String] = m.isLoaded ? ["in memory"] : []
            if let busy = m.busy { parts.append(busy ? "answering" : "idle") }
            if let c = m.context { parts.append("context \(c.formatted())") }
            if let t = m.lastUsed { parts.append("used \(t.formatted(.relative(presentation: .named)))") }
            parts.append(Fmt.gb(m.bytes))
            return parts.joined(separator: " · ")
        }
    }
}
