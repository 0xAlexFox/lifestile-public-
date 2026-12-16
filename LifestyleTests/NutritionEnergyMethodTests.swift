import XCTest
@testable import Lifestyle

final class NutritionEnergyMethodTests: XCTestCase {
    private struct Examples: Decodable { var cases: [Example] }
    private struct Example: Decodable {
        var id: String; var method: EnergyMethodID; var version: Int
        var inputs: Inputs; var expectedRestKcal: String; var expectedGoalKcal: String?
        struct Inputs: Decodable {
            var sex: EquationSex?; var age: Int; var weightKg: String?; var heightCm: String?
            var lbmKg: String?; var activityFactor: String?; var goalAdjustmentKcal: String?
        }
    }
    func testAllPassportExamplesUseExactDecimalAndHalfEvenDisplayOnly() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "nutrition-energy-methods", withExtension: "json"))
        let examples = try JSONDecoder().decode(Examples.self, from: Data(contentsOf: url)).cases
        XCTAssertEqual(examples.count, 18)
        for e in examples {
            var i = GoalInputs(); i.method = .init(id: e.method, version: e.version)
            i.sex = e.inputs.sex; i.age = e.inputs.age
            i.weight = e.inputs.weightKg.flatMap { Decimal(string: $0) }; i.height = e.inputs.heightCm.flatMap { Decimal(string: $0) }
            if let lbm = e.inputs.lbmKg.flatMap({ Decimal(string: $0) }) {
                i.leanBodyMass = .init(kilograms: lbm, source: "Синтетический эталон", confirmedAt: Date(timeIntervalSince1970: 0))
            }
            XCTAssertEqual(try i.restingEnergy(), Decimal(string: e.expectedRestKcal), e.id)
            if let goal = e.expectedGoalKcal {
                i.path = .habitual; i.coefficient = e.inputs.activityFactor.flatMap { Decimal(string: $0) }
                i.adjustment = e.inputs.goalAdjustmentKcal.flatMap { Decimal(string: $0) } ?? 0
                XCTAssertEqual(try i.calories(), Decimal(string: goal), e.id)
            }
        }
        XCTAssertEqual(EnergyMethods.display(Decimal(string: "1820.5")).filter { !$0.isWhitespace }, "1820")
        XCTAssertEqual(EnergyMethods.display(Decimal(string: "1821.5")).filter { !$0.isWhitespace }, "1822")
        let exact = Decimal(string: "1919.026")!
        _ = EnergyMethods.display(exact, digits: 1); XCTAssertEqual(exact, Decimal(string: "1919.026"))
    }
    func testAgeBoundariesMissingFieldsAndInvalidMassNeverChooseAnotherMethod() throws {
        var i = GoalInputs(); i.method = .init(id: .schofield); i.sex = .male; i.weight = 70
        for (age, expected) in [(18,"1746.19"),(29,"1746.19"),(30,"1676.14"),(59,"1676.14"),(60,"1407.47")] {
            i.age = age; XCTAssertEqual(try i.restingEnergy(), Decimal(string: expected))
        }
        i.age = 17; XCTAssertThrowsError(try i.calories())
        i.age = 35; i.sex = nil; XCTAssertThrowsError(try i.calories())
        i.sex = .male
        for value in [Decimal(0), -1, .nan] { i.weight = value; XCTAssertThrowsError(try i.calories()) }
        i.weight = 70; i.method = .init(id: .harrisBenedict); XCTAssertThrowsError(try i.calories())
        i.height = 180; i.age = 18; XCTAssertNoThrow(try i.calories())
        i.method = .init(id: .owen); i.sex = .male; i.age = 82; XCTAssertNoThrow(try i.calories())
        i.age = 83; XCTAssertThrowsError(try i.calories())
        i.sex = .female; i.age = 65; XCTAssertNoThrow(try i.calories())
        i.age = 66; XCTAssertThrowsError(try i.calories())
        i.age = 18; i.weight = 40; XCTAssertNoThrow(try i.calories(), "Масса выборки не выдается за жёсткую границу")
        i.method = .init(id: .schofield, version: 99); XCTAssertThrowsError(try i.calories())
        i.path = .manual; i.manualCalories = 2500; XCTAssertEqual(try i.calories(), 2500)
    }
    func testCunninghamRequiresIndependentConfirmedLBMAndPositiveResult() throws {
        var i = GoalInputs(); i.method = .init(id: .cunningham); i.age = 35
        XCTAssertThrowsError(try i.calories())
        i.leanBodyMass = .init(kilograms: 60, source: "Подтверждённый LBM", confirmedAt: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(try i.calories(), 1820)
        i.weight = 59; XCTAssertThrowsError(try i.calories())
        i.weight = 60; XCTAssertEqual(try i.calories(), 1820)
        i.leanBodyMass?.source = " "; XCTAssertThrowsError(try i.calories())
        i.leanBodyMass?.source = "Источник"; i.leanBodyMass?.kilograms = 0; XCTAssertThrowsError(try i.calories())
        i.method = .init(id: .harrisBenedict); i.sex = .male; i.height = 1; i.weight = 1; i.age = 100
        XCTAssertThrowsError(try i.calories(), "Неположительный результат недопустим")
    }
}
