import AppKit
import OrionKit
import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @State private var columns = NavigationSplitViewVisibility.all
    @State private var width: CGFloat = 0
    @State private var floatingOpen = false
    /// While the window is being set up at launch, a sidebar change is neither floating nor remembered.
    @State private var launching = true

    var body: some View {
        @Bindable var model = model
        NavigationSplitView(columnVisibility: $columns) {
            SidebarList()
            .navigationSplitViewColumnWidth(min: 190, ideal: Layout.sidebar)
        } detail: {
            // A light fade from one screen to the next: the screen is swapped inside a container
            // that animates the change.
            ZStack {
                Group {
                    switch model.selection {
                    case .tool(let id):
                        if let entry = model.entry(id) { ToolView(entry: entry) } else { HomeView() }
                    case .lmStudio: LMStudioView()
                    default:
                        HomeView()
                    }
                }
                .id(model.selection)
                .transition(.opacity)
            }
            .animation(.easeInOut(duration: 0.18), value: model.selection)
            .overlay(alignment: .leading) {
                if floatingOpen { FloatingSidebar { floatingOpen = false } }
            }
            .animation(.easeOut(duration: 0.2), value: floatingOpen)
            // On the detail column, so the title sits at its leading edge and the buttons at the right.
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    // Room from the sidebar's edge; with the sidebar hidden the default spacing is right.
                    title.padding(.leading, columns == .detailOnly ? 0 : 10)
                }
                    .sharedBackgroundVisibility(.hidden)
                ToolbarSpacer(.flexible)
                if let id = serviceToolID, let entry = model.entry(id) {
                    // Spec 0012: start, stop and restart in place of Refresh, left of the switch.
                    ToolbarItemGroup(placement: .primaryAction) {
                        ForEach(ServiceAction.allCases, id: \.self) { action in
                            ServiceButton(action: action, entry: entry)
                        }
                    }
                }
                if case .tool = model.selection {
                    ToolbarItem(placement: .primaryAction) {
                        Picker("Mode", selection: $model.advancedMode) {
                            Text("Default").tag(false)
                            Text("Advanced").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .help("Default: each job with its default settings. Advanced: every job and option. For every tool.")
                    }
                }
                if !onToolPage {  // Refresh on Home only; ⌘R works everywhere
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        model.refreshAllSoon()
                    } label: {
                        if model.refreshing { ProgressView().controlSize(.small) }
                        else { Label("Refresh", systemImage: "arrow.clockwise") }
                    }
                    .help("Look for the tools again and ask each for its status (⌘R)")
                }
                }
            }
        }
        .toolbar(removing: .title)
        // When the window has no room for the sidebar beside a page of minimum width (one card),
        // the sidebar closes and its button opens it floating over the page instead, the window
        // keeping its size. Choosing a page, or clicking the page, closes the floating sidebar.
        .onChange(of: columns) { _, now in
            if launching { return }
            if floating {
                if now != .detailOnly { columns = .detailOnly; floatingOpen.toggle() }
            } else if width > 0 {
                // Shown or hidden by the user beside the page: remembered for the next launch.
                // Closing it for a narrow window, or the floating sidebar, is not.
                UserDefaults.standard.set(now == .detailOnly, forKey: Self.sidebarHiddenKey)
            }
        }
        .onChange(of: model.selection) { floatingOpen = false }
        // The app always opens in a landscape window, with the sidebar shown or hidden as the user
        // last left it beside the page.
        .onAppear {
            DispatchQueue.main.async {
                Self.openLandscape()
                columns = UserDefaults.standard.bool(forKey: Self.sidebarHiddenKey) ? .detailOnly : .all
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { launching = false }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { new in
            let old = width
            width = new
            if new < Layout.withSidebar, old > 0, new < old, columns != .detailOnly {
                columns = .detailOnly
            }
            if new >= Layout.withSidebar {
                floatingOpen = false
                // Back from a narrow window: the sidebar as the user last left it beside the page.
                if old > 0, old < Layout.withSidebar, !launching {
                    columns = UserDefaults.standard.bool(forKey: Self.sidebarHiddenKey) ? .detailOnly : .all
                }
            }
        }
    }

    static let sidebarHiddenKey = "sidebarHidden"

    /// Makes the window landscape and wide enough for the sidebar beside the page, at its default
    /// size, keeping its top-left corner on its screen.
    private static func openLandscape() {
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) else { return }
        var frame = window.frame
        guard frame.width < Layout.openWidth || frame.height > frame.width else { return }
        let top = frame.maxY
        frame.size = NSSize(width: max(frame.width, Layout.openWidth), height: min(frame.height, Layout.openHeight))
        frame.origin.y = top - frame.height
        if let visible = window.screen?.visibleFrame {
            frame.origin.x = min(max(frame.minX, visible.minX), visible.maxX - frame.width)
            frame.origin.y = max(frame.minY, visible.minY)
        }
        window.setFrame(frame, display: true)
    }

    /// The selected tool when it runs as a service (its manifest lists `service`): its page
    /// shows start, stop and restart instead of Refresh.
    private var serviceToolID: String? {
        guard case .tool(let id) = model.selection, let e = model.entry(id),
              let manifest = e.tool.manifest, manifest.has("service") else { return nil }
        return id
    }

    private var onToolPage: Bool {
        if case .tool = model.selection { return true }
        return false
    }

    private var floating: Bool { width > 0 && width < Layout.withSidebar }

    @ViewBuilder private var title: some View {
        if case .tool(let id) = model.selection, let entry = model.entry(id) {
            TitleBar(symbol: entry.tool.known?.symbol ?? "shippingbox", title: entry.tool.name)
        } else if model.selection == .lmStudio {
            TitleBar(symbol: LMStudioApp.symbol, title: "LM Studio")
        } else {
            TitleBar(symbol: "house", title: "Orion Playbook Toolkit")
        }
    }
}

