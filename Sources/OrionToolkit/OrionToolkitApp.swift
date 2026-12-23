import AppKit
import SwiftUI

@main
struct OrionToolkitApp: App {
    @NSApplicationDelegateAdaptor(QuitQuestion.self) private var quitQuestion
    @State private var model = AppModel()

    init() {
        // Also a regular app with a Dock icon and menu bar when run from `swift run`.
        NSApplication.shared.setActivationPolicy(.regular)
    }

    var body: some Scene {
        WindowGroup("Orion Playbook Toolkit") {
            ContentView()
                .environment(model)
                .frame(minWidth: Layout.cardWidth + 2 * Layout.margin, minHeight: 560)  // one Home card wide, for portrait screens
                .task { model.start(); quitQuestion.model = model }
        }
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About Orion Playbook Toolkit") { About.show() }
            }
            CommandGroup(after: .toolbar) {
                Button("Refresh") { model.refreshAllSoon() }
                    .keyboardShortcut("r", modifiers: .command)
            }
        }
        Settings {
            SettingsView()
                .environment(model)
        }
    }
}

/// Asks before quitting stops an install, a download or an update halfway.
@MainActor final class QuitQuestion: NSObject, NSApplicationDelegate {
    weak var model: AppModel?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let running = model?.stoppedByQuitting, !running.isEmpty else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = running.joined(separator: "\n")
        alert.informativeText = "Quitting stops it before it is finished."
        alert.addButton(withTitle: "Keep Running")
        alert.addButton(withTitle: "Quit Anyway")
        return alert.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
    }
}

/// The standard About box, with the website and the repository (spec 0010).
enum About {
    static let website = URL(string: "https://www.orionplaybook.com")!
    static let repository = URL(string: "https://github.com/orionplaybook/orion-toolkit")!

    @MainActor static func show() {
        let credits = NSMutableAttributedString()
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let base: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: style,
        ]
        credits.append(NSAttributedString(string: "Local tools for speech, images, decisions and benchmarks.\nVibe-coded. Provided as is, without warranty.\n\n", attributes: base))
        for (title, url) in [("orionplaybook.com", website), ("github.com/orionplaybook/orion-toolkit", repository)] {
            var link = base
            link[.link] = url
            credits.append(NSAttributedString(string: title, attributes: link))
            credits.append(NSAttributedString(string: "\n", attributes: base))
        }
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
        NSApp.activate()
    }
}
