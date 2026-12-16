import Foundation
import PDFKit
import CryptoKit

enum InBodyPDFError: Error, Equatable {
    case fileTooLarge, invalidPDF, passwordProtected, unsupportedPageCount
    case missingText, unsupportedLayout, noMeasurementValues
}

enum InBodyPDFSource {
    static let maximumBytes = 8 * 1024 * 1024

    static func fingerprint(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func open(_ data: Data) throws -> PDFDocument {
        guard data.count <= maximumBytes else { throw InBodyPDFError.fileTooLarge }
        guard data.prefix(1024).range(of: Data("%PDF-".utf8)) != nil,
              let document = PDFDocument(data: data), document.pageCount > 0 || document.isLocked else {
            throw InBodyPDFError.invalidPDF
        }
        guard !document.isLocked else { throw InBodyPDFError.passwordProtected }
        return document
    }
}

enum InBodyPDFParser {
    static let maximumBytes = InBodyPDFSource.maximumBytes
    static let version = 2

    // PDFKit can insert spaces next to a decimal separator when a value spans separate glyph runs.
    private static let number = #"[+−–-]?(?:[0-9]{1,3}(?: [0-9]{3})+|[0-9]{1,7})(?: ?[.,] ?[0-9]{1,6})?"#
    private static let kilograms = ["кг": BodyMeasurementUnit.kilograms]
    private static let percent = ["%": BodyMeasurementUnit.percent]

    private struct Rule {
        let metric: BodyMeasurementMetric
        let labels: [String]
        let units: [String: BodyMeasurementUnit]
        let missingUnit: BodyMeasurementUnit?

        init(_ metric: BodyMeasurementMetric, _ labels: [String], _ units: [String: BodyMeasurementUnit],
             missingUnit: BodyMeasurementUnit? = nil) {
            self.metric = metric
            self.labels = labels
            self.units = units
            self.missingUnit = missingUnit
        }

        func match(_ text: String) -> (label: String, remainder: String)? {
            guard let label = labels.first(where: { text.lowercased().hasPrefix($0.lowercased()) }) else { return nil }
            return (String(text.prefix(label.count)), String(text.dropFirst(label.count)).trimmingCharacters(in: .whitespaces))
        }
    }

    private static let leftRules = [
        Rule(.weight, ["Вес"], kilograms),
        Rule(.muscles, ["Мышцы"], kilograms),
        Rule(.bodyFatPercentage, ["Жир"], percent),
        Rule(.water, ["Вода"], ["л": .liters]),
        Rule(.protein, ["Белок"], kilograms),
        Rule(.bones, ["Кости"], kilograms),
        Rule(.minerals, ["Минералы"], kilograms),
    ]
    private static let rightRules = [
        Rule(.visceralFat, ["Висцеральный жир"], [:], missingUnit: .index),
        Rule(.bodyMassIndex, ["Индекс массы тела", "ИМТ"], ["кг/м²": .kilogramsPerSquareMeter], missingUnit: .index),
        Rule(.fatFreeMass, ["Безжировая масса"], kilograms),
        Rule(.metabolism, ["Обмен веществ"], ["ккал": .kilocalories, "ккал/сутки": .kilocaloriesPerDay,
                                             "ккал/день": .kilocaloriesPerDay], missingUnit: .unspecified),
        Rule(.dailyCalories, ["Суточная норма калорий"], ["ккал": .kilocaloriesPerDay, "ккал/сутки": .kilocaloriesPerDay,
                                                       "ккал/день": .kilocaloriesPerDay]),
        Rule(.targetWeight, ["Оптимальный вес", "Идеальный вес"], kilograms),
    ]
    private static let profileRules = [
        Rule(.height, ["Рост"], ["см": .centimeters]),
        Rule(.age, ["Возраст"], ["лет": .years, "года": .years, "год": .years], missingUnit: .years),
    ]
    private static let statuses: [(String, BodyReferenceStatus)] = [
        ("выше нормы", .above), ("ниже нормы", .below), ("норма", .within),
    ]

