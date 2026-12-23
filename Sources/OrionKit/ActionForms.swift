import Foundation

/// A manifest action as a form, and the `ctl` arguments its values make (spec 0015, Part 2).
public enum ActionForms {
    /// One field per param, in the manifest's order.
    public static func fields(_ action: ToolManifest.Action) -> [FormField] {
        (action.params ?? []).map { p in
            let kind: FormField.Kind
            switch p.type {
            case "integer": kind = .integer(min: nil, max: nil)
            case "number": kind = .number(min: nil, max: nil)
            case "boolean": kind = .boolean
            case "file": kind = .text(multiline: false, path: true)
            case "save": kind = .save(extensions: p.extensions ?? [])
            default:
                if let c = p.choices, !c.isEmpty { kind = .choice(c) }
                else { kind = .text(multiline: p.positional == true && p.required == true, path: false) }
            }
            return FormField(name: p.name, label: p.title, help: p.description ?? "", kind: kind,
                             required: p.required == true, defaultValue: nil, extensions: p.extensions ?? [])
        }
    }

    /// The arguments after the `ctl`: the action's `args`, each option as `--name value` (a switch
    /// as `--name`), then the positional values in order, after `--` when one starts with "-".
    public static func arguments(_ action: ToolManifest.Action, _ values: [String: FieldValue])
        -> Result<[String], FormBuilder.Problems> {
        let fields = fields(action)
        let checked: JSONValue
        switch FormBuilder.arguments(fields, values) {
        case .failure(let p): return .failure(p)
        case .success(let v): checked = v
        }
        var options: [String] = []
        var positional: [String] = []
        for p in action.params ?? [] {
            guard let v = checked[p.name] else { continue }
            let text: String
            switch v {
            case .bool(let b):
                if b && p.positional != true { options.append("--\(p.name)") }
                continue
            case .number(let n): text = n.rounded() == n && abs(n) < 1e15 ? String(Int64(n)) : String(n)
            case .string(let s): text = s
            default: text = v.text()
            }
            if p.positional == true { positional.append(text) } else { options += ["--\(p.name)", text] }
        }
        let separator = positional.contains { $0.hasPrefix("-") } ? ["--"] : []
        return .success(action.args + options + separator + positional)
    }

    /// The values with a file in `folder` for a `save` param left empty that always wants one, and
    /// that file.
    public static func withTemporaryFile(_ action: ToolManifest.Action, _ values: [String: FieldValue], in folder: URL)
        -> (values: [String: FieldValue], file: URL?) {
        guard savedFile(action, values) == nil,
              let p = action.params?.first(where: { $0.type == "save" && $0.always == true }) else { return (values, nil) }
        let file = folder.appendingPathComponent(UUID().uuidString + (p.extensions?.first.map { ".\($0)" } ?? ""))
        return (values.merging([p.name: .text(file.path)]) { $1 }, file)
    }

    /// The file a run wrote, for a `save` param that was filled in.
    public static func savedFile(_ action: ToolManifest.Action, _ values: [String: FieldValue]) -> URL? {
        for p in action.params ?? [] where p.type == "save" {
            if case .text(let s)? = values[p.name] {
                let path = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if !path.isEmpty { return URL(fileURLWithPath: (path as NSString).expandingTildeInPath) }
            }
        }
        return nil
    }
}
