import Foundation

/// The light formatting found in tool descriptions: paragraphs whose lines are wrapped by hand,
/// "- " bullets, and indented examples. `code` and **bold** inside a line are left to `inline`.
public enum TextBlock: Equatable, Sendable {
    case paragraph(String)
    case bullet(String)
    case code(String)

    public static func parse(_ text: String) -> [TextBlock] {
        var out: [TextBlock] = []
        var fresh = true  // the next line starts a new block
        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { fresh = true; continue }
            let indented = raw.hasPrefix("  ") || raw.hasPrefix("\t")
            if line.hasPrefix("- ") || line.hasPrefix("* ") {
                out.append(.bullet(line.dropFirst(2).trimmingCharacters(in: .whitespaces)))
                fresh = false
                continue
            }
            switch (out.last, indented) {
            case (.bullet(let b)?, true) where !fresh: out[out.count - 1] = .bullet(b + " " + line)
            case (.code(let c)?, true) where !fresh: out[out.count - 1] = .code(c + "\n" + line)
            case (_, true): out.append(.code(line))
            // A wrapped line goes on with the paragraph; a short "Models:" is a line of its own.
            case (.paragraph(let p)?, false) where !fresh && !(line.hasSuffix(":") && line.count < 30):
                out[out.count - 1] = .paragraph(p + " " + line)
            default: out.append(.paragraph(line))
            }
            fresh = false
        }
        return out
    }

    /// `code`, **bold** and the like in one line. A bullet's leading "name:" is made bold.
    public static func inline(_ text: String, boldLead: Bool = false) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        // "<id>" is a placeholder in these texts, never HTML.
        let safe = text.replacingOccurrences(of: "<", with: "\\<")
        var s = (try? AttributedString(markdown: text.contains("`") ? text : safe, options: options)) ?? AttributedString(text)
        if boldLead, let colon = s.characters.firstIndex(of: ":"),
           s.characters.distance(from: s.startIndex, to: colon) <= 30 {
            s[s.startIndex...colon].inlinePresentationIntent = .stronglyEmphasized
        }
        return s
    }
}
