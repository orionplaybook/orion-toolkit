import AppKit
import SwiftUI
import Testing
@testable import OrionKit
@testable import OrionToolkit

@MainActor @Observable private final class DecisionStore { var questions = [Question()] }

/// Typing in the middle of a text stays there. The forms once gave a text box the text from before the
/// keystroke, which put the cursor at the end.
@MainActor @Suite(.serialized) struct TypingTests {
    private func views<T: NSView>(_ v: NSView, _ kind: T.Type) -> [T] {
        ((v as? T).map { [$0] } ?? []) + v.subviews.flatMap { views($0, kind) }
    }
    private func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }

    private func window(_ view: some View) -> NSWindow {
        _ = NSApplication.shared
        let w = NSWindow(contentRect: .init(x: -4000, y: -4000, width: 700, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: view)
        w.orderBack(nil)
        settle()
        return w
    }

    /// Types XYZ after the fifth character, one key at a time.
    private func type(into text: NSTextView) {
        text.setSelectedRange(NSRange(location: 5, length: 0))
        for c in "XYZ" { text.insertText(String(c), replacementRange: NSRange(location: NSNotFound, length: 0)); settle() }
    }

    @Test func everyBoxOfAForm() throws {
        let schema = try JSONValue.parse(#"""
        {"type": "object", "required": ["prompt", "title", "files", "count", "extra"], "properties": {
          "prompt": {"type": "string", "description": "What to draw."}, "title": {"type": "string", "maxLength": 40},
          "files": {"type": "array", "items": {"type": "string"}}, "count": {"type": "integer"}, "extra": {"type": "object"}}}
        """#)
        let tool = MCPTool(name: "draw", inputSchema: schema), item = AdvancedSection.Item.tool(tool)
        let entry = ToolEntry(tool: DiscoveredTool(id: "typing-test", known: nil, presence: .notFound(looked: [])))
        let model = AppModel(), key = "typing-test/\(item.key)"
        let fields = FormBuilder.fields(schema)
        for f in fields { model.mcpValues[key, default: [:]][f.name] = f.name == "files" ? .list(["hello world"]) : .text("hello world") }
        let w = window(ScrollView { ItemCard(entry: entry, item: item, ctl: "x", serverRunning: true) }.environment(model))
        defer { w.close() }
        let root = try #require(w.contentView)
        let editors = views(root, NSTextView.self).filter { $0.isEditable && !$0.isFieldEditor }
        let lines = views(root, NSTextField.self).filter(\.isEditable)
        #expect(!editors.isEmpty && editors.count + lines.count == fields.count)
        for e in editors { w.makeFirstResponder(e); settle(); type(into: e) }
        for l in lines {
            w.makeFirstResponder(l); settle()
            let editor = l.currentEditor() as? NSTextView
            type(into: try #require(editor))
        }
        for f in fields {
            #expect(model.mcpValues[key]?[f.name] == (f.name == "files" ? .list(["helloXYZ world"]) : .text("helloXYZ world")), "\(f.name)")
        }
    }

    @Test func rowsOfADecision() throws {
        let store = DecisionStore()
        store.questions[0].instructions = "hello world"
        let w = window(QuestionRows(questions: Binding(get: { store.questions }, set: { store.questions = $0 })))
        defer { w.close() }
        let root = try #require(w.contentView)
        let first = views(root, NSTextField.self).filter(\.isEditable).first
        let line = try #require(first)
        w.makeFirstResponder(line); settle()
        let editor = line.currentEditor() as? NSTextView
        type(into: try #require(editor))
        #expect(store.questions[0].instructions == "helloXYZ world")
    }
}
