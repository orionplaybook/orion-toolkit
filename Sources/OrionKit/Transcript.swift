import Foundation

/// A finished transcript as a file to save: Markdown, or the subtitles themselves when that is the
/// format asked for (spec 0037).
public struct TranscriptFile: Sendable, Equatable {
    /// The recording's name without its extension.
    public let name: String
    /// `md`, `srt` or `vtt`.
    public let type: String
    public let text: String
    /// The transcript alone, as the server sent it.
    public let words: String
    /// What the server says about it, such as why nobody is told apart.
    public let note: String

    /// Read from a server's answer; nil when it is not a finished, complete transcript.
    public static func read(_ v: JSONValue) -> TranscriptFile? {
        guard v["status"]?.string == "done", v["next_offset"] == nil,
              let words = v["transcript"]?.string, !words.isEmpty else { return nil }
        let source = v["file"]?.string ?? ""
        let base = (source as NSString).deletingPathExtension
        let name = base.isEmpty ? "Transcript" : base
        let link = v["download_url"]?.string.flatMap { URLComponents(string: $0) }
        let format = link?.queryItems?.first { $0.name == "format" }?.value ?? "text"
        let note = v["note"]?.string ?? ""
        if format == "srt" || format == "vtt" { return TranscriptFile(name: name, type: format, text: words, words: words, note: note) }

        var about: [String] = source.isEmpty ? [] : [escaped(source)]
        if let s = v["audio_seconds"]?.number { about.append(length(s)) }
        // Markdown joins lines that only a line break separates: each timed line is its own paragraph.
        let body = format == "timestamps" ? words.replacingOccurrences(of: "\n", with: "\n\n") : words
        let head = ["# \(escaped(name))", about.joined(separator: ", ")].filter { !$0.isEmpty }
        return TranscriptFile(name: name, type: "md", text: (head + [body]).joined(separator: "\n\n") + "\n",
                              words: words, note: note)
    }

    static func length(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        let (h, m, r) = (s / 3600, s / 60 % 60, s % 60)
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, r) : String(format: "%d:%02d", m, r)
    }

    /// A file name with nothing in it that Markdown would read as formatting.
    static func escaped(_ s: String) -> String {
        s.reduce(into: "") { out, c in
            if "\\`*_[]<>#".contains(c) { out.append("\\") }
            out.append(c)
        }
    }
}
