import Foundation
import Testing
@testable import OrionKit

struct DecisionFormsTests {
    static let schema = #"""
    {"properties":{"state":{"anyOf":[{"type":"string"},{"type":"object"},{"type":"array"}]},
     "criteria":{"type":"object","additionalProperties":{"type":"string"}}},"required":["state","criteria"]}
    """#

    private func call(_ fields: [FormField], _ values: [String: FieldValue]) -> (json: String?, problems: [String]) {
        switch FormBuilder.arguments(fields, values) {
        case .success(let v): return (v.text(), [])
        case .failure(let p): return (nil, p.sentences)
        }
    }

    @Test func theManifestNamesTheForm() throws {
        let fields = FormBuilder.fields(try JSONValue.parse(Self.schema))
        let shown = FormBuilder.withForms(fields, ["pick.criteria": "options", "*.other": "levels"], for: "pick")
        #expect(shown[1].kind == .options && shown[0] == fields[0])
        #expect(FormBuilder.withForms(fields, ["pick.criteria": "options"], for: "rate") == fields)
        #expect(FormBuilder.initialValue(shown[1]) == .options([OptionRow(), OptionRow()]))
    }

    @Test func textIsSentAsTextUnlessItIsAWholeObject() throws {
        let state = [FormBuilder.fields(try JSONValue.parse(Self.schema))[0]]
        #expect(call(state, ["state": .text("42")]).json == #"{"state":"42"}"#)
        #expect(call(state, ["state": .text("true")]).json == #"{"state":"true"}"#)
        #expect(call(state, ["state": .text("{not json")]).json == #"{"state":"{not json"}"#)
        #expect(call(state, ["state": .text(#"{"a": 1}"#)]).json == #"{"state":{"a":1}}"#)
    }

    @Test func optionsAreCheckedBeforeRunning() {
        let f = [FormField(name: "criteria", label: "Options", help: "", kind: .options, required: true, defaultValue: nil)]
        func rows(_ r: OptionRow...) -> (json: String?, problems: [String]) { call(f, ["criteria": .options(r)]) }
        #expect(rows(.init(" b ", "money"), .init(), .init("a", "bugs")).json == #"{"criteria":{"b":"money","a":"bugs"}}"#)  // in the order typed
        #expect(rows(.init(), .init()).problems == ["Options are needed: at least two."])
        #expect(rows(.init("a", "x")).problems == ["Options: at least two."])
        #expect(rows(.init("a", "x"), .init("a", "y")).problems == ["Options: “a” is there twice."])
        #expect(rows(.init("a", ""), .init("b", "y")).problems == ["Options: say when “a” applies."])
        #expect(rows(.init("", "x"), .init("b", "y")).problems == ["Options: one has no name."])
    }

    @Test func levelsKeepTheirOrder() {
        let f = [FormField(name: "criteria", label: "Levels", help: "", kind: .levels, required: true, defaultValue: nil)]
        #expect(call(f, ["criteria": .list(["low", " ", "high"])]).json == #"{"criteria":["low","high"]}"#)
        #expect(call(f, ["criteria": .list(["low", ""])]).problems == ["Levels: at least two."])
        #expect(call(f, [:]).problems == ["Levels are needed: at least two."])
    }

    @Test func questionsSendOnlyWhatTheirKindNeeds() {
        let f = [FormField(name: "questions", label: "Questions", help: "", kind: .questions, required: true, defaultValue: nil)]
        var q = Question(kind: .choice, instructions: "Which team?", options: [.init("a", "x"), .init("b", "y")], levels: ["l", "h"])
        #expect(call(f, ["questions": .questions([q])]).json
                == #"{"questions":{"q1":{"type":"choice","instructions":"Which team?","criteria":{"a":"x","b":"y"}}}}"#)
        q.kind = .score
        #expect(call(f, ["questions": .questions([q])]).json?.contains(#""criteria":["l","h"]"#) == true)
        q.kind = .yesNo
        #expect(call(f, ["questions": .questions([Question(instructions: "Is it spam?"), q])]).json
                == #"{"questions":{"q1":{"type":"noul","instructions":"Is it spam?"},"q2":{"type":"noul","instructions":"Which team?"}}}"#)
        #expect(call(f, ["questions": .questions([q, Question(kind: .score, instructions: "How bad?")])]).problems
                == ["Question 2: levels are needed: at least two."])
        #expect(call(f, [:]).problems == ["Say what to decide."])
    }

    // MARK: Answers

    private func answers(_ json: String) throws -> [Answer]? {
        Answer.read(try JSONValue.parse(#"{"model":"m","latency_ms":320.4,"response":{"answers":\#(json)}}"#))
    }

    @Test func yesNoAndUnsure() throws {
        let a = try #require(try answers(#"{"q1":{"type":"noul","noul":0.908},"q2":{"type":"noul","noul":0.02},"q3":{"type":"noul","noul":0.55}}"#))
        #expect(a.map(\.result) == ["Yes", "No", "Unsure"] && a.map(\.id) == ["q1", "q2", "q3"])
        #expect(a[0].shares.map(\.percent) == ["91%", "9%"] && a[2].chosen == nil)
    }

    @Test func aChoiceHasItsLikeliestFirst() throws {
        let a = try #require(try answers(#"{"q":{"type":"choice","choice":"billing","probabilities":{"sales":0.002,"billing":0.985,"tech":0.013},"confidence":0.98}}"#)?.first)
        #expect(a.result == "billing" && a.detail == "98% confident")
        #expect(a.shares.map(\.label) == ["billing", "tech", "sales"] && a.shares.map(\.percent) == ["99%", "1%", "<1%"])
    }

    @Test func aScoreKeepsItsLevelsInOrder() throws {
        let a = try #require(try answers(#"{"q":{"type":"score","score":1.47,"legend":{"0":"low","1":"mid","2":"high"},"probabilities":{"0":0.1,"1":0.4,"2":0.5},"confidence":0.41}}"#)?.first)
        #expect(a.result == "mid" && a.detail == "1.5 on a scale of 0 to 2 · 41% confident" && a.shares.map(\.label) == ["low", "mid", "high"])
    }

    @Test func anotherShapeStaysJSON() throws {
        #expect(try answers(#"{"q":{"type":"noul","noul":7}}"#) == nil)
        #expect(try answers(#"{"q":{"type":"noul","noul":0.9},"r":{"type":"new"}}"#) == nil)
        #expect(try answers(#"{"q":{"type":"score","score":9,"legend":{"0":"a","1":"b"},"probabilities":{"0":1,"1":0}}}"#) == nil)
        #expect(try answers("{}") == nil)
        let r = MCPResult(content: [.text(#"{"response":{"answers":{"q":{"type":"new"}}}}"#)])
        guard case .json = ResultSorter.parts(r).first else { Issue.record("not shown as JSON"); return }
        let good = MCPResult(content: [.text(#"{"model":"m","latency_ms":1240,"response":{"answers":{"q":{"type":"noul","noul":0.9}}}}"#)])
        guard case .answers(let list, let note, let json) = ResultSorter.parts(good).first else { Issue.record("no answers"); return }
        #expect(list.count == 1 && note == "m · 1.2 s" && json.contains("latency_ms"))
    }

    /// A help that would wrap in a column gets the whole width of the form.
    @Test func aLongHelpIsNotPutInAColumn() throws {
        let fields = FormBuilder.fields(try JSONValue.parse(#"""
        {"type": "object", "properties": {"a": {"type": "boolean", "description": "Quicker, less detail."}, "b": {"type": "boolean"},
          "c": {"type": "boolean", "description": "Set true to also return the figures of each item, which takes longer."}}}
        """#))
        #expect(fields.filter(\.hasShortHelp).map(\.name).sorted() == ["a", "b"])
    }
}
