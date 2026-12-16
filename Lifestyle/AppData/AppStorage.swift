import Foundation

struct AppStoragePaths: Sendable {
    let support: URL
    var data: URL { support.appendingPathComponent("Lifestyle", isDirectory: true) }
    var operations: URL { support.appendingPathComponent("LifestyleOperations", isDirectory: true) }
    var temporary: URL { operations.appendingPathComponent("Temporary", isDirectory: true) }
    var body: URL { data.appendingPathComponent("BodyMeasurements/measurements.store") }
    var nutrition: URL { data.appendingPathComponent("Nutrition/nutrition.store") }
    static func current() throws -> Self {
        var support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        #if DEBUG
        if let value = ProcessInfo.processInfo.environment["LIFESTYLE_UI_STORAGE_ID"], let id = UUID(uuidString: value) {
            support.appendPathComponent("UITests-\(id.uuidString)", isDirectory: true)
        }
        #endif
        return Self(support: support)
    }
    func prepare(createData: Bool = true) throws {
        for url in (createData ? [data, operations, temporary] : [operations, temporary]) {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        }
        if FileManager.default.fileExists(atPath: data.path) { try Self.backup(data, included: true) }
        try Self.backup(operations, included: true)
        try Self.backup(temporary, included: false)
    }
    static func backup(_ url: URL, included: Bool) throws {
        var url = url; var values = URLResourceValues(); values.isExcludedFromBackup = !included
        try url.setResourceValues(values)
    }
}

@MainActor
final class AppStorageBudget {
    nonisolated static let limit: Int64 = 1_000_000_000
    let paths: AppStoragePaths
    var locked = false
    init(paths: AppStoragePaths) { self.paths = paths }
    static func bytes(at url: URL) throws -> Int64 {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return 0 }
        guard let e = fm.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileAllocatedSizeKey], options: []) else {
            throw NutritionError.invalid("Не удалось подсчитать занятое место.")
        }
        var total: Int64 = 0
        for case let file as URL in e {
            let v = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileAllocatedSizeKey])
            guard v.isSymbolicLink != true else { throw NutritionError.invalid("Недопустимая ссылка в каталоге данных.") }
            if v.isRegularFile == true {
                guard let size = v.fileAllocatedSize else { throw NutritionError.invalid("Размер файла пока недоступен.") }
                total += Int64(size)
            }
        }
        return total
    }
    func used() throws -> Int64 { try Self.bytes(at: paths.data) + Self.bytes(at: paths.operations) }
    func reserve(_ bytes: Int64, allowMaintenance: Bool = false) throws {
        guard !locked || allowMaintenance else { throw NutritionError.invalid("Дождитесь завершения операции с данными.") }
        let used = try used()
        guard bytes >= 0, bytes <= Self.limit, used <= Self.limit - bytes else {
            throw NutritionError.invalid("Не хватает места в пределах 1 ГБ для результата и временных файлов. Откройте «Данные приложения».")
        }
        let available = try paths.support.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity ?? 0
        guard Int64(available) >= bytes + 1_048_576 else { throw NutritionError.invalid("На iPhone недостаточно свободного места. Данные не изменены.") }
    }
    /// Conservative allowance for SQLite pages/journal, not just the incoming payload.
    func reserveWrite(_ bytes: Int) throws { try reserve(Int64(bytes) * 4 + 1_048_576) }
}

private struct NutritionPayloadHeader: Decodable { var nutritionPayloadVersion: Int? }
private struct NutritionPayload<Value> { var nutritionPayloadVersion = 2; var value: Value }
extension NutritionPayload: Encodable where Value: Encodable {}
extension NutritionPayload: Decodable where Value: Decodable {}

enum NutritionCodec {
    static func payloadVersion(_ data: Data) throws -> Int {
        try JSONDecoder().decode(NutritionPayloadHeader.self, from: data).nutritionPayloadVersion ?? 1
    }
    static func encode<T: Encodable>(_ value: T) throws -> Data {
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.sortedKeys]
        // A required envelope makes E1 fail closed instead of ignoring a new method field.
        if value is GoalEditorDraft || (value as? GoalVersion).map({ $0.calculation != nil || $0.inputs.method != nil }) == true {
            return try e.encode(NutritionPayload(value: value))
        }
        return try e.encode(value)
    }
    static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        if type == GoalVersion.self || type == GoalEditorDraft.self {
            let version = try payloadVersion(data)
            guard (1...2).contains(version) else { throw NutritionError.invalid("Версия данных цели не поддерживается.") }
            if version == 2 {
                let value = try d.decode(NutritionPayload<T>.self, from: data).value
                if let goal = value as? GoalVersion, goal.calculation == nil { throw NutritionError.invalid("Отсутствует снимок новой цели.") }
                return value
            }
            let value = try d.decode(type, from: data)
            if let goal = value as? GoalVersion, goal.calculation != nil || goal.inputs.method != nil || goal.inputs.leanBodyMass != nil {
                throw NutritionError.invalid("Новые поля цели требуют версии данных 2.")
            }
            if let draft = value as? GoalEditorDraft, draft.method != nil || draft.lbm != nil || draft.lbmSource != nil || draft.lbmConfirmedAt != nil || draft.importedValues != nil || draft.importedAgeConfirmed != nil {
                throw NutritionError.invalid("Новые поля черновика требуют версии данных 2.")
            }
            return value
        }
        return try d.decode(type, from: data)
    }
}
