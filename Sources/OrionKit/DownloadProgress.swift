import Foundation

/// A line such as "  43% of 9.1 GB", as the tools print them while a model downloads.
public enum DownloadProgress {
    /// 0...1, or nil when the line is something else.
    public static func fraction(_ line: String) -> Double? {
        guard let m = line.wholeMatch(of: /\s*(\d{1,3})% of [0-9.]+ [KMGT]B\s*/), let n = Double(m.1), n <= 100 else { return nil }
        return n / 100
    }

    /// Adds a line; a newer figure takes the place of the one before it.
    public static func append(_ line: String, to lines: inout [String]) {
        if fraction(line) != nil, let last = lines.last, fraction(last) != nil { lines[lines.count - 1] = line }
        else { lines.append(line) }
    }
}
