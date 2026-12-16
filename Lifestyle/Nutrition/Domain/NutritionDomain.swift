import Foundation

enum NutritionError: LocalizedError {
    case invalid(String)
    var errorDescription: String? { if case .invalid(let message) = self { return message }; return nil }
}

enum NutritionNumber {
    static func parse(_ text: String) throws -> Decimal {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard value.count <= 18, value.range(of: #"^-?\d+(\.\d+)?$"#, options: .regularExpression) != nil,
              let number = Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")), !number.isNaN else {
            throw NutritionError.invalid("Введите число, например 125 или 0,5.")
        }
        return number
    }
    static func optional(_ text: String) throws -> Decimal? { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : try parse(text) }
    static func string(_ number: Decimal?, digits: Int = 1) -> String {
        guard let number else { return "—" }
        let f = NumberFormatter(); f.locale = Locale(identifier: "ru_RU"); f.numberStyle = .decimal
        f.maximumFractionDigits = digits; f.minimumFractionDigits = 0
        return f.string(from: NSDecimalNumber(decimal: number)) ?? "—"
    }
    static func positive(_ value: Decimal, _ label: String) throws {
        guard !value.isNaN, value > 0, value <= 1_000_000_000 else { throw NutritionError.invalid("\(label): нужно положительное число не больше 1 000 000 000.") }
    }
}

