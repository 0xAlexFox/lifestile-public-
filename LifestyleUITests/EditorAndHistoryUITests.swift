import XCTest

@MainActor
final class EditorAndHistoryUITests: XCTestCase {
    func testEmptyDoneAndDirtyCloseDoNotCreateFoodOrAskForConfirmation() {
        continueAfterFailure = false
        let app = launch()
        app.buttons["Моя еда"].tap()
        XCTAssertTrue(app.buttons["nutrition.createFood"].waitForExistence(timeout: 8))
        app.buttons["nutrition.createFood"].tap()
        XCTAssertTrue(app.buttons["nutrition.saveFood"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.buttons["nutrition.saveFood"].label, "Готово")
        app.buttons["nutrition.saveFood"].tap()
        XCTAssertTrue(app.buttons["nutrition.createFood"].waitForExistence(timeout: 8))
        app.buttons["nutrition.createFood"].tap()
        let name = app.textFields["nutrition.foodName"]
        XCTAssertTrue(name.waitForExistence(timeout: 5)); name.tap(); name.typeText("Отменённый продукт")
        app.buttons["Закрыть"].tap()
        XCTAssertTrue(app.buttons["nutrition.createFood"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["Выйти без сохранения"].exists)
        XCTAssertFalse(app.staticTexts["Отменённый продукт"].exists)
        let proof = XCTAttachment(screenshot: app.screenshot()); proof.name = "Пустая форма и закрытие без вопросов"; proof.lifetime = .keepAlways; add(proof)
    }

    func testSwipeDismissDiscardsGoalWithoutConfirmationOrRestoredDraft() {
        continueAfterFailure = false
        let app = launch()
        app.buttons["Задать цель"].tap()
        XCTAssertTrue(app.navigationBars["Цели питания"].waitForExistence(timeout: 8))
        app.buttons["nutrition.goalPath"].tap(); app.buttons["Ввести вручную"].tap()
        let calories = app.textFields["nutrition.manualCalories"]
        XCTAssertTrue(calories.waitForExistence(timeout: 5)); calories.tap(); calories.typeText("2300")
        let start = app.navigationBars["Цели питания"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95))
        start.press(forDuration: 0.1, thenDragTo: end)
        XCTAssertTrue(app.buttons["Задать цель"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["Выйти без сохранения"].exists)
        app.terminate(); app.launch()
        XCTAssertTrue(app.buttons["Задать цель"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.staticTexts["Несохранённые черновики"].exists)
    }

    func testMeasurementDeleteViaSwipeAndLongPressRequiresYesAndSurvivesRelaunch() throws {
        continueAfterFailure = false
        let app = launch(pdf: try pdf())
        importMeasurement(app)
        app.navigationBars.buttons.firstMatch.tap()
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "body.measurement.")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.swipeLeft()
        app.buttons["Удалить запись"].tap()
        XCTAssertTrue(app.buttons["body.cancelDelete"].waitForExistence(timeout: 5))
        app.buttons["body.cancelDelete"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.press(forDuration: 1)
        app.buttons["Удалить запись"].tap()
        XCTAssertTrue(app.buttons["body.confirmDelete"].waitForExistence(timeout: 5))
        let proof = XCTAttachment(screenshot: app.screenshot()); proof.name = "Удаление замера — Да и Нет"; proof.lifetime = .keepAlways; add(proof)
        app.buttons["body.confirmDelete"].tap()
        XCTAssertTrue(app.buttons["body.choosePDF"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["body.latestMeasurement"].exists)
        app.terminate(); app.launch(); app.tabBars.buttons["Состав тела"].tap()
        XCTAssertTrue(app.buttons["body.choosePDF"].waitForExistence(timeout: 8))
        app.buttons["body.importPDF"].tap()
        XCTAssertTrue(app.buttons["body.saveMeasurement"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["body.openDuplicate"].exists)
    }

    func testHistoryDragKeepsSelectionAndSavedSegmentOrderAcrossTissuesAndRelaunch() throws {
        continueAfterFailure = false
        let app = launch(pdf: try pdf())
        importMeasurement(app)
        app.buttons["body.openHistory"].tap()
        app.buttons["Сегменты"].tap()
        let trunk = app.buttons["body.history.chip.trunk"]
        let arm = app.buttons["body.history.chip.leftArm"]
        XCTAssertTrue(trunk.waitForExistence(timeout: 8))
        trunk.press(forDuration: 1, thenDragTo: arm)
        XCTAssertLessThan(trunk.frame.minX, arm.frame.minX)
        XCTAssertTrue(arm.isSelected, "Перенос сохраняет выбранный сегмент")
        trunk.tap()
        app.buttons["Жир"].tap()
        XCTAssertTrue(trunk.isSelected)
        app.buttons["Мышцы"].tap()
        XCTAssertTrue(trunk.isSelected)
        let proof = XCTAttachment(screenshot: app.screenshot()); proof.name = "Общий порядок и выбранный сегмент"; proof.lifetime = .keepAlways; add(proof)
        app.terminate(); app.launch(); app.tabBars.buttons["Состав тела"].tap()
        app.buttons["body.latestMeasurement"].tap(); app.buttons["body.openHistory"].tap(); app.buttons["Сегменты"].tap()
        XCTAssertTrue(trunk.waitForExistence(timeout: 8))
        XCTAssertLessThan(trunk.frame.minX, arm.frame.minX)
        XCTAssertTrue(trunk.isSelected)
    }

    private func launch(pdf: Data? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["LIFESTYLE_UI_STORAGE_ID"] = UUID().uuidString
        app.launchEnvironment["LIFESTYLE_UI_BODY_PDF"] = pdf?.base64EncodedString()
        app.launchArguments = ["-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
        XCTAssertTrue(app.navigationBars["Питание"].waitForExistence(timeout: 15))
        return app
    }
    private func importMeasurement(_ app: XCUIApplication) {
        app.tabBars.buttons["Состав тела"].tap()
        app.buttons["body.importPDF"].tap()
        XCTAssertTrue(app.buttons["body.saveMeasurement"].waitForExistence(timeout: 10))
        app.buttons["body.saveMeasurement"].tap()
        XCTAssertTrue(app.buttons["body.savedOriginal"].waitForExistence(timeout: 10))
    }
    private func pdf() throws -> Data {
        let fixture = InBodyTestPDF()
        return try fixture.makePDF(fixture.reportRows)
    }
}
