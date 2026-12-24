import Foundation
import Testing
@testable import OrionKit

@Suite struct TimingTests {
    let now = Date(timeIntervalSince1970: 1_000_000)
    func wait(_ rate: Double?, _ ago: Double?) -> Double? {
        Timing.wait(rate: rate, last: ago.map { now.addingTimeInterval(-$0) }, now: now)
    }

    @Test func olderThanItsRateIsDueAtOnce() {
        #expect(wait(60, 3600) == 0)
        #expect(wait(60, 60) == 0)
        #expect(wait(60, nil) == 0)
    }
    /// Covered and uncovered many times quickly: never more often than the rate.
    @Test func aRecentOneWaitsForTheRest() { #expect(wait(60, 20) == 40) }
    @Test func manualStaysManual() {
        #expect(wait(nil, 3600) == nil)
        #expect(wait(nil, nil) == nil)
    }
    @Test func aClockSetBackWaitsOneRateAtMost() { #expect(wait(60, -3600) == 60) }
}
