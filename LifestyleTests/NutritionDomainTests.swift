import XCTest
@testable import Lifestyle

final class NutritionDomainTests: XCTestCase {
    func testIndependentUnitsServingSnapshotsAndUnknownTotals() throws {
        let liquid = FoodSnapshot(versionID: UUID(), name: "Напиток", brand: "", preparation: "", kind: .product,
                                  unit: .milliliters, basis: 100, nutrients: .init(calories: 80, protein: 4, fat: 4, carbohydrate: 7), source: "Тест")
        let entry = FoodEntry(id: UUID(), day: "2026-12-01", timeZoneID: "Europe/Moscow", meal: .breakfast,
                              food: liquid, amount: 400, usesServingCount: false, createdAt: Date())
        try entry.validate()
        XCTAssertEqual(entry.nutrients.calories, 320)
        XCTAssertEqual(entry.nutrients.carbohydrate, 28)
        var package = liquid; package.versionID = UUID(); package.kind = .package; package.unit = .grams
        package.basis = 350; package.nutrients = .init(calories: 670, protein: 40, fat: 22, carbohydrate: 78)
        var saved = entry; saved.food = package; saved.amount = Decimal(string: "0.5")!; saved.usesServingCount = true
        XCTAssertEqual(saved.nutrients.calories, 335)
        package.nutrients.calories = 999
        XCTAssertEqual(saved.nutrients.calories, 335, "Запись хранит снимок, не ссылку на изменяемый каталог")
        let total = Nutrients.sum([entry.nutrients, .init(calories: nil, protein: 0, fat: nil, carbohydrate: 0)])
        XCTAssertNil(total.calories); XCTAssertEqual(total.protein, 16); XCTAssertNil(total.fat)
        saved.amount = 0; XCTAssertThrowsError(try saved.validate())
        XCTAssertFalse(NutritionDay.isValid("2026-02-30"))
        XCTAssertEqual(try NutritionNumber.parse("0,5"), Decimal(string: "0.5"))
        XCTAssertThrowsError(try NutritionNumber.parse("nan"))
    }

    func testMacroRulesRemainderPercentagesAndConflicts() throws {
        var plan = MacroPlan()
        plan.rules = [.protein: .init(value: Decimal(string: "1.7"), unit: .perKilogram), .fat: .init(value: Decimal(string: "0.8"), unit: .perKilogram)]
        let result = try plan.calculate(calories: 2500, weight: 87)
        XCTAssertEqual(result.grams[.protein], Decimal(string: "147.9"))
        XCTAssertEqual(result.grams[.fat], Decimal(string: "69.6"))
        XCTAssertEqual(result.grams[.carbohydrate], Decimal(string: "320.5"))
        XCTAssertThrowsError(try plan.calculate(calories: 2500, weight: nil))
        XCTAssertThrowsError(try plan.calculate(calories: 1000, weight: 87))
        plan.remainder = .protein; plan.rules = [.fat: .init(value: 100), .carbohydrate: .init(value: 100)]
        XCTAssertEqual(try plan.calculate(calories: 2500, weight: nil).grams[.protein], 300)
        plan.rules[.fat] = nil
        let partial = try plan.calculate(calories: 2500, weight: nil)
        XCTAssertFalse(partial.isComplete); XCTAssertNil(partial.grams[.protein]); XCTAssertEqual(partial.unallocatedCalories, 2100)
        plan.mode = .percentages; plan.percentages = [.protein: 20, .fat: 30, .carbohydrate: 50]
        let percent = try plan.calculate(calories: 2500, weight: nil)
        XCTAssertEqual(percent.grams[.protein], 125); XCTAssertEqual(percent.grams[.carbohydrate], Decimal(string: "312.5"))
        XCTAssertEqual(try plan.calculate(calories: 3000, weight: nil).grams[.fat], 100)
        plan.percentages[.carbohydrate] = 40
        XCTAssertEqual(try plan.calculate(calories: 2500, weight: nil).unallocatedCalories, 250)
        plan.percentages[.carbohydrate] = 60
        XCTAssertFalse(try plan.calculate(calories: 2500, weight: nil).isComplete)
    }

    func testGoalPathsMifflinPassportAndManualIndependence() throws {
        var inputs = GoalInputs()
        inputs.sex = .male; inputs.age = 35; inputs.height = 180; inputs.weight = 87
        XCTAssertEqual(try inputs.calories(), 1825)
        inputs.sex = .female; XCTAssertEqual(try inputs.calories(), 1659)
        inputs.sex = .male; inputs.path = .habitual; inputs.coefficient = Decimal(string: "1.4")
        XCTAssertEqual(try inputs.calories(), 2555)
        inputs.age = 18; XCTAssertThrowsError(try inputs.calories())
        inputs = GoalInputs(); inputs.path = .manual; inputs.manualCalories = 2500
        XCTAssertEqual(try inputs.calories(), 2500)
        inputs.manualCalories = -1; XCTAssertThrowsError(try inputs.calories())
    }
}
