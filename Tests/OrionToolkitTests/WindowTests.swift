import AppKit
import SwiftUI
import Testing
@testable import OrionToolkit

/// The Settings window can be made taller and wider (spec 0053).
@MainActor @Suite struct WindowTests {
    @Test func aWindowWithTheViewCanBeResized() {
        _ = NSApplication.shared
        let w = NSWindow(contentRect: .init(x: -4000, y: -4000, width: 640, height: 400), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        defer { w.close() }
        #expect(!w.styleMask.contains(.resizable))
        w.contentView = NSHostingView(rootView: Text("x").background(ResizableWindow(name: nil)))
        w.contentView?.layoutSubtreeIfNeeded()
        #expect(w.styleMask.contains(.resizable) && w.styleMask.contains(.closable))
    }
}
