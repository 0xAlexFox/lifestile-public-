import Foundation

struct NutritionCalorieBalance {
    let active: Decimal?
    let target: Decimal?
    let remaining: Decimal?

    init(base: Decimal?, eaten: Decimal, missingEntries: Int, active: Decimal?, includesActivity: Bool) {
        self.active = active
        let adjustment = includesActivity ? active ?? 0 : 0
        target = base.map { $0 + adjustment }
        remaining = missingEntries == 0 ? target.map { $0 - eaten } : nil
    }
}

struct NutritionActivityPolicy: Codable, Equatable, Identifiable {
    var id = UUID()
    var version = 1
    var effectiveDay: String
    var revision: Int
    var sourceFingerprint: String?
    var sourceName: String?
    var included: Decimal?

    func validate() throws {
        guard version == 1, NutritionDay.isValid(effectiveDay), (1..<1_000_000_000).contains(revision) else {
            throw NutritionError.invalid("Некорректная версия настройки активности.")
        }
        if let sourceFingerprint, let sourceName, let included,
           sourceFingerprint.utf8.count == 64, sourceFingerprint.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
           !sourceName.isEmpty, sourceName.utf8.count <= 512,
           !included.isNaN, (0..<1_000_000_000).contains(included) { return }
        guard sourceFingerprint == nil, sourceName == nil, included == nil else {
            throw NutritionError.invalid("Проверьте источник и уже учтённые активные калории.")
        }
    }
}

struct NutritionActivityGoalSnapshot: Codable, Equatable, Identifiable {
    var id = UUID()
    var version = 1
    var day: String
    var timeZoneID: String
    var revision: Int
    var goalID: UUID
    var policyID: UUID
    var observed: Decimal
    var confirmedAt: Date

    func validate() throws {
        guard version == 1, NutritionDay.isValid(day), TimeZone(identifier: timeZoneID) != nil,
              (1..<1_000_000_000).contains(revision), confirmedAt.timeIntervalSince1970.isFinite,
              day < NutritionDay.key(confirmedAt, zone: timeZoneID),
              !observed.isNaN, (0...1_000_000_000).contains(observed) else {
            throw NutritionError.invalid("Некорректный снимок цели дня.")
        }
    }

    func result(goal: GoalVersion, policy: NutritionActivityPolicy) throws -> NutritionActivityGoal {
        guard goalID == goal.id, policyID == policy.id, goal.effectiveDay <= day, policy.effectiveDay <= day,
              let included = policy.included else {
            throw NutritionError.invalid("В снимке отсутствует действовавшая цель или настройка активности.")
        }
        return try NutritionActivityGoal(goal: goal, included: included, observed: observed, completed: true)
    }
}

struct NutritionActivityGoal: Equatable {
    let base: Decimal
    let included: Decimal
    let observed: Decimal
    let budgetEnergy: Decimal
    let calories: Decimal
    let macros: MacroResult?

    init(goal: GoalVersion, included: Decimal, observed: Decimal, completed: Bool) throws {
        base = try goal.calories()
        try Self.validateIncluded(included, base: base)
        guard !observed.isNaN, (0...1_000_000_000).contains(observed) else {
            throw NutritionError.invalid("Некорректное значение активной энергии.")
        }
        self.included = included
        self.observed = observed
        budgetEnergy = completed ? observed : max(observed, included)
        calories = base - included + budgetEnergy
        try NutritionNumber.positive(calories, "Цель с поправкой")
        macros = try goal.macros?.project(calories: calories, weight: goal.inputs.weight)
    }

    static func validateIncluded(_ value: Decimal, base: Decimal) throws {
        guard !value.isNaN, value >= 0, value < base else {
            throw NutritionError.invalid("Уже учтённая активность должна быть от нуля до базовой цели, не включая саму цель.")
        }
    }
}
