import Foundation
import Testing
@testable import OrionKit

@Suite struct StatsTests {
    @Test func systemFiguresAreInRange() async throws {
        let sampler = SystemSampler()
        let first = sampler.sample()
        #expect(first.cpu == nil, "CPU needs two samples")
        try await Task.sleep(for: .milliseconds(200))
        let s = sampler.sample()
        #expect(s.memoryTotal > 1 << 30)
        let used = try #require(s.memoryUsed)
        #expect(used > 0 && used < s.memoryTotal)
        #expect((s.memoryAvailable ?? 0) + used == s.memoryTotal)
        let cpu = try #require(s.cpu)
        #expect(cpu >= 0 && cpu <= 1)
        #expect(s.pressure != nil)
        if let gpu = s.gpu { #expect(gpu >= 0 && gpu <= 1) }
        if let swapUsed = s.swapUsed, let swapTotal = s.swapTotal { #expect(swapUsed <= swapTotal) }
    }

    @Test func ownProcessIsMeasured() throws {
        let sampler = ProcessSampler()
        let pid = ProcessInfo.processInfo.processIdentifier
        let first = try #require(sampler.sample(pid: pid))
        #expect(first.footprint > 1 << 20)
        #expect(first.cpu == nil)
        let started = try #require(first.started)
        #expect(started <= Date() && started > Date().addingTimeInterval(-3600))
        // Keep one core busy for a moment: the load must show it.
        let end = Date().addingTimeInterval(0.3)
        var x = 0.0
        while Date() < end { x += sin(x) + 1 }
        #expect(x > 0)
        let second = try #require(sampler.sample(pid: pid))
        let cpu = try #require(second.cpu)
        #expect(cpu > 0.3 && cpu < 64)
    }

    @Test func goneProcessIsNil() throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try p.run()
        p.waitUntilExit()
        #expect(ProcessSampler().sample(pid: p.processIdentifier) == nil)
    }

    @Test func statusDecodesProcesses() throws {
        let json = #"{"installed":true,"running":true,"message":"ok","processes":[{"name":"voice server","pid":42,"role":"tool"},{"name":"LM Studio","pid":43,"role":"engine"}]}"#
        let s = try JSONDecoder().decode(ToolStatus.self, from: Data(json.utf8))
        #expect(s.processes?.count == 2)
        #expect(s.processes?[1].isEngine == true)
    }

    @Test func childProcessesAreAddedUp() throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 5 & sleep 5 & wait"]
        try p.run()
        defer { p.terminate() }
        Thread.sleep(forTimeInterval: 0.3)
        let kids = ProcessSampler.descendants(of: p.processIdentifier)
        #expect(kids.count == 2, "\(kids)")
        let sampler = ProcessSampler()
        let alone = try #require(sampler.sample(pid: p.processIdentifier))
        let tree = try #require(sampler.sampleTree(pid: p.processIdentifier))
        #expect(tree.footprint > alone.footprint)
        for k in kids { kill(k, SIGTERM) }
    }
}

@Test func diskFreeIsWithinTheDisk() throws {
    let snap = SystemSampler().sample()
    let free = try #require(snap.diskFree), total = try #require(snap.diskTotal)
    #expect(total > 0 && free <= total)
}
