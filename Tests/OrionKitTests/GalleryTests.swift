import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import OrionKit

struct GalleryTests {
    /// A real PNG that says nothing about itself.
    static func png(_ url: URL, width: Int = 6, height: Int = 4) throws {
        let c = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let image = try #require(c.makeImage())
        let out = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(out, image, nil)
        #expect(CGImageDestinationFinalize(out))
    }

    @Test func listsImagesNewestFirst() throws {
        let t = try TempFolder()
        for n in ["20261221-170605-a-lighthouse-ea83.png", "20261222-165416-a-beagle-e7d1.png",
                  "20261222-165416-a-cat-0001.png", "notes.txt", ".hidden.png"] { try t.file("images/\(n)", "x") }
        try t.folder("images/folder.png")
        try FileManager.default.createSymbolicLink(at: t.url.appendingPathComponent("images/link.png"),
                                                   withDestinationURL: t.url.appendingPathComponent("images/notes.txt"))
        let found = try Gallery.list(t.url.appendingPathComponent("images"))
        #expect(found.map(\.title) == ["A cat", "A beagle", "A lighthouse"])
        #expect(try Gallery.list(t.url.appendingPathComponent("not-there")).isEmpty)
        try t.file("file", "x")
        #expect(throws: (any Error).self) { try Gallery.list(t.url.appendingPathComponent("file")) }
    }

    @Test func titlesComeFromTheName() {
        #expect(Gallery.title("20261221-170605-a-small-red-lighthouse-ea83") == "A small red lighthouse")
        #expect(Gallery.title("Holiday 2026") == "Holiday 2026")
        #expect(Gallery.dateInName("20261341-170605-x-ea83.png") == nil)
    }

    /// 6 × 4 pixels, saved by the image server's own code path (Pillow), with `save_prompt` on.
    static let fromTheServer = "iVBORw0KGgoAAAANSUhEUgAAAAYAAAAECAIAAAAiZtkUAAAAG3RFWHRTb2Z0d2FyZQBpbWFnZS1zZXJ2ZXIgMC4yLjBzZsGYAAAANXRFWHRTb3VyY2UAQUktZ2VuZXJhdGVkOyBtb2RlbCBvcmcvei1xOCwgc2VlZCAxMiwgOSBzdGVwc6A9frQAAAAlaVRYdERlc2NyaXB0aW9uAAAAAABVbiByZW5hcmQsIMKrIHJvdXggwrt8awCAAAAADElEQVR4nGNgoB4AAABMAAFObwhsAAAAAElFTkSuQmCC"

    @Test func readsWhatTheFileSays() throws {
        let t = try TempFolder()
        let a = t.url.appendingPathComponent("a.png"), b = t.url.appendingPathComponent("b.png")
        try #require(Data(base64Encoded: Self.fromTheServer)).write(to: a)
        try Self.png(b)
        let f = try #require(Gallery.facts(a))
        #expect(f.width == 6 && f.height == 4 && f.model == "org/z-q8" && f.seed == "12")
        #expect(f.prompt == "Un renard, « roux »")
        let g = try #require(Gallery.facts(b))
        #expect(g.prompt == nil && g.model == nil && g.seed == nil)
        #expect(Gallery.facts(try t.file("c.png", "not an image")) == nil)
        #expect(Gallery.thumbnail(a, side: 10) != nil)
        #expect(Gallery.thumbnail(t.url.appendingPathComponent("c.png"), side: 10) == nil)
    }

    @Test func puttingBackNeverReplacesAFile() throws {
        let t = try TempFolder()
        let trashed = try t.file("trash/a.png", "old"), place = t.url.appendingPathComponent("a.png")
        try Gallery.putBack(trashed, to: place)
        #expect(try String(contentsOf: place, encoding: .utf8) == "old")
        let again = try t.file("trash/a.png", "older")
        #expect(throws: (any Error).self) { try Gallery.putBack(again, to: place) }
        #expect(try String(contentsOf: place, encoding: .utf8) == "old")
    }

    @Test func theAppsOwnFolderComesFirst() throws {
        let c = try JSONDecoder().decode(ToolConfig.self, from: Data(#"{"files":[],"settings":{},"saves_to":{"folder":"/all","clients":{"orion-toolkit":"/mine"}}}"#.utf8))
        #expect(c.folder(for: "orion-toolkit")?.path == "/mine" && c.folder(for: "other")?.path == "/all")
        let none = try JSONDecoder().decode(ToolConfig.self, from: Data(#"{"files":[],"settings":{}}"#.utf8))
        #expect(none.folder(for: "orion-toolkit") == nil && none.keys == nil)
    }

    @Test func toolsThatTakeAnImageAreFoundByTheirSchema() throws {
        func tool(_ props: String) throws -> MCPTool { MCPTool(name: "x", inputSchema: try JSONValue.parse(#"{"properties":\#(props)}"#)) }
        #expect(FormBuilder.imageField(try tool(#"{"prompt":{"type":"string"},"images":{"type":"array","items":{"type":"string"}}}"#))?.name == "images")
        #expect(FormBuilder.imageField(try tool(#"{"image":{"type":"string"}}"#))?.name == "image")
        #expect(FormBuilder.imageField(try tool(#"{"prompt":{"type":"string"},"image":{"type":"boolean"}}"#)) == nil)
    }
}
