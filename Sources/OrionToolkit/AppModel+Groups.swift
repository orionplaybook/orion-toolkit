import OrionKit
import SwiftUI

/// The groups and the search of spec 0041.
extension AppModel {
    enum Place: String { case sidebar, home }
    static let collapsedKey = "collapsedGroups"

    /// A group without a tool is not shown; LM Studio is always there, installed or not.
    var groups: [ToolGroup] { ToolGroup.allCases.filter { $0 == .engines || !entries(in: $0).isEmpty } }

    /// In the order of `entries`, which is alphabetical.
    func entries(in group: ToolGroup) -> [ToolEntry] { entries.filter { $0.tool.group == group } }

    func count(in group: ToolGroup) -> Int { group == .engines ? 1 : entries(in: group).count }

    func summary(_ e: ToolEntry) -> ToolSummary {
        ToolSummary(entry: e, installing: isInstalling(e.id), access: access[e.id]?.state)
    }

    func worst(in group: ToolGroup) -> StateLevel {
        if group == .engines { return lmStudio?.level ?? .absent }
        return .worst(entries(in: group).map { summary($0).level })
    }

    func isOpen(_ group: ToolGroup, in place: Place) -> Binding<Bool> {
        let key = "\(place.rawValue).\(group.rawValue)"
        return Binding { !self.collapsed.contains(key) } set: { self.setCollapsed(key, !$0) }
    }

    /// Every page, in the sidebar's order, with what is known of it now: nothing is asked for a search.
    private var searchPages: [SearchPage] {
        [.home] + groups.flatMap { group in
            group == .engines ? [.lmStudio] : entries(in: group).map { e in
                SearchPage(tool: e.tool, commands: (mcpTools[e.id]?.tools ?? []).map(\.name),
                           models: (models[e.id]?.models ?? []).map(\.name))
            }
        }
    }

    func searchResults(_ text: String) -> [SidebarItem] {
        SearchPage.find(text, in: searchPages).map { page in
            switch page.id {
            case SearchPage.home.id: return .home
            case SearchPage.lmStudio.id: return .lmStudio
            default: return .tool(page.id)
            }
        }
    }
}
