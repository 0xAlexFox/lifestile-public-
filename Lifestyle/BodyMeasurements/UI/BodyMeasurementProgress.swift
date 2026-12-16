import Foundation
import Observation
import SwiftData

@MainActor
@Observable
final class BodyMeasurementImportSession: Identifiable {
    enum Phase {
        case reading
        case review(BodyMeasurementReview)
        case sameDay(BodyMeasurementReview, BodyMeasurement, [BodyMeasurement])
        case duplicate(BodyMeasurement)
        case failure(String)
    }

    let id = UUID()
    let fileName: String?
    var phase: Phase

    init(phase: Phase, fileName: String? = nil) {
        self.phase = phase
        self.fileName = fileName
    }
}

@MainActor
@Observable
final class BodyMeasurementProgress {
    enum Availability { case loading, ready, failed }
    enum AfterDismissal { case show(UUID), choosePDF }

    private(set) var measurements: [BodyMeasurement] = []
    private(set) var availability: Availability = .loading
    var importSession: BodyMeasurementImportSession?
    var selectedID: UUID?
    private var afterDismissal: AfterDismissal?
    @ObservationIgnored private var store: BodyMeasurementStore?
    @ObservationIgnored private var importTask: Task<Void, Never>?

    @ObservationIgnored private let storeFactory: (() throws -> BodyMeasurementStore)?
    init(storeFactory: (() throws -> BodyMeasurementStore)? = nil) { self.storeFactory = storeFactory }

    func openIfNeeded() {
        guard store == nil else { return }
        do {
            let opened = try storeFactory?() ?? Self.makeStore()
            measurements = try opened.load()
            store = opened
            availability = .ready
        } catch {
            availability = .failed
        }
    }

