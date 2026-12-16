import XCTest
@testable import Lifestyle

final class NutritionCalorieBalanceTests: XCTestCase {
    func testSwitchAddsAllActiveCaloriesWhileBurnedRemainsVisible() {
        let off = NutritionCalorieBalance(base: 2_300, eaten: 1_000, missingEntries: 0, active: 350, includesActivity: false)
        let on = NutritionCalorieBalance(base: 2_300, eaten: 1_000, missingEntries: 0, active: 350, includesActivity: true)
        XCTAssertEqual(off.active, 350)
        XCTAssertEqual(on.active, 350)
        XCTAssertEqual(off.target, 2_300)
        XCTAssertEqual(on.target, 2_650)
        XCTAssertEqual(off.remaining, 1_300)
        XCTAssertEqual(on.remaining, 1_650)
    }

    func testMissingActiveEnergyUsesBaseAndPreservesKnownZero() {
        let missing = NutritionCalorieBalance(base: 2_300, eaten: 2_400, missingEntries: 0, active: nil, includesActivity: true)
        let zero = NutritionCalorieBalance(base: 2_300, eaten: 2_400, missingEntries: 0, active: 0, includesActivity: true)
        XCTAssertNil(missing.active)
        XCTAssertEqual(zero.active, 0)
        XCTAssertEqual(missing.remaining, -100)
        XCTAssertEqual(zero.remaining, -100)
        XCTAssertNil(NutritionCalorieBalance(base: 2_300, eaten: 0, missingEntries: 1, active: 350, includesActivity: true).remaining)
        XCTAssertNil(NutritionCalorieBalance(base: nil, eaten: 0, missingEntries: 0, active: 350, includesActivity: true).remaining)
    }

    func testAutomaticSourceUsesOnlyAnUnambiguousSource() {
        let automatic = NutritionActiveEnergySelection(preferredSourceID: "")
        XCTAssertEqual(automatic.resolve(in: ["phone"]), "phone")
        XCTAssertNil(automatic.resolve(in: ["phone", "ring"]))
        XCTAssertNil(automatic.resolve(in: []))
        let chosen = NutritionActiveEnergySelection(preferredSourceID: "ring")
        XCTAssertEqual(chosen.resolve(in: ["phone", "ring"]), "ring")
        XCTAssertNil(chosen.resolve(in: ["phone"]))
    }

    func testSettingsFromExistingInstallDecodeWithSwitchOff() throws {
        let old = Data(#"{"suggestMeasurements":true,"handledMeasurements":[],"timeZoneID":"Europe/Moscow"}"#.utf8)
        var preferences = try NutritionCodec.decode(NutritionPreferences.self, from: old)
        XCTAssertNil(preferences.includeActiveCalories)
        preferences.includeActiveCalories = true
        let restored = try NutritionCodec.decode(NutritionPreferences.self, from: NutritionCodec.encode(preferences))
        XCTAssertTrue(restored.includeActiveCalories == true)
    }
}
