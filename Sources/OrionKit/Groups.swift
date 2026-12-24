import Foundation

/// The groups of the sidebar and of Home, in their order (spec 0041).
public enum ToolGroup: String, CaseIterable, Sendable, Identifiable {
    case servers, utilities, engines
    public var id: String { rawValue }
    public var title: String { rawValue.capitalized }

    /// A tool's group follows from its manifest. Engines run on this Mac but are not tools of the toolkit.
    public init(kind: ToolManifest.Kind) { self = kind == .server ? .servers : .utilities }
}

extension DiscoveredTool {
    /// Without a usable manifest, as the app's own list says; an unlisted tool is then a utility.
    public var group: ToolGroup {
        if let kind = manifest?.kind ?? known?.kind { return ToolGroup(kind: kind) }
        return .utilities
    }
}

/// How a tool is doing, from the least to the most in need of attention.
public enum StateLevel: Int, Comparable, Sendable {
    case absent, good, attention, problem
    public static func < (a: StateLevel, b: StateLevel) -> Bool { a.rawValue < b.rawValue }

    /// What a collapsed group shows. A tool that is not on this Mac is no problem: it does not hide
    /// that the others are fine.
    public static func worst(_ levels: [StateLevel]) -> StateLevel { levels.max() ?? .absent }
}

extension LMStudio {
    public var level: StateLevel {
        switch state {
        case .running: return .good
        case .notInstalled: return .absent
        default: return .attention
        }
    }
}
