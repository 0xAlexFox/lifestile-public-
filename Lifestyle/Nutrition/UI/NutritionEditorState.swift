import Foundation

extension NutritionNumber {
    static func editable(_ value: Decimal?) -> String {
        value.map { NSDecimalNumber(decimal: $0).stringValue.replacingOccurrences(of: ".", with: ",") } ?? ""
    }
}
struct FoodEditorDraft: Codable, Identifiable, Hashable {
    var id = UUID()
    var versionID = UUID()
    var familyID = UUID()
    var revision = 1
    var name = ""
    var brand = ""
    var preparation = ""
    var kind: FoodKind = .product
    var unit: FoodUnit = .grams
    var basis = "100"
    var calories = "", protein = "", fat = "", carbohydrate = ""
    var ingredients: [RecipeIngredient] = []
    var pendingIngredient: FoodSnapshot?
    var pendingIngredientID: UUID?
    var pendingAmount = "100"
    var favorite = false
    var restored = false
    init(kind: FoodKind = .product) { self.kind = kind; if kind.isServing { basis = "" } }
    init(food: FoodVersion) {
        familyID = food.familyID; revision = food.revision + 1; name = food.snapshot.name; brand = food.snapshot.brand
        preparation = food.snapshot.preparation; kind = food.snapshot.kind; unit = food.snapshot.unit
        basis = NutritionNumber.editable(food.snapshot.basis); favorite = food.favorite; ingredients = food.ingredients
        calories = NutritionNumber.editable(food.snapshot.nutrients.calories); protein = NutritionNumber.editable(food.snapshot.nutrients.protein)
        fat = NutritionNumber.editable(food.snapshot.nutrients.fat); carbohydrate = NutritionNumber.editable(food.snapshot.nutrients.carbohydrate)
    }
    init(serving entry: FoodEntry) {
        self.init(kind: .portion)
        name = entry.food.name; brand = entry.food.brand; preparation = entry.food.preparation; unit = entry.food.unit
        basis = NutritionNumber.editable(entry.usesServingCount ? entry.food.basis * entry.amount : entry.amount)
        calories = NutritionNumber.editable(entry.nutrients.calories); protein = NutritionNumber.editable(entry.nutrients.protein)
        fat = NutritionNumber.editable(entry.nutrients.fat); carbohydrate = NutritionNumber.editable(entry.nutrients.carbohydrate)
    }
    func hash(into h: inout Hasher) { h.combine(id) }
    func food() throws -> FoodVersion {
        let nutrients = kind == .recipe ? Nutrients.sum(ingredients.map(\.nutrients)) :
            Nutrients(calories: try NutritionNumber.optional(calories), protein: try NutritionNumber.optional(protein),
                      fat: try NutritionNumber.optional(fat), carbohydrate: try NutritionNumber.optional(carbohydrate))
        let f = FoodVersion(familyID: familyID, revision: revision,
            snapshot: FoodSnapshot(versionID: versionID, name: name.trimmingCharacters(in: .whitespacesAndNewlines), brand: brand,
                preparation: preparation, kind: kind, unit: unit, basis: try NutritionNumber.parse(basis), nutrients: nutrients, source: "Мой продукт"),
            ingredients: kind == .recipe ? ingredients : [], archived: false, favorite: favorite)
        try f.validate(); return f
    }
}
struct EntryEditorDraft: Codable, Identifiable, Hashable {
    var id = UUID()
    var entryID = UUID()
    var food: FoodSnapshot
    var day: String
    var timeZoneID: String
    var meal: Meal
    var amount: String
    var usesServingCount: Bool
    var createdAt = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
    var editing = false
    var restored = false
    init(food: FoodSnapshot, day: String, zone: String, meal: Meal) {
        self.food = food; self.day = day; self.timeZoneID = zone; self.meal = meal
        usesServingCount = food.kind.isServing; amount = food.kind.isServing ? "1" : "100"
    }
    init(entry: FoodEntry) {
        food = entry.food; day = entry.day; timeZoneID = entry.timeZoneID; meal = entry.meal
        amount = NutritionNumber.editable(entry.amount); usesServingCount = entry.usesServingCount
        entryID = entry.id; createdAt = entry.createdAt; editing = true
    }
    func hash(into h: inout Hasher) { h.combine(id) }
    func entry(zone: String? = nil) throws -> FoodEntry {
        let e = FoodEntry(id: entryID, day: day, timeZoneID: zone ?? timeZoneID, meal: meal, food: food,
            amount: try NutritionNumber.parse(amount), usesServingCount: usesServingCount, createdAt: createdAt)
        try e.validate(); return e
    }
}
struct ImportedGoalValue: Codable, Hashable {
    var value: String
    var measurementID: UUID
    var day: String
}
struct GoalEditorDraft: Codable, Identifiable, Hashable {
    var id = UUID(), goalID = UUID()
    var createdAt = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
    var revision: Int
    var day: String
    var zone: String
    var path: CaloriePath = .rest
    var sex: EquationSex?
    var age = "", height = "", weight = "", coefficient = "", adjustment = "0", manual = ""
    var measurementID: UUID?
    var measurementDay: String?
    var method: EnergyMethodSelection?
    var lbm: String?
    var lbmSource: String?
    var lbmConfirmedAt: Date?
    var importedValues: [String: ImportedGoalValue]?
    var importedAge: String? { importedValues?["age"]?.value }
    var importedAgeConfirmed: Bool?
    var macroEnabled = false
    var mode: MacroMode = .remainder
    var remainder: Nutrient = .carbohydrate
    var macroValues: [Nutrient: String] = [:]
    var macroUnits: [Nutrient: MacroUnit] = [:]
    var percentages: [Nutrient: String] = [:]
    var restored = false
    init(day: String, zone: String, revision: Int, goal: GoalVersion? = nil) {
        self.day = day; self.zone = zone; self.revision = revision
        method = .init(id: .mifflin)
        if let goal {
            let i = goal.inputs
            method = i.method ?? .init(id: .mifflin)
            if let body = i.leanBodyMass {
                lbm = NutritionNumber.editable(body.kilograms); lbmSource = body.source; lbmConfirmedAt = body.confirmedAt
            }
            var imported: [String: ImportedGoalValue] = [:]
            for source in goal.calculation?.sources ?? [] where source.origin == "measurement" {
                guard let id = source.measurementID, let day = source.measurementDay else { continue }
                let value: String
                switch source.field {
                case "weight": value = NutritionNumber.editable(i.weight)
                case "height": value = NutritionNumber.editable(i.height)
                case "age": value = i.age.map(String.init) ?? ""
                default: continue
                }
                imported[source.field] = .init(value: value, measurementID: id, day: day)
            }
            importedValues = imported
            path = i.path; sex = i.sex; age = i.age.map(String.init) ?? ""
            height = NutritionNumber.editable(i.height); weight = NutritionNumber.editable(i.weight)
            coefficient = NutritionNumber.editable(i.coefficient); adjustment = NutritionNumber.editable(i.adjustment)
            manual = NutritionNumber.editable(i.manualCalories); measurementID = i.measurementID; measurementDay = i.measurementDay
            if let m = goal.macros {
                macroEnabled = true; mode = m.mode; remainder = m.remainder
                for n in Nutrient.allCases { macroValues[n] = NutritionNumber.editable(m.rules[n]?.value); macroUnits[n] = m.rules[n]?.unit ?? .grams; percentages[n] = NutritionNumber.editable(m.percentages[n]) }
            }
        }
    }
    func hash(into h: inout Hasher) { h.combine(id) }
    mutating func take(_ m: BodyMeasurement) {
        let day = String(format: "%04d-%02d-%02d", m.date.year, m.date.month, m.date.day)
        var imported = importedValues ?? [:]
        if let r = m.metrics[.weight], r.unit == .kilograms {
            weight = NutritionNumber.editable(r.value); imported["weight"] = .init(value: weight, measurementID: m.id, day: day)
        }
        if let r = m.metrics[.height], r.unit == .centimeters {
            height = NutritionNumber.editable(r.value); imported["height"] = .init(value: height, measurementID: m.id, day: day)
        }
        if let r = m.metrics[.age], r.unit == .years {
            age = NutritionNumber.editable(r.value); imported["age"] = .init(value: age, measurementID: m.id, day: day)
        }
        importedValues = imported; importedAgeConfirmed = false
        measurementID = m.id; measurementDay = day
    }
    mutating func setLBM(_ value: String) { lbm = value; lbmConfirmedAt = nil }
    mutating func setLBMSource(_ value: String) { lbmSource = value; lbmConfirmedAt = nil }
    func inputs() throws -> GoalInputs {
        var i = GoalInputs(); i.path = path
        i.weight = try NutritionNumber.optional(weight)
        if let weight = i.weight { try EnergyMethods.validateMass(weight, label: "Общая масса") }
        if path == .manual {
            i.manualCalories = try NutritionNumber.optional(manual)
        } else {
            let selected = method ?? .init(id: .mifflin)
            i.method = selected
            i.sex = selected.id.needsSex ? sex : nil
            i.age = age.isEmpty ? nil : Int(age)
            if importedAge == age, importedAgeConfirmed != true {
                throw NutritionError.invalid("Возраст из отчёта относится к дате замера. Уточните полные годы на дату расчёта или подтвердите, что возраст актуален.")
            }
            i.height = selected.id.needsHeight ? try NutritionNumber.optional(height) : nil
            if selected.id == .cunningham, let value = try NutritionNumber.optional(lbm ?? ""), let confirmedAt = lbmConfirmedAt {
                i.leanBodyMass = .init(kilograms: value, source: lbmSource ?? "", confirmedAt: confirmedAt)
            }
            if path == .habitual {
                i.coefficient = try NutritionNumber.optional(coefficient)
                i.adjustment = try NutritionNumber.parse(adjustment)
            }
        }
        i.measurementID = measurementID; i.measurementDay = measurementDay
        return i
    }
    func macroPlan() throws -> MacroPlan {
        var p = MacroPlan(); p.mode = mode; p.remainder = remainder
        if mode == .percentages {
            for n in Nutrient.allCases { if let value = try NutritionNumber.optional(percentages[n] ?? "") { p.percentages[n] = value } }
        } else {
            for n in Nutrient.allCases where n != remainder { p.rules[n] = MacroRule(value: try NutritionNumber.optional(macroValues[n] ?? ""), unit: macroUnits[n] ?? .grams) }
        }
        return p
    }
    func inputSources(_ i: GoalInputs) -> [GoalInputSource] {
        var result: [GoalInputSource] = []
        func add(_ field: String, text: String? = nil) {
            let imported = importedValues?[field]
            let fromMeasurement = imported != nil && imported?.value == text
            result.append(.init(field: field, origin: fromMeasurement ? "measurement" : "manual",
                measurementID: fromMeasurement ? imported?.measurementID : nil, measurementDay: fromMeasurement ? imported?.day : nil))
        }
        if i.weight != nil { add("weight", text: weight) }
        if path == .manual { add("manualCalories") }
        else {
            add("age", text: age)
            if i.sex != nil { add("sex") }
            if i.height != nil { add("height", text: height) }
            if i.leanBodyMass != nil { result.append(.init(field: "lbm", origin: "confirmed-lbm")) }
            if path == .habitual { add("coefficient"); add("adjustment") }
        }
        return result
    }
    func goal() throws -> GoalVersion {
        let i = try inputs()
        let snapshot = GoalCalculationSnapshot(calculatedAt: createdAt,
            resting: path == .manual ? nil : try EnergyMethods.estimate(i), calories: try i.calories(), sources: inputSources(i))
        let v = GoalVersion(id: goalID, revision: revision, effectiveDay: day, createdAt: createdAt, inputs: i,
            macros: macroEnabled ? try macroPlan() : nil, calculation: snapshot)
        try v.validate(); return v
    }
}
extension NutritionDay {
    static func date(_ key: String, zone: String) -> Date {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: zone); f.dateFormat = "yyyy-MM-dd"
        return f.date(from: key) ?? Date()
    }
}

