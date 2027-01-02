import Foundation
import Testing
@testable import OrionKit

/// The Settings tab's rules (spec 0078).
@Suite struct ToolSettingsTests {
    private func settings() throws -> ToolSettings {
        try JSONDecoder().decode(ToolSettings.self, from: Data(#"""
        {"settings":[
          {"id":"a.folder","group":"Files","title":"Folder","help":"","type":"folder","value":"/x","default":"/y"},
          {"id":"b.on","group":"Pages","title":"On","help":"","type":"boolean","value":true,"default":true},
          {"id":"a.tags","group":"Files","title":"Tags","help":"","type":"list","value":[],"default":["t"],"advanced":true},
          {"id":"b.count","group":"Pages","title":"Count","help":"","type":"integer","value":1,"default":1,"min":1},
          {"id":"b.lang","group":"Pages","title":"Language","help":"","type":"text","value":"English","default":"English","choices":["English","French"]},
          {"id":"c.new","group":"New","title":"New","help":"","type":"colour","value":"red","default":"red"}]}
        """#.utf8))
    }

    @Test func groupsAndModes() throws {
        let s = try settings()
        #expect(s.groups(advanced: false).map(\.title) == ["Files", "Pages"])
        #expect(s.groups(advanced: false)[0].settings.map(\.id) == ["a.folder"])
        #expect(s.groups(advanced: true)[0].settings.map(\.id) == ["a.folder", "a.tags"])
    }

    @Test func eachTypeHasItsField() throws {
        let s = try settings().settings
        // 1 is a number and true is a switch, also where a decoder could take one for the other.
        #expect(s[1].value == .flag(true) && s[3].value == .number(1) && s[2].value == .list([]))
        #expect(s[1].field?.kind == .boolean && s[3].field?.kind == .integer(min: 1, max: nil))
        #expect(s[4].field?.kind == .suggested(["English", "French"]) && s[5].field == nil)
        #expect(s.map(\.isChanged) == [true, false, true, false, false, false])
        #expect(s[1].changesAtOnce && !s[4].changesAtOnce)
    }

    @Test func theCommands() {
        #expect(ToolSettings.set("a", .text(" -x ")) == ["settings", "set", "a", "--value=-x"])
        #expect(ToolSettings.set("a", .flag(false)) == ["settings", "set", "a", "--value=false"])
        #expect(ToolSettings.set("a", .list(["one", " ", "a \"b\""])) == ["settings", "set", "a", #"--value=["one","a \"b\""]"#])
        #expect(ToolSettings.reset("a") == ["settings", "reset", "a"])
        #expect(!ToolSettings.differs(.list([""]), from: .list([])) && ToolSettings.differs(.text("2"), from: .number(1)) && !ToolSettings.differs(.text("1"), from: .number(1)))
    }
}
