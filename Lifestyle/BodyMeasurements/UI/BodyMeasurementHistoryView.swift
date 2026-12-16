import SwiftUI
import UIKit

struct BodyMeasurementHistory {
    struct Series: Hashable {
        let field: BodyMeasurementFieldKey
        let unit: BodyMeasurementUnit
        let scaleMaximum: Decimal?
    }

    struct Sample {
        let reading: BodyMeasurementReading
        let position: Double
    }

    struct Row: Identifiable {
        let id: Series
        let samples: [Sample?]

        var label: String {
            if let maximum = id.scaleMaximum { return "Баллы из \(maximum)" }
            return switch id.unit {
            case .index: "Индекс"
            case .unspecified: "Единица не указана"
            default: id.unit.abbreviation
            }
        }

        var caption: String {
            switch id.field {
            case .segment(_, _, .percentage) where id.unit == .percent: id.field.title
            case .segment(_, let segment, .mass): "\(segment.title) · \(label.lowercased())"
            default: "\(id.field.title) · \(label.lowercased())"
            }
        }

        func joins(previousTo index: Int) -> Bool {
            index > 0 && id.unit != .unspecified && samples[index - 1] != nil && samples[index] != nil
        }
    }

    struct Section: Identifiable {
        let kind: BodyMeasurementGroup.Kind
        let rows: [Row]
        var title: String { kind.rawValue }
        var id: BodyMeasurementGroup.Kind { kind }
    }

    let measurements: [BodyMeasurement]
    let sections: [Section]

    init(newestFirst: [BodyMeasurement]) {
        let chronological = Array(newestFirst.reversed())
        measurements = chronological
        sections = BodyMeasurementGroup.all.compactMap { group in
            let rows = group.fields.flatMap { field in
                let readings = chronological.map { $0.reading(for: field) }
                var seen = Set<Series>()
                let series = readings.compactMap { reading -> Series? in
                    guard let reading else { return nil }
                    let key = Series(field: field, unit: reading.unit, scaleMaximum: reading.scaleMaximum)
                    return seen.insert(key).inserted ? key : nil
                }
                return series.map { key in
                    let matches = readings.map { reading in
                        reading.flatMap { $0.unit == key.unit && $0.scaleMaximum == key.scaleMaximum ? $0 : nil }
                    }
                    let values = matches.compactMap { $0?.value }
                    let lower = values.min() ?? 0
                    let upper = values.max() ?? lower
                    let span = upper - lower
                    return Row(id: key, samples: matches.map { reading in
                        reading.map {
                            let position = span == 0 ? 0.5 : NSDecimalNumber(decimal: ($0.value - lower) / span).doubleValue
                            return Sample(reading: $0, position: position.isFinite ? min(max(position, 0), 1) : 0.5)
                        }
                    })
                }
            }
            return rows.isEmpty ? nil : Section(kind: group.kind, rows: rows)
        }
    }
}

struct BodyMeasurementHistoryView: View {
    private enum Category: String, CaseIterable {
        case metrics = "Показатели", segments = "Сегменты", goals = "Цели"
    }

    private struct RecordAnchor: Hashable {
        let id: UUID
    }

    private typealias Row = BodyMeasurementHistory.Row
    private let history: BodyMeasurementHistory
    private let readOriginal: (BodyMeasurement) throws -> Data
    private let days: [Int: [BodyMeasurement]]
    private let years: [(year: Int, entries: [BodyMeasurement])]
    private let weightDeltas: [UUID: Decimal]

    @AppStorage("body.history.metricsOrder", store: BodyHistoryOrder.defaults) private var metricsOrder = ""
    @AppStorage("body.history.goalsOrder", store: BodyHistoryOrder.defaults) private var goalsOrder = ""
    @AppStorage("body.history.segmentsOrder", store: BodyHistoryOrder.defaults) private var segmentsOrder = ""
    @State private var didSelectInitial = false
    @State private var dragging: String?
    @State private var dragPoint: CGPoint?
    @State private var dragOriginX: CGFloat?
    @State private var chipFrames: [String: CGRect] = [:]
    @State private var railWidth: CGFloat = 0
    @State private var edgeDirection = 0
    @State private var suppressSelection = false
    @State private var selectedID: UUID
    @State private var category = Category.metrics
    @State private var metric = BodyMeasurementFieldKey.metric(.weight)
    @State private var goal = BodyMeasurementFieldKey.metric(.dailyCalories)
    @State private var tissue = BodyTissue.muscle
    @State private var segment: BodySegment? = .leftArm
    @State private var scale = BodyMeasurementFieldKey.SegmentValue.mass
    @State private var series: BodyMeasurementHistory.Series?
    @State private var showsCalendar = false
    @State private var calendarTarget: UUID?
    @State private var pendingDate: UUID?

