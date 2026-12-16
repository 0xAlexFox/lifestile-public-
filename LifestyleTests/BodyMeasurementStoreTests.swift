import Foundation
import SwiftData
import XCTest
@testable import Lifestyle

@MainActor
final class BodyMeasurementStoreTests: XCTestCase {
    private let fixture = InBodyTestPDF()

    func testSaveAndReopenPreserveMeasurementsCorrectionsAndOriginalBytes() throws {
        let root = try freshURL().deletingLastPathComponent()
        let url = try BodyMeasurementStore.applicationStoreURL(in: root)
        XCTAssertTrue(url.path.hasSuffix("Lifestyle/BodyMeasurements/measurements.store"))
        XCTAssertEqual(try url.deletingLastPathComponent().resourceValues(forKeys: [.isExcludedFromBackupKey])
            .isExcludedFromBackup, true)
        let pdf = try report()
        let draft = try InBodyPDFParser.parse(pdf)
        let correctedTime = try XCTUnwrap(BodyMeasurementDate.Time(hour: 10, minute: 20, second: nil,
                                                                   timeZoneID: "Europe/Moscow"))
        let date = try XCTUnwrap(BodyMeasurementDate(year: 2027, month: 2, day: 7, time: correctedTime))
        var chosen = draft.metrics.compactMapValues(\.reading)
        chosen[.water] = nil
        let weight = try XCTUnwrap(chosen[.weight])
        chosen[.weight] = BodyMeasurementReading(value: 74, unit: weight.unit, sourceLabel: weight.sourceLabel,
                                                 sourceUnit: weight.sourceUnit, fractionDigits: 0,
                                                 referenceStatus: nil, referenceRange: nil, scaleMaximum: nil)
        let measurement = try BodyMeasurement(confirming: draft, date: date, metrics: chosen)
        try autoreleasepool {
            let store = try BodyMeasurementStore(url: url)
            XCTAssertTrue(try store.load().isEmpty)
            XCTAssertEqual(try store.save(measurement, originalPDF: pdf), .saved(measurement))
        }
        let reopened = try BodyMeasurementStore(url: url)
        XCTAssertEqual(try reopened.load(), [measurement])
        XCTAssertEqual(try reopened.originalPDF(for: measurement.id), pdf)
        XCTAssertNil(try reopened.originalPDF(for: UUID()))
        XCTAssertTrue(measurement.isDateCorrection)
        XCTAssertEqual(measurement.date.time?.timeZoneID, "Europe/Moscow")
        XCTAssertEqual(measurement.metrics[.weight]?.isUserCorrection, true)
        XCTAssertEqual(measurement.metrics[.bodyFatPercentage]?.isUserCorrection, false)
        XCTAssertNil(measurement.metrics[.water])
        XCTAssertEqual(measurement.metrics[.muscleChange]?.value, 0)
        XCTAssertEqual(measurement.source, .inBodyPDF)
        XCTAssertEqual(measurement.parserVersion, draft.parserVersion)
        XCTAssertEqual(measurement.segments[.fat]?.count, 5)
    }

    func testExactDuplicateAndDifferentPDFsOnSameCalendarDay() throws {
        let store = try BodyMeasurementStore(url: freshURL())
        let first = try entry()
        let sameBytes = try BodyMeasurement(confirming: InBodyPDFParser.parse(first.originalPDF))
        let second = try entry(time: "11:46")
        XCTAssertEqual(try store.save(first.measurement, originalPDF: first.originalPDF), .saved(first.measurement))
        XCTAssertEqual(try store.save(sameBytes, originalPDF: first.originalPDF), .duplicate(first.measurement))
        XCTAssertEqual(try store.save(second.measurement, originalPDF: second.originalPDF), .sameDay([first.measurement]))
        XCTAssertEqual(try store.load(), [first.measurement])
        XCTAssertNil(try store.originalPDF(for: second.measurement.id))
        XCTAssertEqual(try store.save(second.measurement, originalPDF: second.originalPDF, allowSameDay: true),
                       .saved(second.measurement))
        XCTAssertEqual(try store.load(), [second.measurement, first.measurement])
        XCTAssertEqual(try store.save(second.measurement, originalPDF: second.originalPDF, allowSameDay: true),
                       .duplicate(second.measurement))
        XCTAssertEqual(try store.originalPDF(for: second.measurement.id), second.originalPDF)
    }

