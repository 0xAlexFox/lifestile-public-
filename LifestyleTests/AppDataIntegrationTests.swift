import XCTest
@testable import Lifestyle

@MainActor
final class AppDataIntegrationTests: XCTestCase {
    private func controller() throws -> AppDataController {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NutritionIntegration-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let c = AppDataController(paths: AppStoragePaths(support: root)); c.start()
        XCTAssertFalse(c.maintenanceFailed, c.message ?? "")
        return c
    }
    private func food(_ name: String = "Тестовая порция") -> FoodVersion {
        FoodVersion(familyID: UUID(), revision: 1,
            snapshot: FoodSnapshot(versionID: UUID(), name: name, brand: "", preparation: "Готовый", kind: .package,
                unit: .grams, basis: 350, nutrients: .init(calories: 670, protein: 40, fat: 22, carbohydrate: 78), source: "Синтетический тест"),
            ingredients: [], archived: false, favorite: false)
    }
    func testCommonPlainArchiveReplacesBothStoresAndPreservesPDF() async throws {
        let c = try controller(), f = food()
        try c.nutrition!.save(f, draftID: UUID())
        let entry = FoodEntry(id: UUID(), day: "2026-12-01", timeZoneID: "Europe/Moscow", meal: .lunch,
                              food: f.snapshot, amount: 1, usesServingCount: true, createdAt: Date())
        try c.nutrition!.save(entry, draftID: UUID())
        let fixture = InBodyTestPDF(), pdf = try fixture.makePDF(fixture.reportRows)
        let measurement = try BodyMeasurement(confirming: InBodyPDFParser.parse(pdf))
        _ = try c.bodyMeasurements.storeForDataManagement().save(measurement, originalPDF: pdf)
        await c.prepareExport()
        let archive = try XCTUnwrap(c.preparedExport)
        let copy = c.paths.support.appendingPathComponent("copy.lifestylebackup")
        try FileManager.default.copyItem(at: archive, to: copy)
        try c.exported(to: copy)
        try c.nutrition!.save(food("Лишний продукт"), draftID: UUID())
        await c.inspect(copy)
        XCTAssertEqual(c.preview?.measurements, 1); XCTAssertEqual(c.preview?.entries, 1)
        await c.prepareExport(insurance: true)
        let insurance = c.paths.support.appendingPathComponent("insurance.lifestylebackup")
        try FileManager.default.copyItem(at: XCTUnwrap(c.preparedExport), to: insurance)
        try c.exported(to: insurance); XCTAssertTrue(c.insuranceVerified)
        c.restore()
        XCTAssertFalse(c.maintenanceFailed, c.message ?? "")
        XCTAssertEqual(c.nutrition?.catalog.map(\.snapshot.name), [f.snapshot.name])
        XCTAssertEqual(c.nutrition?.entries.first?.nutrients.calories, 670)
        XCTAssertEqual(try c.bodyMeasurements.storeForDataManagement().originalPDF(for: measurement.id), pdf)
        XCTAssertFalse(c.budget.locked)
        XCTAssertEqual(try c.paths.body.deletingLastPathComponent().resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, false)
    }
    func testCorruptionQuotaAndCancelledPreviewNeverReplaceLiveData() async throws {
        let c = try controller(), f = food(); try c.nutrition!.save(f, draftID: UUID())
        await c.prepareExport(); let prepared = try XCTUnwrap(c.preparedExport)
        let copy = c.paths.support.appendingPathComponent("good.lifestylebackup")
        try FileManager.default.copyItem(at: prepared, to: copy); c.cleanupExport()
        await c.inspect(copy); XCTAssertNotNil(c.preview)
        c.cancelPreview(); XCTAssertNil(c.preview); XCTAssertFalse(c.budget.locked)
        var corrupt = try Data(contentsOf: copy); corrupt[corrupt.count - 5] ^= 0xff
        let bad = c.paths.support.appendingPathComponent("bad.lifestylebackup"); try corrupt.write(to: bad)
        await c.inspect(bad)
        XCTAssertNil(c.preview); XCTAssertEqual(c.nutrition?.catalog.count, 1)
        XCTAssertThrowsError(try c.budget.reserve(AppStorageBudget.limit))
        XCTAssertEqual(c.nutrition?.catalog.first?.id, f.id)
    }
    func testAtomicEntryDraftCommitVersionSnapshotsAndIdempotentCleanup() throws {
        let c = try controller(), model = try XCTUnwrap(c.nutrition), f = food()
        try model.save(f, draftID: UUID())
        var draft = EntryEditorDraft(food: f.snapshot, day: "2026-11-30", zone: "Europe/Moscow", meal: .lunch)
        draft.amount = "0,5"
        let draftID = draft.id, id = draft.entryID
        try model.persistDraft(draft, id: draftID, kind: "entry")
        let entry = FoodEntry(id: id, day: "2026-11-30", timeZoneID: "Europe/Moscow", meal: .lunch,
            food: f.snapshot, amount: Decimal(string: "0.5")!, usesServingCount: true, createdAt: Date())
        try model.save(entry, draftID: draftID); try model.save(entry, draftID: draftID)
        XCTAssertEqual(model.entries.count, 1); XCTAssertTrue(model.drafts.isEmpty)
        var revised = f; revised.snapshot.versionID = UUID(); revised.revision = 2; revised.snapshot.nutrients.calories = 999
        try model.save(revised, draftID: UUID())
        XCTAssertEqual(model.entries.first?.nutrients.calories, 335)
        let ids = try c.deletionPreview(before: "2026-12-01", body: false, entries: true)
        XCTAssertEqual(ids.1, [id]); c.deleteHistory(bodyIDs: ids.0, entryIDs: ids.1)
        XCTAssertFalse(c.maintenanceFailed); XCTAssertTrue(c.nutrition!.entries.isEmpty)
        XCTAssertEqual(c.nutrition!.catalog.first?.snapshot.nutrients.calories, 999)
        XCTAssertFalse(c.budget.locked)
    }
    func testInterruptedReplacementCompletesBeforeOpeningEitherModule() async throws {
        let c = try controller(), first = food("Из копии")
        try c.nutrition!.save(first, draftID: UUID()); await c.prepareExport()
        let copy = c.paths.support.appendingPathComponent("copy.lifestylebackup")
        try FileManager.default.copyItem(at: XCTUnwrap(c.preparedExport), to: copy); c.cleanupExport()
        try c.nutrition!.save(food("После копии"), draftID: UUID()); await c.inspect(copy)
        let candidate = try XCTUnwrap(c.preview).candidate
        c.nutrition!.closeForMaintenance(); c.bodyMeasurements.closeForMaintenance()
        let journal: [String: Any] = ["kind": "replace", "candidateName": candidate.lastPathComponent, "bodyIDs": [], "nutritionIDs": []]
        try JSONSerialization.data(withJSONObject: journal).write(to: c.paths.operations.appendingPathComponent("operation.json"), options: .atomic)
        try FileManager.default.moveItem(at: c.paths.data, to: c.paths.operations.appendingPathComponent("Previous"))
        let recovered = AppDataController(paths: c.paths); recovered.start()
        XCTAssertFalse(recovered.maintenanceFailed, recovered.message ?? "")
        XCTAssertEqual(recovered.nutrition?.catalog.map(\.snapshot.name), [first.snapshot.name])
        XCTAssertFalse(FileManager.default.fileExists(atPath: c.paths.operations.appendingPathComponent("operation.json").path))
    }

}
