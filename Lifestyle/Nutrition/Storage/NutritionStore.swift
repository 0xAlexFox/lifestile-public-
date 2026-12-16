import Foundation
import SwiftData

enum NutritionSchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }
    static var models: [any PersistentModel.Type] { [Row.self] }
    @Model final class Row {
        @Attribute(.unique) var id: UUID
        var kind: String
        var day: String
        var payload: Data
        init(_ record: NutritionRecordValue) { id = record.id; kind = record.kind.rawValue; day = record.day; payload = record.payload }
    }
}
enum NutritionMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [NutritionSchemaV1.self] }
    static var stages: [MigrationStage] { [] }
}
enum NutritionRecordKind: String, Codable, Sendable {
    case food, entry, goal, preferences, draft, activityPolicy, activityGoal

    var requiresActivityArchive: Bool { self == .activityPolicy || self == .activityGoal }
}
struct NutritionRecordValue: Codable, Equatable, Sendable {
    var id: UUID
    var kind: NutritionRecordKind
    var day: String
    var payload: Data
}

@MainActor
final class NutritionStore {
    static let preferencesID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    let container: ModelContainer
    let activityURL: URL
    private var activityContainer: ModelContainer?
    private let beforeWrite: (Int) throws -> Void
    init(url: URL, beforeWrite: @escaping (Int) throws -> Void = { _ in }) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        try AppStoragePaths.backup(url.deletingLastPathComponent(), included: true)
        activityURL = url.deletingLastPathComponent().appendingPathComponent("Health/activity.store")
        container = try Self.makeContainer(url: url)
        self.beforeWrite = beforeWrite
    }

    private static func makeContainer(url: URL) throws -> ModelContainer {
        let schema = Schema(versionedSchema: NutritionSchemaV1.self)
        return try ModelContainer(for: schema, migrationPlan: NutritionMigrationPlan.self,
            configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)])
    }

    private func localActivityContainer(create: Bool = false) throws -> ModelContainer? {
        if let activityContainer { return activityContainer }
        guard create || FileManager.default.fileExists(atPath: activityURL.path) else { return nil }
        let folder = activityURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        try AppStoragePaths.backup(folder, included: false)
        let opened = try Self.makeContainer(url: activityURL)
        activityContainer = opened
        return opened
    }

    func enumerate(kind: NutritionRecordKind? = nil, _ action: (NutritionRecordValue) throws -> Void) throws {
        if kind?.requiresActivityArchive != true { try enumerate(container, kind: kind, action) }
        if kind == nil || kind?.requiresActivityArchive == true, let local = try localActivityContainer() {
            try enumerate(local, kind: kind, action)
        }
    }

    private func enumerate(_ container: ModelContainer, kind: NutritionRecordKind?, _ action: (NutritionRecordValue) throws -> Void) throws {
        let c = ModelContext(container)
        var descriptor = FetchDescriptor<NutritionSchemaV1.Row>()
        if let kind { let raw = kind.rawValue; descriptor.predicate = #Predicate { $0.kind == raw } }
        try c.enumerate(descriptor, batchSize: 32) { row in
            guard let kind = NutritionRecordKind(rawValue: row.kind) else { throw NutritionError.invalid("Неизвестный тип данных питания.") }
            let record = NutritionRecordValue(id: row.id, kind: kind, day: row.day, payload: row.payload)
            try Self.validate(record); try action(record)
        }
    }
    func records() throws -> [NutritionRecordValue] {
        var values: [NutritionRecordValue] = []; try enumerate { values.append($0) }; return values.sorted { $0.id.uuidString < $1.id.uuidString }
    }
    static func validate(_ r: NutritionRecordValue) throws {
        guard r.payload.count <= 1_048_576 else { throw NutritionError.invalid("Одна запись превышает допустимый размер 1 МБ.") }
        switch r.kind {
        case .food:
            let value = try NutritionCodec.decode(FoodVersion.self, from: r.payload)
            guard value.id == r.id, r.day.isEmpty else { throw NutritionError.invalid("Неверный ID продукта.") }; try value.validate()
        case .entry:
            let value = try NutritionCodec.decode(FoodEntry.self, from: r.payload)
            guard value.id == r.id, r.day == value.day else { throw NutritionError.invalid("Неверный ID записи.") }; try value.validate()
        case .goal:
            let value = try NutritionCodec.decode(GoalVersion.self, from: r.payload)
            guard value.id == r.id, r.day == value.effectiveDay else { throw NutritionError.invalid("Неверный ID цели.") }; try value.validate()
        case .activityPolicy:
            let value = try NutritionCodec.decode(NutritionActivityPolicy.self, from: r.payload)
            guard value.id == r.id, value.effectiveDay == r.day else { throw NutritionError.invalid("Неверный ID настройки активности.") }
            try value.validate()
        case .activityGoal:
            let value = try NutritionCodec.decode(NutritionActivityGoalSnapshot.self, from: r.payload)
            guard value.id == r.id, value.day == r.day else { throw NutritionError.invalid("Неверный ID цели дня.") }
            try value.validate()
        case .preferences:
            guard r.id == preferencesID, r.day.isEmpty else { throw NutritionError.invalid("Неверный ID настроек.") }
            try NutritionCodec.decode(NutritionPreferences.self, from: r.payload).validate()
        case .draft:
            let value = try NutritionCodec.decode(NutritionDraft.self, from: r.payload)
            guard value.id == r.id, r.day.isEmpty, ["entry", "food", "goal"].contains(value.kind), value.payload.count <= 524_288 else {
                throw NutritionError.invalid("Некорректный черновик.")
            }
            switch value.kind {
            case "food":
                let d = try NutritionCodec.decode(FoodEditorDraft.self, from: value.payload)
                guard d.id == r.id else { throw NutritionError.invalid("Неверный ID черновика продукта.") }
            case "entry":
                let d = try NutritionCodec.decode(EntryEditorDraft.self, from: value.payload)
                guard d.id == r.id, NutritionDay.isValid(d.day), TimeZone(identifier: d.timeZoneID) != nil else { throw NutritionError.invalid("Некорректный черновик записи.") }
                try d.food.validate()
            default:
                let d = try NutritionCodec.decode(GoalEditorDraft.self, from: value.payload)
                guard d.id == r.id, NutritionDay.isValid(d.day), TimeZone(identifier: d.zone) != nil else { throw NutritionError.invalid("Некорректный черновик цели.") }
            }
        }
    }
    func put<T: Encodable>(_ value: T, id: UUID, kind: NutritionRecordKind, day: String = "", removingDraft: UUID? = nil) throws {
        try put(NutritionRecordValue(id: id, kind: kind, day: day, payload: NutritionCodec.encode(value)), removingDraft: removingDraft)
    }
    func put(_ r: NutritionRecordValue, importing: Bool = false, removingDraft: UUID? = nil) throws {
        try Self.validate(r)
        let destination: ModelContainer
        if r.kind.requiresActivityArchive {
            guard removingDraft == nil, let local = try localActivityContainer(create: true) else {
                throw NutritionError.invalid("Не удалось открыть хранилище активности.")
            }
            destination = local
        } else {
            destination = container
        }
        let c = ModelContext(destination); c.autosaveEnabled = false
        let key = r.id
        let existing = try c.fetch(FetchDescriptor<NutritionSchemaV1.Row>(predicate: #Predicate { $0.id == key })).first
        if let existing {
            guard !importing, existing.kind == r.kind.rawValue else { throw NutritionError.invalid("Дублирующийся ID в данных.") }
            let immutableChanged: Bool
            switch r.kind {
            case .food: immutableChanged = try NutritionCodec.decode(FoodVersion.self, from: existing.payload) != NutritionCodec.decode(FoodVersion.self, from: r.payload)
            case .goal: immutableChanged = try NutritionCodec.decode(GoalVersion.self, from: existing.payload) != NutritionCodec.decode(GoalVersion.self, from: r.payload)
            case .activityPolicy: immutableChanged = try NutritionCodec.decode(NutritionActivityPolicy.self, from: existing.payload) != NutritionCodec.decode(NutritionActivityPolicy.self, from: r.payload)
            case .activityGoal: immutableChanged = try NutritionCodec.decode(NutritionActivityGoalSnapshot.self, from: existing.payload) != NutritionCodec.decode(NutritionActivityGoalSnapshot.self, from: r.payload)
            default: immutableChanged = false
            }
            if immutableChanged { throw NutritionError.invalid("Создайте новую версию, не меняйте сохранённый снимок.") }
        }
        // Archive relationships are validated once after streaming all records.
        if !importing, existing == nil, r.kind == .food {
            let incoming = try NutritionCodec.decode(FoodVersion.self, from: r.payload)
            try enumerate(kind: .food) { old in
                let food = try NutritionCodec.decode(FoodVersion.self, from: old.payload)
                guard food.familyID != incoming.familyID || food.revision != incoming.revision else { throw NutritionError.invalid("Версия продукта уже существует. Откройте черновик заново.") }
            }
        } else if !importing, existing == nil, r.kind == .goal {
            let incoming = try NutritionCodec.decode(GoalVersion.self, from: r.payload)
            try enumerate(kind: .goal) { old in
                guard try NutritionCodec.decode(GoalVersion.self, from: old.payload).revision != incoming.revision else { throw NutritionError.invalid("Версия цели уже существует. Откройте черновик заново.") }
            }
        }
        try beforeWrite(r.payload.count)
        if let existing { existing.payload = r.payload; existing.day = r.day } else { c.insert(NutritionSchemaV1.Row(r)) }
        if let removingDraft {
            let key = removingDraft
            let drafts = try c.fetch(FetchDescriptor<NutritionSchemaV1.Row>(predicate: #Predicate { $0.id == key }))
            for draft in drafts where draft.kind == NutritionRecordKind.draft.rawValue { c.delete(draft) }
        }
        do { try c.save() } catch { c.rollback(); throw error }
    }
    func delete(ids: Set<UUID>) throws {
        guard !ids.isEmpty else { return }
        try beforeWrite(0)
        let c = ModelContext(container); c.autosaveEnabled = false
        for row in try c.fetch(FetchDescriptor<NutritionSchemaV1.Row>()) where ids.contains(row.id) { c.delete(row) }
        do { try c.save() } catch { c.rollback(); throw error }
    }
    func values<T: Decodable>(_ type: T.Type, kind: NutritionRecordKind) throws -> [T] {
        var values: [T] = []
        try enumerate(kind: kind) { values.append(try NutritionCodec.decode(type, from: $0.payload)) }
        return values
    }
    func validateRelationships() throws {
        var identities = Set<String>(), revisions = Set<Int>()
        try enumerate(kind: .food) { record in
            let food = try NutritionCodec.decode(FoodVersion.self, from: record.payload)
            guard identities.insert("\(food.familyID.uuidString):\(food.revision)").inserted else { throw NutritionError.invalid("В копии конфликтующие версии продуктов.") }
        }
        var goals: [UUID: GoalVersion] = [:]
        try enumerate(kind: .goal) { record in
            let goal = try NutritionCodec.decode(GoalVersion.self, from: record.payload)
            guard revisions.insert(goal.revision).inserted else { throw NutritionError.invalid("В копии конфликтующие версии целей.") }
            goals[goal.id] = goal
        }
        var policies: [UUID: NutritionActivityPolicy] = [:]
        revisions.removeAll()
        try enumerate(kind: .activityPolicy) { record in
            let policy = try NutritionCodec.decode(NutritionActivityPolicy.self, from: record.payload)
            guard revisions.insert(policy.revision).inserted else { throw NutritionError.invalid("В копии конфликтующие версии активности.") }
            policies[policy.id] = policy
        }
        identities.removeAll()
        var days: [String: NutritionActivityGoalSnapshot] = [:]
        try enumerate(kind: .activityGoal) { record in
            let snapshot = try NutritionCodec.decode(NutritionActivityGoalSnapshot.self, from: record.payload)
            guard identities.insert("\(snapshot.day):\(snapshot.revision)").inserted,
                  let goal = goals[snapshot.goalID], let policy = policies[snapshot.policyID] else {
                throw NutritionError.invalid("В копии конфликтующие версии целей дня или отсутствует исходная запись.")
            }
            if let other = days[snapshot.day] {
                guard snapshot.timeZoneID == other.timeZoneID, snapshot.goalID == other.goalID, snapshot.policyID == other.policyID else {
                    throw NutritionError.invalid("Версии цели дня используют разные исходные настройки.")
                }
            } else {
                days[snapshot.day] = snapshot
            }
            _ = try snapshot.result(goal: goal, policy: policy)
        }
    }
}
