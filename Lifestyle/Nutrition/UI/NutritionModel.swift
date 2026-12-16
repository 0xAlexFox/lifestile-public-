import Foundation
import Observation

@MainActor
@Observable
final class NutritionModel {
    @ObservationIgnored private var storage: NutritionStore?
    var store: NutritionStore { get throws {
        guard let storage else { throw NutritionError.invalid("Хранилище закрыто на время восстановления.") }
        return storage
    } }
    func closeForMaintenance() { storage = nil }
    private(set) var foods: [FoodVersion] = []
    private(set) var entries: [FoodEntry] = []
    private(set) var goals: [GoalVersion] = []
    private(set) var drafts: [NutritionDraft] = []
    private(set) var preferences = NutritionPreferences()
    private(set) var activityPolicies: [NutritionActivityPolicy] = []
    private(set) var activityGoals: [NutritionActivityGoalSnapshot] = []
    var error: String?
    init(store: NutritionStore) throws { self.storage = store; try reload() }
    func reload() throws {
        foods = try store.values(FoodVersion.self, kind: .food)
        entries = try store.values(FoodEntry.self, kind: .entry)
        goals = try store.values(GoalVersion.self, kind: .goal)
        drafts = try store.values(NutritionDraft.self, kind: .draft)
        preferences = try store.values(NutritionPreferences.self, kind: .preferences).first ?? NutritionPreferences()
        activityPolicies = try store.values(NutritionActivityPolicy.self, kind: .activityPolicy)
        activityGoals = try store.values(NutritionActivityGoalSnapshot.self, kind: .activityGoal)
    }
    var catalog: [FoodVersion] {
        Dictionary(grouping: foods, by: \.familyID).values.compactMap { $0.max { $0.revision < $1.revision } }
            .filter { !$0.archived }.sorted { $0.snapshot.name.localizedStandardCompare($1.snapshot.name) == .orderedAscending }
    }
    func goal(on day: String) -> GoalVersion? {
        goals.filter { $0.effectiveDay <= day }.max { a, b in a.effectiveDay == b.effectiveDay ? a.revision < b.revision : a.effectiveDay < b.effectiveDay }
    }
    func activityPolicy(on day: String) -> NutritionActivityPolicy? {
        activityPolicies.filter { $0.effectiveDay <= day }.max {
            ($0.effectiveDay, $0.revision) < ($1.effectiveDay, $1.revision)
        }
    }

    func activityGoal(on day: String) -> NutritionActivityGoalSnapshot? {
        activityGoals.filter { $0.day == day }.max { $0.revision < $1.revision }
    }

    func saveActivityPolicy(from day: String, source: NutritionActiveEnergySource?, included: Decimal?, now: Date = Date()) throws {
        let today = NutritionDay.key(now, zone: preferences.timeZoneID)
        guard day >= today else { throw NutritionError.invalid("Выберите сегодняшний день или будущую дату.") }
        guard (source == nil) == (included == nil) else { throw NutritionError.invalid("Выберите источник и подтвердите уже учтённые калории.") }
        if let included {
            guard let goal = goal(on: day) else { throw NutritionError.invalid("Сначала задайте базовую цель на дату начала.") }
            try NutritionActivityGoal.validateIncluded(included, base: goal.calories())
        }
        let current = activityPolicy(on: day)
        let fingerprint = source?.fingerprint
        if current?.sourceFingerprint == fingerprint, current?.sourceName == source?.name, current?.included == included { return }
        let policy = NutritionActivityPolicy(effectiveDay: day, revision: (activityPolicies.map(\.revision).max() ?? 0) + 1,
                                             sourceFingerprint: fingerprint, sourceName: source?.name, included: included)
        try store.put(policy, id: policy.id, kind: .activityPolicy, day: day)
        activityPolicies.append(policy)
    }

