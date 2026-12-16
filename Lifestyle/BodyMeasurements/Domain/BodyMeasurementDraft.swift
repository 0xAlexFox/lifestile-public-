import Foundation

enum BodyMeasurementMetric: String, Hashable, Codable, Sendable {
    case weight, muscles, bodyFatPercentage, bodyFatMass, water, protein, bones, minerals
    case inBodyScore, visceralFat, bodyMassIndex, fatFreeMass, metabolism, dailyCalories
    case targetWeight, weightChange, fatChange, muscleChange, segmentMuscleTotal, height, age
}

enum BodyMeasurementUnit: String, Hashable, Codable, Sendable {
    case kilograms, liters, percent, index, kilogramsPerSquareMeter, kilocalories
    case kilocaloriesPerDay, centimeters, years, points, unspecified
}

enum BodySegment: String, Hashable, Codable, Sendable {
    case leftArm, rightArm, trunk, leftLeg, rightLeg
}

enum BodyTissue: String, Hashable, Codable, Sendable {
    case muscle, fat
}

enum BodyReferenceStatus: String, Equatable, Codable, Sendable {
    case below, within, above
}

struct BodyReferenceRange: Equatable, Codable, Sendable {
    let lower: Decimal
    let upper: Decimal
}

struct BodyMeasurementReading: Equatable, Codable, Sendable {
    let value: Decimal
    let unit: BodyMeasurementUnit
    let sourceLabel: String
    let sourceUnit: String?
    let fractionDigits: Int
    let referenceStatus: BodyReferenceStatus?
    let referenceRange: BodyReferenceRange?
    let scaleMaximum: Decimal?
    var isUserCorrection = false
}

struct BodyMeasurementField: Equatable, Sendable {
    let candidates: [BodyMeasurementReading]

    var reading: BodyMeasurementReading? {
        guard let first = candidates.first,
              candidates.allSatisfy({ $0.value == first.value && $0.unit == first.unit }) else { return nil }
        let printedStatuses = candidates.compactMap(\.referenceStatus)
        let status = printedStatuses.first.flatMap { status in
            printedStatuses.allSatisfy { $0 == status } ? status : nil
        }
        return BodyMeasurementReading(value: first.value, unit: first.unit, sourceLabel: first.sourceLabel,
                                      sourceUnit: first.sourceUnit, fractionDigits: first.fractionDigits,
                                      referenceStatus: status, referenceRange: first.referenceRange,
                                      scaleMaximum: first.scaleMaximum)
    }

    var requiresReview: Bool { !candidates.isEmpty && reading == nil }
}

struct BodySegmentReading: Equatable, Sendable {
    let mass: BodyMeasurementField?
    let referencePercentage: BodyMeasurementField?
}

struct BodyMeasurementDate: Equatable, Codable, Sendable {
    struct Time: Equatable, Codable, Sendable {
        let hour: Int
        let minute: Int
        let second: Int?
        let timeZoneID: String?

        init?(hour: Int, minute: Int, second: Int?, timeZoneID: String? = nil) {
            guard (0...23).contains(hour), (0...59).contains(minute),
                  second.map({ (0...59).contains($0) }) ?? true,
                  timeZoneID.map({ TimeZone(identifier: $0) != nil }) ?? true else { return nil }
            self.hour = hour
            self.minute = minute
            self.second = second
            self.timeZoneID = timeZoneID
        }
    }

    let year: Int
    let month: Int
    let day: Int
    let time: Time?

    var dayKey: Int { year * 10_000 + month * 100 + day }

    init?(year: Int, month: Int, day: Int, time: Time? = nil) {
        guard (1900...9999).contains(year), (1...12).contains(month), (1...31).contains(day) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let parts = DateComponents(year: year, month: month, day: day)
        guard let date = calendar.date(from: parts),
              calendar.dateComponents([.year, .month, .day], from: date) == parts else { return nil }
        self.year = year
        self.month = month
        self.day = day
        self.time = time
    }
}

struct BodyMeasurementDraft: Equatable, Sendable {
    let date: BodyMeasurementDate?
    let metrics: [BodyMeasurementMetric: BodyMeasurementField]
    let segments: [BodyTissue: [BodySegment: BodySegmentReading]]
    let parserVersion: Int
    let pdfSHA256: String
}
