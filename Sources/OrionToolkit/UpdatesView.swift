import OrionKit
import SwiftUI

/// Shows the tool's log, followed until it is closed or the page is left (spec 0024).
struct LogButton: View {
    @Environment(AppModel.self) private var model
    let entry: ToolEntry

    var body: some View {
        let log = model.logs[entry.id]
        Button(log == nil ? "Show log" : "Hide log") { log == nil ? model.openLog(entry.id) : model.closeLog(entry.id) }
            .onDisappear { model.closeLog(entry.id) }
    }
}

struct LogOutput: View {
    @Environment(AppModel.self) private var model
    let entry: ToolEntry

    var body: some View {
        if let log = model.logs[entry.id] {
            VStack(alignment: .leading, spacing: 8) {
                if let failure = log.failure {
                    Label(failure, systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor).font(.callout)
                } else if log.lines.isEmpty {
                    Text("The log is empty so far.").font(.callout).foregroundStyle(.secondary)
                }
                OutputLines(lines: log.lines)
            }
        }
    }
}

/// Checking for updates, installing them, and the weekly one (spec 0024).
struct UpdateSection: View {
    @Environment(AppModel.self) private var model
    let entry: ToolEntry
    let manifest: ToolManifest
    @State private var asking = false
    @State private var askingBack = false

    private var id: String { entry.id }

    var body: some View {
        let info = model.updates[id] ?? UpdateInfo()
        let run = model.longRuns[id].flatMap { $0.kind == .update ? $0 : nil }
        VStack(alignment: .leading, spacing: 8) {
            Text("Updates").font(.headline)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { lastRun(info.auto).lineLimit(1); Spacer(); buttons(info) }
                VStack(alignment: .leading, spacing: 8) { lastRun(info.auto); HStack(spacing: 10) { buttons(info) } }
            }
            if let problem = info.checkProblem { warning(problem) }
            if let check = info.check { CheckResult(check: check) }
            if manifest.has("autoupdate") {
                if let auto = info.auto { WeeklyUpdate(id: id, auto: auto, busy: info.autoBusy) }
                if let problem = info.autoProblem { warning(problem) }
            }
            if let run { LongRunBox(run: run, title: (info.goingBack ? "Changing the version of " : "Updating ") + entry.tool.name) { model.stopLong(id) } close: { model.closeLong(id) } }
        }
        .task(id: id) { await model.loadAutoUpdate(id) }
        .confirmationDialog("Update \(entry.tool.name)?", isPresented: $asking) {
            Button("Update") { model.installUpdate(id) }
        } message: {
            Text("\(entry.tool.name) restarts at the end. If anything fails, the previous versions come back."
                 + cutOff)
        }
    }

    private var cutOff: String {
        model.runningTool(id) != nil || model.runningCommand(id) != nil ? " The job running now would be cut off." : ""
    }

    @ViewBuilder private func buttons(_ info: UpdateInfo) -> some View {
        if manifest.has("update.back"), let previous = info.auto?.previous {
            Button(previous.action + "…") { askingBack = true }
                .disabled(info.checking || model.isBusy(id))
                .confirmationDialog(previous.action + "?", isPresented: $askingBack) {
                    Button(previous.action) { model.installUpdate(id, back: true) }
                } message: {
                    Text(previous.effect(on: entry.tool.name, weekly: info.auto?.enabled == true) + cutOff)
                }
        }
        if info.checking { ProgressView().controlSize(.small) }
        Button("Check for updates") { model.checkUpdates(id) }.disabled(info.checking || model.isBusy(id))
        Button("Update…") { asking = true }.disabled(info.checking || model.isBusy(id))
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor).font(.callout)
    }

    @ViewBuilder private func lastRun(_ auto: AutoUpdate?) -> some View {
        if let last = auto?.last {
            let when = last.date.map { $0.formatted(.relative(presentation: .named)) } ?? last.finished
            Label("\(last.sentence), \(when)", systemImage: last.ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(last.ok ? .green : .orange)
                .help(last.error ?? "The last update")
        } else if auto != nil {
            Text("Never updated").foregroundStyle(.secondary)
        }
    }
}

/// What an update would change, and what is still too young.
struct CheckResult: View {
    let check: UpdateCheck
    @State private var showWaiting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if check.upToDate { Label("Everything is up to date.", systemImage: "checkmark.circle").font(.callout) }
            if let note = check.note { Text(note).font(.callout) }
            ForEach(check.problems ?? [], id: \.self) { p in
                Label(p, systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor).font(.callout)
            }
            if !check.changes.isEmpty {
                Text("Ready to install").font(.callout.weight(.medium))
                list(check.changes)
            }
            if !check.waiting.isEmpty {
                // Nothing to do about these, so they are one line until opened.
                DisclosureGroup("\(check.waiting.count) wait: newer than 7 days, or tied to one that is", isExpanded: $showWaiting) {
                    list(check.waiting).padding(.top, 4)
                }
                .font(.callout)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func list(_ items: [UpdateCheck.Change]) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 2) {
            ForEach(items, id: \.self) { c in
                GridRow {
                    Text(c.name).lineLimit(1).truncationMode(.middle)
                    Text(c.versions).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .font(.callout).textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The switch for the weekly update, with its day and time.
struct WeeklyUpdate: View {
    @Environment(AppModel.self) private var model
    let id: String
    let auto: AutoUpdate
    let busy: Bool
    @State private var day = "sun"
    @State private var time = Date()

    var body: some View {
        HStack(spacing: 10) {
            Toggle("Update every week", isOn: Binding(get: { auto.enabled }, set: { on in
                model.setAutoUpdate(id, weekday: on ? day : nil, time: clock)
            }))
            .toggleStyle(.checkbox)
            if auto.enabled {
                Picker("Day", selection: $day) { ForEach(AutoUpdate.days, id: \.0) { Text($0.1).tag($0.0) } }
                    .labelsHidden().fixedSize()
                DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute).labelsHidden().fixedSize()
            }
            if busy { ProgressView().controlSize(.small) }
        }
        .disabled(busy)
        .onChange(of: auto, initial: true) { read() }
        // Applied once the day and time have been left alone for a moment, not at every click.
        .task(id: "\(day) \(clock)") {
            guard auto.enabled, day != auto.weekday || clock != auto.time else { return }
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            model.setAutoUpdate(id, weekday: day, time: clock)
        }
    }

    private var clock: String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: time)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    private func read() {
        day = auto.weekday ?? "sun"
        let parts = (auto.time ?? "03:00").split(separator: ":").compactMap { Int($0) }
        time = Calendar.current.date(bySettingHour: parts.first ?? 3, minute: parts.count > 1 ? parts[1] : 0, second: 0, of: Date()) ?? Date()
    }
}
