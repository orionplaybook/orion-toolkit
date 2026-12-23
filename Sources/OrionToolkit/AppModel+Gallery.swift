import AppKit
import OrionKit
import SwiftUI

/// The images a tool has saved for the app (spec 0017).
struct GalleryState: Equatable {
    var folder: URL?
    var images: [GalleryImage]?
    var problem: String?
    /// The image shown large.
    var open: URL?
    /// The last image moved to the Trash: where it was, and where it is.
    var trashed: Trashed?
    /// Why an action on an image did not work.
    var failure: String?

    struct Trashed: Equatable { let image: URL; let there: URL }
}

/// Something else a tool can do with an image: "Edit", "Upscale".
struct ImageStep: Identifiable {
    let name: String
    let tool: String
    let field: FormField
    var id: String { tool }
}

extension AppModel {
    /// Keeps a tool's gallery up to date while it is in sight. Ends when its task is cancelled.
    func watchGallery(_ id: String) async {
        guard let e = entry(id), case .ready(let folder, let manifest, true) = e.tool.presence else { return }
        let runner = CtlRunner(folder: folder, manifest: manifest)
        let result: Result<ToolConfig, Error> = await Self.run(runner, ["config"])
        guard !Task.isCancelled else { return }
        switch result {
        case .failure(let why):
            galleries[id, default: GalleryState()].problem = (why as? CtlError)?.sentence ?? why.localizedDescription
            return
        case .success(let config):
            guard let images = config.folder(for: AppAccess.consumer) else {
                galleries[id, default: GalleryState()].problem = "\(e.tool.name) did not say where it saves its images."
                return
            }
            if galleries[id]?.folder != images { galleries[id] = GalleryState(folder: images) }
        }
        while !Task.isCancelled {
            await readGallery(id)
            try? await Task.sleep(for: .seconds(2))
        }
    }

    func readGallery(_ id: String) async {
        guard let folder = galleries[id]?.folder else { return }
        let found = await Task.detached { Result { try Gallery.list(folder) } }.value
        guard !Task.isCancelled, var g = galleries[id], g.folder == folder else { return }
        switch found {
        case .success(let images):
            g.images = images; g.problem = nil
            if let open = g.open, !images.contains(where: { $0.url == open }) { g.open = nil }
        case .failure(let why):
            g.images = nil; g.open = nil; g.problem = "The images could not be read: \(why.localizedDescription)"
        }
        if g != galleries[id] { galleries[id] = g }
    }

    /// The image before (-1) or after (1) the open one, in the grid's order.
    func neighbour(_ id: String, _ step: Int) -> URL? {
        guard let g = galleries[id], let images = g.images, let i = images.firstIndex(where: { $0.url == g.open }),
              images.indices.contains(i + step) else { return nil }
        return images[i + step].url
    }

    func trashImage(_ url: URL, _ id: String) {
        let next = galleries[id]?.open == url ? neighbour(id, 1) ?? neighbour(id, -1) : galleries[id]?.open
        galleries[id]?.failure = nil
        do {
            let there = try Gallery.trash(url)
            galleries[id]?.trashed = there.map { .init(image: url, there: $0) }
            galleries[id]?.images?.removeAll { $0.url == url }
            galleries[id]?.open = next
        } catch { galleries[id]?.failure = "It could not be moved to the Trash: \(error.localizedDescription)" }
    }

    func undoTrash(_ id: String) {
        guard let t = galleries[id]?.trashed else { return }
        galleries[id]?.trashed = nil
        do { try Gallery.putBack(t.there, to: t.image) } catch {
            galleries[id]?.failure = "It could not be put back: \(error.localizedDescription)"
        }
        Task { await readGallery(id) }
    }

    /// What a running tool can do with an image, from its own schemas.
    func imageSteps(_ id: String) -> [ImageStep] {
        guard entry(id)?.loadedStatus?.running == true, let tools = mcpTools[id]?.tools else { return [] }
        let offered = tools.filter { !MCPJobs.isHelper($0, in: tools) }
        // The names the switch gives them, which depend on all of them.
        let names = FormBuilder.shortNames(offered.map(\.displayName))
        return zip(offered, names).compactMap { t, name in
            guard advancedMode || entry(id)?.tool.manifest?.mcp?.advanced?.contains(t.name) != true else { return nil }
            return FormBuilder.imageField(t).map { ImageStep(name: name, tool: t.name, field: $0) }
        }
    }

    /// Opens a tool's form with an image filled in; what was typed in its other fields stays.
    func use(_ image: URL, in step: ImageStep, on id: String) {
        var isList = false
        if case .list = step.field.kind { isList = true }
        mcpValues["\(id)/tool:\(step.tool)", default: [:]][step.field.name] = isList ? .list([image.path]) : .text(image.path)
        mcpSelected[id] = "tool:\(step.tool)"
    }
}