/// A small coloured dot: green running, orange needs something, grey not found.
struct StateDot: View {
    @Environment(AppModel.self) private var model
    let entry: ToolEntry

    var body: some View {
        if model.isInstalling(entry.id) {
            ProgressView().controlSize(.mini).help("Installing…")
        } else {
            dot
        }
    }

    private var dot: some View {
        Circle().fill(color).frame(width: 8, height: 8).help(ToolSummary(entry: entry, installing: model.isInstalling(entry.id)).headline)
    }

    private var color: Color {
        switch ToolSummary(entry: entry, installing: model.isInstalling(entry.id)).level {
        case .good: return .green
        case .attention: return .orange
        case .problem: return .red
        case .absent: return .secondary.opacity(0.5)
        }
    }
}

/// Home and the tools, as the sidebar lists them.
struct SidebarList: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var model = model
        List(selection: $model.selection) {
            Label("Home", systemImage: "house").tag(SidebarItem.home)
            Section("Tools") {
                ForEach(model.entries) { entry in
                    HStack {
                        Label(entry.tool.name, systemImage: entry.tool.known?.symbol ?? "shippingbox")
                        Spacer()
                        StateDot(entry: entry)
                    }
                    .tag(SidebarItem.tool(entry.id))
                }
            }
            Section("Engine") {
                HStack {
                    Label("LM Studio", systemImage: LMStudioApp.symbol)
                    Spacer()
                    LMStudioDot(studio: model.lmStudio)
                }
                .tag(SidebarItem.lmStudio)
            }
        }
        .listStyle(.sidebar)  // the same look in the floating sidebar as beside the page
    }
}

/// The sidebar floating over the page in a narrow window; clicking the page (not dimmed) closes it.
struct FloatingSidebar: View {
    let close: () -> Void
    var body: some View {
        ZStack(alignment: .leading) {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(perform: close)
            SidebarList()
                .scrollContentBackground(.hidden)
                .frame(width: Layout.sidebar)
                .frame(maxHeight: .infinity)
                .glassEffect(.regular, in: .rect(cornerRadius: 12))  // frosted, like the system sidebar
                .shadow(radius: 12)
                .padding(8)
        }
        .transition(.move(edge: .leading).combined(with: .opacity))
    }
}

/// One of start, stop and restart: clickable when it makes sense now, a small spinner while it runs.
struct ServiceButton: View {
    @Environment(AppModel.self) private var model
    let action: ServiceAction
    let entry: ToolEntry

    var body: some View {
        let help = action.help(entry.tool.name)
        Button {
            model.runService(action, entry.id)
        } label: {
            if model.serviceRunning[entry.id] == action {
                ProgressView().controlSize(.small)
            } else {
                Label(help, systemImage: action.symbol)
            }
        }
        .disabled(!model.serviceAvailability(entry.id).allows(action))
        .help(help)
        .accessibilityLabel(help)
    }
}