    init(measurements: [BodyMeasurement], selectedID: UUID, readOriginal: @escaping (BodyMeasurement) throws -> Data) {
        history = BodyMeasurementHistory(newestFirst: measurements)
        self.readOriginal = readOriginal
        _selectedID = State(initialValue: selectedID)
        days = Dictionary(grouping: measurements, by: \.date.dayKey)
        years = Dictionary(grouping: measurements, by: \.date.year)
            .sorted { $0.key > $1.key }.map { ($0.key, $0.value) }
        var previous: Decimal?
        var deltas: [UUID: Decimal] = [:]
        for measurement in measurements.reversed() {
            if let weight = measurement.metrics[.weight], weight.unit == .kilograms {
                if let previous { deltas[measurement.id] = weight.value - previous }
                previous = weight.value
            }
        }
        weightDeltas = deltas
    }

    var body: some View {
        let options = rowsForSelection
        let row = options.first { $0.id == series } ?? options.first
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    Text("\(history.measurements.count) \(countWord)")
                        .font(.subheadline)
                        .foregroundStyle(BodyMeasurementStyle.muted)
                        .padding(.horizontal, 20)
                    segmented(Array(Category.allCases), selection: $category, title: \.rawValue)
                    controls
                    if options.count > 1 {
                        rail(options.map(\.id), selected: row?.id, title: { id in
                            options.first { $0.id == id }?.label ?? ""
                        }) { series = $0 }
                    }
                    BodyHistoryChart(measurements: history.measurements, days: days, row: row,
                                     title: chartTitle(row), selectedID: $selectedID)
                        .padding(.horizontal, 20)
                    ForEach(years, id: \.year) { group in
                        Text("\(group.year, format: .number.grouping(.never))")
                            .font(.headline)
                            .foregroundStyle(BodyMeasurementStyle.muted)
                            .accessibilityAddTraits(.isHeader)
                            .padding(.top, 8)
                            .padding(.horizontal, 20)
                        ForEach(group.entries) { measurement in
                            NavigationLink {
                                BodyMeasurementDetail(measurement: measurement, measurements: Array(history.measurements.reversed()),
                                                      readOriginal: readOriginal)
                            } label: {
                                BodyHistoryRecord(measurement: measurement, row: row, chartTitle: chartTitle(row),
                                                  delta: weightDeltas[measurement.id], selected: measurement.id == selectedID)
                            }
                            .buttonStyle(.plain)
                            .padding(.horizontal, 20)
                            .id(RecordAnchor(id: measurement.id))
                        }
                    }
                }
                .padding(.vertical, 8)
            }
            .onChange(of: calendarTarget) { _, target in
                guard let target else { return }
                withAnimation(.smooth) { reader.scrollTo(RecordAnchor(id: target), anchor: .top) }
            }
        }
        .background(BodyMeasurementStyle.canvas)
        .foregroundStyle(BodyMeasurementStyle.ink)
        .onAppear {
            guard !didSelectInitial else { return }
            didSelectInitial = true
            if let first = metrics.first { metric = first }
            if let first = goals.first { goal = first }
            if let first = segments.first { segment = first }
        }
        .navigationTitle("История измерений")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Выбрать дату", systemImage: "calendar") {
                    calendarTarget = nil
                    showsCalendar = true
                }
                    .labelStyle(.iconOnly)
                    .disabled(history.measurements.isEmpty)
                    .accessibilityIdentifier("body.historyCalendar")
            }
        }
        .sheet(isPresented: $showsCalendar, onDismiss: {
            if let pendingDate {
                selectedID = pendingDate
                calendarTarget = pendingDate
                self.pendingDate = nil
            }
        }) {
            if let current = history.measurements.first(where: { $0.id == selectedID }) ?? history.measurements.last {
                BodyHistoryCalendar(days: days, selected: current.date) { item in
                    pendingDate = item.id
                    showsCalendar = false
                }
            }
        }
    }

    private var countWord: String {
        let count = history.measurements.count
        if (11...14).contains(count % 100) { return "замеров" }
        switch count % 10 {
        case 1: return "замер"
        case 2...4: return "замера"
        default: return "замеров"
        }
    }

    private func fields(in rows: [Row]) -> [BodyMeasurementFieldKey] {
        var seen = Set<BodyMeasurementFieldKey>()
        return rows.map(\.id.field).filter { seen.insert($0).inserted }
    }

    private func rows(_ kinds: BodyMeasurementGroup.Kind...) -> [Row] {
        history.sections.filter { kinds.contains($0.kind) }.flatMap(\.rows)
    }

    private var metrics: [BodyMeasurementFieldKey] {
        let available = fields(in: rows(.metrics, .additional))
        let priority: [BodyMeasurementMetric] = [.weight, .bodyFatPercentage, .muscles, .water, .protein, .minerals]
        let first = priority.map(BodyMeasurementFieldKey.metric).filter { available.contains($0) }
        return BodyHistoryOrder.sorted(first + available.filter { !first.contains($0) }, saved: metricsOrder, id: fieldID)
    }

    private var goals: [BodyMeasurementFieldKey] {
        let available = fields(in: rows(.goals))
        let calories = BodyMeasurementFieldKey.metric(.dailyCalories)
        return BodyHistoryOrder.sorted(available.contains(calories) ? [calories] + available.filter { $0 != calories } : available, saved: goalsOrder, id: fieldID)
    }

    private var segmentRows: [Row] { rows(tissue == .muscle ? .muscle : .fat) }

    private var segments: [BodySegment?] {
        var available: [BodySegment?] = [.leftArm, .rightArm, .trunk, .leftLeg, .rightLeg]
        if segmentRows.contains(where: { $0.id.field == .metric(.segmentMuscleTotal) }) { available.append(nil) }
        return BodyHistoryOrder.sorted(available, saved: segmentsOrder, id: segmentID)
    }

    private var rowsForSelection: [Row] {
        switch category {
        case .metrics: return rows(.metrics, .additional).filter { $0.id.field == (metrics.contains(metric) ? metric : metrics.first) }
        case .goals: return rows(.goals).filter { $0.id.field == (goals.contains(goal) ? goal : goals.first) }
        case .segments:
            guard let segment else { return segmentRows.filter { $0.id.field == .metric(.segmentMuscleTotal) } }
            return segmentRows.filter { $0.id.field == .segment(tissue, segment, scale) }
        }
    }

    private func chartTitle(_ row: Row?) -> String {
        if category == .segments, let segment {
            return segment.title + (tissue == .muscle ? " · мышцы" : " · жир")
        }
        return row?.id.field.title ?? (category == .goals ? "Цели по отчёту" : "Состав тела")
    }

    @ViewBuilder
    private var controls: some View {
        switch category {
        case .metrics:
            reorderableRail(metrics, selected: metrics.contains(metric) ? metric : metrics.first, title: { $0.title }, id: fieldID, order: $metricsOrder) { metric = $0 }
        case .goals:
            reorderableRail(goals, selected: goals.contains(goal) ? goal : goals.first, title: { $0.title }, id: fieldID, order: $goalsOrder) { goal = $0 }
        case .segments:
            segmented([BodyTissue.muscle, .fat], selection: $tissue, title: { $0 == .muscle ? "Мышцы" : "Жир" })
                .onChange(of: tissue) { _, _ in
                    if segment == nil && !segments.contains(nil) { segment = segments.first ?? .leftArm }
                }
            reorderableRail(segments, selected: .some(segment), title: { $0?.title ?? "Всего" }, id: segmentID,
                            order: $segmentsOrder) { segment = $0 }
            if segment != nil {
                rail([BodyMeasurementFieldKey.SegmentValue.mass, .percentage], selected: scale,
                     title: { $0 == .mass ? "Масса" : "% от нормы" }) { scale = $0 }
            }
        }
    }

    private func segmented<Option: Hashable>(_ items: [Option], selection: Binding<Option>,
                                             title: @escaping (Option) -> String) -> some View {
        Picker("Раздел истории", selection: selection) {
            ForEach(items, id: \.self) { item in Text(title(item)).tag(item) }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 20)
    }

    private func rail<Option: Hashable>(_ items: [Option], selected: Option?, title: @escaping (Option) -> String,
                                        choose: @escaping (Option) -> Void) -> some View {
        BodyHistoryRail {
            ForEach(items, id: \.self) { item in
                chip(title(item), selected: item == selected) { choose(item) }
            }
        }
    }

    private func fieldID(_ field: BodyMeasurementFieldKey) -> String {
        switch field {
        case .metric(let metric): metric.rawValue
        case .segment(let tissue, let segment, let scale): "\(tissue.rawValue).\(segment.rawValue).\(scale)"
        }
    }
    private func segmentID(_ segment: BodySegment?) -> String { segment?.rawValue ?? "total" }

    private func reorderableRail<Option: Hashable>(_ items: [Option], selected: Option?,
        title: @escaping (Option) -> String, id: @escaping (Option) -> String,
        order: Binding<String>, choose: @escaping (Option) -> Void) -> some View {
        let ids = items.map(id)
        let space = "body.history.rail.\(category.rawValue)"
        return ScrollViewReader { reader in
          BodyHistoryRail {
            ForEach(items, id: \.self) { item in
                let key = id(item)
                chip(title(item), selected: item == selected) {
                    if dragging == nil && !suppressSelection { choose(item) }
                }
                    .accessibilityIdentifier("body.history.chip.\(key)")
                    .accessibilityHint("Удерживайте для перемещения")
                    .id(key)
                    .opacity(dragging == key ? 0.25 : 1)
                    .background {
                        GeometryReader { proxy in
                            Color.clear.preference(key: BodyHistoryChipFrames.self,
                                                   value: [key: proxy.frame(in: .named(space))])
                        }
                    }
                    .gesture(reorderGesture(for: key, ids: ids, coordinateSpace: space, order: order))
                    .accessibilityAction(named: "Переместить влево") {
                        if let index = ids.firstIndex(of: key), index > 0 {
                            order.wrappedValue = BodyHistoryOrder.moving(key, to: ids[index - 1], visible: ids, saved: order.wrappedValue)
                        }
                    }
                    .accessibilityAction(named: "Переместить вправо") {
                        if let index = ids.firstIndex(of: key), index + 1 < ids.count {
                            order.wrappedValue = BodyHistoryOrder.moving(key, to: ids[index + 1], visible: ids, saved: order.wrappedValue)
                        }
                    }
            }
        }
        .coordinateSpace(name: space)
        .onPreferenceChange(BodyHistoryChipFrames.self) { chipFrames = $0 }
        .background {
            GeometryReader { proxy in
                Color.clear.onAppear { railWidth = proxy.size.width }
                    .onChange(of: proxy.size.width) { _, value in railWidth = value }
            }
        }
        .task(id: edgeDirection) {
            guard edgeDirection != 0 else { return }
            while !Task.isCancelled, let source = dragging {
                do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                let current = BodyHistoryOrder.sorted(items, saved: order.wrappedValue, id: id).map(id)
                guard let from = current.firstIndex(of: source) else { return }
                let to = from + edgeDirection
                guard current.indices.contains(to), edgeDirection != 0 else { return }
                withAnimation(.snappy) {
                    order.wrappedValue = BodyHistoryOrder.moving(source, to: current[to], visible: current, saved: order.wrappedValue)
                    reader.scrollTo(source, anchor: edgeDirection < 0 ? .leading : .trailing)
                }
            }
        }
        .overlay(alignment: .topLeading) {
            if let dragging, let item = items.first(where: { id($0) == dragging }), let point = dragPoint {
                chip(title(item), selected: item == selected) {}
                    .fixedSize()
                    .background(BodyMeasurementStyle.surface, in: RoundedRectangle(cornerRadius: 10))
                    .scaleEffect(1.05)
                    .shadow(color: .black.opacity(0.2), radius: 5, y: 3)
                    .position(x: point.x, y: point.y)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .onDisappear { dragging = nil; dragPoint = nil; dragOriginX = nil; edgeDirection = 0; suppressSelection = false }
        }
    }

    private func reorderGesture(for key: String, ids: [String], coordinateSpace: String,
                                order: Binding<String>) -> BodyHistoryReorderGesture {
        BodyHistoryReorderGesture(coordinateSpace: coordinateSpace, changed: { point in
            if dragging != key { dragOriginX = point.x }
            dragging = key
            suppressSelection = true
            dragPoint = point
            if abs(point.x - (dragOriginX ?? point.x)) > 8 {
                edgeDirection = point.x < 28 ? -1 : (point.x > railWidth - 28 ? 1 : 0)
            } else { edgeDirection = 0 }
            if let target = ids.first(where: { $0 != key && chipFrames[$0]?.contains(point) == true }) {
                withAnimation(.snappy) {
                    order.wrappedValue = BodyHistoryOrder.moving(key, to: target, visible: ids, saved: order.wrappedValue)
                }
            }
        }, finished: finishReordering)
    }

    private func finishReordering() {
        dragging = nil; dragPoint = nil; dragOriginX = nil; edgeDirection = 0
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            if dragging == nil { suppressSelection = false }
        }
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 13)
                .frame(minHeight: 40)
                .foregroundStyle(selected ? Color.lifestyleAccent : BodyMeasurementStyle.muted)
                .background(selected ? BodyMeasurementStyle.softAccent : .clear, in: RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct BodyHistoryRail<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 5) { content }
                .padding(.horizontal, 20)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }
}

