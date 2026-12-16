import Foundation
import XCTest
@testable import Lifestyle

final class InBodyPDFParserTests: XCTestCase {
    private let fixture = InBodyTestPDF()

    // Integration: PDFKit → parser; current values, units, precision and anatomical sides.
    func testReadsCurrentFieldsAndAnatomicalSidesFromPDFCoordinates() throws {
        // Keep the PDFKit decimal-glyph regression in the main report contract.
        let rows = fixture.reportRows.map { row in
            row.text == "7,13 кг" ? InBodyTestPDF.Text("7 . 13 кг", x: row.x, y: row.y) : row
        }
        let draft = try InBodyPDFParser.parse(fixture.makePDF(rows))
        XCTAssertEqual(draft.date, BodyMeasurementDate(year: 2027, month: 2, day: 7,
                                                      time: .init(hour: 9, minute: 31, second: nil)))
        let expected: [BodyMeasurementMetric: String] = [
            .weight: "73.45", .muscles: "32.14", .bodyFatPercentage: "22.4", .water: "41.20", .protein: "11.8",
            .bones: "3.26", .inBodyScore: "106", .visceralFat: "7", .bodyMassIndex: "23.12", .fatFreeMass: "57.13",
            .metabolism: "1682", .dailyCalories: "2407", .targetWeight: "71.3", .weightChange: "-2.15",
            .fatChange: "-2.15", .muscleChange: "0", .segmentMuscleTotal: "49.1", .bodyFatMass: "16.32",
            .height: "177", .age: "39",
        ]
        XCTAssertEqual(Set(draft.metrics.keys), Set(expected.keys))
        for (metric, value) in expected {
            XCTAssertEqual(draft.metrics[metric]?.reading?.value, try decimal(value), metric.rawValue)
        }
        XCTAssertEqual(draft.metrics[.weight]?.candidates.count, 2)
        XCTAssertEqual(draft.metrics[.weight]?.reading?.referenceRange, BodyReferenceRange(lower: 51, upper: 78))
        XCTAssertEqual(draft.metrics[.bodyFatPercentage]?.reading?.unit, .percent)
        XCTAssertEqual(draft.metrics[.bodyFatMass]?.reading?.unit, .kilograms)
        XCTAssertEqual(draft.metrics[.water]?.reading?.fractionDigits, 2)
        XCTAssertEqual(draft.metrics[.muscleChange]?.reading?.value, 0)
        XCTAssertEqual(draft.metrics[.inBodyScore]?.reading?.scaleMaximum, 100)
        XCTAssertEqual(draft.metrics[.metabolism]?.reading?.unit, .kilocalories)
        XCTAssertEqual(draft.metrics[.dailyCalories]?.reading?.unit, .kilocaloriesPerDay)
        XCTAssertEqual(draft.metrics[.dailyCalories]?.reading?.sourceUnit, "ккал")
        XCTAssertEqual(draft.metrics[.age]?.reading?.sourceLabel, "Возраст")

        let expectedSegments: [BodyTissue: [BodySegment: (String, String)]] = [
            .muscle: [.leftArm: ("3.21", "111.1"), .rightArm: ("3.87", "112.2"), .trunk: ("22.11", "105.0"),
                      .leftLeg: ("9.05", "98.1"), .rightLeg: ("9.42", "102.9")],
            .fat: [.leftArm: ("0.61", "91.1"), .rightArm: ("0.72", "95.2"), .trunk: ("7.13", "132.0"),
                   .leftLeg: ("2.04", "88.4"), .rightLeg: ("2.26", "99.7")],
        ]
        for (tissue, segments) in expectedSegments {
            XCTAssertEqual(draft.segments[tissue]?.count, segments.count)
            for (segment, values) in segments {
                let reading = try XCTUnwrap(draft.segments[tissue]?[segment])
                XCTAssertEqual(reading.mass?.reading?.value, try decimal(values.0), "\(tissue) \(segment)")
                XCTAssertEqual(reading.referencePercentage?.reading?.value, try decimal(values.1), "\(tissue) \(segment)")
                XCTAssertEqual(reading.mass?.reading?.unit, .kilograms)
                XCTAssertEqual(reading.mass?.reading?.fractionDigits, 2)
                XCTAssertEqual(reading.referencePercentage?.reading?.unit, .percent)
            }
        }
        XCTAssertEqual(draft.segments[.muscle]?[.leftArm]?.mass?.reading?.referenceStatus, .above)
        XCTAssertEqual(draft.segments[.fat]?[.leftLeg]?.mass?.reading?.referenceStatus, .below)
    }

