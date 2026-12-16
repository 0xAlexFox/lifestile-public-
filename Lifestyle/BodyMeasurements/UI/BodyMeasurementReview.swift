import Foundation
import Observation

enum BodyMeasurementFieldKey: Hashable, Identifiable {
    enum SegmentValue: Hashable { case mass, percentage }
    case metric(BodyMeasurementMetric)
    case segment(BodyTissue, BodySegment, SegmentValue)

    var id: Self { self }

    var title: String {
        switch self {
        case .metric(let metric): metric.title
        case .segment(_, let segment, .mass): "\(segment.title) · масса"
        case .segment(_, let segment, .percentage): "\(segment.title) · % от нормы"
        }
    }

    func corrected(_ text: String, basedOn original: BodyMeasurementReading) -> BodyMeasurementReading? {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "−", with: "-")
        guard normalized.range(of: #"^[+-]?[0-9]{1,7}(?:\.[0-9]{1,6})?$"#, options: .regularExpression) != nil,
              let value = Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        let fraction = normalized.split(separator: ".").dropFirst().first?.count ?? 0
        switch self {
        case .metric(.weightChange), .metric(.fatChange), .metric(.muscleChange): break
        case .metric(.bodyFatPercentage) where !(0...100).contains(value): return nil
        default: if value < 0 { return nil }
        }
        if value == original.value && fraction == original.fractionDigits { return original }
        return BodyMeasurementReading(value: value, unit: original.unit, sourceLabel: original.sourceLabel,
                                      sourceUnit: original.sourceUnit, fractionDigits: fraction,
                                      referenceStatus: value == original.value ? original.referenceStatus : nil,
                                      referenceRange: original.referenceRange, scaleMaximum: original.scaleMaximum)
    }
}

@MainActor
@Observable
final class BodyMeasurementReview {
    private let id = UUID()
    private let draft: BodyMeasurementDraft
    let originalPDF: Data
    var date: BodyMeasurementDate?
    var saveError: String?
    private var fields: [BodyMeasurementFieldKey: BodyMeasurementReading] = [:]
    private var checked: Set<BodyMeasurementFieldKey> = []

    init(draft: BodyMeasurementDraft, originalPDF: Data) {
        self.draft = draft
        self.originalPDF = originalPDF
        date = draft.date
        for (metric, source) in draft.metrics { fields[.metric(metric)] = source.reading }
        for (tissue, segments) in draft.segments {
            for (segment, source) in segments {
                fields[.segment(tissue, segment, .mass)] = source.mass?.reading
                fields[.segment(tissue, segment, .percentage)] = source.referencePercentage?.reading
            }
        }
    }

    var groups: [BodyMeasurementGroup] {
        BodyMeasurementGroup.all.map { $0.includingOptionalFields { source(for: $0) != nil } }
    }

    func source(for field: BodyMeasurementFieldKey) -> BodyMeasurementField? {
        switch field {
        case .metric(let metric): draft.metrics[metric]
        case .segment(let tissue, let segment, .mass): draft.segments[tissue]?[segment]?.mass
        case .segment(let tissue, let segment, .percentage): draft.segments[tissue]?[segment]?.referencePercentage
        }
    }

    func reading(for field: BodyMeasurementFieldKey) -> BodyMeasurementReading? { fields[field] }

    func needsReview(_ field: BodyMeasurementFieldKey) -> Bool { source(for: field)?.requiresReview == true && !checked.contains(field) }

    func update(_ field: BodyMeasurementFieldKey, to reading: BodyMeasurementReading?) {
        fields[field] = reading
        checked.insert(field)
        saveError = nil
    }

    func confirmedMeasurement() throws -> BodyMeasurement {
        var metrics: [BodyMeasurementMetric: BodyMeasurementReading] = [:]
        var segments: [BodyTissue: [BodySegment: ConfirmedBodySegment]] = [:]
        for (field, reading) in fields {
            switch field {
            case .metric(let metric): metrics[metric] = reading
            case .segment(let tissue, let segment, let kind):
                let existing = segments[tissue]?[segment]
                segments[tissue, default: [:]][segment] = ConfirmedBodySegment(
                    mass: kind == .mass ? reading : existing?.mass,
                    referencePercentage: kind == .percentage ? reading : existing?.referencePercentage
                )
            }
        }
        return try BodyMeasurement(confirming: draft, id: id, date: date, metrics: metrics, segments: segments)
    }
}

struct BodyMeasurementGroup: Identifiable {
    enum Kind: String, CaseIterable {
        case metrics = "Основные показатели"
        case additional = "Другие показатели"
        case muscle = "Мышцы по сегментам"
        case fat = "Жир по сегментам"
        case goals = "Цели по отчёту"
        case report = "Данные отчёта"
    }

    let kind: Kind
    let fields: [BodyMeasurementFieldKey]
    var title: String { kind.rawValue }
    var id: Kind { kind }

