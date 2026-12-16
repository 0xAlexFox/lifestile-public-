import Foundation
import SwiftData

enum BodyMeasurementStoreError: Error, Equatable {
    case invalidData, invalidPDF, identifierConflict, destinationNotEmpty, writeFailed
}

enum BodyMeasurementSaveResult: Equatable, Sendable {
    case saved(BodyMeasurement)
    case duplicate(BodyMeasurement)
    case sameDay([BodyMeasurement])
}

enum BodyMeasurementSchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }
    static var models: [any PersistentModel.Type] { [StoredMeasurement.self, StoredPDF.self] }

    @Model
    final class StoredMeasurement {
        @Attribute(.unique) var id: UUID
        @Attribute(.unique) var pdfSHA256: String
        var dayKey: Int
        var payload: Data

        init(measurement: BodyMeasurement, payload: Data) {
            id = measurement.id
            pdfSHA256 = measurement.pdfSHA256
            dayKey = measurement.date.dayKey
            self.payload = payload
        }
    }

    @Model
    final class StoredPDF {
        @Attribute(.unique) var measurementID: UUID
        var data: Data

        init(measurementID: UUID, data: Data) {
            self.measurementID = measurementID
            self.data = data
        }
    }
}

enum BodyMeasurementMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [BodyMeasurementSchemaV1.self] }
    static var stages: [MigrationStage] { [] }
}

/// The main actor serializes inspection and commit, including writes through separate store instances.
@MainActor
final class BodyMeasurementStore {
    private typealias StoredMeasurement = BodyMeasurementSchemaV1.StoredMeasurement
    private typealias StoredPDF = BodyMeasurementSchemaV1.StoredPDF

    let container: ModelContainer
    private let saveContext: (ModelContext) throws -> Void
    private let beforeWrite: (Int) throws -> Void

    init(url: URL, beforeWrite: @escaping (Int) throws -> Void = { _ in }, saveContext: @escaping (ModelContext) throws -> Void = { try $0.save() }) throws {
        let schema = Schema(versionedSchema: BodyMeasurementSchemaV1.self)
        let configuration = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        container = try ModelContainer(for: schema, migrationPlan: BodyMeasurementMigrationPlan.self, configurations: [configuration])
        self.saveContext = saveContext
        self.beforeWrite = beforeWrite
    }

    static func applicationStoreURL(in applicationSupport: URL? = nil) throws -> URL {
        let files = FileManager.default
        let base = try applicationSupport ?? files.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                       appropriateFor: nil, create: true)
        var directory = base.appendingPathComponent("Lifestyle/BodyMeasurements", isDirectory: true)
        let protection: [FileAttributeKey: Any] = [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        try files.createDirectory(at: directory, withIntermediateDirectories: true, attributes: protection)
        try files.setAttributes(protection, ofItemAtPath: directory.path)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        return directory.appendingPathComponent("measurements.store")
    }

    /// Lists models without loading their PDF bytes.
    func load() throws -> [BodyMeasurement] {
        try context().fetch(FetchDescriptor<StoredMeasurement>()).map(decode).sorted(by: Self.newestFirst)
    }

