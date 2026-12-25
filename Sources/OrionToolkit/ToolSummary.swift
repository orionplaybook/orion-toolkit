import OrionKit
import Foundation

/// One line and a level for a tool's state, shared by the sidebar, Home and the tool's page.
struct ToolSummary {
    typealias Level = StateLevel

    let headline: String
    let level: Level

    /// `access` is nil while it is not known: orange is only for something the user can do (spec 0051).
    init(entry: ToolEntry, installing: Bool, access: AccessState? = nil) {
        switch entry.tool.presence {
        case .notFound:
            (headline, level) = ("Not found on this Mac", .absent)
        case .savedFolderMissing:
            (headline, level) = ("The folder chosen for it is gone", .problem)
        case .noManifest:
            (headline, level) = ("Found, but needs an update to work with this app", .attention)
        case .unusable(_, let problem):
            switch problem {
            case .contractTooNew: (headline, level) = ("Needs a newer version of this app", .attention)
            case .contractTooOld: (headline, level) = ("Needs an update to work with this app", .attention)
            default: (headline, level) = ("Its description file has problems", .problem)
            }
        case .ready(_, _, false):
            (headline, level) = (installing ? "Installing…" : "Found, not installed yet", .attention)
        case .ready(_, let manifest, true):
            switch entry.status {
            case .notAsked, .loading:
                (headline, level) = ("Checking…", .attention)
            case .failed(let why):
                (headline, level) = (why, .problem)
            case .loaded(let s):
                // The tool's own one-line message (spec 0009), coloured by what it says.
                if manifest.has("setup"), let needed = s.setupNeeded {
                    (headline, level) = (needed, .attention)
                } else if manifest.kind == .server, s.running, manifest.has("tokens"), access == AccessState.none {
                    (headline, level) = ("Running, but the app has no access", .attention)
                } else if manifest.kind == .server, s.running, manifest.has("tokens"), access == .lostHere || access == .revokedThere {
                    (headline, level) = ("Running, but the app's access was lost", .attention)
                } else if manifest.kind == .cli || s.running {
                    (headline, level) = (s.message, .good)
                } else {
                    (headline, level) = (s.message, .attention)
                }
            }
        }
    }
}
