import AppKit
import Foundation

/// The app's settings (spec 0010), kept between launches.
enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    @MainActor func apply() {
        switch self {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

/// How often something is read again; `nil` seconds means only by hand.
struct Rate: Hashable, Identifiable {
    let seconds: Double?
    var id: Double { seconds ?? 0 }

    var title: String {
        guard let s = seconds else { return "Manual" }
        if s < 1 { return String(format: "%.1f s", s) }
        if s < 60 { return "\(Int(s)) s" }
        return s == 60 ? "1 minute" : "\(Int(s / 60)) minutes"
    }

    static let systemChoices: [Rate] = [0.1, 1, 5, 15, 30, 60].map { Rate(seconds: $0) } + [Rate(seconds: nil)]
    static let statusChoices: [Rate] = [60, 300].map { Rate(seconds: $0) } + [Rate(seconds: nil)]
}

extension UserDefaults {
    /// A stored rate; 0 means manual, absent means the default.
    func rate(_ key: String, default value: Double) -> Rate {
        guard object(forKey: key) != nil else { return Rate(seconds: value) }
        let s = double(forKey: key)
        return Rate(seconds: s > 0 ? s : nil)
    }

    func setRate(_ rate: Rate, for key: String) { set(rate.seconds ?? 0, forKey: key) }
}
