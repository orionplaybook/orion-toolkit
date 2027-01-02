import Foundation
import Testing
@testable import OrionKit

/// Lists and documents as a person reads them (spec 0079).
@Suite struct ReadingTests {
    private func parts(_ json: String) -> [ResultPart] { ResultSorter.parts(MCPResult(content: [.text(json)], structured: nil)) }

    @Test func aSearchIsAList() throws {
        let all = parts(#"""
        {"source":"Example","results":[{"title":"One\n thing","url":"https://a.example/1","site":"a.example","published":"2026-12-30T10:00:00Z","excerpt":"Words","authors":["A. B.","C. D."],"journal":"J"},
          {"title":"Two","url":"http://b.example/2","site":null,"published":null,"excerpt":""}],"note":null}
        """#)
        guard case .found(let f) = all[0], case .json = all[1] else { Issue.record("no list"); return }
        #expect(f.items.map(\.title) == ["One thing", "Two"])
        #expect(f.items.map(\.about) == ["a.example · 2026-12-30 · A. B., C. D. · J", "b.example"] && f.items[1].excerpt == nil)
        #expect(ResultSorter.shown(all, advanced: false) == [all[0]] && ResultSorter.shown(all, advanced: true) == all)
        guard case .found(let none) = parts(#"{"results":[],"note":"Nothing was found."}"#)[0] else { Issue.record("no list"); return }
        #expect(none.items.isEmpty && none.note == "Nothing was found.")
    }

    @Test func onlyWebAddressesBecomeLinks() {
        for bad in ["javascript:alert(1)", "file:///etc/passwd", "data:text/html,x", "https://", "x", ""] { #expect(Reading.link(bad) == nil, "\(bad)") }
        #expect(parts(#"{"results":[{"title":"One","url":"javascript:alert(1)"}]}"#).count == 1)
        guard case .document(let d) = parts(#"{"markdown":"x","source":"file:///etc/passwd"}"#)[0] else { Issue.record("no document"); return }
        #expect(d.url == nil && d.source == "file:///etc/passwd")
    }

    @Test func aPageAndASummaryAreText() {
        guard case .document(let page) = parts(#"{"status":"done","title":"T","source":"https://a.example/x","author":"A","published":"2026-12-30","hidden_instructions":true,"note":"N","markdown":"Head # H\n\n[x](https://b.example)"}"#)[0]
        else { Issue.record("no document"); return }
        #expect(page.text == "Head # H\n\n[x](https://b.example)" && page.about == "A · 2026-12-30" && page.hidesOrders && page.note == "N" && page.total == nil)
        guard case .document(let sum) = parts(#"{"title":null,"source":"notes.md","hidden_instructions":false,"summary":"S.","points":["One","Two"]}"#)[0]
        else { Issue.record("no document"); return }
        #expect(sum.text == "S.\n\n• One\n\n• Two" && sum.source == "notes.md" && !sum.hidesOrders && sum.title == nil)
    }

    @Test func aLongTextIsCutAndSaysSo() throws {
        let d = try #require(Reading.Document.read(.object([.init("markdown", .string(String(repeating: "é", count: 100)))]), limit: 51))
        #expect(d.total == 200 && d.text.utf8.count <= 51 && !d.text.isEmpty)
    }

    @Test func otherAnswersStayAsTheyWere() {
        for json in [#"{"results":["a"]}"#, #"{"results":[{"name":"x"}]}"#, #"{"summary":"only"}"#, #"{"a":1}"#] {
            let p = parts(json)
            #expect(p.count == 1)
            if case .json = p[0] {} else { Issue.record("\(json) is not shown as JSON") }
        }
    }

    @Test func aPageInPartsIsReadToItsEnd() async throws {
        func page(_ text: String, _ next: Int?) -> MCPResult {
            MCPResult(content: [.text(#"{"title":"T","markdown":"\#(text)"\#(next.map { #","job_id":"j","next_offset":\#($0)"# } ?? "")}"#)], structured: nil)
        }
        let whole = try await MCPJobs.allPages(page("one ", 4)) { id, offset in
            #expect(id == "j")
            return offset == 4 ? page("two ", 8) : page("three", nil)
        }
        #expect(whole.json?["markdown"]?.string == "one two three" && whole.json?["next_offset"] == nil)
        await #expect(throws: (any Error).self) { try await MCPJobs.allPages(page("one", 4)) { _, _ in page("again", 4) } }
    }
}
