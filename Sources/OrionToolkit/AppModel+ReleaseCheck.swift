#if DEBUG
import Foundation
import OrionKit

/// For `scripts/release-check.sh --app` (spec 0044), which measures the memory between the two lines
/// this prints. Not in a release build.
extension AppModel {
    func changePagesIfAsked() async {
        guard let asked = ProcessInfo.processInfo.environment["ORION_PAGE_CHANGES"], let times = Int(asked) else { return }
        while entries.isEmpty || lastRefresh == nil { try? await Task.sleep(for: .milliseconds(200)) }
        let warmUp = 40
        let pages: [SidebarItem] = [.home] + entries.map { .tool($0.id) } + [.lmStudio]
        for i in 1...(warmUp + times) {
            selection = pages[i % pages.count]
            if i % 7 == 0 { advancedMode.toggle() }
            try? await Task.sleep(for: .milliseconds(120))
            if i == warmUp || i == warmUp + times {
                selection = .home
                try? await Task.sleep(for: .seconds(2))
                print("pages \(i)")
                fflush(stdout)
                try? await Task.sleep(for: .seconds(3))  // measured now
            }
        }
        try? await Task.sleep(for: .seconds(120))  // leaks looks at it, then ends it
    }
}
#endif