    static let all: [Self] = [
        .init(kind: .metrics, fields: [
            .weight, .muscles, .bodyFatPercentage, .bodyFatMass, .water, .protein, .bones, .minerals, .inBodyScore
        ].map(BodyMeasurementFieldKey.metric)),
        .init(kind: .additional, fields: [
            .visceralFat, .bodyMassIndex, .fatFreeMass, .metabolism
        ].map(BodyMeasurementFieldKey.metric)),
        .init(kind: .muscle, fields: [.metric(.segmentMuscleTotal)] + segmentFields(.muscle)),
        .init(kind: .fat, fields: segmentFields(.fat)),
        .init(kind: .goals, fields: [
            .targetWeight, .dailyCalories, .weightChange, .fatChange, .muscleChange
        ].map(BodyMeasurementFieldKey.metric)),
        .init(kind: .report, fields: [.metric(.height), .metric(.age)])
    ]

    private static func segmentFields(_ tissue: BodyTissue) -> [BodyMeasurementFieldKey] {
        let segments: [BodySegment] = [.leftArm, .rightArm, .trunk, .leftLeg, .rightLeg]
        return segments.flatMap { [.segment(tissue, $0, .mass), .segment(tissue, $0, .percentage)] }
    }

    func includingOptionalFields(_ includes: (BodyMeasurementFieldKey) -> Bool) -> Self {
        let optional: Set<BodyMeasurementFieldKey> = [.metric(.minerals), .metric(.inBodyScore), .metric(.segmentMuscleTotal)]
        return Self(kind: kind, fields: fields.filter { !optional.contains($0) || includes($0) })
    }
}

extension BodyMeasurement {
    func reading(for field: BodyMeasurementFieldKey) -> BodyMeasurementReading? {
        switch field {
        case .metric(let metric): metrics[metric]
        case .segment(let tissue, let segment, .mass): segments[tissue]?[segment]?.mass
        case .segment(let tissue, let segment, .percentage): segments[tissue]?[segment]?.referencePercentage
        }
    }
}

extension BodyMeasurementMetric {
    var title: String {
        switch self {
        case .weight: "Вес"
        case .muscles: "Мышцы"
        case .bodyFatPercentage: "Жир"
        case .bodyFatMass: "Жировая масса"
        case .water: "Вода"
        case .protein: "Белок"
        case .bones: "Кости"
        case .minerals: "Минералы"
        case .inBodyScore: "Оценка InBody"
        case .visceralFat: "Висцеральный жир"
        case .bodyMassIndex: "ИМТ"
        case .fatFreeMass: "Безжировая масса"
        case .metabolism: "Обмен веществ"
        case .dailyCalories: "Суточная норма калорий"
        case .targetWeight: "Целевой вес"
        case .weightChange: "Изменение веса"
        case .fatChange: "Изменение жировой массы"
        case .muscleChange: "Изменение мышечной массы"
        case .segmentMuscleTotal: "Содержание мышц"
        case .height: "Рост"
        case .age: "Возраст"
        }
    }
}

extension BodySegment {
    var title: String {
        switch self {
        case .leftArm: "Левая рука"
        case .rightArm: "Правая рука"
        case .trunk: "Туловище"
        case .leftLeg: "Левая нога"
        case .rightLeg: "Правая нога"
        }
    }
}

enum BodyMeasurementFormat {
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }

    static func calendarDate(_ value: BodyMeasurementDate) -> Date? {
        calendar.date(from: DateComponents(year: value.year, month: value.month, day: value.day))
    }

    static func day(_ value: BodyMeasurementDate) -> String {
        guard let date = calendarDate(value) else { return "Дата неизвестна" }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = .gmt
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = "d MMMM yyyy 'г.'"
        return formatter.string(from: date)
    }

    static func dateAndTime(_ value: BodyMeasurementDate) -> String {
        guard let time = value.time, let clock = clock(value) else { return day(value) }
        let zone = time.timeZoneID.map { $0 == "Europe/Moscow" ? " МСК" : " \($0)" } ?? ""
        return day(value) + " в " + clock + zone
    }

    static func clock(_ value: BodyMeasurementDate) -> String? {
        guard let time = value.time else { return nil }
        let seconds = time.second.map { String(format: ":%02d", $0) } ?? ""
        return String(format: "%02d:%02d", time.hour, time.minute) + seconds
    }

    static func number(_ reading: BodyMeasurementReading, grouped: Bool = true) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = grouped
        formatter.minimumFractionDigits = reading.fractionDigits
        formatter.maximumFractionDigits = reading.fractionDigits
        return formatter.string(from: NSDecimalNumber(decimal: reading.value)) ?? reading.value.description
    }

    static func value(_ reading: BodyMeasurementReading?) -> String {
        guard let reading else { return "—" }
        let value = number(reading)
        let suffix = reading.unit.abbreviation
        if let maximum = reading.scaleMaximum { return value + " / " + maximum.description }
        return suffix.isEmpty ? value : value + " " + suffix
    }
}

extension BodyMeasurementUnit {
    var abbreviation: String {
        switch self {
        case .kilograms: "кг"
        case .liters: "л"
        case .percent: "%"
        case .kilogramsPerSquareMeter: "кг/м²"
        case .kilocalories: "ккал"
        case .kilocaloriesPerDay: "ккал/сутки"
        case .centimeters: "см"
        case .years: "лет"
        case .points: "балл."
        case .index, .unspecified: ""
        }
    }
}
