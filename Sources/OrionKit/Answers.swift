import Foundation

/// One answer of a decision model, ready to show (spec 0018).
public struct Answer: Sendable, Equatable, Identifiable {
    /// A possibility and how likely it is.
    public struct Share: Sendable, Equatable {
        public let label: String
        public let value: Double
        public init(_ label: String, _ value: Double) { self.label = label; self.value = value }
        public var percent: String { Answer.percent(value) }
    }

    /// The question's key in the request.
    public let id: String
    /// The answer in words: Yes, No or Unsure; the option; the level nearest to the score.
    public let result: String
    /// What the bars do not say: how confident the model is, where a score lies.
    public let detail: String
    /// The possibilities: most likely first, but levels in their order.
    public let shares: [Share]
    /// The share that is the answer; nil when unsure.
    public let chosen: String?

    /// The answers in `{"response": {"answers": {id: …}}}`; nil when one is not as expected, so that
    /// nothing is shown wrong or left out: the JSON is shown instead.
    public static func read(_ v: JSONValue) -> [Answer]? {
        guard let all = v["response"]?["answers"]?.members, !all.isEmpty else { return nil }
        var out: [Answer] = []
        for m in all {
            guard let a = one(m.key, m.value) else { return nil }
            out.append(a)
        }
        return out
    }

    /// "clef-flash · 320 ms"
    static func note(_ v: JSONValue) -> String {
        [v["model"]?.string, v["latency_ms"]?.number.map { ms in
            ms < 1000 ? "\(Int(ms.rounded())) ms" : String(format: "%.1f s", ms / 1000)
        }].compactMap { $0 }.joined(separator: " · ")
    }

    static func percent(_ p: Double) -> String {
        switch p {
        case ..<0.005 where p > 0: return "<1%"
        case 0.995... where p < 1: return ">99%"
        default: return "\(Int((p * 100).rounded()))%"
        }
    }

    private static func one(_ id: String, _ a: JSONValue) -> Answer? {
        func chance(_ v: JSONValue?) -> Double? { v?.number.flatMap { (0...1).contains($0) ? $0 : nil } }
        let confident = chance(a["confidence"]).map { "\(percent($0)) confident" }
        switch a["type"]?.string {
        case "noul":
            guard let p = chance(a["noul"]) else { return nil }
            let chosen = p >= 0.6 ? "Yes" : p <= 0.4 ? "No" : nil
            return Answer(id: id, result: chosen ?? "Unsure", detail: "",
                          shares: [Share("Yes", p), Share("No", 1 - p)], chosen: chosen)
        case "choice":
            guard let choice = a["choice"]?.string, let shares = shares(a["probabilities"], chance) else { return nil }
            let sorted = shares.enumerated().sorted { ($1.element.value, $0.offset) < ($0.element.value, $1.offset) }.map(\.element)
            return Answer(id: id, result: choice, detail: confident ?? "", shares: sorted, chosen: choice)
        case "score":
            guard let score = a["score"]?.number, let legend = a["legend"]?.members, legend.count > 1,
                  let p = a["probabilities"], score >= 0, score <= Double(legend.count - 1) else { return nil }
            var levels: [Share] = []
            for i in legend.indices {
                guard let text = a["legend"]?["\(i)"]?.string, let value = chance(p["\(i)"]) else { return nil }
                levels.append(Share(text, value))
            }
            let nearest = levels[Int(score.rounded())].label
            let place = String(format: "%.1f on a scale of 0 to %d", score, legend.count - 1)
            return Answer(id: id, result: nearest, detail: [place, confident].compactMap { $0 }.joined(separator: " · "),
                          shares: levels, chosen: nearest)
        default: return nil
        }
    }

    private static func shares(_ v: JSONValue?, _ chance: (JSONValue?) -> Double?) -> [Share]? {
        guard let m = v?.members, !m.isEmpty else { return nil }
        let out = m.compactMap { e in chance(e.value).map { Share(e.key, $0) } }
        return out.count == m.count ? out : nil
    }
}
