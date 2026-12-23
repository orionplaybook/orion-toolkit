import AppKit
import OrionKit
import SwiftUI

extension EnvironmentValues {
    /// The tool whose page this is, for what its results offer next.
    @Entry var toolID: String?
}

/// The images a tool has saved, newest first; one opens large in their place (spec 0017).
struct GalleryView: View {
    @Environment(AppModel.self) private var model
    let entry: ToolEntry

    var body: some View {
        let g = model.galleries[entry.id] ?? GalleryState()
        Card(fills: true) {
            if let open = g.open, let image = g.images?.first(where: { $0.url == open }) {
                OpenImage(id: entry.id, image: image)
            } else {
                grid(g)
            }
        }
        .task(id: entry.id) { await model.watchGallery(entry.id) }
    }

    @ViewBuilder private func grid(_ g: GalleryState) -> some View {
        HStack(spacing: 10) {
            Label("Gallery", systemImage: "photo.on.rectangle.angled").font(.headline)
            if let n = g.images?.count, n > 0 { Text("\(n)").foregroundStyle(.secondary) }
            Spacer()
            TrashUndo(id: entry.id)
            if let folder = g.folder, g.images?.isEmpty == false {
                Button("Show in Finder") { NSWorkspace.shared.open(folder) }.buttonStyle(.link)
            }
        }
        if let problem = g.problem {
            Label(problem, systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
        } else if let images = g.images {
            if images.isEmpty {
                ContentUnavailableView("No images yet", systemImage: "photo")
                    .frame(maxWidth: .infinity, minHeight: 200, maxHeight: .infinity)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                    ForEach(images) { image in
                        Button { model.galleries[entry.id]?.open = image.url } label: { Thumbnail(image: image) }
                            .buttonStyle(.plain)
                            .help(image.title)
                            .accessibilityLabel(image.title)
                            .draggable(image.url)
                            .contextMenu { ImageActions(id: entry.id, url: image.url) }
                    }
                }
            }
        } else {
            ProgressView().controlSize(.small)
        }
    }
}

/// Said once, after an image went to the Trash.
private struct TrashUndo: View {
    @Environment(AppModel.self) private var model
    let id: String

    var body: some View {
        if let why = model.galleries[id]?.failure {
            Label(why, systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor).font(.callout)
        } else if model.galleries[id]?.trashed != nil {
            Text("Moved to the Trash").font(.callout).foregroundStyle(.secondary)
            Button("Undo") { model.undoTrash(id) }.buttonStyle(.link)
        }
    }
}

/// One image, as large as the window allows, how it was made, and what to do with it.
private struct OpenImage: View {
    @Environment(AppModel.self) private var model
    let id: String
    let image: GalleryImage
    @State private var facts: ImageFacts?

    var body: some View {
        HStack(spacing: 10) {
            Button { model.galleries[id]?.open = nil } label: { Label("Gallery", systemImage: "chevron.left") }
                .keyboardShortcut(.cancelAction)
            Spacer()
            TrashUndo(id: id)
            ControlGroup {
                arrow("Newer", "chevron.left", -1, .leftArrow)
                arrow("Older", "chevron.right", 1, .rightArrow)
            }
            .fixedSize()
        }
        LoadedImage(url: image.url, side: 1200) { shown in
            Image(decorative: shown, scale: 2).resizable().scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .draggable(image.url)
                .contextMenu { ImageActions(id: id, url: image.url) }
        }
        .frame(maxWidth: .infinity, minHeight: 280, idealHeight: 280, maxHeight: .infinity)
        .accessibilityLabel(title)
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Text(line).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
        }
        HStack(spacing: 10) { ImageActions(id: id, url: image.url) }
            .task(id: image.url) {
                facts = nil
                let url = image.url
                facts = await Task.detached { Gallery.facts(url) }.value
            }
    }

    private var title: String { facts?.prompt ?? image.title }

    /// "1024 × 1024 · z-image · seed 7 · 21 December 2026 at 17:06"
    private var line: String {
        var parts: [String] = []
        if let f = facts { parts.append("\(f.width) × \(f.height)") }
        if let repo = facts?.model {
            // The name it has here; for a model removed since, the end of its repository's.
            parts.append(model.models[id]?.models.first { $0.repo == repo }?.name ?? repo.split(separator: "/").last.map(String.init) ?? repo)
        }
        if let seed = facts?.seed { parts.append("seed \(seed)") }
        parts.append(image.date.formatted(date: .long, time: .shortened))
        return parts.joined(separator: " · ")
    }

    private func arrow(_ name: String, _ symbol: String, _ step: Int, _ key: KeyEquivalent) -> some View {
        let to = model.neighbour(id, step)
        return Button { model.galleries[id]?.open = to } label: { Label(name, systemImage: symbol).labelStyle(.iconOnly) }
            .disabled(to == nil).help(name).keyboardShortcut(key, modifiers: [])
    }
}

/// What can be done with an image: buttons under an open one, a menu on a small one.
private struct ImageActions: View {
    @Environment(AppModel.self) private var model
    let id: String
    let url: URL

    var body: some View {
        ImageSteps(id: id, url: url)
        Button("Copy") {
            NSPasteboard.general.clearContents()
            // The file for the Finder and Mail, the picture for an editor.
            NSPasteboard.general.writeObjects([url as NSURL] + (NSImage(contentsOf: url).map { [$0] } ?? []))
        }
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        Button("Move to Trash") { model.trashImage(url, id) }
    }
}

/// "Edit" and "Upscale": the tool's other functions, with this image filled in.
struct ImageSteps: View {
    @Environment(AppModel.self) private var model
    let id: String
    let url: URL

    var body: some View {
        ForEach(model.imageSteps(id)) { step in
            Button(step.name) { model.use(url, in: step, on: id) }
        }
    }
}

/// A square cut from the middle of an image.
private struct Thumbnail: View {
    let image: GalleryImage

    var body: some View {
        Color.clear.aspectRatio(1, contentMode: .fit)
            .overlay {
                LoadedImage(url: image.url, side: 260) { Image(decorative: $0, scale: 2).resizable().scaledToFill() }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .contentShape(RoundedRectangle(cornerRadius: 8))
    }
}

/// An image read off the main thread at the size it is shown; small ones are kept for scrolling back.
private struct LoadedImage<Content: View>: View {
    let url: URL
    let side: Int
    @ViewBuilder let content: (CGImage) -> Content
    @State private var loaded: (url: URL, image: CGImage?)?

    var body: some View {
        ZStack {
            if let loaded, loaded.url == url {
                if let image = loaded.image { content(image) } else {
                    Rectangle().fill(.quaternary.opacity(0.5))
                        .overlay { Image(systemName: "photo.badge.exclamationmark").foregroundStyle(.secondary) }
                }
            } else { Rectangle().fill(.quaternary.opacity(0.5)) }
        }
        .task(id: url) {
            let url = url, side = side, key = "\(side) \(url.path)" as NSString
            if let kept = ThumbnailCache.shared.object(forKey: key) { loaded = (url, kept); return }
            let image = await Task.detached(priority: .userInitiated) { Gallery.thumbnail(url, side: side) }.value
            guard !Task.isCancelled else { return }
            if let image, side < 600 { ThumbnailCache.shared.setObject(image, forKey: key) }
            loaded = (url, image)
        }
    }
}

@MainActor private enum ThumbnailCache {
    static let shared: NSCache<NSString, CGImage> = { let c = NSCache<NSString, CGImage>(); c.countLimit = 400; return c }()
}