private struct BodyHistoryChart: View {
    let measurements: [BodyMeasurement]
    let days: [Int: [BodyMeasurement]]
    let row: BodyMeasurementHistory.Row?
    let title: String
    @Binding var selectedID: UUID

    @ScaledMetric(relativeTo: .caption) private var minimumColumn: CGFloat = 56
    @ScaledMetric(relativeTo: .body) private var height: CGFloat = 250

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.title3.bold()).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if let row { Text(row.label).font(.caption).foregroundStyle(BodyMeasurementStyle.muted) }
            }
            .padding(.horizontal, 14)
            if let row {
                GeometryReader { geometry in
                    let width = geometry.size.width
                    let columns = min(6, max(1, Int(width / minimumColumn)))
                    let visibleCount = max(1, min(columns, measurements.count))
                    let column = width / CGFloat(visibleCount)
                    chart(row, column: column, height: geometry.size.height, scrolls: measurements.count > columns)
                }
                .frame(height: height - 58)
                if let index = measurements.firstIndex(where: { $0.id == selectedID }), row.samples[index] == nil {
                    Text("Нет значения · \(BodyMeasurementFormat.day(measurements[index].date))")
                        .font(.caption).foregroundStyle(BodyMeasurementStyle.muted)
                        .padding(.horizontal, 14)
                }
            } else {
                Text("По выбранному показателю нет данных.")
                    .font(.subheadline)
                    .foregroundStyle(BodyMeasurementStyle.muted)
                    .frame(maxWidth: .infinity, minHeight: 125)
            }
        }
        .padding(.vertical, 12)
        .bodyMeasurementCard()
    }

    private func chart(_ row: BodyMeasurementHistory.Row, column: CGFloat, height: CGFloat, scrolls: Bool) -> some View {
        let baseline = height * 0.79
        return ScrollViewReader { reader in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(Array(measurements.enumerated()), id: \.element.id) { index, item in
                        ZStack(alignment: .top) {
                            if let sample = row.samples[index] {
                                Text(BodyMeasurementFormat.number(sample.reading))
                                    .font(.caption.weight(.bold)).monospacedDigit()
                                    .lineLimit(1).minimumScaleFactor(0.65)
                                    .padding(.horizontal, 2)
                                    .frame(width: column)
                                    .position(x: column / 2, y: pointY(sample, baseline: baseline) - height * 0.07)
                                    .foregroundStyle(item.id == selectedID ? Color.lifestyleAccent : BodyMeasurementStyle.ink)
                                    .accessibilityLabel("\(title), \(BodyMeasurementFormat.dateAndTime(item.date))")
                                    .accessibilityValue(BodyMeasurementFormat.value(sample.reading))
                            } else {
                                Text("—").font(.caption)
                                    .position(x: column / 2, y: baseline - 15)
                                    .accessibilityLabel("\(title), \(BodyMeasurementFormat.dateAndTime(item.date))")
                                    .accessibilityValue("Нет значения")
                            }
                            dateLabel(item, index: index)
                                .frame(width: column, height: height - baseline)
                                .position(x: column / 2, y: (baseline + height) / 2)
                        }
                        .frame(width: column, height: height)
                        .contentShape(Rectangle())
                        .onTapGesture { selectedID = item.id }
                        .accessibilityAction(named: Text("Выделить замер")) { selectedID = item.id }
                    }
                }
                .frame(width: column * CGFloat(measurements.count), height: height)
                .background { plot(row, column: column, baseline: baseline) }
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .onAppear { if scrolls { reader.scrollTo(selectedID, anchor: .center) } }
            .onChange(of: selectedID) { _, value in
                if scrolls { reader.scrollTo(value, anchor: .center) }
            }
        }
    }

    private func pointY(_ sample: BodyMeasurementHistory.Sample, baseline: CGFloat) -> CGFloat {
        baseline * (0.89 - 0.65 * CGFloat(sample.position))
    }

    private func plot(_ row: BodyMeasurementHistory.Row, column: CGFloat, baseline: CGFloat) -> some View {
        Canvas { context, size in
            var grid = Path()
            for fraction in [0.25, 0.5, 0.75, 1.0] {
                let y = baseline * fraction
                grid.move(to: CGPoint(x: 0, y: y))
                grid.addLine(to: CGPoint(x: size.width, y: y))
            }
            var line = Path()
            var area = Path()
            var dots = Path()
            var first: CGPoint?
            var last: CGPoint?
            func closeRun() {
                if let first, let last, first.x != last.x {
                    area.addLine(to: CGPoint(x: last.x, y: baseline))
                    area.addLine(to: CGPoint(x: first.x, y: baseline))
                    area.closeSubpath()
                }
                first = nil
                last = nil
            }

            for (index, sample) in row.samples.enumerated() {
                let x = (CGFloat(index) + 0.5) * column
                grid.move(to: CGPoint(x: x, y: baseline * 0.12))
                grid.addLine(to: CGPoint(x: x, y: baseline))
                guard let sample else { closeRun(); continue }
                let point = CGPoint(x: x, y: pointY(sample, baseline: baseline))
                if row.joins(previousTo: index), last != nil {
                    line.addLine(to: point)
                    area.addLine(to: point)
                } else {
                    closeRun()
                    first = point
                    line.move(to: point)
                    area.move(to: point)
                }
                last = point
                let diameter: CGFloat = measurements[index].id == selectedID ? 11 : 7
                dots.addEllipse(in: CGRect(x: x - diameter / 2, y: point.y - diameter / 2,
                                           width: diameter, height: diameter))
            }
            closeRun()
            context.stroke(grid, with: .color(BodyMeasurementStyle.rule), lineWidth: 1)
            context.fill(area, with: .color(Color.lifestyleAccent.opacity(0.10)))
            context.stroke(line, with: .color(.lifestyleAccent), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            context.fill(dots, with: .color(.lifestyleAccent))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func dateLabel(_ item: BodyMeasurement, index: Int) -> some View {
        let date = item.date
        let dateText = measurements.first?.date.year == measurements.last?.date.year
            ? String(format: "%02d.%02d", date.day, date.month)
            : String(format: "%02d.%02d.%04d", date.day, date.month, date.year)
        let sameDay = days[date.dayKey] ?? []
        let secondary = sameDay.count > 1
            ? BodyMeasurementFormat.clock(date) ?? "№\(sameDay.count - (sameDay.firstIndex { $0.id == item.id } ?? 0))"
            : nil
        let selected = item.id == selectedID
        return Text(secondary.map { dateText + "\n" + $0 } ?? dateText)
            .font(.caption2.weight(selected ? .bold : .medium))
            .foregroundStyle(selected ? Color.lifestyleAccent : BodyMeasurementStyle.muted)
            .monospacedDigit()
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(0.65)
            .accessibilityLabel(BodyMeasurementFormat.dateAndTime(date))
            .accessibilityAddTraits(selected ? [.isHeader, .isSelected] : .isHeader)
            .accessibilityIdentifier("body.historyDate.\(index)")
    }
}

private struct BodyHistoryRecord: View {
    let measurement: BodyMeasurement
    let row: BodyMeasurementHistory.Row?
    let chartTitle: String
    let delta: Decimal?
    let selected: Bool

    @ScaledMetric(relativeTo: .subheadline) private var metricWidth: CGFloat = 90

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(BodyMeasurementFormat.dateAndTime(measurement.date)).font(.subheadline.weight(.semibold))
                Spacer(minLength: 6)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.lifestyleAccent)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: metricWidth), alignment: .topLeading)], alignment: .leading) {
                stat(.weight)
                stat(.bodyFatPercentage)
                stat(.muscles)
            }
            if let row, ![.metric(.weight), .metric(.bodyFatPercentage), .metric(.muscles)].contains(row.id.field) {
                let reading = measurement.reading(for: row.id.field)
                let matching = reading.flatMap { $0.unit == row.id.unit && $0.scaleMaximum == row.id.scaleMaximum ? $0 : nil }
                Text("\(chartTitle) · \(BodyMeasurementFormat.value(matching))")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.lifestyleAccent)
            }
        }
        .padding(14)
        .bodyMeasurementCard()
        .overlay {
            if selected {
                RoundedRectangle(cornerRadius: 20).strokeBorder(Color.lifestyleAccent, lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func stat(_ metric: BodyMeasurementMetric) -> some View {
        let reading = measurement.metrics[metric]
        return VStack(alignment: .leading, spacing: 3) {
            Text(metric.title).font(.caption).foregroundStyle(BodyMeasurementStyle.muted)
            Text(BodyMeasurementFormat.value(reading)).font(.headline).monospacedDigit()
            if metric == .weight, let delta {
                let value = delta.formatted(.number.sign(strategy: .always()).locale(Locale(identifier: "ru_RU")))
                Text("\(value) кг").font(.caption2).foregroundStyle(BodyMeasurementStyle.muted)
            }
            if metric == .weight, let status = reading?.referenceStatus {
                Text(referenceLabel(status)).font(.caption2).foregroundStyle(BodyMeasurementStyle.muted)
            }
        }
    }

    private func referenceLabel(_ status: BodyReferenceStatus) -> String {
        switch status {
        case .below: "Ниже нормы"
        case .within: "Норма"
        case .above: "Выше нормы"
        }
    }
}

private struct BodyHistoryCalendar: View {
    let days: [Int: [BodyMeasurement]]
    let choose: (BodyMeasurement) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var month: Date
    @State private var selectedDay: Int
    private let firstMonth: Date
    private let lastMonth: Date
    private let calendar = BodyMeasurementFormat.calendar

    init(days: [Int: [BodyMeasurement]], selected: BodyMeasurementDate, choose: @escaping (BodyMeasurement) -> Void) {
        self.days = days
        self.choose = choose
        let calendar = BodyMeasurementFormat.calendar
        let date = BodyMeasurementFormat.calendarDate(selected) ?? .now
        let start = calendar.dateInterval(of: .month, for: date)?.start ?? date
        func monthStart(_ measurement: BodyMeasurement?) -> Date {
            guard let measurement, let date = BodyMeasurementFormat.calendarDate(measurement.date) else { return start }
            return calendar.dateInterval(of: .month, for: date)?.start ?? start
        }
        firstMonth = monthStart(days.keys.min().flatMap { days[$0]?.first })
        lastMonth = monthStart(days.keys.max().flatMap { days[$0]?.first })
        _month = State(initialValue: start)
        _selectedDay = State(initialValue: selected.dayKey)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    HStack {
                        Button("Предыдущий месяц", systemImage: "chevron.left") { move(-1) }
                            .labelStyle(.iconOnly).disabled(month <= firstMonth)
                        Spacer()
                        Text(month.formatted(monthStyle)).font(.headline).accessibilityAddTraits(.isHeader)
                        Spacer()
                        Button("Следующий месяц", systemImage: "chevron.right") { move(1) }
                            .labelStyle(.iconOnly).disabled(month >= lastMonth)
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 5) {
                        ForEach(["Пн", "Вт", "Ср", "Чт", "Пт", "Сб", "Вс"], id: \.self) { Text($0).font(.caption) }
                        let dayCount = calendar.range(of: .day, in: .month, for: month)?.count ?? 0
                        ForEach(0..<(offset + dayCount), id: \.self) { index in
                            if index < offset {
                                Color.clear.frame(height: 44).accessibilityHidden(true)
                            } else {
                                dayButton(index - offset + 1)
                            }
                        }
                    }
                    if let entries = days[selectedDay], let item = entries.first {
                        Text("\(BodyMeasurementFormat.day(item.date)) · \(entries.count) \(entries.count == 1 ? "замер" : "замеров")")
                            .font(.subheadline).foregroundStyle(BodyMeasurementStyle.muted)
                    }
                }
                .padding(20)
            }
            .background(BodyMeasurementStyle.canvas)
            .navigationTitle("Выбрать дату")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { if let item = days[selectedDay]?.first { choose(item) } }
                        .disabled(days[selectedDay] == nil)
                }
            }
        }
        .tint(.lifestyleAccent)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var offset: Int { (calendar.component(.weekday, from: month) + 5) % 7 }

    private var monthStyle: Date.FormatStyle {
        Date.FormatStyle(locale: Locale(identifier: "ru_RU"), calendar: calendar, timeZone: .gmt)
            .month(.wide).year()
    }

    private func move(_ months: Int) {
        if let next = calendar.date(byAdding: .month, value: months, to: month),
           next >= firstMonth, next <= lastMonth { month = next }
    }

    private func dayButton(_ day: Int) -> some View {
        let key = calendar.component(.year, from: month) * 10_000 + calendar.component(.month, from: month) * 100 + day
        let available = days[key] != nil
        let selected = key == selectedDay
        return Button {
            selectedDay = key
        } label: {
            VStack(spacing: 2) {
                Text("\(day)").font(.subheadline.weight(selected ? .bold : .medium))
                Circle().fill(available ? (selected ? Color.white : Color.lifestyleAccent) : .clear)
                    .frame(width: 4, height: 4)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .foregroundStyle(selected ? .white : BodyMeasurementStyle.ink)
            .background(selected ? Color.lifestyleAccent : .clear, in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!available)
        .opacity(available ? 1 : 0.4)
        .accessibilityLabel(days[key]?.first.map { BodyMeasurementFormat.day($0.date) } ?? "\(day)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Stable identifiers keep hidden fields in the saved order and append newly available ones.
enum BodyHistoryOrder {
    static var defaults: UserDefaults {
        #if DEBUG
        if let value = ProcessInfo.processInfo.environment["LIFESTYLE_UI_STORAGE_ID"], let id = UUID(uuidString: value),
           let defaults = UserDefaults(suiteName: "Lifestyle.UITests.\(id.uuidString)") { return defaults }
        #endif
        return .standard
    }
    static func sorted<Item>(_ items: [Item], saved: String, id: (Item) -> String) -> [Item] {
        let keys = saved.split(separator: ",").map(String.init)
        var seen = Set<String>()
        let known = keys.compactMap { key in items.first { id($0) == key } }
        return (known + items).filter { seen.insert(id($0)).inserted }
    }
    static func moving(_ source: String, to target: String, visible: [String], saved: String) -> String {
        guard source != target, visible.contains(source), visible.contains(target) else { return saved }
        let hidden = saved.split(separator: ",").map(String.init).filter { !visible.contains($0) }
        var next = sorted(visible + hidden, saved: saved, id: { $0 })
        guard let from = next.firstIndex(of: source), let to = next.firstIndex(of: target) else { return saved }
        next.remove(at: from); next.insert(source, at: to)
        return next.joined(separator: ",")
    }
}

private struct BodyHistoryChipFrames: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
}


// One continuous recognizer yields to scrolling when the finger moves before the hold.
// A zero-distance SwiftUI drag in a sequence claimed that pan before the hold completed.
private struct BodyHistoryReorderGesture: UIGestureRecognizerRepresentable {
    let coordinateSpace: String
    let changed: (CGPoint) -> Void
    let finished: () -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            // Button press tracking must coexist with the hold; scrolling must not.
            !(otherGestureRecognizer is UIPanGestureRecognizer)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            // Early movement fails the hold and releases the scroll view's pan immediately.
            otherGestureRecognizer is UIPanGestureRecognizer && otherGestureRecognizer.view is UIScrollView
        }
    }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.delegate = context.coordinator
        recognizer.minimumPressDuration = 0.5
        recognizer.allowableMovement = 10
        recognizer.cancelsTouchesInView = true
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began, .changed:
            changed(context.converter.location(in: .named(coordinateSpace)))
        case .ended, .cancelled, .failed:
            finished()
        default:
            break
        }
    }
}