enum FoodUnit: String, Codable, CaseIterable, Identifiable, Sendable {
    case grams, milliliters
    var id: String { rawValue }
    var title: String { self == .grams ? "г" : "мл" }
}
enum FoodKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case product, recipe, portion, package
    var id: String { rawValue }
    var title: String { switch self { case .product: "Продукт"; case .recipe: "Рецепт"; case .portion: "Порция"; case .package: "Упаковка" } }
    var isServing: Bool { self == .portion || self == .package }
}
enum Nutrient: String, Codable, CaseIterable, Identifiable, Sendable {
    case protein, fat, carbohydrate
    var id: String { rawValue }
    var title: String { switch self { case .protein: "Белки"; case .fat: "Жиры"; case .carbohydrate: "Углеводы" } }
    var energy: Decimal { self == .fat ? 9 : 4 }
}
struct Nutrients: Codable, Equatable, Sendable {
    var calories: Decimal?
    var protein: Decimal?
    var fat: Decimal?
    var carbohydrate: Decimal?
    static let zero = Nutrients(calories: 0, protein: 0, fat: 0, carbohydrate: 0)
    subscript(_ nutrient: Nutrient) -> Decimal? {
        get { switch nutrient { case .protein: protein; case .fat: fat; case .carbohydrate: carbohydrate } }
        set { switch nutrient { case .protein: protein = newValue; case .fat: fat = newValue; case .carbohydrate: carbohydrate = newValue } }
    }
    func scaled(_ factor: Decimal) -> Self {
        Self(calories: calories.map { $0 * factor }, protein: protein.map { $0 * factor }, fat: fat.map { $0 * factor }, carbohydrate: carbohydrate.map { $0 * factor })
    }
    static func sum(_ values: [Self]) -> Self {
        func total(_ key: KeyPath<Self, Decimal?>) -> Decimal? {
            let known = values.compactMap { $0[keyPath: key] }; return known.count == values.count ? known.reduce(0, +) : nil
        }
        return Self(calories: total(\.calories), protein: total(\.protein), fat: total(\.fat), carbohydrate: total(\.carbohydrate))
    }
    func validate() throws {
        for value in [calories, protein, fat, carbohydrate].compactMap({ $0 }) {
            guard !value.isNaN, value >= 0, value <= 1_000_000_000 else { throw NutritionError.invalid("Нутриенты: используйте неотрицательные значения или оставьте поле пустым.") }
        }
    }
}
struct FoodSnapshot: Codable, Equatable, Sendable {
    var versionID: UUID
    var name: String
    var brand: String
    var preparation: String
    var kind: FoodKind
    var unit: FoodUnit
    var basis: Decimal
    var nutrients: Nutrients
    var source: String
    func validate() throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name.count <= 200, brand.count <= 200,
              preparation.count <= 200, source.count <= 500 else { throw NutritionError.invalid("Проверьте название продукта (до 200 символов).") }
        try NutritionNumber.positive(basis, "Основа состава"); try nutrients.validate()
    }
}
struct RecipeIngredient: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var food: FoodSnapshot
    var quantity: Decimal
    var nutrients: Nutrients { food.nutrients.scaled(quantity / food.basis) }
    func validate() throws {
        try food.validate(); try NutritionNumber.positive(quantity, "Количество ингредиента")
        guard food.kind == .product else { throw NutritionError.invalid("В первом этапе ингредиентами рецепта могут быть только продукты.") }
    }
}
struct FoodVersion: Codable, Equatable, Identifiable, Sendable {
    var id: UUID { snapshot.versionID }
    var familyID: UUID
    var revision: Int
    var snapshot: FoodSnapshot
    var ingredients: [RecipeIngredient]
    var archived: Bool
    var favorite: Bool
    func validate() throws {
        try snapshot.validate()
        guard revision > 0, revision < 1_000_000_000, ingredients.count <= 1_000 else { throw NutritionError.invalid("Проверьте версию и количество ингредиентов.") }
        if snapshot.kind == .recipe {
            guard !ingredients.isEmpty else { throw NutritionError.invalid("Добавьте ингредиенты рецепта.") }
            for i in ingredients { try i.validate() }
            guard snapshot.nutrients == Nutrients.sum(ingredients.map(\.nutrients)) else { throw NutritionError.invalid("Состав рецепта не соответствует ингредиентам.") }
        } else if !ingredients.isEmpty { throw NutritionError.invalid("Ингредиенты допускаются только в рецепте.") }
    }
}
enum Meal: String, Codable, CaseIterable, Identifiable, Sendable {
    case breakfast, lunch, dinner, snack
    var id: String { rawValue }
    var title: String { switch self { case .breakfast: "Завтрак"; case .lunch: "Обед"; case .dinner: "Ужин"; case .snack: "Перекус" } }
}
struct FoodEntry: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var day: String
    var timeZoneID: String
    var meal: Meal
    var food: FoodSnapshot
    var amount: Decimal
    var usesServingCount: Bool
    var createdAt: Date
    var nutrients: Nutrients { food.nutrients.scaled(usesServingCount ? amount : amount / food.basis) }
    var quantityText: String {
        usesServingCount ? "\(NutritionNumber.string(amount)) × \(NutritionNumber.string(food.basis)) \(food.unit.title)" : "\(NutritionNumber.string(amount)) \(food.unit.title)"
    }
    func validate() throws {
        guard NutritionDay.isValid(day), TimeZone(identifier: timeZoneID) != nil, createdAt.timeIntervalSince1970.isFinite else { throw NutritionError.invalid("Проверьте день и часовой пояс записи.") }
        try food.validate(); try NutritionNumber.positive(amount, "Количество")
        if usesServingCount && !food.kind.isServing { throw NutritionError.invalid("У продукта нет сохранённой порции или упаковки.") }
    }
}
enum NutritionDay {
    static func key(_ date: Date, zone: String) -> String {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: zone) ?? TimeZone(identifier: "Europe/Moscow")!
        let d = c.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", d.year!, d.month!, d.day!)
    }
    static func isValid(_ key: String) -> Bool {
        let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian); f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0); f.dateFormat = "yyyy-MM-dd"; f.isLenient = false
        return key.count == 10 && f.date(from: key).map { f.string(from: $0) == key } == true
    }
    static func title(_ key: String) -> String {
        let input = DateFormatter(); input.locale = Locale(identifier: "en_US_POSIX"); input.timeZone = TimeZone(secondsFromGMT: 0); input.dateFormat = "yyyy-MM-dd"
        guard let date = input.date(from: key) else { return "Дата неизвестна" }
        let f = DateFormatter(); f.locale = Locale(identifier: "ru_RU"); f.timeZone = TimeZone(secondsFromGMT: 0); f.dateFormat = "d MMMM yyyy 'г.'"
        return f.string(from: date)
    }
}
enum MacroUnit: String, Codable, CaseIterable, Identifiable, Sendable {
    case grams, percent, perKilogram
    var id: String { rawValue }
    var title: String { switch self { case .grams: "г/день"; case .percent: "% калорий"; case .perKilogram: "г/кг" } }
}
struct MacroRule: Codable, Equatable, Sendable {
    var value: Decimal?
    var unit: MacroUnit = .grams
    func grams(calories: Decimal, weight: Decimal?, nutrient: Nutrient) throws -> Decimal? {
        guard let value else { return nil }
        guard !value.isNaN, value >= 0, value <= 1_000_000 else { throw NutritionError.invalid("Значение БЖУ должно быть неотрицательным.") }
        switch unit {
        case .grams: return value
        case .percent:
            guard value <= 100 else { throw NutritionError.invalid("Доля одного нутриента не может быть больше 100%.") }
            return calories * value / 100 / nutrient.energy
        case .perKilogram:
            guard let weight else { throw NutritionError.invalid("Для г/кг подтвердите массу тела.") }
            try NutritionNumber.positive(weight, "Масса тела"); return weight * value
        }
    }
}
enum MacroMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case remainder, percentages
    var id: String { rawValue }
    var title: String { self == .remainder ? "По остатку" : "Доли калорий" }
}
struct MacroPlan: Codable, Equatable, Sendable {
    var mode: MacroMode = .remainder
    var remainder: Nutrient = .carbohydrate
    var rules: [Nutrient: MacroRule] = [:]
    var percentages: [Nutrient: Decimal] = [:]
    func calculate(calories: Decimal, weight: Decimal?) throws -> MacroResult {
        let result = try project(calories: calories, weight: weight)
        guard result.overallocatedCalories == 0 else {
            throw NutritionError.invalid("Белки, жиры и углеводы занимают на \(NutritionNumber.string(result.overallocatedCalories)) ккал больше цели. Измените ограничения или цель.")
        }
        return result
    }

