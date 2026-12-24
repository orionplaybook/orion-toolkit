import Foundation

/// When something read at a rate is next due (spec 0043). The app stops its timers while none of its
/// windows can be seen; coming back, this says what to read at once and how long the rest can wait.
public enum Timing {
    /// Seconds until the next reading: 0 when it is due, nil when it is read only by hand.
    public static func wait(rate: Double?, last: Date?, now: Date = Date()) -> Double? {
        guard let rate else { return nil }
        guard let last else { return 0 }
        // A clock set back must not make it wait longer than its rate.
        return min(max(rate - now.timeIntervalSince(last), 0), rate)
    }
}
