import Foundation

/// The shape rules of docs/orion-tool.schema.json, applied to the raw JSON object so that
/// every problem is reported, each starting with the field it is about, in the same words as
/// scripts/check_tool.py where they overlap. Keep the two in step: the shared fixtures in
/// Tests/fixtures/manifests are run through both.
enum ManifestShape {
    /// A field that this app does not know, perhaps because the tool is newer (spec 0067).
    static func isUnknownField(_ problem: String) -> Bool { problem.hasSuffix(": unknown field") }

    private static let topKeys: Set<String> = ["contract", "id", "name", "summary", "kind", "repository",
                                               "ctl", "install", "features", "mcp", "requires",
                                               "memory_gb", "actions"]
    private static let required = ["contract", "id", "name", "summary", "kind", "repository", "ctl", "features"]

    static func problems(_ o: [String: Any]) -> [String] {
        var p: [String] = []
        for key in required where o[key] == nil { p.append("\(key): missing (required)") }
        for key in o.keys.sorted() where !topKeys.contains(key) { p.append("\(key): unknown field") }

        if let v = o["contract"], !(isInt(v)) { p.append("contract: should be integer") }
        string(o, "id", &p, pattern: #"^[a-z][a-z0-9-]*\z"#, max: 32)
        string(o, "name", &p, min: 1, max: 40)
        string(o, "summary", &p, min: 1, max: 200)
        if let v = o["kind"] {
            if !((v as? String).map { ["server", "cli"].contains($0) } ?? false) {
                p.append("kind: should be \"server\" or \"cli\"")
            }
        }
        string(o, "repository", &p, pattern: #"^https://\S+\z"#)
        relpath(o, "ctl", "ctl", &p)

        if let v = o["features"] {
            if let list = v as? [Any] {
                if list.isEmpty { p.append("features: needs at least 1 item(s)") }
                let strings = list.compactMap { $0 as? String }
                if strings.count != list.count { p.append("features: every item should be a string") }
                if Set(strings).count != strings.count { p.append("features: has the same item twice") }
                for (i, f) in strings.enumerated() where !matches(f, #"^[a-z][a-z.]*[a-z]\z"#) {
                    p.append("features[\(i)]: \"\(f)\" has the wrong form")
                }
            } else { p.append("features: should be array") }
        }

        if let v = o["install"] {
            if let install = v as? [String: Any] {
                object(install, "install", ["script", "installed_when"], required: ["script", "installed_when"], &p)
                relpath(install, "script", "install.script", &p)
                relpath(install, "installed_when", "install.installed_when", &p)
            } else { p.append("install: should be object") }
        }
        if let v = o["mcp"] {
            if let mcp = v as? [String: Any] {
                object(mcp, "mcp", ["path", "help", "hide", "advanced", "last", "forms", "choices", "files", "short"], required: ["path"], &p)
                if let h = mcp["help"] {
                    if let help = h as? [String: Any] {
                        for key in help.keys.sorted() { string(help, key, &p, field: "mcp.help.\(key)", max: 160) }
                    } else { p.append("mcp.help: should be object") }
                }
                if let f = mcp["forms"] {
                    if let forms = f as? [String: Any] {
                        for key in forms.keys.sorted() {
                            if !((forms[key] as? String).map { FormBuilder.forms.contains($0) } ?? false) {
                                p.append("mcp.forms.\(key): should be \"options\", \"levels\" or \"questions\"")
                            }
                        }
                    } else { p.append("mcp.forms: should be object") }
                }
                if let s = mcp["short"] {
                    if let short = s as? [String: Any] {
                        for key in short.keys.sorted() { string(short, key, &p, field: "mcp.short.\(key)", min: 1, max: 20) }
                    } else { p.append("mcp.short: should be object") }
                }
                if let c = mcp["choices"] {
                    if let choices = c as? [String: Any] {
                        for key in choices.keys.sorted() { names(choices, key, "mcp.choices.\(key)", #"^(?s:.)+\z"#, &p) }
                    } else { p.append("mcp.choices: should be object") }
                }
                if let f = mcp["files"] {
                    if let files = f as? [String: Any] {
                        for key in files.keys.sorted() {
                            let at = "mcp.files.\(key)"
                            guard let source = files[key] as? [String: Any] else { p.append("\(at): should be object"); continue }
                            object(source, at, ["list", "extensions", "or"], required: ["list"], &p)
                            if let list = source["list"], (list as? [String]).map({ $0.isEmpty || $0.contains("") }) ?? true {
                                p.append("\(at).list: should be a command, as a list of words")
                            }
                            names(source, "extensions", "\(at).extensions", #"^[a-z0-9]+\z"#, &p)
                            if (source["extensions"] as? [Any])?.isEmpty == true { p.append("\(at).extensions: is empty") }
                            string(source, "or", &p, field: "\(at).or", min: 1)
                        }
                    } else { p.append("mcp.files: should be object") }
                }
                names(mcp, "hide", "mcp.hide", #"^[^\s.]+\.[^\s.]+\z"#, &p)
                for key in ["advanced", "last"] { names(mcp, key, "mcp.\(key)", #"^(?s:.)+\z"#, &p) }
                string(mcp, "path", &p, field: "mcp.path", pattern: #"^/\S*\z"#)
            } else { p.append("mcp: should be object") }
        }
        if let v = o["requires"] {
            if let r = v as? [String: Any] {
                object(r, "requires", ["macos", "arch", "commands"], required: [], &p)
                string(r, "macos", &p, field: "requires.macos", pattern: #"^[0-9]+(\.[0-9]+){0,2}\z"#)
                if let a = r["arch"], !((a as? String).map { ["arm64", "any"].contains($0) } ?? false) {
                    p.append("requires.arch: should be \"arm64\" or \"any\"")
                }
                if let c = r["commands"] {
                    if let list = c as? [Any] {
                        for (i, item) in list.enumerated()
                        where !((item as? String).map { matches($0, #"^[A-Za-z0-9._+-]+\z"#) } ?? false) {
                            p.append("requires.commands[\(i)]: has the wrong form")
                        }
                    } else { p.append("requires.commands: should be array") }
                }
            } else { p.append("requires: should be object") }
        }
        if let v = o["memory_gb"] {
            if let m = v as? [String: Any] {
                object(m, "memory_gb", ["typical", "max"], required: ["typical"], &p)
                for key in ["typical", "max"] {
                    if let n = m[key] {
                        if let d = number(n) { if d < 0 { p.append("memory_gb.\(key): below 0") } }
                        else { p.append("memory_gb.\(key): should be number") }
                    }
                }
            } else { p.append("memory_gb: should be object") }
        }
        if let v = o["actions"] {
            if let list = v as? [Any] {
                for (i, item) in list.enumerated() { action(item, "actions[\(i)]", &p) }
            } else { p.append("actions: should be array") }
        }
        return p
    }

    private static func action(_ item: Any, _ at: String, _ p: inout [String]) {
        guard let a = item as? [String: Any] else { p.append("\(at): should be object"); return }
        object(a, at, ["id", "title", "short", "description", "args", "long", "params", "advanced", "for"], required: ["id", "title", "args"], &p)
        string(a, "id", &p, field: "\(at).id", pattern: #"^[a-z][a-z0-9-]*\z"#)
        string(a, "title", &p, field: "\(at).title", min: 1, max: 60)
        string(a, "short", &p, field: "\(at).short", min: 1, max: 20)
        string(a, "description", &p, field: "\(at).description", min: 1, max: 200)
        string(a, "for", &p, field: "\(at).for", min: 1)
        if let args = a["args"], !((args as? [Any])?.allSatisfy { $0 is String } ?? false) {
            p.append("\(at).args: should be an array of strings")
        }
        for key in ["long", "advanced"] where a[key].map({ !isBool($0) }) ?? false { p.append("\(at).\(key): should be boolean") }
        if let params = a["params"] {
            guard let list = params as? [Any] else { p.append("\(at).params: should be array"); return }
            for (j, item) in list.enumerated() {
                let pat = "\(at).params[\(j)]"
                guard let q = item as? [String: Any] else { p.append("\(pat): should be object"); continue }
                object(q, pat, ["name", "title", "type", "required", "positional", "choices", "description", "extensions", "always"],
                       required: ["name", "title", "type"], &p)
                string(q, "name", &p, field: "\(pat).name", pattern: #"^[a-z][a-z0-9-]*\z"#)
                string(q, "title", &p, field: "\(pat).title", min: 1)
                if let t = q["type"], !((t as? String).map { ["string", "integer", "number", "boolean", "file", "save"].contains($0) } ?? false) {
                    p.append("\(pat).type: should be string, integer, number, boolean, file or save")
                }
                if let e = q["extensions"], !((e as? [Any]).map { !$0.isEmpty && $0.allSatisfy { $0 is String } } ?? false) {
                    p.append("\(pat).extensions: should be a non-empty array of strings")
                }
                for key in ["required", "positional", "always"] where q[key] != nil && !isBool(q[key]!) {
                    p.append("\(pat).\(key): should be boolean")
                }
            }
        }
    }

    // MARK: helpers

    private static func object(_ o: [String: Any], _ at: String, _ allowed: Set<String>, required: [String],
                               _ p: inout [String]) {
        for key in required where o[key] == nil { p.append("\(at).\(key): missing (required)") }
        for key in o.keys.sorted() where !allowed.contains(key) { p.append("\(at).\(key): unknown field") }
    }

    private static func string(_ o: [String: Any], _ key: String, _ p: inout [String], field: String? = nil,
                               pattern: String? = nil, min: Int? = nil, max: Int? = nil) {
        guard let v = o[key] else { return }
        let f = field ?? key
        guard let s = v as? String else { p.append("\(f): should be string"); return }
        if let min, s.count < min { p.append("\(f): is empty or too short") }
        if let max, s.count > max { p.append("\(f): longer than \(max) characters") }
        if let pattern, !matches(s, pattern) { p.append("\(f): \"\(s.prefix(60))\" has the wrong form") }
    }

    /// A list of different strings of one form.
    private static func names(_ o: [String: Any], _ key: String, _ field: String, _ pattern: String, _ p: inout [String]) {
        guard let v = o[key] else { return }
        guard let list = v as? [Any] else { p.append("\(field): should be array"); return }
        for (i, item) in list.enumerated() where !((item as? String).map { matches($0, pattern) } ?? false) {
            p.append("\(field)[\(i)]: has the wrong form")
        }
        let strings = list.compactMap { $0 as? String }
        if Set(strings).count != strings.count { p.append("\(field): has the same item twice") }
    }

    /// A relative path that stays in the tool's folder: no leading "/", no "..", no spaces.
    private static func relpath(_ o: [String: Any], _ key: String, _ field: String, _ p: inout [String]) {
        guard let v = o[key] else { return }
        guard let s = v as? String else { p.append("\(field): should be string"); return }
        let parts = s.split(separator: "/", omittingEmptySubsequences: false)
        if s.isEmpty || s.hasPrefix("/") || parts.contains("..") || !matches(s, #"^\S+\z"#) {
            p.append("\(field): \"\(s.prefix(60))\" has the wrong form")
        }
    }

    private static func matches(_ s: String, _ pattern: String) -> Bool {
        s.range(of: pattern, options: .regularExpression) != nil
    }

    private static func isBool(_ v: Any) -> Bool {
        (v as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() } ?? false
    }

    private static func isInt(_ v: Any) -> Bool {
        guard let n = v as? NSNumber, !isBool(n) else { return false }
        return !CFNumberIsFloatType(n)
    }

    private static func number(_ v: Any) -> Double? {
        guard let n = v as? NSNumber, !isBool(n) else { return nil }
        return n.doubleValue
    }
}
