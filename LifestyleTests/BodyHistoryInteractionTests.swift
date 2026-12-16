import XCTest
@testable import Lifestyle

@MainActor
final class BodyHistoryInteractionTests: XCTestCase {
    func testDoneAcceptsShownLBMButStillRejectsMissingSourceAndImpossibleMass() throws {
        var draft = GoalEditorDraft(day: "2026-12-13", zone: "Europe/Moscow", revision: 1)
        draft.method = .init(id: .cunningham); draft.age = "35"; draft.weight = "80"
        draft.setLBM("60"); draft.setLBMSource("Синтетический DXA")
        XCTAssertThrowsError(try draft.inputs().calories())
        let moment = Date(timeIntervalSince1970: 1_800_000_000)
        let goal = try draft.acceptingShownInputs(at: moment).goal()
        XCTAssertEqual(goal.inputs.leanBodyMass?.kilograms, 60)
        XCTAssertEqual(goal.inputs.leanBodyMass?.source, "Синтетический DXA")
        XCTAssertEqual(goal.inputs.leanBodyMass?.confirmedAt, moment)
        draft.setLBMSource("")
        XCTAssertThrowsError(try draft.acceptingShownInputs(at: moment).goal())
        draft.setLBMSource("Синтетический DXA"); draft.setLBM("90")
        XCTAssertThrowsError(try draft.acceptingShownInputs(at: moment).goal())
    }

    func testReorderingPreservesHiddenFieldsAndAppendsNewMetrics() {
        let saved = BodyHistoryOrder.moving("fat", to: "muscle", visible: ["weight", "muscle", "fat"], saved: "weight,water,muscle,fat")
        XCTAssertEqual(BodyHistoryOrder.sorted(["weight", "muscle", "fat", "water", "protein"], saved: saved, id: { $0 }),
                       ["weight", "water", "fat", "muscle", "protein"])
        XCTAssertEqual(BodyHistoryOrder.sorted(["trunk", "leftArm", "rightArm"], saved: "trunk,trunk,obsolete,leftArm", id: { $0 }),
                       ["trunk", "leftArm", "rightArm"])
        XCTAssertEqual(BodyHistoryOrder.moving("external", to: "trunk", visible: ["trunk", "leftArm"], saved: "trunk,leftArm"), "trunk,leftArm")
    }

    func testDeleteUpdatesModelPurgesPDFAndAllowsReimportWithoutAffectingOtherRecords() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = try BodyMeasurementStore.applicationStoreURL(in: root)
        let store = try BodyMeasurementStore(url: url)
        let fixture = InBodyTestPDF()
        let firstPDF = try fixture.makePDF(fixture.reportRows)
        let first = try BodyMeasurement(confirming: InBodyPDFParser.parse(firstPDF))
        let nextRows = fixture.reportRows.filter { !$0.text.hasPrefix("Дата") } + [.init("Дата 08.02.27 09:31", x: 492, y: 762)]
        let nextPDF = try fixture.makePDF(nextRows)
        let next = try BodyMeasurement(confirming: InBodyPDFParser.parse(nextPDF))
        try store.save(first, originalPDF: firstPDF)
        try store.save(next, originalPDF: nextPDF)
        let model = BodyMeasurementProgress(storeFactory: { store })
        model.openIfNeeded()
        model.selectedID = first.id
        try model.delete(first)
        XCTAssertEqual(model.measurements.map(\.id), [next.id])
        XCTAssertNil(model.selectedID)
        let reopened = try BodyMeasurementStore(url: url)
        XCTAssertNil(try reopened.originalPDF(for: first.id))
        XCTAssertNil(try reopened.existing(pdfSHA256: first.pdfSHA256))
        XCTAssertEqual(try reopened.originalPDF(for: next.id), nextPDF)
        XCTAssertEqual(try reopened.load().map(\.id), [next.id])
        XCTAssertEqual(try reopened.save(first, originalPDF: firstPDF), .saved(first))
    }

    func testFailedDeletionKeepsModelRecordAndOriginalPDF() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = try BodyMeasurementStore.applicationStoreURL(in: root)
        var failWrites = false
        let store = try BodyMeasurementStore(url: url, saveContext: { context in
            if failWrites { throw CocoaError(.fileWriteUnknown) }
            try context.save()
        })
        let fixture = InBodyTestPDF()
        let pdf = try fixture.makePDF(fixture.reportRows)
        let measurement = try BodyMeasurement(confirming: InBodyPDFParser.parse(pdf))
        try store.save(measurement, originalPDF: pdf)
        let model = BodyMeasurementProgress(storeFactory: { store })
        model.openIfNeeded()
        failWrites = true
        XCTAssertThrowsError(try model.delete(measurement))
        XCTAssertEqual(model.measurements, [measurement])
        let reopened = try BodyMeasurementStore(url: url)
        XCTAssertEqual(try reopened.load(), [measurement])
        XCTAssertEqual(try reopened.originalPDF(for: measurement.id), pdf)
    }
}
