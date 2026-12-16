import XCTest

@MainActor
final class NutritionSummaryUITests: XCTestCase {
    func testSummaryAndImmediateActivitySetting() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["LIFESTYLE_UI_STORAGE_ID"] = UUID().uuidString
        app.launchArguments = ["-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU", "-nutrition.activeEnergy.enabled", "NO"]
        app.launch()

        XCTAssertTrue(app.staticTexts["Сводка"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Съедено"].exists)
        XCTAssertTrue(app.staticTexts["Осталось"].exists)
        XCTAssertTrue(app.buttons["nutrition.activeEnergy"].exists)
        app.buttons["Действия питания"].tap()
        app.buttons["Поправка по активности"].tap()

        let toggle = app.switches["nutrition.includeActiveCalories"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 8))
        XCTAssertEqual(toggle.value as? String, "0")
        XCTAssertFalse(app.buttons["Сохранить настройку"].exists)
        XCTAssertFalse(app.datePickers.firstMatch.exists)
        let control = toggle.switches.firstMatch
        if control.exists {
            control.tap()
        } else {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
        }
        XCTAssertEqual(toggle.value as? String, "1")
        app.buttons["Закрыть"].tap()
        XCTAssertTrue(app.buttons["nutrition.activeEnergy"].exists)
        app.terminate()
        app.launch()
        app.buttons["Действия питания"].tap()
        app.buttons["Поправка по активности"].tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: 8))
        XCTAssertEqual(toggle.value as? String, "1")
    }
}
