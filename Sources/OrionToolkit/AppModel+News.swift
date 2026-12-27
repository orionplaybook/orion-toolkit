import AppKit
import Foundation
import OrionKit

/// Tells the owner what the clients of a tool schedule and publish (spec 0066).
extension AppModel {
    static let newsEvery = 60.0
    /// How long macOS may wait for the person's answer before the Activity tab says that nothing can be shown.
    static var newsPatience = 3.0
    private static let newsSeenKey = "newsSeen"

    /// Goes on while no window can be seen, unlike the other timers: that is when the owner needs it.
    func restartNewsTimer() {
        newsTimer?.cancel()
        newsTimer = nil
        guard tellsNews, notifier != nil else { return }
        newsTimer = Task { [weak self] in
            while !Task.isCancelled {
                if self?.lastRefresh != nil { await self?.readNews() }  // the tools are found by then
                guard let self else { return }
                let wait = self.lastRefresh == nil ? 1 : Self.newsEvery
                try? await Task.sleep(for: .seconds(wait))
            }
        }
    }

    /// Off and on again: what happened in between is not news any more.
    func tellsNewsChanged() {
        lookDefaults.set(tellsNews, forKey: "tellsNews")
        lookDefaults.removeObject(forKey: Self.newsSeenKey)
        restartNewsTimer()
    }

    private var newsSeen: [String: ActivityNews.Seen] {
        get { lookDefaults.data(forKey: Self.newsSeenKey).flatMap { try? JSONDecoder().decode([String: ActivityNews.Seen].self, from: $0) } ?? [:] }
        set { lookDefaults.set(try? JSONEncoder().encode(newValue), forKey: Self.newsSeenKey) }
    }

    /// Reads what each tool recorded, and shows what is new in it. One look at a time, which nothing cancels halfway.
    func readNews() async {
        guard let notifier, tellsNews, !readingNews else { return }
        readingNews = true
        defer { readingNews = false }
        await Task { @MainActor in
            for e in entries {
                guard let t = ready(e.id), AccountsPanel.hasActivity(t.manifest) else { continue }
                // Before the question of macOS, which can stay open for hours.
                if newsSeen[e.id] == nil { newsSeen[e.id] = .now() }
                let unanswered = newsAllowed == nil ? Task {
                    try await Task.sleep(for: .seconds(Self.newsPatience))
                    newsAllowed = false
                } : nil
                let allowed = await notifier.allowed()
                unanswered?.cancel()
                newsAllowed = allowed
                guard newsAllowed == true else { continue }  // what cannot be shown now is still news later
                let runner = CtlRunner(folder: t.folder, manifest: t.manifest, timeout: 30)
                let answer: Result<ToolActivity, Error> = await Self.run(runner, ToolActivity.published)
                guard tellsNews, case .success(let list) = answer, let seen = newsSeen[e.id] else { continue }
                let first = newsRead.insert(e.id).inserted
                let new = ActivityNews.new(in: list.entries, after: seen)
                if new.seen != seen { newsSeen[e.id] = new.seen }
                for message in ActivityNews.messages(new.entries, inOne: first || new.entries.count > ActivityNews.mostAtOnce) { notifier.show(message, tool: e.id) }
            }
        }.value
    }

    /// A click on a notification.
    func openActivity(_ id: String) {
        selection = .tool(id)
        mcpSelected[id] = AdvancedSection.Item.activity.key
        // Opening the running app again gives it a window when all were closed.
        if AppIdentity.isReal(), !NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) { NSWorkspace.shared.open(Bundle.main.bundleURL) }
        NSApp?.activate()
        Task { await loadActivity(id) }
    }
}
