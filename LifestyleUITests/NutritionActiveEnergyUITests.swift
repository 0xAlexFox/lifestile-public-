import XCTest

@MainActor
final class NutritionActiveEnergyUITests: XCTestCase {
    func testOpeningActivityLeavesHealthConnectionOptIn() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["LIFESTYLE_UI_STORAGE_ID"] = UUID().uuidString
        app.launchArguments = ["-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU", "-nutrition.activeEnergy.enabled", "NO"]
        app.launch()

        XCTAssertTrue(app.navigationBars["Питание"].waitForExistence(timeout: 15))
        let activity = app.buttons["nutrition.activeEnergy"]
        for _ in 0..<4 {
            if activity.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(activity.isHittable)
        activity.tap()

        XCTAssertTrue(app.navigationBars["Активная энергия"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Подключить Apple Health"].isHittable)
        XCTAssertFalse(app.buttons["Обновить"].exists)
    }
}