    static func parse(_ data: Data) throws -> BodyMeasurementDraft {
        let document = try InBodyPDFSource.open(data)
        guard document.pageCount == 1, let page = document.page(at: 0) else { throw InBodyPDFError.unsupportedPageCount }
        let bounds = page.bounds(for: .cropBox)
        guard page.rotation == 0, bounds.minX.isFinite, bounds.minY.isFinite, bounds.maxX.isFinite, bounds.maxY.isFinite,
              bounds.width > 0, bounds.height > 0 else {
            throw InBodyPDFError.unsupportedLayout
        }
        let characterCount = page.numberOfCharacters
        guard characterCount <= 20_000 else { throw InBodyPDFError.unsupportedLayout }
        guard characterCount > 0, let text = page.string,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw InBodyPDFError.missingText }
        return try parse(InBodyPageLayout(page: page, bounds: bounds), pdfSHA256: InBodyPDFSource.fingerprint(data))
    }

    private typealias Row = InBodyPageLayout.Row

    private static func parse(_ layout: InBodyPageLayout, pdfSHA256: String) throws -> BodyMeasurementDraft {
        let left = layout.rows(x: 0...0.496, y: 0.2...0.65)
        let right = layout.rows(x: 0.503...1, y: 0.2...0.65)
        guard let leftDetails = details(in: left), let rightDetails = details(in: right) else {
            throw InBodyPDFError.unsupportedLayout
        }

        var readings: [BodyMeasurementMetric: [BodyMeasurementReading]] = [:]
        func add(_ metric: BodyMeasurementMetric, _ value: BodyMeasurementReading?) {
            if let value { readings[metric, default: []].append(value) }
        }
        for (block, rules) in [(leftDetails, leftRules), (rightDetails, rightRules)] {
            for (index, row) in block.enumerated() {
                let following = block.dropFirst(index + 1).first
                let referenceRange = following.flatMap { range(from: $0.text) }
                for rule in rules {
                    guard let match = rule.match(row.text) else { continue }
                    add(rule.metric, reading(match.remainder, label: match.label, rule: rule, range: referenceRange))
                }
            }
        }

        let header = layout.rows(y: 0.928...1)
        for row in header {
            for rule in profileRules {
                guard let label = rule.labels.first else { continue }
                let pattern = #"\b("# + label + #")\s*:?\s*("# + number + #"\s*(?:см|лет|года|год)?)"#
                for match in matches(pattern, in: row.text) {
                    guard let label = match[0], let value = match[1] else { continue }
                    add(rule.metric, reading(value, label: label, rule: rule))
                }
            }
        }

        // The older layout lays out the three summary cards horizontally. The newer one stacks them.
        for x in [0.0...0.335, 0.335...0.65, 0.65...1.0] {
            let overview = layout.rows(x: x, y: 0.65...0.938)
            for (index, row) in overview.enumerated() {
                guard let following = overview.dropFirst(index + 1).first, row.y - following.y < 0.07 else { continue }
                for rule in leftRules.prefix(3) {
                    guard let match = rule.match(row.text) else { continue }
                    let (status, tail) = withoutStatus(match.remainder)
                    guard tail.isEmpty else { continue }
                    add(rule.metric, reading(following.text, label: match.label, rule: rule, referenceStatus: status))
                }
                guard row.text.lowercased() == "оценка inbody",
                      let match = matches(#"^([0-9]{1,4})\s*/\s*([0-9]{1,4})$"#, in: following.text).first,
                      let score = match[0], let maximum = match[1].flatMap({ decimal($0) }), maximum > 0 else { continue }
                add(.inBodyScore, reading(score, label: row.text,
                                          rule: Rule(.inBodyScore, [], [:], missingUnit: .points), maximum: maximum))
            }
        }

        if let index = rightDetails.firstIndex(where: { ["до оптимального веса", "до идеального веса"].contains($0.text.lowercased()) }),
           let row = rightDetails.dropFirst(index + 1).first {
            let goals: [(String, BodyMeasurementMetric)] = [("Вес", .weightChange), ("Жир", .fatChange), ("Мышцы", .muscleChange)]
            for (label, metric) in goals {
                let pattern = #"(?<![А-Яа-яЁё])("# + label + #")\s*("# + number + #"\s*кг)(?=\s|$)"#
                for match in matches(pattern, in: row.text) {
                    guard let label = match[0], let value = match[1] else { continue }
                    add(metric, reading(value, label: rightDetails[index].text + " · " + label,
                                        rule: Rule(metric, [], kilograms), signed: true))
                }
            }
        }

        var segments: [BodyTissue: [BodySegment: BodySegmentReading]] = [:]
        let titles: [(BodyTissue, String, BodyMeasurementMetric, [Row])] = [
            (.muscle, "Содержание мышц", .segmentMuscleTotal, left),
            (.fat, "Содержание жира", .bodyFatMass, right),
        ]
        for (tissue, title, metric, column) in titles {
            let rule = Rule(metric, [title], kilograms)
            guard let heading = column.first(where: { rule.match($0.text) != nil }),
                  let match = rule.match(heading.text) else { continue }
            add(metric, reading(match.remainder, label: match.label, rule: rule))
            let parsed = segmentReadings(layout: layout, tissue: tissue, below: heading.y, sourceLabel: match.label)
            if !parsed.isEmpty { segments[tissue] = parsed }
        }
        let contextual: Set<BodyMeasurementMetric> = [.height, .age, .targetWeight, .dailyCalories, .weightChange, .fatChange, .muscleChange]
        guard readings.keys.contains(where: { !contextual.contains($0) }) || !segments.isEmpty else {
            throw InBodyPDFError.noMeasurementValues
        }
        return BodyMeasurementDraft(date: date(in: header), metrics: readings.mapValues { BodyMeasurementField(candidates: $0) },
                                    segments: segments, parserVersion: version, pdfSHA256: pdfSHA256)
    }

    private static func details(in rows: [Row]) -> [Row]? {
        guard let index = rows.firstIndex(where: { $0.text.lowercased() == "ниже нормы норма выше нормы" }) else { return nil }
        return Array(rows.dropFirst(index + 1).prefix { !$0.text.lowercased().hasPrefix("содержание ") })
    }

    private static func segmentReadings(layout: InBodyPageLayout, tissue: BodyTissue, below heading: Double,
                                        sourceLabel: String) -> [BodySegment: BodySegmentReading] {
        // The two verified InBody templates place the person's left and right labels in the artwork.
        // Text-only PDF selections omit those labels. Use their verified visual orientation, not text order.
        let sides = tissue == .muscle ? [0.0...0.213, 0.213...0.365, 0.365...0.497]
                                     : [0.503...0.63, 0.63...0.783, 0.783...1.0]
        let divider = heading * 0.49
        let top = heading - 0.01
        let cells: [(BodySegment, Int, ClosedRange<Double>)] = [
            (.leftArm, 0, divider...top), (.rightArm, 2, divider...top), (.trunk, 1, 0...top),
            (.leftLeg, 0, 0...divider), (.rightLeg, 2, 0...divider),
        ]
        var result: [BodySegment: BodySegmentReading] = [:]
        for (segment, index, y) in cells {
            let rows = layout.rows(x: sides[index], y: y)
            let status = rows.lazy.compactMap { row in
                let text = row.text.lowercased().replacingOccurrences(of: #"^(торс|туловище)\s*"#,
                                                                          with: "", options: .regularExpression)
                return statuses.first(where: { $0.0 == text })?.1
            }.first
            let massRule = Rule(.segmentMuscleTotal, [], kilograms)
            let ratioRule = Rule(.segmentMuscleTotal, [], percent)
            let mass = rows.compactMap { reading($0.text, label: sourceLabel, rule: massRule, referenceStatus: status) }
            let ratio = rows.compactMap { reading($0.text, label: sourceLabel, rule: ratioRule, referenceStatus: status) }
            guard !mass.isEmpty || !ratio.isEmpty else { continue }
            result[segment] = BodySegmentReading(mass: mass.isEmpty ? nil : BodyMeasurementField(candidates: mass),
                                                 referencePercentage: ratio.isEmpty ? nil : BodyMeasurementField(candidates: ratio))
        }
        return result
    }

    private static func reading(_ text: String, label: String, rule: Rule, referenceStatus: BodyReferenceStatus? = nil,
                                range: BodyReferenceRange? = nil, maximum: Decimal? = nil,
                                signed: Bool = false) -> BodyMeasurementReading? {
        let (printedStatus, tail) = withoutStatus(text)
        guard let match = matches("^(" + number + #")\s*(.*?)$"#, in: tail).first,
              let raw = match[0], let value = decimal(raw), signed || value >= 0,
              rule.metric != .bodyFatPercentage || value <= 100 else { return nil }
        let printedUnit = match[1].flatMap { $0.isEmpty ? nil : $0 }
        let unit = printedUnit == nil ? rule.missingUnit : printedUnit.flatMap { rule.units[$0.lowercased()] }
        guard let unit else { return nil }
        let fraction = raw.replacingOccurrences(of: " ", with: "")
            .split(whereSeparator: { $0 == "." || $0 == "," }).dropFirst().first?.count ?? 0
        return BodyMeasurementReading(value: value, unit: unit, sourceLabel: label, sourceUnit: printedUnit,
                                      fractionDigits: fraction, referenceStatus: printedStatus ?? referenceStatus,
                                      referenceRange: range, scaleMaximum: maximum)
    }

    private static func range(from text: String) -> BodyReferenceRange? {
        let pattern = #"^<\s*"# + number + #"\s+("# + number + #")\s*[-–−]\s*("# + number + #")\s*>\s*"# + number + "$"
        guard let match = matches(pattern, in: text).first,
              let lower = match[0].flatMap({ decimal($0) }), let upper = match[1].flatMap({ decimal($0) }),
              lower <= upper else { return nil }
        return BodyReferenceRange(lower: lower, upper: upper)
    }

    private static func withoutStatus(_ text: String) -> (BodyReferenceStatus?, String) {
        guard let (prefix, status) = statuses.first(where: { text.lowercased().hasPrefix($0.0) }) else { return (nil, text) }
        return (status, String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces))
    }

    private static func date(in header: [Row]) -> BodyMeasurementDate? {
        let pattern = #"\bДата(?:\s+(?:замера|измерения))?\s*:?\s*([0-9]{1,2})[./]([0-9]{1,2})[./]([0-9]{4}|[0-9]{2})(?![0-9])(?:\s+(?:в\s+)?([0-9]{1,2}):([0-9]{2})(?::([0-9]{2}))?)?"#
        let dates = header.flatMap { matches(pattern, in: $0.text) }.compactMap { match -> BodyMeasurementDate? in
            guard let day = match[0].flatMap(Int.init), let month = match[1].flatMap(Int.init),
                  let yearText = match[2], let year = Int(yearText) else { return nil }
            let time: BodyMeasurementDate.Time?
            if let hour = match[3].flatMap(Int.init), let minute = match[4].flatMap(Int.init) {
                time = BodyMeasurementDate.Time(hour: hour, minute: minute, second: match[5].flatMap(Int.init))
            } else {
                time = nil
            }
            return BodyMeasurementDate(year: yearText.count == 2 ? 2000 + year : year, month: month, day: day, time: time)
        }
        guard let first = dates.first, dates.allSatisfy({ $0 == first }) else { return nil }
        return first
    }

    private static func decimal(_ text: String) -> Decimal? {
        let normalized = text.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: ",", with: ".")
            .replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: "–", with: "-")
        return Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX"))
    }

    private static func matches(_ pattern: String, in text: String) -> [[String?]] {
        guard let expression = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
        return expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { match in
            (1..<match.numberOfRanges).map { index in Range(match.range(at: index), in: text).map { String(text[$0]) } }
        }
    }
}
