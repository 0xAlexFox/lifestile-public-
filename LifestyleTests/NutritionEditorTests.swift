import XCTest
@testable import Lifestyle

@MainActor
final class NutritionEditorTests: XCTestCase {
    func testManualDraftIgnoresInactiveFormulaFieldsAndKeepsOperationIdentity() throws {
        var d = GoalEditorDraft(day: "2026-12-02", zone: "Europe/Moscow", revision: 1)
        d.path = .manual; d.manual = "2500"; d.height = "не заполнено"; d.coefficient = "ошибка"; d.adjustment = "-"
        d.macroEnabled = true; d.mode = .percentages; d.percentages = [.protein: "20", .fat: "30", .carbohydrate: "50"]
        let restored = try NutritionCodec.decode(GoalEditorDraft.self, from: NutritionCodec.encode(d))
        XCTAssertEqual(try restored.goal(), try d.goal())
        XCTAssertEqual(try restored.goal().inputs.calories(), 2500)
        XCTAssertEqual(try restored.goal().macros?.calculate(calories: 2500, weight: nil).grams[.protein], 125)
        XCTAssertNotEqual(restored.id, restored.goalID)
        let fixture = InBodyTestPDF()
        let measurement = try BodyMeasurement(confirming: InBodyPDFParser.parse(fixture.makePDF(fixture.reportRows)))
        var sourceDraft = GoalEditorDraft(day: "2026-12-02", zone: "Europe/Moscow", revision: 1)
        sourceDraft.take(measurement)
        XCTAssertEqual(sourceDraft.weight, "73,45"); XCTAssertEqual(sourceDraft.height, "177"); XCTAssertEqual(sourceDraft.age, "39")
        XCTAssertEqual(sourceDraft.measurementID, measurement.id)
        XCTAssertNil(sourceDraft.sex, "Пол не выдумывается из отчёта")
    }
    func testRecipeMeasuredYieldAndEntryDraftDoNotCommitUntilConfirmed() throws {
        var product = FoodEditorDraft(); product.name = "Сырой продукт"; product.calories = "200"; product.protein = "10"; product.fat = "10"; product.carbohydrate = "15"
        let raw = try product.food().snapshot
        var recipe = FoodEditorDraft(kind: .recipe); recipe.name = "Готовое блюдо"; recipe.basis = "150"
        recipe.ingredients = [RecipeIngredient(food: raw, quantity: 200)]
        let food = try recipe.food()
        XCTAssertEqual(food.snapshot.nutrients.calories, 400)
        let draft = EntryEditorDraft(food: food.snapshot, day: "2026-12-02", zone: "Europe/Moscow", meal: .lunch)
        var restored = try NutritionCodec.decode(EntryEditorDraft.self, from: NutritionCodec.encode(draft))
        restored.amount = "75"
        XCTAssertEqual(try restored.entry().nutrients.calories, 200)
        let serving = try FoodEditorDraft(serving: restored.entry()).food()
        XCTAssertEqual(serving.snapshot.kind, .portion); XCTAssertEqual(serving.snapshot.basis, 75)
        XCTAssertEqual(serving.snapshot.nutrients.calories, 200)
        XCTAssertEqual(restored.entryID, draft.entryID); XCTAssertNotEqual(draft.id, draft.entryID)
        recipe.basis = ""; XCTAssertThrowsError(try recipe.food())
    }
}