    func testSaveFailureRollsBackBothModelsAndAllowsRetry() throws {
        let url = try freshURL()
        let item = try entry()
        let store = try BodyMeasurementStore(url: url, saveContext: { context in
            XCTAssertTrue(context.hasChanges)
            throw CocoaError(.fileWriteUnknown)
        })
        XCTAssertThrowsError(try store.save(item.measurement, originalPDF: item.originalPDF)) {
            XCTAssertEqual($0 as? BodyMeasurementStoreError, .writeFailed)
        }
        try assertEmpty(BodyMeasurementStore(url: url))
        let retry = try BodyMeasurementStore(url: url)
        XCTAssertEqual(try retry.save(item.measurement, originalPDF: item.originalPDF), .saved(item.measurement))
        XCTAssertEqual(try retry.originalPDF(for: item.measurement.id), item.originalPDF)
    }

    func testRejectsMismatchedOriginalAndReusedIdentity() throws {
        let store = try BodyMeasurementStore(url: freshURL())
        let first = try entry()
        let second = try entry(time: "11:46", id: first.measurement.id)
        XCTAssertThrowsError(try store.save(first.measurement, originalPDF: second.originalPDF)) {
            XCTAssertEqual($0 as? BodyMeasurementStoreError, .invalidPDF)
        }
        try assertEmpty(store)
        try store.save(first.measurement, originalPDF: first.originalPDF)
        XCTAssertThrowsError(try store.save(second.measurement, originalPDF: second.originalPDF, allowSameDay: true)) {
            XCTAssertEqual($0 as? BodyMeasurementStoreError, .identifierConflict)
        }
        XCTAssertEqual(try store.archiveEntries(), [first])
    }

    func testBackupRestoresAllReportsAndPreservesExistingDestination() throws {
        let first = try entry()
        let second = try entry(time: "11:46")
        let source = try BodyMeasurementStore(url: freshURL())
        try source.save(first.measurement, originalPDF: first.originalPDF)
        try source.save(second.measurement, originalPDF: second.originalPDF, allowSameDay: true)
        let key = BodyMeasurementBackupKey()
        let recoveryKey = try BodyMeasurementBackupKey(recoveryCode: key.recoveryCode)
        let archive = try BodyMeasurementBackup.export(source.archiveEntries(), key: key)
        XCTAssertNotEqual(try BodyMeasurementBackup.export(source.archiveEntries(), key: key), archive)
        XCTAssertNil(archive.range(of: first.originalPDF))
        let destinationURL = try freshURL()
        try autoreleasepool {
            try BodyMeasurementStore(url: destinationURL).restore(archive, key: recoveryKey)
        }
        let reopened = try BodyMeasurementStore(url: destinationURL)
        XCTAssertEqual(try reopened.archiveEntries(), [second, first])
        XCTAssertThrowsError(try reopened.restore(archive, key: recoveryKey)) {
            XCTAssertEqual($0 as? BodyMeasurementStoreError, .destinationNotEmpty)
        }
        XCTAssertEqual(try reopened.archiveEntries(), [second, first])
        XCTAssertEqual(try source.archiveEntries(), [second, first])
    }