    func confirmActivityGoal(day: String, zone: String, goalID: UUID, policyID: UUID, observed: Decimal, now: Date = Date()) throws {
        let previous = activityGoal(on: day)
        guard previous.map({ $0.timeZoneID == zone }) ?? true,
              let goal = previous.flatMap({ snapshot in goals.first { $0.id == snapshot.goalID } }) ?? goal(on: day),
              let policy = previous.flatMap({ snapshot in activityPolicies.first { $0.id == snapshot.policyID } }) ?? activityPolicy(on: day),
              goal.id == goalID, policy.id == policyID else {
            throw NutritionError.invalid("Цель или источник изменились. Проверьте обновлённый расчёт.")
        }
        if previous?.observed == observed { return }
        let snapshot = NutritionActivityGoalSnapshot(day: day, timeZoneID: zone, revision: (previous?.revision ?? 0) + 1,
                                                    goalID: goalID, policyID: policyID, observed: observed, confirmedAt: now)
        try snapshot.validate()
        _ = try snapshot.result(goal: goal, policy: policy)
        try store.put(snapshot, id: snapshot.id, kind: .activityGoal, day: day)
        activityGoals.append(snapshot)
    }
    func zone(on day: String) -> String { entries.first { $0.day == day }?.timeZoneID ?? preferences.timeZoneID }
    func dayEntries(_ day: String, meal: Meal? = nil) -> [FoodEntry] {
        entries.filter { $0.day == day && (meal == nil || $0.meal == meal) }.sorted { $0.createdAt < $1.createdAt }
    }
    func save(_ entry: FoodEntry, draftID: UUID) throws {
        try entry.validate(); try store.put(entry, id: entry.id, kind: .entry, day: entry.day, removingDraft: draftID)
         try reload()
    }
    func save(_ food: FoodVersion, draftID: UUID) throws {
        try food.validate(); try store.put(food, id: food.id, kind: .food, removingDraft: draftID)
         try reload()
    }
    func save(_ goal: GoalVersion, draftID: UUID) throws {
        try goal.validate(); try store.put(goal, id: goal.id, kind: .goal, day: goal.effectiveDay, removingDraft: draftID)
         try reload()
    }
    func savePreferences(_ prefs: NutritionPreferences) throws {
        try prefs.validate(); try store.put(prefs, id: NutritionStore.preferencesID, kind: .preferences); preferences = prefs
    }
    func removeEntry(_ id: UUID) throws { try store.delete(ids: [id]); try reload() }
    func removeDraft(_ id: UUID) throws { try store.delete(ids: [id]); drafts.removeAll { $0.id == id } }
    func persistDraft<T: Encodable>(_ value: T, id: UUID, kind: String) throws {
        let d = NutritionDraft(id: id, kind: kind, payload: try NutritionCodec.encode(value), updatedAt: Date())
        try store.put(d, id: id, kind: .draft)
        drafts.removeAll { $0.id == id }; drafts.append(d)
    }
    func changeCatalog(_ food: FoodVersion, archive: Bool = false) throws {
        var next = food; next.snapshot.versionID = UUID(); next.revision += 1
        if archive { next.archived = true } else { next.favorite.toggle() }
        try store.put(next, id: next.id, kind: .food); try reload()
    }
    var nextGoalRevision: Int { (goals.map(\.revision).max() ?? 0) + 1 }
    func measurementToken(_ m: BodyMeasurement) -> String {
        let fields: [BodyMeasurementMetric] = [.weight, .height, .age]
        return m.id.uuidString + ":" + fields.map { key in
            m.metrics[key].map { "\($0.unit.rawValue):\(NSDecimalNumber(decimal: $0.value).stringValue)" } ?? "unknown"
        }.joined(separator: ":")
    }
    func proposedMeasurement(in values: [BodyMeasurement]) -> BodyMeasurement? {
        guard preferences.suggestMeasurements else { return nil }
        guard let latest = values.first(where: { $0.metrics[.weight]?.unit == .kilograms }),
              !preferences.handledMeasurements.contains(measurementToken(latest)) else { return nil }
        return latest
    }
    func handleMeasurement(_ m: BodyMeasurement, stop: Bool = false) throws {
        var p = preferences; p.handledMeasurements.insert(measurementToken(m)); if stop { p.suggestMeasurements = false }; try savePreferences(p)
    }
}
