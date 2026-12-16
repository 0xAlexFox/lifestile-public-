import Foundation
import CryptoKit

struct AppArchiveHeader: Codable, Equatable, Sendable {
    var app = "com.alex.lifestyle"
    var applicationVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Unknown"
    var version = 2
    var bodySchema = 1
    var nutritionSchema = 2
    var createdAt: Date
    var records: Int
}
private struct ArchiveFrame: Codable {
    var kind: String
    var id: UUID
    var size: Int
    var sha256: String
}
struct ArchivePreview: Identifiable, Sendable {
    var id: UUID
    var header: AppArchiveHeader
    var measurements: Int
    var entries: Int
    var recipes: Int
    var products: Int
    var servings: Int
    var goals: Int
    var drafts: Int
    var firstDay: String?
    var lastDay: String?
    var candidate: URL
}

/// A bounded framed stream. Keys are UUIDs, never paths; no external files can be referenced.
enum AppArchive {
    private static let magic = Data("LIFESTYLE-E1\n".utf8)
    static func fingerprint(_ url: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: url); defer { try? h.close() }
        var hash = SHA256(); var total: Int64 = 0
        while let data = try h.read(upToCount: 65_536), !data.isEmpty {
            total += Int64(data.count); guard total <= AppStorageBudget.limit else { throw NutritionError.invalid("Файл больше 1 ГБ.") }
            hash.update(data: data)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
    private static func digest(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    private static func writeLength(_ n: Int, to h: FileHandle) throws {
        var v = UInt32(n).bigEndian
        try withUnsafeBytes(of: &v) { try h.write(contentsOf: Data($0)) }
    }
    private static func exact(_ n: Int, from h: FileHandle) throws -> Data {
        var data = Data(); data.reserveCapacity(n)
        while data.count < n {
            guard let part = try h.read(upToCount: min(65_536, n - data.count)), !part.isEmpty else { throw NutritionError.invalid("Копия обрывается до конца данных.") }
            data.append(part)
        }
        return data
    }
    private static func readLength(_ h: FileHandle) throws -> Int {
        let data = try exact(4, from: h)
        return data.reduce(0) { ($0 << 8) | Int($1) }
    }
    private static func frame(_ kind: String, _ id: UUID, _ data: Data, to h: FileHandle) throws {
        let metadata = try NutritionCodec.encode(ArchiveFrame(kind: kind, id: id, size: data.count, sha256: digest(data)))
        try writeLength(metadata.count, to: h); try h.write(contentsOf: metadata)
        for start in stride(from: 0, to: data.count, by: 65_536) {
            try h.write(contentsOf: data[start..<min(start + 65_536, data.count)])
        }
    }
    @MainActor
    static func export(nutrition: NutritionStore, body: BodyMeasurementStore, to url: URL, budget: AppStorageBudget) async throws {
        let measurements = try body.load()
        var count = 0, estimate: Int64 = 4096
        var archiveVersion = 2
        try nutrition.enumerate {
            count += 1
            estimate += Int64($0.payload.count * 2 + 4096)
            if $0.kind.requiresActivityArchive { archiveVersion = 5 }
        }
        var pdfSize: Int64 = 0
        for m in measurements { pdfSize += Int64(try body.originalPDF(for: m.id)?.count ?? 0) + 32_768 }
        try budget.reserve(estimate + pdfSize, allowMaintenance: true)
        guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]) else {
            throw NutritionError.invalid("Не удалось подготовить файл копии.")
        }
        let h = try FileHandle(forWritingTo: url)
        do {
            try h.write(contentsOf: magic)
            let header = try NutritionCodec.encode(AppArchiveHeader(version: archiveVersion, nutritionSchema: archiveVersion,
                createdAt: Date(), records: count + measurements.count * 2))
            try writeLength(header.count, to: h); try h.write(contentsOf: header)
            try nutrition.enumerate { r in try frame("nutrition", r.id, NutritionCodec.encode(r), to: h) }
            await Task.yield()
            for m in measurements {
                try frame("measurement", m.id, NutritionCodec.encode(m), to: h)
                guard let pdf = try body.originalPDF(for: m.id) else { throw BodyMeasurementStoreError.invalidPDF }
                try frame("pdf", m.id, pdf, to: h); await Task.yield()
            }
            try h.write(contentsOf: Data("DONE".utf8)); try h.synchronize(); try h.close()
        } catch { try? h.close(); try? FileManager.default.removeItem(at: url); throw error }
    }
    @MainActor
    static func prepare(_ source: URL, candidate: URL, budget: AppStorageBudget) async throws -> ArchivePreview {
        let v = try source.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard v.isRegularFile == true, let size = v.fileSize, size > 0, Int64(size) <= AppStorageBudget.limit else { throw NutritionError.invalid("Выберите файл копии не больше 1 ГБ.") }
        let h = try FileHandle(forReadingFrom: source); defer { try? h.close() }
        guard try exact(magic.count, from: h) == magic else { throw NutritionError.invalid("Этот файл не является общей копией Lifestyle.") }
        let headerSize = try readLength(h)
        guard headerSize > 0, headerSize <= 4096 else { throw NutritionError.invalid("Повреждён заголовок копии.") }
        let header = try NutritionCodec.decode(AppArchiveHeader.self, from: exact(headerSize, from: h))
        guard header.app == "com.alex.lifestyle", header.bodySchema == 1,
              [1, 2, 5].contains(header.version), header.version == header.nutritionSchema,
              header.applicationVersion.count <= 100, header.records >= 0, header.records <= size / 8 else { throw NutritionError.invalid("Версия или состав копии не поддерживается.") }
        try budget.reserve(Int64(size) * 2 + 2_097_152, allowMaintenance: true)
        try FileManager.default.createDirectory(at: candidate, withIntermediateDirectories: false)
        do {
            let n = try NutritionStore(url: candidate.appendingPathComponent("Nutrition/nutrition.store"))
            let bURL = candidate.appendingPathComponent("BodyMeasurements/measurements.store")
            try FileManager.default.createDirectory(at: bURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let b = try BodyMeasurementStore(url: bURL)
            var pending: BodyMeasurement?
            var seen = Set<String>(), measurementIDs = Set<UUID>()
            for _ in 0..<header.records {
                let metadataSize = try readLength(h)
                guard metadataSize > 0, metadataSize <= 4096 else { throw NutritionError.invalid("Повреждена запись копии.") }
                let metadata = try NutritionCodec.decode(ArchiveFrame.self, from: exact(metadataSize, from: h))
                let maximum = metadata.kind == "pdf" ? InBodyPDFSource.maximumBytes : 2_097_152
                guard metadata.size > 0, metadata.size <= maximum, ["nutrition", "measurement", "pdf"].contains(metadata.kind),
                      seen.insert(metadata.kind + metadata.id.uuidString).inserted else { throw NutritionError.invalid("Недопустимый размер, тип или повтор записи.") }
                let payload = try exact(metadata.size, from: h)
                guard digest(payload) == metadata.sha256 else { throw NutritionError.invalid("Контрольная сумма файла не совпала.") }
                try budget.reserve(Int64(payload.count) * 4 + 1_048_576, allowMaintenance: true)
                switch metadata.kind {
                case "nutrition":
                    guard pending == nil else { throw NutritionError.invalid("Нет оригинала отчёта.") }
                    let r = try NutritionCodec.decode(NutritionRecordValue.self, from: payload)
                    guard r.id == metadata.id else { throw NutritionError.invalid("Не совпадает ID записи.") }
                    guard !r.kind.requiresActivityArchive || header.nutritionSchema == 5 else {
                        throw NutritionError.invalid("Версия активности не соответствует версии копии.")
                    }
                    if header.nutritionSchema == 1 {
                        if r.kind == .goal, try NutritionCodec.payloadVersion(r.payload) != 1 { throw NutritionError.invalid("Версия цели не соответствует версии копии.") }
                        if r.kind == .draft {
                            let draft = try NutritionCodec.decode(NutritionDraft.self, from: r.payload)
                            if draft.kind == "goal", try NutritionCodec.payloadVersion(draft.payload) != 1 { throw NutritionError.invalid("Версия черновика не соответствует версии копии.") }
                        }
                    }
                    try n.put(r, importing: true)
                case "measurement":
                    guard pending == nil else { throw NutritionError.invalid("Нет оригинала отчёта.") }
                    let m = try NutritionCodec.decode(BodyMeasurement.self, from: payload); try m.validate()
                    guard m.id == metadata.id else { throw NutritionError.invalid("Не совпадает ID замера.") }; pending = m
                default:
                    guard let m = pending, m.id == metadata.id else { throw NutritionError.invalid("Нет замера для оригинала.") }
                    guard case .saved = try b.save(m, originalPDF: payload, allowSameDay: true) else { throw NutritionError.invalid("Повторяющийся отчёт в копии.") }
                    measurementIDs.insert(m.id); pending = nil
                }
                await Task.yield()
            }
            guard pending == nil, try exact(4, from: h) == Data("DONE".utf8), (try h.read(upToCount: 1))?.isEmpty != false else {
                throw NutritionError.invalid("В копии отсутствует окончание или есть лишние данные.")
            }
            let bodyValues = try b.load()
            guard bodyValues.count == measurementIDs.count else { throw NutritionError.invalid("Неполный раздел замеров.") }
            try n.validateRelationships()
            var entryCount = 0, recipes = 0, products = 0, servings = 0, goals = 0, drafts = 0
            let bodyDays = bodyValues.map { String(format: "%04d-%02d-%02d", $0.date.year, $0.date.month, $0.date.day) }
            var first = bodyDays.min(), last = bodyDays.max()
            try n.enumerate(kind: .entry) { r in
                entryCount += 1; first = min(first ?? r.day, r.day); last = max(last ?? r.day, r.day)
            }
            try n.enumerate(kind: .food) { r in
                switch try NutritionCodec.decode(FoodVersion.self, from: r.payload).snapshot.kind {
                case .product: products += 1
                case .recipe: recipes += 1
                case .portion, .package: servings += 1
                }
            }
            try n.enumerate(kind: .goal) { _ in goals += 1 }
            try n.enumerate(kind: .draft) { _ in drafts += 1 }
            return ArchivePreview(id: UUID(), header: header, measurements: measurementIDs.count, entries: entryCount,
                recipes: recipes, products: products, servings: servings, goals: goals, drafts: drafts, firstDay: first, lastDay: last, candidate: candidate)
        } catch { try? FileManager.default.removeItem(at: candidate); throw error }
    }
}
