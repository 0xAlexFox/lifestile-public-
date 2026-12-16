import Foundation

enum EnergyMethodID: String, Codable, CaseIterable, Identifiable, Sendable {
    case mifflin = "mifflin-st-jeor.1990.simplified"
    case harrisBenedict = "harris-benedict.roza-shizgal.1984"
    case schofield = "schofield.1985.weight.adult"
    case owen = "owen.1986-1987.weight"
    case cunningham = "cunningham.1980.lbm.simplified"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .mifflin: "Mifflin–St Jeor"
        case .harrisBenedict: "Harris–Benedict · Roza–Shizgal"
        case .schofield: "Schofield · по массе"
        case .owen: "Owen · по массе"
        case .cunningham: "Cunningham · LBM"
        }
    }
    var metric: String {
        switch self { case .mifflin, .harrisBenedict: "REE"; case .owen: "RMR"; case .schofield, .cunningham: "BMR" }
    }
    var needsHeight: Bool { self == .mifflin || self == .harrisBenedict }
    var needsSex: Bool { self != .cunningham }
    var help: String {
        switch self {
        case .mifflin:
            "Упрощённое уравнение 1990 г.: 10×кг + 6,25×см − 5×возраст + 5 (мужской) или −161 (женский). Исследование: 19–78 лет. Это оценка покоя, а не измеренный суточный расход."
        case .harrisBenedict:
            "Полные серии Roza–Shizgal 1984 г., уравнения 3/6. Мужской: 88,362 + 13,397×кг + 4,799×см − 5,677×возраст; женский: 447,593 + 9,247×кг + 3,098×см − 4,330×возраст. В приложении от 18 лет; это граница продукта. При недостаточном питании предсказание ненадёжно; лечебных поправок нет."
        case .schofield:
            "Таблица 5.2 FAO, столбец ккал/сутки, только масса. Ветви: 18–29, 30–59 и от 60 полных лет; в 30/60 выбирается следующая. Мужской: 15,057×кг+692,2 / 11,472×кг+873,1 / 11,711×кг+587,7. Женский: 14,818×кг+486,6 / 8,126×кг+845,6 / 9,082×кг+658,5. Популяционная оценка BMR, не обещание индивидуальной точности; старшая группа мала. Рост не нужен."
        case .owen:
            "Мужской: 879 + 10,2×кг, 18–82 года (выборка 60–171 кг). Женский nonathletes: 795 + 7,18×кг, 18–65 лет (вся женская выборка 43–143 кг). Масса выборки — контекст, не жёсткая граница. Спортивные варианты не применяются; активность их не переключает."
        case .cunningham:
            "Упрощённый вариант 1980 г.: 500 + 22×LBM. Только взрослые от 18 лет. LBM вводится отдельно с источником и подтверждением. Мышечная и безжировая масса InBody автоматически не подставляются. В исходной работе LBM оценивался; формула не универсальна для спортсменов или всех способов определения состава тела."
        }
    }
    var sources: [URL] {
        let links: [String]
        switch self {
        case .mifflin: links = ["https://pubmed.ncbi.nlm.nih.gov/2305711/"]
        case .harrisBenedict: links = ["https://pubmed.ncbi.nlm.nih.gov/6741850/"]
        case .schofield: links = ["https://www.fao.org/4/Y5686e/y5686e07.htm"]
        case .owen: links = ["https://pubmed.ncbi.nlm.nih.gov/3728346/", "https://pubmed.ncbi.nlm.nih.gov/3687821/"]
        case .cunningham: links = ["https://pubmed.ncbi.nlm.nih.gov/7435418/"]
        }
        return links.compactMap(URL.init(string:))
    }
}

struct EnergyMethodSelection: Codable, Equatable, Sendable {
    var id: EnergyMethodID
    var version = 1
    func validate() throws {
        guard version == 1 else { throw NutritionError.invalid("Версия выбранной формулы не поддерживается. Сохранённая цель не изменена.") }
    }
}
struct ConfirmedLeanBodyMass: Codable, Equatable, Sendable {
    var kilograms: Decimal
    var source: String
    var confirmedAt: Date
}
struct EnergyEstimate: Codable, Equatable, Sendable {
    var method: EnergyMethodSelection
    var metric: String
    var branch: String
    var calories: Decimal
}

