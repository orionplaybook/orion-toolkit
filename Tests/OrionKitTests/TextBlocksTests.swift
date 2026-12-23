import Foundation
import Testing
@testable import OrionKit

@Suite struct TextBlocksTests {
    @Test func bulletsLabelsAndWrappedLines() {
        #expect(TextBlock.parse("""
            Saves it and
            returns it.
            Models:
            - z (default): Best.
            - k: Fast,
              for drafts.

            The end.
            """) == [.paragraph("Saves it and returns it."), .paragraph("Models:"),
                     .bullet("z (default): Best."), .bullet("k: Fast, for drafts."), .paragraph("The end.")])
    }

    @Test func indentedLinesAreAnExample() {
        #expect(TextBlock.parse("Each has:\n  {\"a\": 1}\n  {\"b\": 2}\n`x` is required.")
                == [.paragraph("Each has:"), .code("{\"a\": 1}\n{\"b\": 2}"), .paragraph("`x` is required.")])
        #expect(TextBlock.parse("") == [])
    }

    @Test func nothingIsLostFromALine() {
        func plain(_ s: String) -> String { String(TextBlock.inline(s).characters) }
        #expect(plain("`file` or \"upload:<id>\" from prepare_upload") == "file or \"upload:<id>\" from prepare_upload")
        #expect(plain("Answer decide* calls; {\"<label>\": p}, [not_found]") == "Answer decide* calls; {\"<label>\": p}, [not_found]")
        let b = TextBlock.inline("z (default): Best.", boldLead: true)
        #expect(b.runs.first?.inlinePresentationIntent == .stronglyEmphasized)
        #expect(String(b[b.runs.first!.range].characters) == "z (default):")
    }
}