    func testDamagedOrForgedArchivesLeaveDestinationEmpty() throws {
        let first = try entry()
        let other = try entry(time: "11:46")
        let key = BodyMeasurementBackupKey()
        let good = try BodyMeasurementBackup.export([first], key: key)
        var tampered = good
        tampered[tampered.index(before: tampered.endIndex)] ^= 1
        let invalidAttachment = BodyMeasurementArchiveEntry(measurement: first.measurement, originalPDF: other.originalPDF)
        let badInputs: [(Data, BodyMeasurementBackupKey, BodyMeasurementBackupError)] = [
            (good, BodyMeasurementBackupKey(), .invalidArchive),
            (tampered, key, .invalidArchive),
            (Data(good.prefix(10)), key, .invalidArchive),
            (try seal([first], version: 2, key: key), key, .unsupportedVersion),
            (try seal([first, first], key: key), key, .invalidArchive),
            (try seal([invalidAttachment], key: key), key, .invalidArchive),
            (try archiveWithImpossibleDate(first, key: key), key, .invalidArchive),
            (Data("UNRELATED-BACKUP".utf8) + good, key, .invalidArchive),
        ]
        let store = try BodyMeasurementStore(url: freshURL())
        for (archive, recoveryKey, expected) in badInputs {
            XCTAssertThrowsError(try store.restore(archive, key: recoveryKey)) {
                XCTAssertEqual($0 as? BodyMeasurementBackupError, expected)
            }
            try assertEmpty(store)
        }
    }

    func testRestoreFailureRollsBackEveryMeasurementAndAttachment() throws {
        let first = try entry()
        let second = try entry(time: "11:46")
        let key = BodyMeasurementBackupKey()
        let archive = try BodyMeasurementBackup.export([first, second], key: key)
        let url = try freshURL()
        let store = try BodyMeasurementStore(url: url, saveContext: { context in
            XCTAssertTrue(context.hasChanges)
            throw CocoaError(.fileWriteOutOfSpace)
        })
        XCTAssertThrowsError(try store.restore(archive, key: key)) {
            XCTAssertEqual($0 as? BodyMeasurementStoreError, .writeFailed)
        }
        let reopened = try BodyMeasurementStore(url: url)
        try assertEmpty(reopened)
        try reopened.restore(archive, key: key)
        XCTAssertEqual(try reopened.archiveEntries(), [second, first])
    }

    // Even correctly authenticated data must pass domain validation before restore.
    private func archiveWithImpossibleDate(_ entry: BodyMeasurementArchiveEntry, key: BodyMeasurementBackupKey) throws -> Data {
        let encoded = try JSONEncoder().encode(entry)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        var measurement = try XCTUnwrap(json["measurement"] as? [String: Any])
        var date = try XCTUnwrap(measurement["date"] as? [String: Any])
        date["day"] = 31
        measurement["date"] = date
        json["measurement"] = measurement
        let plaintext = try JSONSerialization.data(withJSONObject: ["schemaVersion": 1, "entries": [json]])
        return header + (try XCTUnwrap(key.seal(plaintext, authenticating: header)))
    }

    private func report(time: String = "09:31") throws -> Data {
        let rows = fixture.reportRows.filter { !$0.text.hasPrefix("Дата") }
        return try fixture.makePDF(rows + [.init("Дата 07.02.27 \(time)", x: 492, y: 762)])
    }

    private func entry(time: String = "09:31", id: UUID = UUID()) throws -> BodyMeasurementArchiveEntry {
        let data = try report(time: time)
        let measurement = try BodyMeasurement(confirming: InBodyPDFParser.parse(data), id: id)
        return BodyMeasurementArchiveEntry(measurement: measurement, originalPDF: data)
    }

    private func freshURL() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return folder.appendingPathComponent("measurements.store")
    }

    private func assertEmpty(_ store: BodyMeasurementStore) throws {
        XCTAssertTrue(try store.load().isEmpty)
        XCTAssertEqual(try ModelContext(store.container).fetchCount(FetchDescriptor<BodyMeasurementSchemaV1.StoredPDF>()), 0)
    }

    private func seal(_ entries: [BodyMeasurementArchiveEntry], version: Int = 1, key: BodyMeasurementBackupKey) throws -> Data {
        struct Payload: Codable { let schemaVersion: Int; let entries: [BodyMeasurementArchiveEntry] }
        let plain = try JSONEncoder().encode(Payload(schemaVersion: version, entries: entries))
        return header + (try XCTUnwrap(key.seal(plain, authenticating: header)))
    }

    private var header: Data { Data("LIFESTYLE-BODY-BACKUP".utf8) + Data([1]) }
}
