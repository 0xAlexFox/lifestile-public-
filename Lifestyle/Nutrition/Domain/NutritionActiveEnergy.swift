import Foundation
import HealthKit
import CryptoKit

struct NutritionActiveEnergyWindow {
    let calendar: Calendar
    let day: DateInterval
    private(set) var start: Date
    let end: Date

    init?(day key: String, zone: String, now: Date) {
        guard NutritionDay.isValid(key), let timeZone = TimeZone(identifier: zone) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let date = NutritionDay.date(key, zone: zone)
        guard NutritionDay.key(date, zone: zone) == key,
              let day = calendar.dateInterval(of: .day, for: date),
              day.start < now else { return nil }
        self.calendar = calendar
        self.day = day
        start = day.start
        end = min(day.end, now)
    }

    var isPartial: Bool { end < day.end }
    var hasLimitedHistory: Bool { start > day.start }
    var isReadable: Bool { start < end }

    mutating func limitHistory(from earliest: Date) {
        start = max(start, earliest)
    }

    static func kilocalories(_ value: Double?) -> Decimal? {
        guard let value, value.isFinite, value >= 0 else { return nil }
        return Decimal(string: String(value), locale: Locale(identifier: "en_US_POSIX"))
    }
}

struct NutritionActiveEnergySource: Identifiable {
    let id: String
    let name: String

    var fingerprint: String { Self.fingerprint(for: id) }

    static func fingerprint(for id: String) -> String {
        SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

enum NutritionActiveEnergySelection: Equatable {
    case bundleIdentifier(String)
    case fingerprint(String)
    case singleAvailable

    init(preferredSourceID: String) {
        self = preferredSourceID.isEmpty ? .singleAvailable : .bundleIdentifier(preferredSourceID)
    }

    func matches(_ bundleIdentifier: String) -> Bool {
        switch self {
        case .bundleIdentifier(let value): bundleIdentifier == value
        case .fingerprint(let value): NutritionActiveEnergySource.fingerprint(for: bundleIdentifier) == value
        case .singleAvailable: false
        }
    }

    func resolve(in identifiers: [String]) -> String? {
        if self == .singleAvailable { return identifiers.count == 1 ? identifiers.first : nil }
        return identifiers.first(where: matches)
    }
}
struct NutritionActiveEnergyReading {
    let window: NutritionActiveEnergyWindow
    let sources: [NutritionActiveEnergySource]
    let kilocalories: Decimal?
    let updatedAt: Date
}

@MainActor
final class NutritionActiveEnergyReader {
    private lazy var store = HKHealthStore()
    private let type = HKQuantityType(.activeEnergyBurned)

    static var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    func requestReadAccess() async throws {
        try await store.requestAuthorization(toShare: [], read: [type])
    }

    func read(window: NutritionActiveEnergyWindow, source selection: NutritionActiveEnergySelection) async throws -> NutritionActiveEnergyReading {
        var window = window
        if #available(iOS 27, *),
           let earliest = try await store.earliestAuthorizedSampleDate(for: [type])[type] {
            window.limitHistory(from: earliest)
        }
        try Task.checkCancellation()
        guard window.isReadable else {
            return NutritionActiveEnergyReading(window: window, sources: [], kilocalories: nil, updatedAt: Date())
        }
        var options: HKQueryOptions = []
        if window.isPartial { options.insert(.strictEndDate) }
        if window.hasLimitedHistory { options.insert(.strictStartDate) }
        let dates = HKQuery.predicateForSamples(withStart: window.start, end: window.end, options: options)
        let discovery = HKSourceQueryDescriptor(predicate: samplePredicate(dates))
        let sources: [HKSource]
        do {
            sources = try await discovery.result(for: store)
        } catch HKError.errorNoData {
            sources = []
        }
        try Task.checkCancellation()
        var kilocalories: Decimal?
        if let chosen = selection.resolve(in: sources.map(\.bundleIdentifier)),
           let source = sources.first(where: { $0.bundleIdentifier == chosen }) {
            let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
                dates, HKQuery.predicateForObjects(from: source)
            ])
            let query = HKStatisticsCollectionQueryDescriptor(
                predicate: samplePredicate(predicate), options: .cumulativeSum,
                anchorDate: window.day.start,
                intervalComponents: DateComponents(calendar: window.calendar, timeZone: window.calendar.timeZone, day: 1)
            )
            do {
                let collection = try await query.result(for: store)
                let quantity = collection.statistics(for: window.day.start)?.sumQuantity()
                kilocalories = NutritionActiveEnergyWindow.kilocalories(quantity?.doubleValue(for: .kilocalorie()))
            } catch HKError.errorNoData {
                kilocalories = nil
            }
        }
        let choices = sources.map { NutritionActiveEnergySource(id: $0.bundleIdentifier, name: $0.name) }
            .sorted { ($0.name, $0.id) < ($1.name, $1.id) }
        return NutritionActiveEnergyReading(window: window, sources: choices, kilocalories: kilocalories, updatedAt: Date())
    }

    private func samplePredicate(_ predicate: NSPredicate) -> HKSamplePredicate<HKQuantitySample> {
        .quantitySample(type: type, predicate: predicate)
    }
}
