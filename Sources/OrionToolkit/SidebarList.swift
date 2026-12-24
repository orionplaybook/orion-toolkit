import OrionKit
import SwiftUI

/// The search, then Home and the groups of tools, as the sidebar lists them (spec 0041).
struct SidebarList: View {
    @Environment(AppModel.self) private var model
    /// ⌘F goes to this one: the sidebar that can be seen, beside the page or floating over it.
    let takesSearch: Bool
    @State private var text = ""
    @State private var picked = 0
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 0) {
            field
            if text.trimmingCharacters(in: .whitespaces).isEmpty { groups } else { results }
            ServerUpdates()
        }
        .task(id: "\(model.searchAsked) \(takesSearch)") {
            guard takesSearch, model.searchAsked > model.searchAnswered else { return }
            model.searchAnswered = model.searchAsked
            try? await Task.sleep(for: .milliseconds(60))  // once the sidebar is on screen
            typing = true
        }
    }

    private var field: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search", text: $text)
                .textFieldStyle(.plain)
                .focused($typing)
                .onChange(of: text) { picked = 0 }
                .onSubmit { open(picked) }
                .onKeyPress(.downArrow) { move(1) }
                .onKeyPress(.upArrow) { move(-1) }
                .onKeyPress(.escape) { end(); return .handled }
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 7))
        .help("Go to a page by its name or what it does (⌘F)")
        .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 4)
    }

    // MARK: Results

    private var found: [SidebarItem] { model.searchResults(text) }

    private var results: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                let found = found
                ForEach(Array(found.enumerated()), id: \.element) { i, item in
                    Button { open(i) } label: {
                        row(item)
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(i == picked ? AnyShapeStyle(.selection) : AnyShapeStyle(.clear),
                                        in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(i == picked ? .isSelected : [])
                }
                if found.isEmpty { 
                    Text("No page found").foregroundStyle(.secondary).padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 10).padding(.top, 4)
        }
    }

    private func move(_ step: Int) -> KeyPress.Result {
        guard !text.isEmpty else { return .ignored }
        picked = min(max(picked + step, 0), max(found.count - 1, 0))
        return .handled
    }

    private func open(_ i: Int) {
        let found = found
        guard found.indices.contains(i) else { return }
        model.selection = found[i]
        end()
    }

    private func end() {
        text = ""
        typing = false
        model.searchEnded += 1
    }

    // MARK: Groups

    private var groups: some View {
        // Closing the group of the page on screen takes its row away, not the page.
        List(selection: Binding { model.selection } set: { if let item = $0 { model.selection = item } }) {
            row(.home).tag(SidebarItem.home)
            ForEach(model.groups) { group in
                Section(isExpanded: model.isOpen(group, in: .sidebar)) {
                    if group == .engines {
                        row(.lmStudio).tag(SidebarItem.lmStudio)
                    } else {
                        ForEach(model.entries(in: group)) { entry in
                            row(.tool(entry.id)).tag(SidebarItem.tool(entry.id))
                        }
                    }
                } header: {
                    HStack(spacing: 6) {
                        Text(group.title)
                        if !model.isOpen(group, in: .sidebar).wrappedValue { ClosedGroup(group: group) }
                    }
                }
            }
        }
        .listStyle(.sidebar)  // the same look in the floating sidebar as beside the page
    }

    @ViewBuilder private func row(_ item: SidebarItem) -> some View {
        switch item {
        case .home:
            Label("Home", systemImage: "house")
        case .lmStudio:
            HStack {
                Label("LM Studio", systemImage: LMStudioApp.symbol)
                Spacer()
                LMStudioDot(studio: model.lmStudio)
            }
        case .tool(let id):
            if let entry = model.entry(id) {
                HStack {
                    Label(entry.tool.name, systemImage: entry.tool.known?.symbol ?? "shippingbox")
                    Spacer()
                    StateDot(entry: entry)
                }
            }
        }
    }
}

/// What a closed group still says: how many it holds and its worst state.
struct ClosedGroup: View {
    @Environment(AppModel.self) private var model
    let group: ToolGroup
    var body: some View {
        Text("\(model.count(in: group))").monospacedDigit().foregroundStyle(.secondary)
        LevelDot(level: model.worst(in: group))
    }
}
