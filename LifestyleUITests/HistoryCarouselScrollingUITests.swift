import XCTest

@MainActor
final class HistoryCarouselScrollingUITests: XCTestCase {
    func testFastSwipeAndHoldReorderCoexistInAllHistoryCarousels() throws {
        continueAfterFailure = false
        let fixture = InBodyTestPDF()
        let app = XCUIApplication()
        app.launchEnvironment["LIFESTYLE_UI_STORAGE_ID"] = UUID().uuidString
        app.launchEnvironment["LIFESTYLE_UI_BODY_PDF"] = try fixture.makePDF(fixture.reportRows).base64EncodedString()
        app.launchArguments = ["-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
        XCTAssertTrue(app.navigationBars["Питание"].waitForExistence(timeout: 15))
        app.tabBars.buttons["Состав тела"].tap()
        app.buttons["body.importPDF"].tap()
        XCTAssertTrue(app.buttons["body.saveMeasurement"].waitForExistence(timeout: 10))
        app.buttons["body.saveMeasurement"].tap()
        XCTAssertTrue(app.buttons["body.savedOriginal"].waitForExistence(timeout: 10))
        app.buttons["body.openHistory"].tap()

        for (category, firstKey, secondKey) in [
            ("Показатели", "weight", "bodyFatPercentage"),
            ("Сегменты", "leftArm", "rightArm"),
            ("Цели", "dailyCalories", "targetWeight")
        ] {
            app.buttons[category].tap()
            let first = app.buttons["body.history.chip." + firstKey]
            let second = app.buttons["body.history.chip." + secondKey]
            XCTAssertTrue(first.waitForExistence(timeout: 8), category)
            XCTAssertTrue(second.isHittable, category)
            let y = second.frame.midY
            let before = second.frame.minX
            pan(app, from: second.frame.midX, to: 24, y: y)
            let after = second.exists ? second.frame.minX : -app.frame.width
            XCTAssertLessThan(after, before - 30, "Обычный свайп прокручивает: " + category)

            for _ in 0..<4 {
                pan(app, from: 30, to: app.frame.width - 30, y: y)
                if first.isHittable && first.frame.minX >= 15 { break }
            }
            XCTAssertTrue(first.isHittable && second.isHittable, category)
            XCTAssertLessThan(first.frame.minX, second.frame.minX, "Свайп не меняет порядок: " + category)
            XCTAssertTrue(first.isSelected, "Свайп не меняет выбор: " + category)

            second.press(forDuration: 1, thenDragTo: first)
            XCTAssertLessThan(second.frame.minX, first.frame.minX, "Удержание переставляет: " + category)
            XCTAssertTrue(first.isSelected, "Перенос не меняет выбор: " + category)
            second.tap()
            XCTAssertTrue(second.isSelected, "Короткое нажатие выбирает: " + category)

            let afterReorder = first.frame.minX
            pan(app, from: first.frame.midX, to: 24, y: y)
            let scrolled = first.exists ? first.frame.minX : -app.frame.width
            XCTAssertLessThan(scrolled, afterReorder - 30, "Свайп работает после переноса: " + category)
        }
    }

    private func pan(_ app: XCUIApplication, from x: CGFloat, to targetX: CGFloat, y: CGFloat) {
        let origin = app.coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: x, dy: y)).press(forDuration: 0.01,
            thenDragTo: origin.withOffset(CGVector(dx: targetX, dy: y)))
    }
}
