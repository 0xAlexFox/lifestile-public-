import XCTest
import CryptoKit
@testable import Lifestyle

@MainActor
final class NutritionEnergyPersistenceTests: XCTestCase {
    private let legacyJSON = #"{"id":"E2200000-0000-0000-0000-000000000001","revision":1,"effectiveDay":"2026-12-01","createdAt":"2026-12-01T00:00:00Z","inputs":{"path":"rest","sex":"male","age":35,"height":180,"weight":87,"adjustment":0}}"#
    private func controller() throws -> AppDataController {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("EnergyTests-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let c = AppDataController(paths: .init(support: root)); c.start()
        XCTAssertFalse(c.maintenanceFailed, c.message ?? ""); return c
    }
    private func legacyRecord() throws -> NutritionRecordValue {
        let payload = Data(legacyJSON.utf8), goal = try NutritionCodec.decode(GoalVersion.self, from: payload)
        XCTAssertNil(goal.calculation); XCTAssertNil(goal.inputs.method)
        XCTAssertEqual(try goal.calories(), 1825)
        return NutritionRecordValue(id: goal.id, kind: .goal, day: goal.effectiveDay, payload: payload)
    }
    private func newGoal(revision: Int = 2) throws -> GoalVersion {
        var d = GoalEditorDraft(day: "2026-12-03", zone: "Europe/Moscow", revision: revision)
        d.method = .init(id: .cunningham); d.age = "35"; d.weight = "87"
        d.lbm = "60"; d.lbmSource = "Синтетический LBM"; d.lbmConfirmedAt = d.createdAt
        d.macroEnabled = true; d.mode = .percentages; d.percentages = [.protein:"20", .fat:"30", .carbohydrate:"50"]
        return try d.goal()
    }
    /// Independent tiny writer keeps the E1 framing contract explicit in this test.
    private func archive(_ record: NutritionRecordValue, version: Int, at url: URL) throws {
        let payload = try NutritionCodec.encode(record)
        let hash = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        let header: [String: Any] = ["app":"com.alex.lifestyle", "applicationVersion":"test", "version":version,
            "bodySchema":1, "nutritionSchema":version, "createdAt":"2026-12-01T00:00:00Z", "records":1]
        let frame: [String: Any] = ["kind":"nutrition", "id":record.id.uuidString, "size":payload.count, "sha256":hash]
        var data = Data("LIFESTYLE-E1\n".utf8)
        func append(_ item: Data) {
            var size = UInt32(item.count).bigEndian
            data.append(withUnsafeBytes(of: &size) { Data($0) }); data.append(item)
        }
        append(try JSONSerialization.data(withJSONObject: header)); append(try JSONSerialization.data(withJSONObject: frame))
        data.append(payload); data.append(Data("DONE".utf8)); try data.write(to: url)
    }
    private func restore(_ url: URL, into c: AppDataController) async throws {
        await c.inspect(url); XCTAssertNotNil(c.preview, c.message ?? "")
        await c.prepareExport(insurance: true)
        let insurance = c.paths.support.appendingPathComponent("insurance-\(UUID()).lifestylebackup")
        try FileManager.default.copyItem(at: XCTUnwrap(c.preparedExport), to: insurance)
        try c.exported(to: insurance); XCTAssertTrue(c.insuranceVerified)
        c.restore(); XCTAssertFalse(c.maintenanceFailed, c.message ?? "")
    }
    func testE1ArchiveAndNewGoalSnapshotsSurviveCompleteAppArchiveReplacement() async throws {
        var manualJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(legacyJSON.utf8)) as? [String: Any])
        manualJSON["inputs"] = ["path":"manual", "manualCalories":2500, "adjustment":0]
        let manualE1 = try NutritionCodec.decode(GoalVersion.self, from: JSONSerialization.data(withJSONObject: manualJSON))
        XCTAssertEqual(try manualE1.calories(), 2500); XCTAssertNil(manualE1.inputs.method)
        let c = try controller(), old = try legacyRecord()
        let v1 = c.paths.support.appendingPathComponent("e1.lifestylebackup")
        try archive(old, version: 1, at: v1); try await restore(v1, into: c)
        let model = try XCTUnwrap(c.nutrition), goal = try newGoal()
        XCTAssertEqual(try model.goal(on: "2026-12-01")?.calories(), 1825)
        try model.save(goal, draftID: UUID())
        XCTAssertEqual(model.goals.count, 2)
        let before = try model.store.records()
        XCTAssertEqual(before.first { $0.id == old.id }?.payload, old.payload, "E1 не переписывается при добавлении метода")
        await c.prepareExport()
        let copy = c.paths.support.appendingPathComponent("e2.lifestylebackup")
        try FileManager.default.copyItem(at: XCTUnwrap(c.preparedExport), to: copy); c.cleanupExport()
        let bytes = try Data(contentsOf: copy), offset = Data("LIFESTYLE-E1\n".utf8).count
        let size = bytes[offset..<(offset+4)].reduce(0) { ($0 << 8) | Int($1) }
        let header = try NutritionCodec.decode(AppArchiveHeader.self, from: bytes[(offset+4)..<(offset+4+size)])
        XCTAssertEqual(header.version, 2); XCTAssertEqual(header.nutritionSchema, 2)
        var next = try newGoal(revision: 3); next.effectiveDay = "2026-12-04"; try model.save(next, draftID: UUID())
        try await restore(copy, into: c)
        let restored = try XCTUnwrap(c.nutrition)
        XCTAssertEqual(restored.goals.count, 2); XCTAssertEqual(restored.goal(on: "2026-12-03"), goal)
        XCTAssertEqual(try restored.goal(on: "2026-12-01")?.calories(), 1825)
        XCTAssertEqual(try restored.store.records(), before)
        XCTAssertEqual(try restored.goal(on: "2026-12-03")?.macros?.calculate(calories: 1820, weight: 87).grams[.protein], 91)
    }
    func testUnknownVersionsTamperedSnapshotsAndDowngradedArchivesFailBeforeReplacingData() async throws {
        let c = try controller(), model = try XCTUnwrap(c.nutrition), goal = try newGoal()
        try model.store.put(try legacyRecord())
        let before = try model.store.records(), encoded = try NutritionCodec.encode(goal)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        json["nutritionPayloadVersion"] = 99
        XCTAssertThrowsError(try NutritionCodec.decode(GoalVersion.self, from: JSONSerialization.data(withJSONObject: json)))
        var invalid = goal; invalid.calculation?.calories = 1
        XCTAssertThrowsError(try model.save(invalid, draftID: UUID()))
        invalid = goal; invalid.inputs.method?.version = 99
        XCTAssertThrowsError(try model.save(invalid, draftID: UUID()))
        // A pre-E2 decoder requires top-level id/inputs and cannot ignore the new envelope.
        struct LegacyRequiredFields: Decodable { var id: UUID; var inputs: GoalInputs }
        XCTAssertThrowsError(try JSONDecoder().decode(LegacyRequiredFields.self, from: encoded))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        var value = try XCTUnwrap(object["value"] as? [String: Any])
        var inputs = try XCTUnwrap(value["inputs"] as? [String: Any])
        inputs["method"] = ["id":"unknown.method", "version":1]; value["inputs"] = inputs; object["value"] = value
        XCTAssertThrowsError(try NutritionCodec.decode(GoalVersion.self, from: JSONSerialization.data(withJSONObject: object)))
        let record = NutritionRecordValue(id: goal.id, kind: .goal, day: goal.effectiveDay, payload: encoded)
        for version in [1, 99] {
            let file = c.paths.support.appendingPathComponent("unsupported-\(version).lifestylebackup")
            try archive(record, version: version, at: file); await c.inspect(file)
            XCTAssertNil(c.preview); XCTAssertFalse(c.maintenanceFailed)
            XCTAssertEqual(try model.store.records(), before)
        }
    }
}
