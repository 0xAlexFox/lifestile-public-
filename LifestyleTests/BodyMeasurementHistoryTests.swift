import Foundation
import XCTest
@testable import Lifestyle

final class BodyMeasurementHistoryTests: XCTestCase {
    func testPointsFollowTimeOrderAndSkipMissingValues() throws {
        let oldest = try measurement(day: 1, weight: 79)
        let higher = try measurement(day: 2, weight: 80)
        let missing = try measurement(day: 3, weight: nil)
        let equal = try measurement(day: 4, weight: 80)
        let lower = try measurement(day: 5, weight: 78)
        let history = BodyMeasurementHistory(newestFirst: [lower, equal, missing, higher, oldest])
        let row = try XCTUnwrap(history.sections.flatMap(\.rows).first { $0.id.field == .metric(.weight) })
        XCTAssertEqual(history.measurements.map(\.id), [oldest.id, higher.id, missing.id, equal.id, lower.id])
        XCTAssertEqual(row.samples.map { $0?.position }, [0.5, 1, nil, 1, 0])
        XCTAssertEqual(row.samples.indices.map { row.joins(previousTo: $0) }, [false, true, false, false, true])
    }

    func testZeroUnitsScalesAndSegmentsRetainSeparateSeries() throws {
        let first = try measurement(day: 1, weight: nil, unit: .kilocalories, energy: 1600)
        let second = try measurement(day: 2, weight: nil, unit: .kilocaloriesPerDay, energy: 1650)
        let third = try measurement(day: 3, weight: nil, unit: .unspecified, energy: 1700, scoreScale: 150)
        let fourth = try measurement(day: 4, weight: nil, unit: .unspecified, energy: 1700, scoreScale: 150)
        let history = BodyMeasurementHistory(newestFirst: [fourth, third, second, first])
        let rows = history.sections.flatMap(\.rows)
        let energy = rows.filter { $0.id.field == .metric(.metabolism) }
        XCTAssertEqual(energy.map(\.id.unit), [.kilocalories, .kilocaloriesPerDay, .unspecified])
        XCTAssertEqual(energy[0].samples.map { $0?.reading.value }, [1600, nil, nil, nil])
        XCTAssertEqual(energy[1].samples.map { $0?.reading.value }, [nil, 1650, nil, nil])
        XCTAssertFalse(energy[2].joins(previousTo: 3))
        let zero = try XCTUnwrap(rows.first { $0.id.field == .metric(.muscleChange) })
        XCTAssertEqual(zero.samples.map { $0?.reading.value }, [0, 0, 0, 0])
        XCTAssertEqual(zero.samples.map { $0?.position }, [0.5, 0.5, 0.5, 0.5])
        let scores = rows.filter { $0.id.field == .metric(.inBodyScore) }
        XCTAssertEqual(scores.map(\.id.scaleMaximum), [100, 150])
        XCTAssertEqual(scores[0].samples.map { $0?.reading.value }, [80, 80, nil, nil])
        XCTAssertEqual(scores[1].samples.map { $0?.reading.value }, [nil, nil, 80, 80])
        let segmentValues: [(BodyMeasurementFieldKey, Decimal)] = [
            (.segment(.muscle, .leftArm, .mass), 3),
            (.segment(.muscle, .rightArm, .mass), 4),
            (.segment(.fat, .leftArm, .mass), 1)
        ]
        for (field, expected) in segmentValues {
            let segment = try XCTUnwrap(rows.first { $0.id.field == field })
            XCTAssertEqual(segment.samples.map { $0?.reading.value }, Array(repeating: expected, count: 4))
        }
    }

    private func measurement(day: Int, weight: Decimal?, unit: BodyMeasurementUnit = .kilocaloriesPerDay,
                             energy: Decimal = 1600, scoreScale: Decimal = 100) throws -> BodyMeasurement {
        var metrics: [BodyMeasurementMetric: BodyMeasurementField] = [
            .metabolism: field(energy, unit: unit),
            .muscleChange: field(0, unit: .kilograms)
        ]
        metrics[.inBodyScore] = BodyMeasurementField(candidates: [
            BodyMeasurementReading(value: 80, unit: .points, sourceLabel: "Оценка InBody", sourceUnit: nil,
                                   fractionDigits: 0, referenceStatus: nil, referenceRange: nil, scaleMaximum: scoreScale)
        ])
        if let weight { metrics[.weight] = field(weight, unit: .kilograms) }
        let segments: [BodyTissue: [BodySegment: BodySegmentReading]] = [
            .muscle: [.leftArm: BodySegmentReading(mass: field(3, unit: .kilograms), referencePercentage: nil),
                      .rightArm: BodySegmentReading(mass: field(4, unit: .kilograms), referencePercentage: nil)],
            .fat: [.leftArm: BodySegmentReading(mass: field(1, unit: .kilograms), referencePercentage: nil)]
        ]
        let draft = BodyMeasurementDraft(date: BodyMeasurementDate(year: 2027, month: 2, day: day),
                                         metrics: metrics, segments: segments, parserVersion: 1,
                                         pdfSHA256: String(repeating: "a", count: 64))
        return try BodyMeasurement(confirming: draft)
    }

    private func field(_ value: Decimal, unit: BodyMeasurementUnit) -> BodyMeasurementField {
        BodyMeasurementField(candidates: [
            BodyMeasurementReading(value: value, unit: unit, sourceLabel: "Синтетическое значение",
                                   sourceUnit: nil, fractionDigits: 0, referenceStatus: nil,
                                   referenceRange: nil, scaleMaximum: nil)
        ])
    }
}
