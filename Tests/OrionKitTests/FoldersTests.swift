import Foundation
import Testing
@testable import OrionKit

/// The folders a tool looks in (spec 0050).
@Suite struct FoldersTests {
    @Test func whatTheToolAnswers() throws {
        let json = #"{"folders":[{"path":"/home/me/Rec","removable":true,"note":null},{"path":"/Volumes/B","removable":false,"note":"This folder is not there."}],"shared":true,"used_by":"list_recordings","changed":true}"#
        let f = try JSONDecoder().decode(ToolFolders.self, from: Data(json.utf8))
        #expect(f.usedBy == "list_recordings" && f.shared && f.changed == true)
        #expect(f.folders.map { $0.shown(home: "/home/me") } == ["~/Rec", "/Volumes/B"])
        #expect(f.folders[0].note == nil && !f.folders[1].removable)
    }

    @Test func theCommands() {
        #expect(ToolFolders.arguments(client: "x") == ["folders", "list", "--client", "x", "--json"])
        #expect(ToolFolders.arguments(.add("/a b"), client: "x") == ["folders", "add", "/a b", "--client", "x", "--json"])
        #expect(ToolFolders.arguments(.remove("/a b"), client: "x") == ["folders", "remove", "/a b", "--client", "x", "--json"])
    }
}