// State retains this object while a parent editor is covered by a child destination.
// Destruction means the editor left the navigation tree; a process crash keeps its draft.
@MainActor
final class NutritionDraftLifetime {
    private let model: NutritionModel
    private let id: UUID
    private var finished = false
    init(model: NutritionModel, id: UUID) { self.model = model; self.id = id }
    func finish() { finished = true }
    deinit {
        guard !finished else { return }
        let model = model, id = id
        Task { @MainActor in try? model.removeDraft(id) }
    }
}

extension FoodEditorDraft {
    var isEmpty: Bool {
        [name, brand, preparation, calories, protein, fat, carbohydrate].allSatisfy {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        } && ingredients.isEmpty && pendingIngredient == nil && (basis.isEmpty || basis == "100")
    }
}
extension GoalEditorDraft {
    var isEmpty: Bool {
        sex == nil && [age, height, weight, coefficient, manual, lbm ?? "", lbmSource ?? ""].allSatisfy {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        } && (adjustment.isEmpty || adjustment == "0") && !macroEnabled
    }
}

extension GoalEditorDraft {
    // The final Done action accepts the values visible in this editor; domain validation stays strict.
    func acceptingShownInputs(at date: Date = Date()) -> Self {
        var copy = self
        if path != .manual {
            if importedAge == age { copy.importedAgeConfirmed = true }
            if method?.id == .cunningham, lbmConfirmedAt == nil { copy.lbmConfirmedAt = date }
        }
        return copy
    }
}