    func testHistoricalNumbersCannotFillMissingCurrentValuesAndDate() throws {
        let rows = fixture.reportRows.filter { !["Дата", "Вес,", "Мышцы", "Вода", "Содержание жира", "Обмен веществ", "0,61 кг"]
            .contains(where: $0.text.hasPrefix) } + [
                .init("Дата 31.02.27", x: 492, y: 762),
                .init("Вес, кг 91,7 90,3", x: 235, y: 648),
                .init("Мышцы, кг 36,5 36,3", x: 235, y: 607),
                .init("Содержание жира", x: 319, y: 226),
                .init("Обмен веществ 1682", x: 319, y: 344),
            ]
        let draft = try InBodyPDFParser.parse(fixture.makePDF(rows))
        XCTAssertNil(draft.date)
        XCTAssertNil(draft.metrics[.muscles])
        XCTAssertNil(draft.metrics[.water])
        XCTAssertNil(draft.metrics[.bodyFatMass])
        XCTAssertEqual(draft.metrics[.metabolism]?.reading?.unit, .unspecified)
        XCTAssertNil(draft.metrics[.metabolism]?.reading?.sourceUnit)
        XCTAssertNil(draft.segments[.fat]?[.leftArm]?.mass)
        XCTAssertEqual(draft.segments[.fat]?[.leftArm]?.referencePercentage?.reading?.value, try decimal("91.1"))
        XCTAssertEqual(draft.metrics[.muscleChange]?.reading?.value, 0)
    }

    func testDisagreementBetweenCurrentCardAndDetailRequiresReview() throws {
        let rows = fixture.reportRows.filter { $0.text != "73.45 кг" } + [.init("75,9 кг", x: 61, y: 690)]
        let draft = try InBodyPDFParser.parse(fixture.makePDF(rows))
        let field = try XCTUnwrap(draft.metrics[.weight])
        XCTAssertTrue(field.requiresReview)
        XCTAssertNil(field.reading)
        XCTAssertEqual(field.candidates.map(\.value), [try decimal("73.45"), try decimal("75.9")])
    }

    func testDateWithoutTimeAndExplicitSecondsAreDifferentPrecisions() throws {
        let otherRows = fixture.reportRows.filter { !$0.text.hasPrefix("Дата") }
        let dayOnly = try InBodyPDFParser.parse(fixture.makePDF(otherRows + [.init("Дата 07.02.27", x: 478, y: 762)]))
        XCTAssertEqual(dayOnly.date, BodyMeasurementDate(year: 2027, month: 2, day: 7))
        let seconds = try InBodyPDFParser.parse(fixture.makePDF(otherRows + [.init("Дата 29.02.2028 07:08:09", x: 482, y: 762)]))
        XCTAssertEqual(seconds.date, BodyMeasurementDate(year: 2028, month: 2, day: 29,
                                                        time: .init(hour: 7, minute: 8, second: 9)))
    }

    func testProtectsPDFBoundaryAndDistinguishesUnsupportedInputs() throws {
        let cases: [(Data, InBodyPDFError)] = [
            (Data("ordinary text".utf8), .invalidPDF),
            (Data(count: InBodyPDFParser.maximumBytes + 1), .fileTooLarge),
            (try fixture.makePDF([]), .missingText),
            (try fixture.makePDF([.init("Synthetic document", x: 61, y: 750)]), .unsupportedLayout),
            (try fixture.makePDF(fixture.reportRows, pages: 2), .unsupportedPageCount),
            (try fixture.makePDF(fixture.reportRows, password: "synthetic"), .passwordProtected),
            (try fixture.makePDF(fixture.reportRows.filter { $0.text == "Ниже нормы Норма Выше нормы" }), .noMeasurementValues),
        ]
        for (data, expected) in cases {
            XCTAssertThrowsError(try InBodyPDFParser.parse(data), "Expected \(expected)") {
                XCTAssertEqual($0 as? InBodyPDFError, expected)
            }
        }
    }

    private func decimal(_ text: String) throws -> Decimal {
        try XCTUnwrap(Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")))
    }

    func testReadsLocalPDFAndRejectsAnOversizedFileBeforeImport() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("synthetic.pdf")
        let data = try fixture.makePDF(fixture.reportRows)
        try data.write(to: url)
        XCTAssertEqual(try BodyPDFFile.read(url), data)

        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(InBodyPDFSource.maximumBytes + 1))
        try handle.close()
        XCTAssertThrowsError(try BodyPDFFile.read(url)) { XCTAssertEqual($0 as? InBodyPDFError, .fileTooLarge) }
    }
}
