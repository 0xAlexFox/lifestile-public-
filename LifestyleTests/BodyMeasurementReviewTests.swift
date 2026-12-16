import Foundation
import XCTest
@testable import Lifestyle

/// Component contract for the review screen's state; no PDF parser or persistent store.
@MainActor
final class BodyMeasurementReviewTests: XCTestCase {
    func testCorrectionsRespectUnitsRangesSignsAndSourcePrecision() throws {
        let weight = reading(73, unit: .kilograms)
        let corrected = try XCTUnwrap(BodyMeasurementFieldKey.metric(.weight).corrected(" 74,50 ", basedOn: weight))
        XCTAssertEqual(corrected.value, Decimal(string: "74.50"))
        XCTAssertEqual(corrected.fractionDigits, 2)
        XCTAssertEqual(corrected.unit, weight.unit)
        XCTAssertEqual(corrected.sourceLabel, weight.sourceLabel)
        XCTAssertEqual(corrected.sourceUnit, weight.sourceUnit)
        XCTAssertEqual(corrected.referenceRange, weight.referenceRange)
        XCTAssertNil(corrected.referenceStatus)
        XCTAssertEqual(BodyMeasurementFieldKey.metric(.weight).corrected("73", basedOn: weight), weight)

        for text in ["", "NaN", "1e3", "12 кг", "-1", "1,2,3", "1.1234567"] {
            XCTAssertNil(BodyMeasurementFieldKey.metric(.weight).corrected(text, basedOn: weight), text)
        }
        let fat = reading(22, unit: .percent)
        XCTAssertNil(BodyMeasurementFieldKey.metric(.bodyFatPercentage).corrected("100,01", basedOn: fat))
        XCTAssertEqual(BodyMeasurementFieldKey.metric(.bodyFatPercentage).corrected("100", basedOn: fat)?.value, 100)
        XCTAssertEqual(BodyMeasurementFieldKey.metric(.weight).corrected("0", basedOn: weight)?.value, 0)
        XCTAssertEqual(BodyMeasurementFieldKey.metric(.muscleChange).corrected("−2,50", basedOn: weight)?.value,
                       Decimal(string: "-2.50"))
    }

    func testReviewRequiresDateAndPreservesExplicitChoicesOmissionsAndSegments() throws {
        let original = reading(73, unit: .kilograms)
        let alternative = reading(75, unit: .kilograms)
        let mass = reading(3, unit: .kilograms)
        let ratio = reading(110, unit: .percent)
        let draft = BodyMeasurementDraft(date: nil, metrics: [
            .weight: BodyMeasurementField(candidates: [original, alternative]),
            .water: BodyMeasurementField(candidates: [reading(40, unit: .liters)]),
            .muscleChange: BodyMeasurementField(candidates: [reading(0, unit: .kilograms)])
        ], segments: [.muscle: [.leftArm: BodySegmentReading(
            mass: BodyMeasurementField(candidates: [mass]),
            referencePercentage: BodyMeasurementField(candidates: [ratio]))]],
            parserVersion: 2, pdfSHA256: String(repeating: "a", count: 64))
        let pdf = Data("synthetic review source".utf8)
        let review = BodyMeasurementReview(draft: draft, originalPDF: pdf)
        let weight = BodyMeasurementFieldKey.metric(.weight)
        XCTAssertTrue(review.needsReview(weight))
        XCTAssertNil(review.reading(for: weight))
        XCTAssertThrowsError(try review.confirmedMeasurement()) {
            XCTAssertEqual($0 as? BodyMeasurementError, .missingDate)
        }

        review.date = try XCTUnwrap(BodyMeasurementDate(year: 2027, month: 2, day: 7))
        review.saveError = "Синтетическая ошибка записи"
        review.update(weight, to: alternative)
        XCTAssertFalse(review.needsReview(weight))
        XCTAssertNil(review.saveError)
        review.update(.metric(.water), to: nil)
        let confirmed = try review.confirmedMeasurement()
        XCTAssertEqual(try review.confirmedMeasurement().id, confirmed.id, "A retry must keep the same identity")
        XCTAssertEqual(confirmed.date, review.date)
        XCTAssertNil(confirmed.date.time, "A calendar day must not acquire an invented time")
        XCTAssertTrue(confirmed.isDateCorrection)
        XCTAssertEqual(confirmed.metrics[.weight]?.value, 75)
        XCTAssertEqual(confirmed.metrics[.weight]?.isUserCorrection, true)
        XCTAssertNil(confirmed.metrics[.water])
        XCTAssertEqual(confirmed.metrics[.muscleChange]?.value, 0)
        XCTAssertEqual(confirmed.metrics[.muscleChange]?.isUserCorrection, false)
        XCTAssertEqual(confirmed.segments[.muscle]?[.leftArm]?.mass?.value, mass.value)
        XCTAssertEqual(confirmed.segments[.muscle]?[.leftArm]?.referencePercentage?.value, ratio.value)
        XCTAssertEqual(review.originalPDF, pdf)

        // Explicitly omitting an ambiguous value must clear its review state without inventing a value.
        review.update(weight, to: nil)
        XCTAssertFalse(review.needsReview(weight))
        XCTAssertNil(try review.confirmedMeasurement().metrics[.weight])
    }

    private func reading(_ value: Decimal, unit: BodyMeasurementUnit) -> BodyMeasurementReading {
        BodyMeasurementReading(value: value, unit: unit, sourceLabel: "Синтетический показатель",
                               sourceUnit: unit.abbreviation, fractionDigits: 0, referenceStatus: .within,
                               referenceRange: BodyReferenceRange(lower: 1, upper: 100), scaleMaximum: nil)
    }
}
