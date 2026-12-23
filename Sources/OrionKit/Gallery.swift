import CoreGraphics
import Foundation
import ImageIO

/// An image in a tool's folder (spec 0017).
public struct GalleryImage: Sendable, Equatable, Identifiable {
    public let url: URL
    public let date: Date
    public let bytes: Int
    public var id: URL { url }
    public init(url: URL, date: Date, bytes: Int) { self.url = url; self.date = date; self.bytes = bytes }
    /// A title from the file's name, for the grid.
    public var title: String { Gallery.title(url.deletingPathExtension().lastPathComponent) }
}

/// What an image file says about itself.
public struct ImageFacts: Sendable, Equatable {
    public var width = 0
    public var height = 0
    /// The prompt, when the tool wrote it into the file.
    public var prompt: String?
    /// The model's repository, as the tool wrote it.
    public var model: String?
    public var seed: String?
    public init() {}
}

public enum Gallery {
    static let extensions: Set<String> = ["png", "jpg", "jpeg", "webp", "heic"]

    /// The images in a folder, newest first. Empty when the folder is not there yet. Links and
    /// folders inside it are left out.
    public static func list(_ folder: URL) throws -> [GalleryImage] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]
        let files: [URL]
        do {
            files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys),
                                                                options: .skipsHiddenFiles)
        } catch CocoaError.fileReadNoSuchFile { return [] }
        return files.filter { extensions.contains($0.pathExtension.lowercased()) }.compactMap { url in
            guard let v = try? url.resourceValues(forKeys: keys), v.isRegularFile == true else { return nil }
            return GalleryImage(url: url, date: dateInName(url.lastPathComponent) ?? v.contentModificationDate ?? .distantPast,
                                bytes: v.fileSize ?? 0)
        }.sorted { ($0.date, $0.url.lastPathComponent) > ($1.date, $1.url.lastPathComponent) }
    }

    /// `20261219-140533-…`: when it was made, which copying the file does not change.
    static func dateInName(_ name: String) -> Date? {
        guard let r = name.range(of: #"^[0-9]{8}-[0-9]{6}(?=-)"#, options: .regularExpression) else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMdd-HHmmss"; f.isLenient = false
        return f.date(from: String(name[r]))
    }

    /// `20261219-140533-a-red-fox-3f9a` → "A red fox". Another name is kept as it is.
    static func title(_ name: String) -> String {
        guard let r = name.range(of: #"^[0-9]{8}-[0-9]{6}-.+-[0-9a-f]{4}$"#, options: .regularExpression), r == name.startIndex..<name.endIndex
        else { return name }
        let words = name.dropFirst(16).dropLast(5).replacingOccurrences(of: "-", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    public static func facts(_ url: URL) -> ImageFacts? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int else { return nil }
        var f = ImageFacts()
        // A photo taken on its side is shown upright.
        let turned = (p[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        (f.width, f.height) = turned ? (h, w) : (w, h)
        let png = p[kCGImagePropertyPNGDictionary] as? [CFString: Any]
        if let s = png?[kCGImagePropertyPNGDescription] as? String, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { f.prompt = s }
        if let made = png?[kCGImagePropertyPNGSource] as? String { (f.model, f.seed) = madeWith(made) }
        return f
    }

    /// "AI-generated; model org/name, seed 7, 9 steps"
    static func madeWith(_ s: String) -> (model: String?, seed: String?) {
        func after(_ word: String) -> String? {
            guard let r = s.range(of: #"\b\#(word) [^\s,;]+"#, options: .regularExpression) else { return nil }
            return String(s[r].dropFirst(word.count + 1))
        }
        return (after("model"), after("seed"))
    }

    /// A small version, upright, no larger than `side` points at twice the pixels; nil when unreadable.
    public static func thumbnail(_ url: URL, side: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: side * 2] as CFDictionary)
    }

    /// Moves an image to the Trash and says where it went, for `putBack`.
    public static func trash(_ url: URL) throws -> URL? {
        var there: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &there)
        return there as URL?
    }

    /// Never over a file that has taken its place meanwhile: moving fails then.
    public static func putBack(_ trashed: URL, to url: URL) throws {
        try FileManager.default.moveItem(at: trashed, to: url)
    }
}
