import OrionKit
import SwiftUI

/// How figures are written, the same everywhere. A missing figure is "—".
enum Fmt {
    static func gb(_ bytes: UInt64?) -> String {
        guard let bytes else { return "—" }
        let g = Double(bytes) / 1_073_741_824
        return g >= 10 ? String(format: "%.0f GB", g) : String(format: "%.1f GB", g)
    }

    /// "50 GB" and "of 64": a part of a whole, both in GB, with the same precision:
    /// the part with its unit in the large font, and "of 64" small after it.
    static func gbOf(_ part: UInt64?, _ whole: UInt64?) -> (value: String, small: String?) {
        guard let part else { return ("—", nil) }
        let g = 1_073_741_824.0
        let f = (Double(whole ?? part) / g) >= 10 ? "%.0f" : "%.1f"
        return (String(format: f, Double(part) / g) + " GB", whole.map { "of " + String(format: f, Double($0) / g) })
    }

    static func percent(_ fraction: Double?) -> String {
        guard let fraction else { return "—" }
        return "\(Int((fraction * 100).rounded())) %"
    }

    static func uptime(since date: Date?) -> String {
        guard let date else { return "—" }
        let f = DateComponentsFormatter()
        f.allowedUnits = [.day, .hour, .minute]
        f.unitsStyle = .abbreviated
        f.maximumUnitCount = 2
        return f.string(from: date, to: Date()) ?? "—"
    }

    static func thermal(_ t: ProcessInfo.ThermalState) -> String {
        switch t {
        case .nominal: return "Normal"
        case .fair: return "Warm"
        case .serious: return "Hot"
        case .critical: return "Critical"
        @unknown default: return "—"
        }
    }

    /// A tool's own load in one line for its card: "0.1 GB · CPU 0 %". Engines are left out:
    /// they are shared, and Home's "LLM Memory" already shows them.
    static func load(_ load: ToolLoad?, figures: [ToolModels.Figure] = []) -> String? {
        var parts: [String] = []
        if let own = load?.own { parts.append("\(gb(own.footprint)) · CPU \(percent(own.cpu))") }
        parts += figures.map { "\($0.label) \($0.value.prefix(1).lowercased() + $0.value.dropFirst())" }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// One small figure with its label, used in the system row and the tool strip.
struct Figure: View {
    let label: String
    let value: String
    /// Written small after the value: "50 GB of 64" with "of 64" small.
    var small: String? = nil
    var detail: String? = nil
    var tint: Color? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            figure.font(.title3.monospacedDigit().weight(.semibold)).foregroundStyle(tint ?? .primary)
                .lineLimit(1)
            if let detail { Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var figure: Text {
        var text = Text(value)
        if let small {
            text = Text("\(text) \(Text(small).font(.caption.monospacedDigit()).foregroundStyle(.secondary))")
        }
        return text
    }
}

extension SystemSnapshot.Pressure {
    var title: String { rawValue.capitalized }
    var explanation: String {
        switch self {
        case .normal: return "Memory pressure is normal: there is room for more."
        case .warning: return "Memory pressure is high (orange): macOS is compressing memory and may swap. Loading another model may slow things down."
        case .critical: return "Memory pressure is critical (red): macOS is short of memory. Unload a model or quit an app."
        }
    }
    var color: Color { self == .normal ? .green : self == .warning ? .orange : .red }
}

/// The title in the window's title bar: symbol and name only (spec 0009 AC1).
struct TitleBar: View {
    let symbol: String
    let title: String

    var body: some View {
        HStack(spacing: 8) {
            // A fixed width, so the name starts at the same place whatever the symbol.
            Image(systemName: symbol).foregroundStyle(.tint).frame(width: 22)
            Text(title)
        }
        .font(.title3.weight(.semibold))  // the size the window title "Home" had
        .fixedSize()
        .allowsHitTesting(false)  // the title bar stays a place to drag the window
    }
}

/// The line just below the title bar, at the size the old subtitle had.
struct Subtitle: View {
    let text: String
    var body: some View {
        Text(text).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
    }
}


/// Widths shared by the pages. A Home card is as wide as in the default window with two columns;
/// the window can be as narrow as one card and its margins, and Home then shows one column.
enum Layout {
    static let cardWidth: CGFloat = 313
    static let margin: CGFloat = 24
    /// The sidebar's usual width and the window width it needs beside one card.
    static let sidebar: CGFloat = 210
    static var withSidebar: CGFloat { sidebar + cardWidth + 2 * margin }
    /// The window the app opens in: landscape, two Home cards wide beside the sidebar.
    static let openWidth: CGFloat = 900
    static let openHeight: CGFloat = 620
}

/// A vertical scroll view with the page's side margins, whose boxes keep their width whether or
/// not a scroll bar shows, whose scroll bar follows the macOS setting, and whose content is frosted
/// under the title bar.
/// The boxes' width comes from the scroll view's own width (which a scroll bar does not change),
/// never from the room left beside the bar: a classic bar ("Always", or "Automatically" with a
/// mouse) that appears or goes away while the details open or close then sits in the right margin
/// and moves nothing, not even for a frame. Overlay bars take no room at all.
struct StableScrollView<Content: View>: View {
    var margin: CGFloat = Layout.margin
    /// The content is at least as tall as the window, so a part of it can take the room left over.
    var fills = false
    @ViewBuilder let content: Content
    @State private var scrolled = false

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                content
                    .frame(width: max(0, geo.size.width - 2 * margin), alignment: .leading)
                    .frame(minHeight: fills ? geo.size.height : nil, alignment: .top)
                    .padding(.leading, margin)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            // Content scrolled under the title bar goes behind Liquid Glass, never shown as is; at
            // the top, with nothing under it, the title bar stays clear. Glass, because macOS
            // applies its transparency settings to it (the Liquid Glass slider, Reduce
            // Transparency), while the system's own edge effect ignores the slider when hard and
            // does not blur at the clear end when soft or automatic.
            .scrollEdgeEffectStyle(nil, for: .top)
            .overlay(alignment: .top) {
                if scrolled {
                    Color.clear
                        .glassEffect(.regular, in: .rect)
                        .frame(height: geo.safeAreaInsets.top)
                        .offset(y: -geo.safeAreaInsets.top)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 1 } action: { _, now in
                scrolled = now
            }
        }
    }
}
