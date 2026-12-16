import Foundation
import Observation

private struct DataOperation: Codable {
    enum Kind: String, Codable { case replace, delete }
    var kind: Kind
    var candidateName: String?
    var bodyIDs: Set<UUID> = []
    var nutritionIDs: Set<UUID> = []
}

@MainActor
@Observable
final class AppDataController {
    var nutrition: NutritionModel?
    let bodyMeasurements: BodyMeasurementProgress
    private(set) var busy = false
    private(set) var maintenanceFailed = false
    var message: String?
    private(set) var generation = UUID()
    private(set) var preview: ArchivePreview?
    private(set) var preparedExport: URL?
    private(set) var insuranceVerified = false
    @ObservationIgnored var paths: AppStoragePaths
    @ObservationIgnored var budget: AppStorageBudget
    @ObservationIgnored private var insuranceFingerprint: String?
    @ObservationIgnored private var recoveryRunning = false
    var isMaintaining: Bool { busy || preview != nil || preparedExport != nil }
    private var journal: URL { paths.operations.appendingPathComponent("operation.json") }
    private var previous: URL { paths.operations.appendingPathComponent("Previous", isDirectory: true) }
    init(paths: AppStoragePaths? = nil) {
        // Failure is reported by start(), never fixed by clearing a store.
        let chosen = paths ?? (try? AppStoragePaths.current()) ?? AppStoragePaths(support: URL(fileURLWithPath: "/unavailable"))
        self.paths = chosen
        let budget = AppStorageBudget(paths: chosen); self.budget = budget
        if paths != nil {
            bodyMeasurements = BodyMeasurementProgress(storeFactory: {
                try chosen.prepare()
                try FileManager.default.createDirectory(at: chosen.body.deletingLastPathComponent(), withIntermediateDirectories: true)
                return try BodyMeasurementStore(url: chosen.body, beforeWrite: budget.reserveWrite)
            })
        } else { bodyMeasurements = BodyMeasurementProgress() }
    }
    func start() {
        guard nutrition == nil, !recoveryRunning else { return }
        do {
            try paths.prepare(createData: !FileManager.default.fileExists(atPath: journal.path))
            try recoverOperation(); try cleanupAbandoned(); try openStores()
            maintenanceFailed = false; message = nil
            #if DEBUG
            captureDeviceBackupPolicyIfRequested()
            #endif
        } catch { maintenanceFailed = true; message = "Не удалось открыть все данные. Повторите; базы не будут сброшены." }
    }
    private func cleanupAbandoned() throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: previous.path) { throw NutritionError.invalid("Найдена копия незавершённой операции. Данные не удалены.") }
        for url in try fm.contentsOfDirectory(at: paths.operations, includingPropertiesForKeys: nil) {
            let name = url.lastPathComponent
            if name.hasPrefix("Candidate-"), UUID(uuidString: String(name.dropFirst(10))) != nil { try fm.removeItem(at: url) }
        }
        for url in try fm.contentsOfDirectory(at: paths.temporary, includingPropertiesForKeys: nil) {
            let name = url.deletingPathExtension().lastPathComponent
            if url.pathExtension == "lifestylebackup", name.hasPrefix("Lifestyle-"), UUID(uuidString: String(name.dropFirst(10))) != nil { try fm.removeItem(at: url) }
        }
    }

    private func openStores() throws {
        let store = try NutritionStore(url: paths.nutrition, beforeWrite: budget.reserveWrite)
        nutrition = try NutritionModel(store: store)
        bodyMeasurements.openIfNeeded()
        _ = try bodyMeasurements.storeForDataManagement()
        // Test-only BodyMeasurementProgress factory preserves its legacy failure injection.
        try AppStoragePaths.backup(paths.body.deletingLastPathComponent(), included: true)
        generation = UUID()
    }
    private func closeStores() {
        nutrition?.closeForMaintenance(); nutrition = nil; bodyMeasurements.closeForMaintenance()
    }
    private func writeJournal(_ op: DataOperation) throws {
        let data = try NutritionCodec.encode(op)
        try budget.reserve(Int64(data.count) + 32_768, allowMaintenance: true)
        try data.write(to: journal, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        let h = try FileHandle(forWritingTo: journal); try h.synchronize(); try h.close()
    }
    private func recoverOperation() throws {
        guard FileManager.default.fileExists(atPath: journal.path) else { return }
        let op = try NutritionCodec.decode(DataOperation.self, from: Data(contentsOf: journal))
        switch op.kind {
        case .replace:
            guard let name = op.candidateName, name.hasPrefix("Candidate-"), UUID(uuidString: String(name.dropFirst(10))) != nil else { throw NutritionError.invalid("Неверный журнал восстановления.") }
            let candidate = paths.operations.appendingPathComponent(name)
            let fm = FileManager.default
            if fm.fileExists(atPath: candidate.path) {
                if fm.fileExists(atPath: paths.data.path) {
                    guard !fm.fileExists(atPath: previous.path) else { throw NutritionError.invalid("Неоднозначное состояние восстановления.") }
                    try fm.moveItem(at: paths.data, to: previous)
                }
                try fm.moveItem(at: candidate, to: paths.data)
            }
            guard fm.fileExists(atPath: paths.body.path), fm.fileExists(atPath: paths.nutrition.path) else { throw NutritionError.invalid("Неполное состояние восстановления.") }
            // Commit is complete before old files are removed; retry cleanup after interruption.
            if fm.fileExists(atPath: previous.path) { try fm.removeItem(at: previous) }
        case .delete:
            let n = try NutritionStore(url: paths.nutrition)
            let b = try BodyMeasurementStore(url: paths.body)
            try b.delete(ids: op.bodyIDs); try n.delete(ids: op.nutritionIDs)
        }
        try FileManager.default.removeItem(at: journal)
    }
    func retryRecovery() {
        guard !busy else { return }; closeStores(); start()
    }
    func prepareExport(insurance: Bool = false) async {
        guard !busy, let nutrition else { return }
        busy = true; budget.locked = true; message = nil
        defer { busy = false; budget.locked = self.preview != nil || preparedExport != nil }
        do {
            cleanupExport()
            let url = paths.temporary.appendingPathComponent("Lifestyle-\(UUID().uuidString).lifestylebackup")
            try await AppArchive.export(nutrition: nutrition.store, body: bodyMeasurements.storeForDataManagement(), to: url, budget: budget)
            preparedExport = url
            insuranceFingerprint = insurance ? try AppArchive.fingerprint(url) : nil
        } catch { message = error is NutritionError ? error.localizedDescription : "Не удалось подготовить копию. Данные не изменены." }
    }
    func exported(to destination: URL) throws {
        guard let preparedExport else { throw NutritionError.invalid("Нет подготовленного файла.") }
        let granted = destination.startAccessingSecurityScopedResource(); defer { if granted { destination.stopAccessingSecurityScopedResource() } }
        let expected = try AppArchive.fingerprint(preparedExport)
        guard try AppArchive.fingerprint(destination) == expected else { throw NutritionError.invalid("Не удалось подтвердить запись выбранного файла. Замена данных не разрешена.") }
        if insuranceFingerprint == expected { insuranceVerified = true }
        budget.locked = false
        if let nutrition {
            var prefs = nutrition.preferences; prefs.lastExport = Date(); try nutrition.savePreferences(prefs)
        }
        cleanupExport()
        budget.locked = preview != nil
        message = insuranceVerified ? "Страховочная копия записана и проверена." : "Копия записана. Загрузку на сервер iCloud контролирует приложение «Файлы»."
    }
    func cleanupExport() {
        if let url = preparedExport { try? FileManager.default.removeItem(at: url) }
        preparedExport = nil; insuranceFingerprint = nil
        if !busy { budget.locked = preview != nil }
    }
    func inspect(_ url: URL) async {
        guard !busy else { return }
        cancelPreview(); busy = true; budget.locked = true; message = nil
        defer { busy = false; budget.locked = self.preview != nil || preparedExport != nil }
        let granted = url.startAccessingSecurityScopedResource(); defer { if granted { url.stopAccessingSecurityScopedResource() } }
        let candidate = paths.operations.appendingPathComponent("Candidate-\(UUID().uuidString)")
        do { preview = try await AppArchive.prepare(url, candidate: candidate, budget: budget) }
        catch { message = "Не удалось проверить копию: файл повреждён, не поддерживается или не хватает места. Текущие данные не изменены." }
    }
    func cancelPreview() {
        if let preview { try? FileManager.default.removeItem(at: preview.candidate) }
        preview = nil; insuranceVerified = false
        if !busy { budget.locked = preparedExport != nil }
    }
    func restore() {
        guard !busy, let preview, insuranceVerified else { return }
        busy = true; budget.locked = true
        defer { busy = false; budget.locked = self.preview != nil || preparedExport != nil }
        do {
            try writeJournal(DataOperation(kind: .replace, candidateName: preview.candidate.lastPathComponent))
            closeStores(); try recoverOperation(); try openStores()
            self.preview = nil; insuranceVerified = false; message = "Все данные восстановлены. Страховочная копия остаётся в выбранном месте."
        } catch { maintenanceFailed = true; message = "Не удалось закончить переключение данных. Нажмите «Повторить восстановление»; частичная история не открывается." }
    }
    func deletionPreview(before day: String, body: Bool, entries: Bool) throws -> (Set<UUID>, Set<UUID>) {
        guard NutritionDay.isValid(day), let nutrition else { throw NutritionError.invalid("Проверьте дату.") }
        let bodyIDs = try bodyMeasurements.storeForDataManagement().load().filter {
            String(format: "%04d-%02d-%02d", $0.date.year, $0.date.month, $0.date.day) < day
        }.map(\.id)
        return (body ? Set(bodyIDs) : [], entries ? Set(nutrition.entries.filter { $0.day < day }.map(\.id)) : [])
    }
    func deleteHistory(bodyIDs: Set<UUID>, entryIDs: Set<UUID>) {
        guard !busy, !bodyIDs.isEmpty || !entryIDs.isEmpty else { return }
        busy = true; budget.locked = true
        defer { busy = false; budget.locked = self.preview != nil || preparedExport != nil }
        do {
            // Deletion also writes SQLite pages/WAL. Reserve their peak before committing intent.
            var incoming: Int64 = 0
            try nutrition?.store.enumerate(kind: .entry) { r in
                if entryIDs.contains(r.id) { incoming += Int64(r.payload.count) }
            }
            let body = try bodyMeasurements.storeForDataManagement()
            for m in try body.load() where bodyIDs.contains(m.id) {
                incoming += Int64(try NutritionCodec.encode(m).count)
                incoming += Int64(try body.originalPDF(for: m.id)?.count ?? 0)
            }
            try budget.reserve(incoming * 4 + 1_048_576, allowMaintenance: true)
            try writeJournal(DataOperation(kind: .delete, bodyIDs: bodyIDs, nutritionIDs: entryIDs))
            closeStores(); try recoverOperation(); try openStores()
            message = "Выбранные записи удалены. Размер файлов базы может уменьшиться не сразу."
        } catch {
            maintenanceFailed = FileManager.default.fileExists(atPath: journal.path)
            message = maintenanceFailed ? "Операция удаления не завершена. Повторите завершение; смешанное состояние не открывается." : nutritionMessage(error)
        }
    }
}
