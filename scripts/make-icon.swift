// Builds Resources/AppIcon.icns from Resources/AppIcon.icon (the logo) and
// Resources/AppIconSmall.icon (the centre sphere, used at 16 and 32 points), spec 0010.
// Icon Composer's renderer draws edge to edge; this adds Apple's margin (824 of 1024) and a shadow.
// Run through scripts/make-icon.sh.
import AppKit

let args = CommandLine.arguments
let (ictool, resources, out) = (args[1], args[2], args[3])

func render(_ doc: String, pixels: Int) -> NSImage {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("icon-\(UUID().uuidString).png")
    let p = Process()
    p.executableURL = URL(fileURLWithPath: ictool)
    p.arguments = [doc, "--export-image", "--output-file", tmp.path, "--platform", "macOS",
                   "--rendition", "Default", "--width", "\(pixels)", "--height", "\(pixels)", "--scale", "1"]
    p.standardOutput = FileHandle.nullDevice
    try! p.run(); p.waitUntilExit()
    defer { try? FileManager.default.removeItem(at: tmp) }
    guard p.terminationStatus == 0, let image = NSImage(contentsOf: tmp) else { fatalError("could not render \(doc)") }
    return image
}

func icon(_ doc: String, size: Int) -> Data {
    let body = max(1, Int((Double(size) * 824 / 1024).rounded()))
    let art = render(doc, pixels: body * 2)  // drawn larger, then scaled down: cleaner edges
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
    shadow.shadowBlurRadius = CGFloat(size) * 10 / 1024
    shadow.shadowOffset = NSSize(width: 0, height: -CGFloat(size) * 10 / 1024)
    shadow.set()
    let inset = CGFloat(size - body) / 2
    art.draw(in: NSRect(x: inset, y: inset + CGFloat(size) * 6 / 1024, width: CGFloat(body), height: CGFloat(body)))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let iconset = URL(fileURLWithPath: out)
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
let large = resources + "/AppIcon.icon", small = resources + "/AppIconSmall.icon"
for (points, doc) in [(16, small), (32, small), (128, large), (256, large), (512, large)] {
    for scale in [1, 2] {
        let name = scale == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
        try! icon(doc, size: points * scale).write(to: iconset.appendingPathComponent(name))
    }
}
