import Foundation
import Testing
@testable import OrionKit

@Suite struct GroupTests {
    @Test func orderAndTitles() {
        #expect(ToolGroup.allCases.map(\.title) == ["Servers", "Utilities", "Engines"])
    }

    @Test func aToolsGroupComesFromItsManifest() throws {
        let t = try TempFolder()
        defer { withExtendedLifetime(t) {} }
        try t.file("a/orion-tool.json", manifestJSON(id: "a"))
        try t.file("b/orion-tool.json", manifestJSON(id: "b", kind: "cli", features: ["status"]))
        try t.file("c/orion-tool.json", "{ not json")
        let tools = ToolDiscovery(searchRoots: [t.url], catalog: []).discover()
        #expect(tools.map(\.id) == ["a", "b", "c"])
        #expect(tools.map(\.group) == [.servers, .utilities, .utilities])  // a broken one still shows
    }

    @Test func aListedToolThatIsNotFoundHasItsGroup() {
        let tools = ToolDiscovery(searchRoots: []).discover()
        let groups = Dictionary(uniqueKeysWithValues: tools.map { ($0.id, $0.group) })
        #expect(groups == ["voice": .servers, "image": .servers, "decision": .servers, "benchmark": .utilities, "web-clipper": .servers])
    }

    @Test func aCollapsedGroupShowsItsWorstState() {
        #expect(StateLevel.worst([.good, .problem, .attention]) == .problem)
        #expect(StateLevel.worst([.good, .attention, .absent]) == .attention)
        #expect(StateLevel.worst([.absent, .good]) == .good)
        #expect(StateLevel.worst([.absent]) == .absent)
        #expect(StateLevel.worst([]) == .absent)
    }

    @Test func lmStudioLevels() {
        #expect(LMStudio(state: .running(port: 1)).level == .good)
        #expect(LMStudio(state: .notInstalled).level == .absent)
        #expect(LMStudio(state: .off).level == .attention)
        #expect(LMStudio(state: .unclear("x")).level == .attention)
    }
}

@Suite struct PageSearchTests {
    /// The app's own list, with no tool on the Mac: search works before anything is installed.
    let pages = [SearchPage.home] + ToolDiscovery(searchRoots: []).discover().map { SearchPage(tool: $0) } + [.lmStudio]
    func first(_ text: String) -> String? { SearchPage.find(text, in: pages).first?.id }

    @Test(arguments: [
        ("voice", "voice"), ("tts", "voice"), ("stt", "voice"), ("speech", "voice"), ("transcribe", "voice"),
        ("image", "image"), ("picture", "image"), ("upscale", "image"),
        ("decision", "decision"), ("classify", "decision"), ("bench", "benchmark"), ("speed", "benchmark"),
        ("lm studio", "page:lm-studio"), ("llm", "page:lm-studio"), ("home", "page:home"),
    ]) func findsThePage(typed: String, id: String) { #expect(first(typed) == id) }

    @Test func caseAccentsAndSpacesDoNotCount() {
        #expect(first("  VOICE ") == "voice")
        #expect(first("spéech") == "voice")
        #expect(first("text-to-speech") == "voice")
    }

    @Test func everyWordMustMatchAtTheStartOfAWord() {
        #expect(first("voice zebra") == nil)
        #expect(first("oice") == nil)
        #expect(first("") == nil)
        #expect(first(" - ") == nil)
    }

    @Test func theNameWinsOverTheRest() {
        let a = SearchPage(id: "a", name: "Alpha", summary: "Works with Beta", commands: ["Run beta"])
        let b = SearchPage(id: "b", name: "Beta")
        let c = SearchPage(id: "c", name: "Gamma", models: ["beta-7b"])
        #expect(SearchPage.find("beta", in: [c, a, b]).map(\.id) == ["b", "a", "c"])
    }

    @Test func equalMatchesKeepTheirOrder() {
        let two = ["x", "y"].map { SearchPage(id: $0, name: "Same") }
        #expect(SearchPage.find("same", in: two).map(\.id) == ["x", "y"])
    }

    @Test func anUnlistedToolIsFoundByItsOwnTexts() throws {
        let t = try TempFolder()
        defer { withExtendedLifetime(t) {} }
        try t.file("pdf-reader/orion-tool.json", manifestJSON(id: "new"))
        let tool = ToolDiscovery(searchRoots: [t.url], catalog: []).discover()[0]
        #expect(SearchPage.find("pdf", in: [SearchPage(tool: tool)]).map(\.id) == ["new"])
        #expect(SearchPage.find("ocr", in: [SearchPage(tool: tool, commands: ["OCR a page"])]).count == 1)
    }
}
