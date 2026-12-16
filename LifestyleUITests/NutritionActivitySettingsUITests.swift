import XCTest

@MainActor
final class NutritionActivitySettingsUITests: XCTestCase {
    func testActivitySettingCanBeChangedInBothDirections() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["LIFESTYLE_UI_STORAGE_ID"] = UUID().uuidString
        app.launchArguments = ["-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU", "-nutrition.activeEnergy.enabled", "NO"]
        app.launch()

        XCTAssertTrue(app.staticTexts["Сводка"].waitForExistence(timeout: 15))
        app.buttons["Действия питания"].tap()
        app.buttons["Поправка по активности"].tap()
        XCTAssertTrue(app.navigationBars["Поправка по активности"].waitForExistence(timeout: 8))
        let toggle = app.switches["nutrition.includeActiveCalories"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "0")
        let control = toggle.switches.firstMatch
        if control.exists {
            control.tap()
        } else {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
        }
        XCTAssertEqual(toggle.value as? String, "1")
        if control.exists {
            control.tap()
        } else {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
        }
        XCTAssertEqual(toggle.value as? String, "0")
        app.buttons["Закрыть"].tap()
        XCTAssertTrue(app.staticTexts["Сводка"].waitForExistence(timeout: 5))
        app.buttons["Действия питания"].tap()
        app.buttons["Поправка по активности"].tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "0")
    }
}
