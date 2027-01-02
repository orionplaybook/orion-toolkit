import Foundation
import Testing
@testable import OrionKit

/// The Sites tab's rules (spec 0077).
@Suite struct SitesTests {
    private func sites() throws -> [ToolSites.Site] {
        try JSONDecoder().decode(ToolSites.self, from: Data(#"""
        {"sites":[{"name":"paper","site":"paper.example","account":"paid","state":"ok","problem":null,"today":2,"per_day":40,"clients":["a","b"]},
                  {"name":"weekly","site":"weekly.example","account":"free","state":"signed_out","problem":"Signed out.","today":0,"per_day":40,"this_month":7,"per_month":5,"clients":[]}]}
        """#.utf8)).sites
    }

    @Test func whatARowSays() throws {
        let s = try sites()
        #expect(s[0].figures == "2 of 40 pages today" && s[0].clientsText == "For a and b" && !s[0].isSignedOut)
        #expect(s[1].figures == "0 of 40 pages today · 0 of 5 articles left this month" && s[1].isSignedOut && s[1].isFree)
        #expect(s[1].clientsText.hasPrefix("No client may use it yet."))
    }

    @Test func theCommands() {
        #expect(SitesPanel.Change.account("a", perMonth: nil).arguments == ["sites", "set", "a", "--account", "paid"])
        #expect(SitesPanel.Change.account("a", perMonth: 5).arguments == ["sites", "set", "a", "--account", "free", "--per-month", "5"])
        #expect(SitesPanel.Change.signOut("a").arguments == ["sites", "signout", "a"] && SitesPanel.Change.remove("a").arguments == ["sites", "remove", "a"])
        #expect(SitesPanel.add("a", url: "https://a.example", perMonth: 3) == ["sites", "add", "a", "https://a.example", "--account", "free", "--per-month", "3"])
        #expect(SitesPanel.signIn("a") == ["sites", "signin", "a"])
    }

    @Test func onlyAWebAddressIsSent() {
        #expect(SitesPanel.address(" paper.example ") == "https://paper.example" && SitesPanel.address("http://a.example/x") == "http://a.example/x")
        for bad in ["", "paper", "file:///etc/passwd", "javascript:alert(1)", "-x.example", "a b.example"] { #expect(SitesPanel.address(bad) == nil, "\(bad)") }
        #expect(SitesPanel.problem(name: "paper", url: "paper.example", taken: []) == nil)
        #expect(SitesPanel.problem(name: "Paper", url: "paper.example", taken: ["paper"]) != nil)
        #expect(SitesPanel.problem(name: "my paper", url: "paper.example", taken: []) != nil && SitesPanel.problem(name: "paper", url: "x", taken: []) != nil)
    }
}