enum EnergyMethods {
    private static func d(_ text: String) -> Decimal { Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))! }
    static func display(_ value: Decimal?, digits: Int = 0) -> String {
        guard let value else { return "—" }
        let formatter = NumberFormatter(); formatter.locale = Locale(identifier: "ru_RU")
        formatter.numberStyle = .decimal; formatter.maximumFractionDigits = digits
        formatter.roundingMode = .halfEven
        return formatter.string(from: NSDecimalNumber(decimal: value)) ?? "—"
    }
    static func estimate(_ i: GoalInputs) throws -> EnergyEstimate {
        let selection = i.method ?? .init(id: .mifflin)
        try selection.validate()
        let method = selection.id
        guard let age = i.age, age >= (method == .mifflin ? 19 : 18) else {
            throw NutritionError.invalid("Укажите полные годы на дату расчёта. \(method.title): от \(method == .mifflin ? 19 : 18) лет; иначе доступен ручной ввод.")
        }
        if method == .mifflin, age > 78 { throw NutritionError.invalid("Mifflin: область исследования 19–78 лет. Используйте ручную цель или явно выберите другой метод.") }
        if let weight = i.weight { try validateMass(weight, label: "Общая масса") }
        let value: Decimal
        var branch = "lbm"
        if method == .cunningham {
            guard let lbm = i.leanBodyMass, !lbm.source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  lbm.source.count <= 200, lbm.confirmedAt.timeIntervalSince1970.isFinite else {
                throw NutritionError.invalid("Введите LBM отдельно, укажите источник и подтвердите значение.")
            }
            try validateMass(lbm.kilograms, label: "LBM")
            if let weight = i.weight, lbm.kilograms > weight { throw NutritionError.invalid("LBM не может превышать общую массу тела.") }
            value = 500 + 22 * lbm.kilograms
        } else {
            guard let sex = i.sex, let weight = i.weight else { throw NutritionError.invalid("Для \(method.title) укажите половой вариант и массу тела.") }
            branch = sex.rawValue
            switch method {
            case .mifflin, .harrisBenedict:
                guard let height = i.height, !height.isNaN, height > 0, height <= 300 else { throw NutritionError.invalid("Укажите положительный рост в см (технический предел поля — 300 см).") }
                if method == .mifflin {
                    value = 10 * weight + d("6.25") * height - 5 * Decimal(age) + (sex == .male ? 5 : -161)
                } else if sex == .male {
                    value = d("88.362") + d("13.397") * weight + d("4.799") * height - d("5.677") * Decimal(age)
                } else {
                    value = d("447.593") + d("9.247") * weight + d("3.098") * height - d("4.330") * Decimal(age)
                }
            case .schofield:
                let band = age < 30 ? 0 : (age < 60 ? 1 : 2)
                branch += [".18-29", ".30-59", ".60+"][band]
                let factors = sex == .male ? ["15.057", "11.472", "11.711"] : ["14.818", "8.126", "9.082"]
                let offsets = sex == .male ? ["692.2", "873.1", "587.7"] : ["486.6", "845.6", "658.5"]
                value = d(factors[band]) * weight + d(offsets[band])
            case .owen:
                guard age <= (sex == .male ? 82 : 65) else { throw NutritionError.invalid("Owen: мужской вариант 18–82 года, женский nonathletes 18–65 лет. Доступен ручной ввод или явный выбор другой формулы.") }
                if sex == .female { branch += ".nonathletes" }
                value = sex == .male ? 879 + d("10.2") * weight : 795 + d("7.18") * weight
            case .cunningham: throw NutritionError.invalid("Проверьте выбранный метод.")
            }
        }
        try NutritionNumber.positive(value, "Оценка энергии покоя")
        return EnergyEstimate(method: selection, metric: method.metric, branch: branch, calories: value)
    }
    static func validateMass(_ value: Decimal, label: String) throws {
        guard !value.isNaN, value > 0, value <= 700 else { throw NutritionError.invalid("\(label): положительное число в кг; технический предел поля — 700 кг, не граница исследования.") }
    }
}

struct GoalInputSource: Codable, Equatable, Sendable {
    var field: String
    var origin: String
    var measurementID: UUID?
    var measurementDay: String?
}
struct GoalCalculationSnapshot: Codable, Equatable, Sendable {
    var version = 1
    var calculatedAt: Date
    var resting: EnergyEstimate?
    var calories: Decimal
    var sources: [GoalInputSource]
    func validate(inputs: GoalInputs) throws {
        if let weight = inputs.weight { try EnergyMethods.validateMass(weight, label: "Общая масса") }
        var expected: Set<String> = inputs.weight == nil ? [] : ["weight"]
        if inputs.path == .manual {
            expected.insert("manualCalories")
            guard inputs.method == nil, inputs.leanBodyMass == nil else { throw NutritionError.invalid("Ручная цель не использует формулу.") }
        } else {
            expected.insert("age")
            let method = inputs.method?.id ?? .mifflin
            if method.needsSex { expected.insert("sex") }
            if method.needsHeight { expected.insert("height") }
            if method == .cunningham { expected.insert("lbm") }
            if inputs.path == .habitual { expected.formUnion(["coefficient", "adjustment"]) }
        }
        guard version == 1, calculatedAt.timeIntervalSince1970.isFinite,
              calories == (try inputs.calories()), resting == (inputs.path == .manual ? nil : try EnergyMethods.estimate(inputs)),
              Set(sources.map(\.field)) == expected, sources.count == expected.count,
              sources.allSatisfy({ source in
                  if source.field == "lbm" { return source.origin == "confirmed-lbm" }
                  if source.origin == "measurement" {
                      return ["age", "height", "weight"].contains(source.field) && source.measurementID != nil
                          && source.measurementDay.map(NutritionDay.isValid) == true
                  }
                  return source.origin == "manual" && source.measurementID == nil && source.measurementDay == nil
              }) else {
            throw NutritionError.invalid("Снимок расчёта цели повреждён или имеет неподдерживаемую версию.")
        }
    }
}
