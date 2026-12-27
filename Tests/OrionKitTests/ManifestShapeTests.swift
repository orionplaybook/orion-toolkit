import Foundation
import Testing
@testable import OrionKit

/// The same fixtures the Python checker's tests read (Tests/contract): both must agree.
@Suite struct ManifestShapeTests {
    static let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("fixtures/manifests")

    static func files(_ kind: String) -> [URL] {
        let dir = fixtures.appendingPathComponent(kind)
        return ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }.sorted { $0.path < $1.path }
    }

    /// Shape problems plus the rules between fields, as strict as the checker: ManifestReader leaves out unknown fields.
    static func problems(_ object: [String: Any], folder: URL) throws -> [String] {
        let shape = ManifestShape.problems(object)
        if !shape.isEmpty { return shape }
        let data = try JSONSerialization.data(withJSONObject: object)
        let m = try JSONDecoder().decode(ToolManifest.self, from: data)
        return ManifestReader.check(m, folder: folder)
    }

    @Test func validFixturesPass() throws {
        let t = try TempFolder()
        defer { withExtendedLifetime(t) {} }
        let files = Self.files("valid")
        #expect(!files.isEmpty)
        for f in files {
            let object = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: f)) as? [String: Any])
            #expect(try Self.problems(object, folder: t.url) == [], "\(f.lastPathComponent)")
        }
    }

    @Test func invalidFixturesFailOnTheirField() throws {
        let t = try TempFolder()
        defer { withExtendedLifetime(t) {} }
        let files = Self.files("invalid")
        #expect(files.count >= 20)
        for f in files {
            let case_ = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: f)) as? [String: Any])
            let field = try #require(case_["field"] as? String)
            let object = try #require(case_["manifest"] as? [String: Any])
            let problems = try Self.problems(object, folder: t.url)
            #expect(problems.contains { $0.split(separator: ":").first.map(String.init) == field },
                    "\(f.lastPathComponent): \(problems)")
        }
    }

    /// The app reads the real tools beside it. The public copy of the app has none.
    @Test func theToolsBesideTheAppAreRead() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        for folder in try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
            switch ManifestReader.read(folder: folder) {
            case .failure(let problem)?: Issue.record("\(folder.lastPathComponent): \(problem)")
            case .success(let m)?: #expect(!m.hasUnknownFields, "\(folder.lastPathComponent) has a field that this app does not know")
            case nil: break
            }
        }
    }

    @Test func everyProblemIsReported() throws {
        let problems = ManifestShape.problems(["contract": 1, "id": "Bad", "colour": "x"])
        #expect(problems.contains("name: missing (required)"))
        #expect(problems.contains("ctl: missing (required)"))
        #expect(problems.contains("colour: unknown field"))
        #expect(problems.contains { $0.hasPrefix("id:") })
        #expect(problems.count >= 6)
    }
}
