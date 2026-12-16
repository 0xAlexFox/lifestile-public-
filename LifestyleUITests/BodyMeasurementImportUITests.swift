import Foundation
import XCTest

@MainActor
final class BodyMeasurementImportUITests: XCTestCase {
    private let fixture = InBodyTestPDF()

    func testBodyCompositionHomeAndCancellationInSystemFilePicker() {
        let app = launch()
        openBodyComposition(app)
        XCTAssertTrue(app.buttons["body.choosePDF"].exists)
        XCTAssertTrue(app.tabBars.firstMatch.exists)
        let plus = app.buttons["body.importPDF"]
        XCTAssertTrue(plus.waitForExistence(timeout: 5))
        plus.tap()
        let cancel = app.buttons.matching(NSPredicate(format: "label IN %@", ["Отменить", "Cancel"])).firstMatch
        // The first presentation starts the system file provider in a separate process.
        guard cancel.waitForExistence(timeout: 45) else {
            let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            screenshot.name = "System file picker"
            screenshot.lifetime = .keepAlways
            add(screenshot)
            XCTFail("The system file picker did not expose a cancellation button.")
            return
        }
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.buttons["body.choosePDF"].isHittable)
        XCTAssertFalse(app.buttons["body.saveMeasurement"].exists)
    }

    func testPreviewCancelRetrySaveReopenAndDetectDuplicate() throws {
        let app = launch(pdf: try makePDF(), failFirstSave: true)
        openBodyComposition(app)
        openReview(app)
        app.buttons["body.reviewOriginal"].tap()
        XCTAssertTrue(app.buttons["body.closeOriginal"].waitForExistence(timeout: 10))
        app.buttons["body.closeOriginal"].tap()
        app.buttons["body.cancelImport"].tap()
        XCTAssertTrue(app.buttons["body.choosePDF"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["body.latestMeasurement"].exists)

        openReview(app)
        let save = app.buttons["body.saveMeasurement"]
        save.tap()
        XCTAssertTrue(app.staticTexts["body.saveError"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["body.reviewOriginal"].exists)
        XCTAssertEqual(save.label, "Готово")
        save.tap()
        XCTAssertTrue(app.buttons["body.savedOriginal"].waitForExistence(timeout: 10))
        app.terminate()
        app.launch()
        openBodyComposition(app)
        XCTAssertTrue(app.buttons["body.latestMeasurement"].waitForExistence(timeout: 8))
        app.buttons["body.importPDF"].tap()
        let existing = app.buttons["body.openDuplicate"]
        XCTAssertTrue(existing.waitForExistence(timeout: 10))
        existing.tap()
        XCTAssertTrue(app.buttons["body.savedOriginal"].waitForExistence(timeout: 8))
    }

    func testDifferentReportOnSameDayRequiresExplicitSeparateSave() throws {
        let storageID = UUID()
        let app = launch(pdf: try makePDF(), id: storageID)
        openBodyComposition(app)
        openReview(app)
        app.buttons["body.saveMeasurement"].tap()
        XCTAssertTrue(app.buttons["body.savedOriginal"].waitForExistence(timeout: 8))
        app.terminate()
        app.launchEnvironment["LIFESTYLE_UI_BODY_PDF"] = try makePDF(time: "12:45").base64EncodedString()
        app.launch()
        openBodyComposition(app)
        openReview(app)
        app.buttons["body.saveMeasurement"].tap()
        XCTAssertTrue(app.buttons["body.saveSeparately"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Замер за эту дату уже есть."].exists)
        app.buttons["body.saveSeparately"].tap()
        XCTAssertTrue(app.buttons["body.savedOriginal"].waitForExistence(timeout: 8))
        app.buttons["body.openHistory"].tap()
        let history = app.navigationBars["История измерений"]
        XCTAssertTrue(history.waitForExistence(timeout: 8))
        let earlier = app.staticTexts["body.historyDate.0"]
        let later = app.staticTexts["body.historyDate.1"]
        XCTAssertTrue(earlier.waitForExistence(timeout: 8))
        XCTAssertTrue(later.exists)
        XCTAssertTrue(earlier.label.contains("09:31"))
        XCTAssertTrue(later.label.contains("12:45"))
        XCTAssertLessThan(earlier.frame.minX, later.frame.minX)
        XCTAssertTrue(later.isSelected)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "История двух замеров"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        history.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["body.savedOriginal"].waitForExistence(timeout: 8))
    }

    private func launch(pdf: Data? = nil, id: UUID = UUID(), failFirstSave: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["LIFESTYLE_UI_STORAGE_ID"] = id.uuidString
        app.launchEnvironment["LIFESTYLE_UI_BODY_PDF"] = pdf?.base64EncodedString()
        app.launchArguments = ["-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        if failFirstSave { app.launchArguments.append("--fail-first-body-save") }
        app.launch()
        return app
    }

    private func openBodyComposition(_ app: XCUIApplication) {
        XCTAssertTrue(app.navigationBars["Питание"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Состав тела"].tap()
        XCTAssertTrue(app.navigationBars["Состав тела"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["body.importPDF"].waitForExistence(timeout: 8))
    }

    private func openReview(_ app: XCUIApplication) {
        app.buttons["body.importPDF"].tap()
        XCTAssertTrue(app.buttons["body.saveMeasurement"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["body.saveMeasurement"].isEnabled)
    }

    private func makePDF(time: String = "09:31") throws -> Data {
        let rows = fixture.reportRows.filter { !$0.text.hasPrefix("Дата") }
        return try fixture.makePDF(rows + [.init("Дата 07.02.27 \(time)", x: 492, y: 762)])
    }
}