    func originalPDF(for id: UUID) throws -> Data? {
        let context = context()
        let measurement = try context.fetch(FetchDescriptor<StoredMeasurement>(predicate: #Predicate { $0.id == id })).first
        guard let measurement else { return nil }
        return try attachment(for: decode(measurement), in: context)
    }

    func existing(pdfSHA256: String) throws -> BodyMeasurement? {
        try existing(pdfSHA256: pdfSHA256, in: context())
    }

    @discardableResult
    func save(_ measurement: BodyMeasurement, originalPDF: Data, allowSameDay: Bool = false) throws -> BodyMeasurementSaveResult {
        let entry = BodyMeasurementArchiveEntry(measurement: measurement, originalPDF: originalPDF)
        try entry.validate()
        let context = context()
        if let existing = try existing(pdfSHA256: measurement.pdfSHA256, in: context) {
            return .duplicate(existing)
        }
        let id = measurement.id
        let matchesID = try context.fetchCount(FetchDescriptor<StoredMeasurement>(predicate: #Predicate { $0.id == id }))
        let attachmentExists = try context.fetchCount(FetchDescriptor<StoredPDF>(predicate: #Predicate { $0.measurementID == id }))
        guard matchesID == 0, attachmentExists == 0 else { throw BodyMeasurementStoreError.identifierConflict }
        if !allowSameDay {
            let dayKey = measurement.date.dayKey
            let sameDay = try context.fetch(FetchDescriptor<StoredMeasurement>(predicate: #Predicate { $0.dayKey == dayKey }))
            if !sameDay.isEmpty { return .sameDay(try sameDay.map(decode).sorted(by: Self.newestFirst)) }
        }
        try write([entry], in: context)
        return .saved(measurement)
    }

    func archiveEntries() throws -> [BodyMeasurementArchiveEntry] {
        let context = context()
        let measurements = try context.fetch(FetchDescriptor<StoredMeasurement>()).map(decode).sorted(by: Self.newestFirst)
        guard try context.fetchCount(FetchDescriptor<StoredPDF>()) == measurements.count else {
            throw BodyMeasurementStoreError.invalidData
        }
        var remaining = BodyMeasurementBackup.maximumPDFBytes
        return try measurements.map { measurement in
            let data = try attachment(for: measurement, in: context)
            guard data.count <= remaining else { throw BodyMeasurementBackupError.archiveTooLarge }
            remaining -= data.count
            return BodyMeasurementArchiveEntry(measurement: measurement, originalPDF: data)
        }
    }

    func restore(_ archive: Data, key: BodyMeasurementBackupKey) throws {
        let entries = try BodyMeasurementBackup.decode(archive, key: key)
        let context = context()
        guard try context.fetchCount(FetchDescriptor<StoredMeasurement>()) == 0,
              try context.fetchCount(FetchDescriptor<StoredPDF>()) == 0 else {
            throw BodyMeasurementStoreError.destinationNotEmpty
        }
        try write(entries, in: context)
    }

    /// New common-data operation; the legacy keyed restore contract stays unchanged.
    func delete(ids: Set<UUID>) throws {
        guard !ids.isEmpty else { return }
        let c = context()
        for row in try c.fetch(FetchDescriptor<StoredMeasurement>()) where ids.contains(row.id) { c.delete(row) }
        for row in try c.fetch(FetchDescriptor<StoredPDF>()) where ids.contains(row.measurementID) { c.delete(row) }
        do { try beforeWrite(0); try saveContext(c) } catch { c.rollback(); throw error }
    }

    private func attachment(for measurement: BodyMeasurement, in context: ModelContext) throws -> Data {
        let id = measurement.id
        guard let stored = try context.fetch(FetchDescriptor<StoredPDF>(predicate: #Predicate { $0.measurementID == id })).first,
              stored.data.count <= InBodyPDFSource.maximumBytes,
              InBodyPDFSource.fingerprint(stored.data) == measurement.pdfSHA256 else {
            throw BodyMeasurementStoreError.invalidData
        }
        return stored.data
    }

    private func existing(pdfSHA256: String, in context: ModelContext) throws -> BodyMeasurement? {
        let descriptor = FetchDescriptor<StoredMeasurement>(predicate: #Predicate { $0.pdfSHA256 == pdfSHA256 })
        guard let exact = try context.fetch(descriptor).first else { return nil }
        let measurement = try decode(exact)
        _ = try attachment(for: measurement, in: context)
        return measurement
    }

    private func decode(_ stored: StoredMeasurement) throws -> BodyMeasurement {
        guard let measurement = try? JSONDecoder().decode(BodyMeasurement.self, from: stored.payload),
              (try? measurement.validate()) != nil, measurement.id == stored.id,
              measurement.date.dayKey == stored.dayKey, measurement.pdfSHA256 == stored.pdfSHA256 else {
            throw BodyMeasurementStoreError.invalidData
        }
        return measurement
    }

    private func write(_ entries: [BodyMeasurementArchiveEntry], in context: ModelContext) throws {
        guard !entries.isEmpty else { return }
        do {
            for entry in entries {
                let measurement = entry.measurement
                let payload = try JSONEncoder().encode(measurement)
                context.insert(StoredMeasurement(measurement: measurement, payload: payload))
                context.insert(StoredPDF(measurementID: measurement.id, data: entry.originalPDF))
            }
            try beforeWrite(entries.reduce(0) { $0 + $1.originalPDF.count })
            try saveContext(context)
        } catch {
            context.rollback()
            throw BodyMeasurementStoreError.writeFailed
        }
    }

    private func context() -> ModelContext {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        return context
    }

    private nonisolated static func newestFirst(_ left: BodyMeasurement, _ right: BodyMeasurement) -> Bool {
        if left.date.dayKey != right.date.dayKey { return left.date.dayKey > right.date.dayKey }
        if left.date.timeKey != right.date.timeKey { return left.date.timeKey > right.date.timeKey }
        return left.id.uuidString < right.id.uuidString
    }
}

private extension BodyMeasurementDate {
    var timeKey: Int { time.map { $0.hour * 3600 + $0.minute * 60 + ($0.second ?? 0) } ?? -1 }
}
