import Foundation

enum BodyMeasurementError: Error, Equatable {
    case missingDate, invalidDate, invalidSource, invalidReading, noMeasurementValues
}

struct ConfirmedBodySegment: Codable, Equatable, Sendable {
    let mass: BodyMeasurementReading?
    let referencePercentage: BodyMeasurementReading?
}

struct BodyMeasurement: Codable, Equatable, Sendable, Identifiable {
    enum Source: String, Codable, Sendable { case inBodyPDF }

    let id: UUID
    let date: BodyMeasurementDate
    let isDateCorrection: Bool
    let source: Source
    let parserVersion: Int
    let pdfSHA256: String
    let metrics: [BodyMeasurementMetric: BodyMeasurementReading]
    let segments: [BodyTissue: [BodySegment: ConfirmedBodySegment]]

    /// Explicit confirmation records the supplied date and fields. Omitted and unresolved fields stay absent.
    init(confirming draft: BodyMeasurementDraft, id: UUID = UUID(), date: BodyMeasurementDate? = nil,
         metrics: [BodyMeasurementMetric: BodyMeasurementReading]? = nil,
         segments: [BodyTissue: [BodySegment: ConfirmedBodySegment]]? = nil) throws {
        guard let date = date ?? draft.date else { throw BodyMeasurementError.missingDate }
        self.id = id
        self.date = date
        isDateCorrection = date != draft.date
        source = .inBodyPDF
        parserVersion = draft.parserVersion
        pdfSHA256 = draft.pdfSHA256

        let reportedMetrics = draft.metrics.compactMapValues(\.reading)
        let chosenMetrics = metrics ?? reportedMetrics
        self.metrics = Dictionary(uniqueKeysWithValues: chosenMetrics.map { key, reading in
            (key, Self.confirmed(reading, comparedTo: reportedMetrics[key]))
        })

        let reportedSegments = draft.segments.mapValues { entries in
            entries.mapValues { ConfirmedBodySegment(mass: $0.mass?.reading, referencePercentage: $0.referencePercentage?.reading) }
        }
        var verifiedSegments: [BodyTissue: [BodySegment: ConfirmedBodySegment]] = [:]
        for (tissue, entries) in segments ?? reportedSegments {
            for (segment, reading) in entries {
                let reported = reportedSegments[tissue]?[segment]
                let mass = reading.mass.map { Self.confirmed($0, comparedTo: reported?.mass) }
                let ratio = reading.referencePercentage.map { Self.confirmed($0, comparedTo: reported?.referencePercentage) }
                if mass != nil || ratio != nil {
                    verifiedSegments[tissue, default: [:]][segment] = ConfirmedBodySegment(mass: mass, referencePercentage: ratio)
                }
            }
        }
        self.segments = verifiedSegments
        try validate()
    }

    private static func confirmed(_ reading: BodyMeasurementReading, comparedTo reported: BodyMeasurementReading?) -> BodyMeasurementReading {
        var verified = reading
        verified.isUserCorrection = reading != reported
        return verified
    }

    func validate() throws {
        guard BodyMeasurementDate(year: date.year, month: date.month, day: date.day) != nil,
              date.time.map({ BodyMeasurementDate.Time(hour: $0.hour, minute: $0.minute, second: $0.second,
                                                      timeZoneID: $0.timeZoneID) != nil }) ?? true else {
            throw BodyMeasurementError.invalidDate
        }
        guard parserVersion > 0, pdfSHA256.utf8.count == 64,
              pdfSHA256.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            throw BodyMeasurementError.invalidSource
        }
        for (metric, reading) in metrics {
            let signed = [BodyMeasurementMetric.weightChange, .fatChange, .muscleChange].contains(metric)
            try Self.validate(reading, allowsNegative: signed, allowsScale: metric == .inBodyScore)
            guard metric.accepts(reading.unit), metric != .bodyFatPercentage || reading.value <= 100 else {
                throw BodyMeasurementError.invalidReading
            }
        }
        for tissue in segments.values {
            guard !tissue.isEmpty else { throw BodyMeasurementError.invalidReading }
            for segment in tissue.values {
                guard segment.mass != nil || segment.referencePercentage != nil else { throw BodyMeasurementError.invalidReading }
                if let mass = segment.mass {
                    try Self.validate(mass)
                    guard mass.unit == .kilograms else { throw BodyMeasurementError.invalidReading }
                }
                if let ratio = segment.referencePercentage {
                    try Self.validate(ratio)
                    guard ratio.unit == .percent else { throw BodyMeasurementError.invalidReading }
                }
            }
        }
        let context: Set<BodyMeasurementMetric> = [.height, .age, .targetWeight, .dailyCalories, .weightChange, .fatChange, .muscleChange]
        guard metrics.keys.contains(where: { !context.contains($0) }) || !segments.isEmpty else {
            throw BodyMeasurementError.noMeasurementValues
        }
    }

    private static func validate(_ reading: BodyMeasurementReading, allowsNegative: Bool = false, allowsScale: Bool = false) throws {
        guard !reading.value.isNaN, allowsNegative || reading.value >= 0,
              (0...6).contains(reading.fractionDigits), !reading.sourceLabel.trimmingCharacters(in: .whitespaces).isEmpty,
              reading.sourceLabel.utf8.count <= 256, reading.sourceUnit.map({ $0.utf8.count <= 64 }) ?? true,
              reading.scaleMaximum.map({ allowsScale && !$0.isNaN && $0 > 0 }) ?? true,
              reading.referenceRange.map({ !$0.lower.isNaN && !$0.upper.isNaN && $0.lower <= $0.upper }) ?? true else {
            throw BodyMeasurementError.invalidReading
        }
    }
}

private extension BodyMeasurementMetric {
    func accepts(_ unit: BodyMeasurementUnit) -> Bool {
        switch self {
        case .weight, .muscles, .bodyFatMass, .protein, .bones, .minerals, .fatFreeMass,
             .targetWeight, .weightChange, .fatChange, .muscleChange, .segmentMuscleTotal:
            unit == .kilograms
        case .bodyFatPercentage: unit == .percent
        case .water: unit == .liters
        case .inBodyScore: unit == .points
        case .visceralFat: unit == .index
        case .bodyMassIndex: unit == .index || unit == .kilogramsPerSquareMeter
        case .metabolism: unit == .unspecified || unit == .kilocalories || unit == .kilocaloriesPerDay
        case .dailyCalories: unit == .kilocaloriesPerDay
        case .height: unit == .centimeters
        case .age: unit == .years
        }
    }
}
