import XCTest
@testable import Lifestyle

@MainActor
final class NutritionActivityGoalTests: XCTestCase {
    private let day = "2026-12-06"
    private let zone = "Europe/Moscow"
    private let source = NutritionActiveEnergySource(id: "test.watch", name: "Test Watch")

    private func goal(macros: MacroPlan? = nil, revision: Int = 1) -> GoalVersion {
        GoalVersion(revision: revision, effectiveDay: day, createdAt: Date(timeIntervalSince1970: 0),
                    inputs: GoalInputs(path: .manual, weight: 80, manualCalories: 2_300), macros: macros)
    }

    func testP1UsesObservedEnergyOnlyAfterConfirmedDay() async throws {
        let version = goal()
        let below = try NutritionActivityGoal(goal: version, included: 400, observed: 100, completed: false)
        XCTAssertEqual(below.observed, 100)
        XCTAssertEqual(below.budgetEnergy, 400)
        XCTAssertEqual(below.calories, 2_300)
        XCTAssertEqual(try NutritionActivityGoal(goal: version, included: 400, observed: 600, completed: false).calories, 2_500)
        XCTAssertEqual(try NutritionActivityGoal(goal: version, included: 400, observed: 300, completed: true).calories, 2_200)
        XCTAssertEqual(try NutritionActivityGoal(goal: version, included: 400, observed: 0, completed: true).calories, 1_900)
        XCTAssertThrowsError(try NutritionActivityGoal(goal: version, included: 2_300, observed: 600, completed: false))
    }

    func testMacroProjectionPreservesRulesAndFlagsExcessWithoutInventingRemainder() async throws {
        let plan = MacroPlan(remainder: .carbohydrate, rules: [
            .protein: MacroRule(value: 2, unit: .perKilogram), .fat: MacroRule(value: 55, unit: .percent)
        ])
        let raised = try NutritionActivityGoal(goal: goal(macros: plan), included: 400, observed: 600, completed: false)
        XCTAssertEqual(raised.macros?.grams[.protein], 160)
        XCTAssertEqual(raised.macros?.grams[.carbohydrate], Decimal(string: "121.25"))

        let conflict = MacroPlan(remainder: .carbohydrate, rules: [
            .protein: MacroRule(value: 225, unit: .grams), .fat: MacroRule(value: 125, unit: .grams)
        ])
        let reduced = try NutritionActivityGoal(goal: goal(macros: conflict), included: 400, observed: 0, completed: true)
        XCTAssertEqual(reduced.macros?.grams, [.protein: 225, .fat: 125])
        XCTAssertEqual(reduced.macros?.overallocatedCalories, 125)
        XCTAssertEqual(reduced.macros?.isComplete, false)

        let shares = MacroPlan(mode: .percentages, percentages: [.protein: 20, .fat: 36, .carbohydrate: 44])
        let divided = try NutritionActivityGoal(goal: goal(macros: shares), included: 400, observed: 600, completed: false)
        XCTAssertEqual(divided.macros?.grams, [.protein: 125, .fat: 100, .carbohydrate: 275])
    }

    func testConfirmedDaySurvivesPolicyChangesAndArchiveRoundTrip() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ActivityGoal-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let controller = AppDataController(paths: .init(support: root))
        controller.start()
        let model = try XCTUnwrap(controller.nutrition)
        let base = goal()
        try model.save(base, draftID: UUID())
        let now = NutritionDay.date(day, zone: zone)
        let next = NutritionDay.date("2026-12-07", zone: zone)
        XCTAssertNil(model.activityPolicy(on: day))
        try model.saveActivityPolicy(from: day, source: source, included: 400, now: now)
        let policy = try XCTUnwrap(model.activityPolicy(on: day))
        let fingerprint = try XCTUnwrap(policy.sourceFingerprint)
        XCTAssertNotEqual(fingerprint, source.id)
        XCTAssertTrue(NutritionActiveEnergySelection.fingerprint(fingerprint).matches(source.id))
        XCTAssertFalse(NutritionActiveEnergySelection.fingerprint(fingerprint).matches("another.watch"))
        XCTAssertThrowsError(try model.confirmActivityGoal(day: day, zone: zone, goalID: base.id,
            policyID: policy.id, observed: 300, now: now))
        for value: Decimal in [300, 300, 250] {
            try model.confirmActivityGoal(day: day, zone: zone, goalID: base.id, policyID: policy.id, observed: value, now: next)
        }
        XCTAssertEqual(model.activityGoals.count, 2)
        let activityFolder = try model.store.activityURL.deletingLastPathComponent()
        XCTAssertEqual(try activityFolder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        try model.saveActivityPolicy(from: "2026-12-07", source: nil, included: nil, now: next)
        XCTAssertNil(model.activityPolicy(on: "2026-12-07")?.included)
        XCTAssertEqual(try model.activityGoal(on: day)?.result(goal: base, policy: policy).calories, 2_150)
        XCTAssertNil(model.activityGoal(on: "2026-12-07"))
        var changed = goal(revision: 2)
        changed.inputs.manualCalories = 2_600
        try model.save(changed, draftID: UUID())
        XCTAssertEqual(model.activityGoal(on: day)?.goalID, base.id)

        await controller.prepareExport()
        let copy = try XCTUnwrap(controller.preparedExport)
        let bytes = try Data(contentsOf: copy)
        let offset = Data("LIFESTYLE-E1\n".utf8).count
        let size = bytes[offset..<(offset + 4)].reduce(0) { ($0 << 8) | Int($1) }
        let header = try NutritionCodec.decode(AppArchiveHeader.self, from: bytes[(offset + 4)..<(offset + 4 + size)])
        XCTAssertEqual(header.version, 5)
        let published = root.appendingPathComponent("activity.lifestylebackup")
        try FileManager.default.copyItem(at: copy, to: published)
        controller.cleanupExport()
        await controller.inspect(published)
        XCTAssertNotNil(controller.preview, controller.message ?? "")
        await controller.prepareExport(insurance: true)
        let insurance = root.appendingPathComponent("insurance.lifestylebackup")
        try FileManager.default.copyItem(at: XCTUnwrap(controller.preparedExport), to: insurance)
        try controller.exported(to: insurance)
        controller.restore()
        XCTAssertFalse(controller.maintenanceFailed, controller.message ?? "")
        let restored = try XCTUnwrap(controller.nutrition)
        XCTAssertEqual(restored.activityGoals.count, 2)
        XCTAssertEqual(try restored.activityGoal(on: day)?.result(goal: base, policy: policy).calories, 2_150)
        let restoredFolder = try restored.store.activityURL.deletingLastPathComponent()
        XCTAssertEqual(try restoredFolder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
    }
}