    func project(calories: Decimal, weight: Decimal?) throws -> MacroResult {
        try NutritionNumber.positive(calories, "Калорийная цель")
        var result: [Nutrient: Decimal] = [:]
        if mode == .percentages {
            guard percentages.values.allSatisfy({ !$0.isNaN && $0 >= 0 && $0 <= 100 }) else { throw NutritionError.invalid("Доли должны быть от 0 до 100%.") }
            let sum = percentages.values.reduce(0, +)
            guard percentages.count == 3, sum == 100 else { return MacroResult(grams: [:], unallocatedCalories: calories * (100 - sum) / 100, isComplete: false) }
            for n in Nutrient.allCases { result[n] = calories * percentages[n]! / 100 / n.energy }
        } else {
            var allocated: Decimal = 0
            for n in Nutrient.allCases where n != remainder {
                guard let rule = rules[n], let value = try rule.grams(calories: calories, weight: weight, nutrient: n) else { continue }
                result[n] = value
                if rule.unit == .percent, let share = rule.value {
                    allocated += calories * share / 100
                } else {
                    allocated += value * n.energy
                }
            }
            guard allocated <= calories else {
                return MacroResult(grams: result, unallocatedCalories: 0, isComplete: false, overallocatedCalories: allocated - calories)
            }
            guard result.count == 2 else { return MacroResult(grams: result, unallocatedCalories: calories - allocated, isComplete: false) }
            result[remainder] = (calories - allocated) / remainder.energy
        }
        return MacroResult(grams: result, unallocatedCalories: 0, isComplete: true)
    }
}
struct MacroResult: Equatable, Sendable {
    var grams: [Nutrient: Decimal]
    var unallocatedCalories: Decimal
    var isComplete: Bool
    var overallocatedCalories: Decimal = 0
}
enum CaloriePath: String, Codable, CaseIterable, Identifiable, Sendable {
    case rest, habitual, manual
    var id: String { rawValue }
    var title: String { switch self { case .rest: "По энергии покоя"; case .habitual: "С привычной активностью"; case .manual: "Ввести вручную" } }
}
enum EquationSex: String, Codable, CaseIterable, Identifiable, Sendable {
    case male, female
    var id: String { rawValue }
    var title: String { self == .male ? "Мужской" : "Женский" }
}
struct GoalInputs: Codable, Equatable, Sendable {
    var path: CaloriePath = .rest
    var sex: EquationSex?
    var age: Int?
    var height: Decimal?
    var weight: Decimal?
    var coefficient: Decimal?
    var adjustment: Decimal = 0
    var manualCalories: Decimal?
    var measurementID: UUID?
    var measurementDay: String?
    /// Nil identifies the frozen E1 Mifflin variant; never infer a newer method.
    var method: EnergyMethodSelection?
    var leanBodyMass: ConfirmedLeanBodyMass?
    func restingEnergy() throws -> Decimal { try EnergyMethods.estimate(self).calories }
    func calories() throws -> Decimal {
        let value: Decimal
        switch path {
        case .manual:
            guard let manualCalories else { throw NutritionError.invalid("Введите дневную калорийность.") }; value = manualCalories
        case .rest: value = try restingEnergy()
        case .habitual:
            guard let coefficient, coefficient >= 1, coefficient <= 5 else { throw NutritionError.invalid("Подтвердите коэффициент активности от 1 до 5.") }
            value = try restingEnergy() * coefficient + adjustment
        }
        try NutritionNumber.positive(value, "Калорийная цель"); return value
    }
}
struct GoalVersion: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var revision: Int
    var effectiveDay: String
    var createdAt: Date
    var inputs: GoalInputs
    var macros: MacroPlan?
    var calculation: GoalCalculationSnapshot?
    /// Historical UI reads the saved value; legacy E1 uses its unchanged evaluator.
    func calories() throws -> Decimal { try calculation?.calories ?? inputs.calories() }
    func validate() throws {
        guard NutritionDay.isValid(effectiveDay), revision > 0, revision < 1_000_000_000 else { throw NutritionError.invalid("Проверьте дату действия цели.") }
        let calories: Decimal
        if let calculation { try calculation.validate(inputs: inputs); calories = calculation.calories }
        else {
            guard inputs.method == nil, inputs.leanBodyMass == nil else { throw NutritionError.invalid("Для новой формулы отсутствует снимок расчёта.") }
            calories = try inputs.calories()
        }
        if let macros {
            let result = try macros.calculate(calories: calories, weight: inputs.weight)
            guard result.isComplete else { throw NutritionError.invalid("Завершите распределение БЖУ. Нераспределено \(NutritionNumber.string(result.unallocatedCalories)) ккал.") }
        }
    }
}
struct NutritionPreferences: Codable, Equatable, Sendable {
    var suggestMeasurements = true
    var handledMeasurements: Set<String> = []
    var timeZoneID = "Europe/Moscow"
    var lastExport: Date?
    var includeActiveCalories: Bool?
    func validate() throws {
        guard TimeZone(identifier: timeZoneID) != nil, handledMeasurements.count <= 100_000 else { throw NutritionError.invalid("Настройки питания повреждены.") }
    }
}
struct NutritionDraft: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var kind: String
    var payload: Data
    var updatedAt: Date
}
