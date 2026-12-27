import AppKit
import Testing
@testable import OrionToolkit

/// The copy icon of an output box (spec 0060). On a pasteboard of its own: a test never touches the owner's.
@Suite struct CopyIconTests {
    @MainActor @Test func theWholeTextIsCopiedInPlaceOfWhatWasThere() {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.clearContents()
        board.setString("before", forType: .string)
        let text = (1...500).map { "line \($0)" }.joined(separator: "\n")
        CopyIcon.copy(text, to: board)
        #expect(board.string(forType: .string) == text)
    }
}
