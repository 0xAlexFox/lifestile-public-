import XCTest

@MainActor
final class NutritionDiaryUITests: XCTestCase {
    func testCommonBackupExportsThroughSystemFilesPicker() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["LIFESTYLE_UI_STORAGE_ID"] = UUID().uuidString
        app.launchArguments = ["-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
        XCTAssertTrue(app.buttons["Действия питания"].waitForExistence(timeout: 15))
        app.buttons["Действия питания"].tap()
        app.buttons["Настройки питания"].tap()
        app.buttons["Данные приложения"].tap()
        app.buttons["Сохранить копию в «Файлы»"].tap()
        let save = app.buttons.matching(NSPredicate(format: "label IN %@", ["Сохранить", "Save"])).firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 45), "Export must present the system picker without terminating the app")
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 15))
        let success = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Копия записана.")).firstMatch
        for _ in 0..<4 { if success.exists { break }; app.swipeUp() }
        XCTAssertTrue(success.waitForExistence(timeout: 10), "Success requires a readable destination and a matching fingerprint")
        let proof = XCTAttachment(screenshot: app.screenshot()); proof.name = "Verified export through Files"; proof.lifetime = .keepAlways; add(proof)
    }
    func testManualCalorieGoalSavesWithDoneAndPersists() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["LIFESTYLE_UI_STORAGE_ID"] = UUID().uuidString
        app.launchArguments = ["-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
        XCTAssertTrue(app.buttons["Задать цель"].waitForExistence(timeout: 15))
        app.buttons["Задать цель"].tap()
        app.buttons["nutrition.goalPath"].tap()
        app.buttons["Ввести вручную"].tap()
        let calories = app.textFields["nutrition.manualCalories"]
        XCTAssertTrue(calories.waitForExistence(timeout: 5)); calories.tap(); calories.typeText("2500")
        app.buttons["nutrition.saveGoal"].tap()
        XCTAssertFalse(app.buttons["Подтвердить цель"].exists)
        XCTAssertTrue(app.buttons["Изменить цели"].waitForExistence(timeout: 8))
        app.terminate(); app.launch()
        XCTAssertTrue(app.buttons["Изменить цели"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["2 500 ккал"].exists || app.staticTexts["2500 ккал"].exists)
        let proof = XCTAttachment(screenshot: app.screenshot()); proof.name = "Saved manual calorie goal"; proof.lifetime = .keepAlways; add(proof)
    }
    func testCreateFoodRecordPortionAndRelaunchIntoNutrition() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["LIFESTYLE_UI_STORAGE_ID"] = UUID().uuidString
        app.launchArguments = ["-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
        XCTAssertTrue(app.navigationBars["Питание"].waitForExistence(timeout: 15))
        app.buttons["nutrition.add.breakfast"].tap()
        app.buttons["Создать свой продукт"].tap()
        let name = app.textFields["nutrition.foodName"]
        XCTAssertTrue(name.waitForExistence(timeout: 8)); name.tap(); name.typeText("Тестовый продукт")
        let calories = app.textFields["nutrition.foodCalories"]
        if !calories.isHittable { app.swipeUp() }
        calories.tap(); calories.typeText("120")
        app.buttons["nutrition.saveFood"].tap()
        XCTAssertTrue(app.navigationBars["Добавить еду"].waitForExistence(timeout: 10))
        app.buttons.containing(.staticText, identifier: "Тестовый продукт").firstMatch.tap()
        XCTAssertTrue(app.buttons["nutrition.saveEntry"].waitForExistence(timeout: 8))
        app.buttons["Ввести точное количество"].tap()
        let quantity = app.textFields["nutrition.quantity"]
        quantity.tap()
        // Clear without depending on localized editing menus.
        quantity.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 3) + "50")
        app.buttons["nutrition.saveEntry"].tap()
        XCTAssertTrue(app.navigationBars["Питание"].waitForExistence(timeout: 10))
        app.buttons["nutrition.meal.breakfast"].tap()
        XCTAssertTrue(app.staticTexts["Тестовый продукт"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "60")).firstMatch.exists)
        app.tabBars.buttons["Состав тела"].tap()
        app.terminate(); app.launch()
        XCTAssertTrue(app.navigationBars["Питание"].waitForExistence(timeout: 15))
        app.buttons["nutrition.meal.breakfast"].tap()
        XCTAssertTrue(app.staticTexts["Тестовый продукт"].waitForExistence(timeout: 8))
        let proof = XCTAttachment(screenshot: app.screenshot()); proof.name = "Nutrition persisted portion"; proof.lifetime = .keepAlways; add(proof)
    }
}
