import XCTest
@testable import Lifestyle

@MainActor
final class NutritionEnergyEditorTests: XCTestCase {
    func testImportedInputsStayDraftOnlyAndRecordTheirActualOrigin() throws {
        let fixture = InBodyTestPDF()
        let m = try BodyMeasurement(confirming: InBodyPDFParser.parse(fixture.makePDF(fixture.reportRows)))
        var draft = GoalEditorDraft(day: "2026-12-03", zone: "Europe/Moscow", revision: 1)
        draft.take(m); draft.sex = .male; draft.method = .init(id: .harrisBenedict)
        XCTAssertNil(draft.lbm); XCTAssertNil(draft.lbmConfirmedAt)
        XCTAssertThrowsError(try draft.goal(), "Возраст отчёта не становится автоматически текущим")
        draft.importedAgeConfirmed = true
        let first = try draft.goal()
        XCTAssertEqual(first.calculation?.resting?.method.id, .harrisBenedict)
        XCTAssertEqual(first.calculation?.sources.first { $0.field == "weight" }?.measurementID, m.id)
        let parsed = try InBodyPDFParser.parse(fixture.makePDF(fixture.reportRows))
        let partial = try BodyMeasurement(confirming: parsed, metrics: [.weight: try XCTUnwrap(m.metrics[.weight])])
        draft.take(partial); draft.importedAgeConfirmed = true
        let mixed = try draft.goal()
        XCTAssertEqual(mixed.calculation?.sources.first { $0.field == "weight" }?.measurementID, partial.id)
        XCTAssertEqual(mixed.calculation?.sources.first { $0.field == "height" }?.measurementID, m.id)
        XCTAssertEqual(mixed.calculation?.sources.first { $0.field == "age" }?.measurementID, m.id)
        draft.weight = "80"; draft.age = "40"
        let changed = try draft.goal()
        XCTAssertEqual(changed.calculation?.sources.first { $0.field == "weight" }?.origin, "manual")
        XCTAssertEqual(changed.calculation?.sources.first { $0.field == "age" }?.origin, "manual")
        XCTAssertNotEqual(changed.calculation?.calories, first.calculation?.calories)
        XCTAssertEqual(first.inputs.weight, m.metrics[.weight]?.value)
        let restored = try NutritionCodec.decode(GoalEditorDraft.self, from: NutritionCodec.encode(draft))
        XCTAssertEqual(try restored.goal(), changed)
        XCTAssertEqual(restored.goalID, draft.goalID)
    }
    func testMethodRequirementsLBMConfirmationAndManualRouteAreIndependent() throws {
        var d = GoalEditorDraft(day: "2026-12-03", zone: "Europe/Moscow", revision: 1)
        d.method = .init(id: .schofield); d.sex = .male; d.age = "30"; d.weight = "70"; d.height = "не нужен"
        XCTAssertEqual(try d.goal().calories(), Decimal(string: "1676.14"))
        d.method = .init(id: .cunningham); d.weight = ""; d.sex = nil; d.lbm = "60"; d.lbmSource = "Отдельный источник"
        XCTAssertThrowsError(try d.goal())
        d.lbmConfirmedAt = d.createdAt
        let goal = try d.goal(); XCTAssertEqual(try goal.calories(), 1820)
        d.setLBM("61"); XCTAssertNil(d.lbmConfirmedAt); XCTAssertThrowsError(try d.goal())
        d.lbmConfirmedAt = d.createdAt; d.setLBMSource("Другой источник")
        XCTAssertNil(d.lbmConfirmedAt); XCTAssertThrowsError(try d.goal())
        var edit = GoalEditorDraft(day: "2026-12-04", zone: "Europe/Moscow", revision: 2, goal: goal)
        XCTAssertEqual(edit.method?.id, .cunningham); XCTAssertEqual(edit.lbm, "60")
        edit.path = .manual; edit.manual = "2500"; edit.age = "ошибка"; edit.coefficient = "ошибка"
        let manual = try edit.goal()
        XCTAssertEqual(try manual.calories(), 2500); XCTAssertNil(manual.inputs.method); XCTAssertNil(manual.calculation?.resting)
        XCTAssertEqual(try goal.calories(), 1820, "Новая версия не меняет прошлый снимок")
        edit.weight = "-1"; XCTAssertThrowsError(try edit.goal())
        let legacy = Data(#"{"id":"E2200000-0000-0000-0000-000000000002","goalID":"E2200000-0000-0000-0000-000000000003","createdAt":"2026-12-01T00:00:00Z","revision":1,"day":"2026-12-01","zone":"Europe/Moscow","path":"rest","sex":"male","age":"35","height":"180","weight":"87","coefficient":"","adjustment":"0","manual":"","macroEnabled":false,"mode":"remainder","remainder":"carbohydrate","macroValues":[],"macroUnits":[],"percentages":[],"restored":false}"#.utf8)
        let old = try NutritionCodec.decode(GoalEditorDraft.self, from: legacy)
        XCTAssertNil(old.method); XCTAssertEqual(try old.goal().calories(), 1825)
        var envelope = try XCTUnwrap(JSONSerialization.jsonObject(with: NutritionCodec.encode(old)) as? [String: Any])
        envelope["nutritionPayloadVersion"] = 99
        XCTAssertThrowsError(try NutritionCodec.decode(GoalEditorDraft.self, from: JSONSerialization.data(withJSONObject: envelope)))
    }
}