    func importFile(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            beginImport(fileName: url.lastPathComponent) { try BodyPDFFile.read(url) }
        case .failure(let error):
            let failure = error as NSError
            guard failure.domain != NSCocoaErrorDomain || failure.code != NSUserCancelledError else { return }
            importSession = BodyMeasurementImportSession(phase: .failure(Self.message(for: error)))
        }
    }

    private func beginImport(fileName: String? = nil, read: @escaping @Sendable () throws -> Data) {
        guard let store, importSession == nil else { return }
        let session = BodyMeasurementImportSession(phase: .reading, fileName: fileName)
        importSession = session
        importTask = Task { [weak self] in
            do {
                let (data, fingerprint) = try await Self.work {
                    let data = try read()
                    guard data.count <= InBodyPDFSource.maximumBytes else { throw InBodyPDFError.fileTooLarge }
                    return (data, InBodyPDFSource.fingerprint(data))
                }
                guard self?.isCurrent(session) == true else { return }
                if let existing = try store.existing(pdfSHA256: fingerprint) {
                    session.phase = .duplicate(existing)
                    return
                }
                let draft = try await Self.work { try InBodyPDFParser.parse(data) }
                guard self?.isCurrent(session) == true else { return }
                session.phase = .review(BodyMeasurementReview(draft: draft, originalPDF: data))
            } catch is CancellationError {
                return
            } catch {
                guard self?.isCurrent(session) == true else { return }
                session.phase = .failure(Self.message(for: error))
            }
        }
    }

    func save(_ review: BodyMeasurementReview, allowSameDay: Bool = false) {
        guard let store, let session = importSession else { return }
        review.saveError = nil
        do {
            let confirmed = try review.confirmedMeasurement()
            switch try store.save(confirmed, originalPDF: review.originalPDF, allowSameDay: allowSameDay) {
            case .saved(let saved): openAfterImport(saved)
            case .duplicate(let existing): session.phase = .duplicate(existing)
            case .sameDay(let measurements): session.phase = .sameDay(review, confirmed, measurements)
            }
        } catch is BodyMeasurementError {
            review.saveError = "Проверьте дату, значения и единицы измерения."
        } catch {
            review.saveError = "Не удалось сохранить замер. Можно повторить сохранение с теми же данными."
        }
    }

    func storeForDataManagement() throws -> BodyMeasurementStore {
        openIfNeeded()
        guard let store else { throw BodyMeasurementStoreError.writeFailed }
        return store
    }

    func delete(_ measurement: BodyMeasurement) throws {
        guard let store else { throw BodyMeasurementStoreError.writeFailed }
        try store.delete(ids: [measurement.id])
        measurements.removeAll { $0.id == measurement.id }
        if selectedID == measurement.id { selectedID = nil }
    }

    func closeForMaintenance() {
        importTask?.cancel(); importTask = nil; importSession = nil; selectedID = nil
        store = nil; measurements = []; availability = .loading
    }

    func originalPDF(for measurement: BodyMeasurement) throws -> Data {
        guard let data = try store?.originalPDF(for: measurement.id) else { throw BodyMeasurementStoreError.invalidData }
        return data
    }

    func openAfterImport(_ measurement: BodyMeasurement) {
        if let updated = try? store?.load() {
            measurements = updated
        } else if !measurements.contains(where: { $0.id == measurement.id }) {
            measurements.insert(measurement, at: 0)
        }
        closeImport(then: .show(measurement.id))
    }

    func closeImport(then action: AfterDismissal? = nil) {
        importTask?.cancel()
        afterDismissal = action
        importSession = nil
    }

    func importDidDismiss() -> Bool {
        importTask?.cancel()
        importTask = nil
        defer { afterDismissal = nil }
        switch afterDismissal {
        case .show(let id): selectedID = id
        case .choosePDF: return true
        case nil: break
        }
        return false
    }

    private func isCurrent(_ session: BodyMeasurementImportSession) -> Bool {
        importSession === session && !Task.isCancelled
    }

    private nonisolated static func work<Value: Sendable>(_ operation: @escaping @Sendable () throws -> Value) async throws -> Value {
        let task = Task.detached(priority: .userInitiated, operation: operation)
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    private static func makeStore() throws -> BodyMeasurementStore {
        #if DEBUG
        let process = ProcessInfo.processInfo
        if let value = process.environment["LIFESTYLE_UI_STORAGE_ID"], let testID = UUID(uuidString: value) {
            let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                     appropriateFor: nil, create: true)
            let directory = support.appendingPathComponent("UITests-\(testID.uuidString)", isDirectory: true)
            let url = try BodyMeasurementStore.applicationStoreURL(in: directory)
            if process.arguments.contains("--fail-first-body-save") {
                var failOnce = true
                return try BodyMeasurementStore(url: url, saveContext: { context in
                    if failOnce {
                        failOnce = false
                        throw CocoaError(.fileWriteUnknown)
                    }
                    try context.save()
                })
            }
            return try BodyMeasurementStore(url: url)
        }
        #endif
        let paths = try AppStoragePaths.current()
        try paths.prepare()
        let url = try BodyMeasurementStore.applicationStoreURL(in: paths.support)
        try AppStoragePaths.backup(url.deletingLastPathComponent(), included: true)
        let budget = AppStorageBudget(paths: paths)
        return try BodyMeasurementStore(url: url, beforeWrite: budget.reserveWrite)
    }

    #if DEBUG
    func importTestPDFIfConfigured() -> Bool {
        let environment = ProcessInfo.processInfo.environment
        guard let id = environment["LIFESTYLE_UI_STORAGE_ID"], UUID(uuidString: id) != nil,
              let encoded = environment["LIFESTYLE_UI_BODY_PDF"], let data = Data(base64Encoded: encoded) else { return false }
        beginImport { data }
        return true
    }
    #endif

    private static func message(for error: Error) -> String {
        switch error as? InBodyPDFError {
        case .fileTooLarge: "PDF превышает допустимый размер 8 МиБ."
        case .passwordProtected: "Файл защищён паролем. Выберите отчёт, который открывается без пароля."
        case .missingText: "В PDF нет читаемого текста. Выберите отчёт InBody с текстовым слоем."
        case .unsupportedPageCount, .unsupportedLayout, .noMeasurementValues: "Результаты этого отчёта не распознаны. Выберите одностраничный PDF InBody."
        case .invalidPDF: "Файл повреждён или не является PDF."
        case nil: "Файл или его замер недоступен. Попробуйте ещё раз."
        }
    }
}
