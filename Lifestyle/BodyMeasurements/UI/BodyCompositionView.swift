import SwiftUI
import UniformTypeIdentifiers

struct BodyCompositionView: View {
    @State private var measurements: BodyMeasurementProgress
    init(model: BodyMeasurementProgress = BodyMeasurementProgress()) {
        _measurements = State(initialValue: model)
    }
    @State private var isChoosingPDF = false

    var body: some View {
        @Bindable var measurements = measurements
        BodyMeasurementsPage(model: measurements, choosePDF: choosePDF)
            .background(BodyMeasurementStyle.canvas)
            .navigationBarTitleDisplayMode(.inline)
            .navigationTitle("Состав тела")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Импортировать измерение из PDF", systemImage: "plus", action: choosePDF)
                        .labelStyle(.iconOnly)
                        .disabled(measurements.availability != .ready)
                        .accessibilityIdentifier("body.importPDF")
                }
            }
            .task { measurements.openIfNeeded() }
            .fileImporter(isPresented: $isChoosingPDF, allowedContentTypes: [.pdf], onCompletion: measurements.importFile)
            .sheet(item: $measurements.importSession, onDismiss: {
                if measurements.importDidDismiss() { choosePDF() }
            }) { session in
                BodyMeasurementImportView(session: session, model: measurements)
            }
            .navigationDestination(item: $measurements.selectedID) { id in
                if let measurement = measurements.measurements.first(where: { $0.id == id }) {
                    BodyMeasurementDetail(measurement: measurement, measurements: measurements.measurements) { item in
                        try measurements.originalPDF(for: item)
                    }
                } else {
                    ContentUnavailableView("Замер недоступен", systemImage: "doc.questionmark")
                }
            }
    }

    private func choosePDF() {
        #if DEBUG
        if measurements.importTestPDFIfConfigured() { return }
        #endif
        isChoosingPDF = true
    }
}

private struct BodyMeasurementsPage: View {
    let model: BodyMeasurementProgress
    let choosePDF: () -> Void
    @State private var deleting: BodyMeasurement?
    @State private var deleteError: String?

    var body: some View {
        switch model.availability {
        case .loading:
            ProgressView("Открываем замеры…").frame(maxHeight: .infinity)
        case .failed:
            ContentUnavailableView {
                Label("Не удалось открыть замеры", systemImage: "exclamationmark.triangle")
            } description: {
                Text("Попробуйте ещё раз.")
            } actions: {
                Button("Повторить", action: model.openIfNeeded)
            }
        case .ready:
            List {
                if let latest = model.measurements.first {
                    Section {
                        Button { model.selectedID = latest.id } label: {
                            MeasurementSummaryCard(measurement: latest, title: "Последнее измерение", opensDetails: true)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("body.latestMeasurement")
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    }
                    Section {
                        ForEach(model.measurements) { measurement in
                            Button { model.selectedID = measurement.id } label: { measurementRow(measurement) }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("body.measurement.\(measurement.id)")
                                .listRowBackground(BodyMeasurementStyle.surface)
                                .listRowInsets(EdgeInsets())
                                .contextMenu {
                                    Button("Удалить запись", systemImage: "trash", role: .destructive) { requestDelete(measurement) }
                                }
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    // This opens a question; a destructive swipe role would hide the row before Yes.
                                    Button("Удалить запись", systemImage: "trash") { requestDelete(measurement) }
                                        .tint(.red)
                                }
                        }
                    } header: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Все измерения").font(.title3.bold())
                            Text("Выберите дату, чтобы открыть результаты").font(.footnote)
                        }
                        .textCase(nil)
                    }
                } else {
                    emptyCard.listRowBackground(Color.clear).listRowSeparator(.hidden)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .foregroundStyle(BodyMeasurementStyle.ink)
            .sheet(item: $deleting) { measurement in
                BodyMeasurementDeletionSheet(measurement: measurement, error: deleteError) {
                    deleting = nil
                } delete: {
                    do { try model.delete(measurement); deleting = nil }
                    catch { deleteError = "Не удалось удалить запись. Замер и PDF сохранены. Попробуйте ещё раз." }
                }
            }
        }
    }

    private func requestDelete(_ measurement: BodyMeasurement) {
        deleteError = nil
        deleting = measurement
    }

    private func measurementRow(_ measurement: BodyMeasurement) -> some View {
        HStack(spacing: 12) {
            BodyMeasurementBadge(symbol: "calendar")
            VStack(alignment: .leading, spacing: 4) {
                Text(BodyMeasurementFormat.day(measurement.date)).font(.subheadline.weight(.semibold))
                Text([BodyMeasurementFormat.clock(measurement.date), "InBody"].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(BodyMeasurementStyle.muted)
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Color.lifestyleAccent)
        }
        .padding(12)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(BodyMeasurementFormat.dateAndTime(measurement.date))
    }

    private var emptyCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: "doc.badge.plus")
                .font(.title2)
                .foregroundStyle(BodyMeasurementStyle.lime)
                .accessibilityHidden(true)
            Text("Пока нет замеров").font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Text("Добавьте PDF с результатами InBody, чтобы начать историю измерений.")
                .font(.subheadline).foregroundStyle(BodyMeasurementStyle.heroMuted)
            Button("Выбрать PDF", systemImage: "plus", action: choosePDF)
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.borderedProminent)
                .tint(BodyMeasurementStyle.lime)
                .foregroundStyle(BodyMeasurementStyle.hero)
                .accessibilityIdentifier("body.choosePDF")
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(.white)
        .background(BodyMeasurementStyle.hero, in: RoundedRectangle(cornerRadius: 20))
    }
}

struct MeasurementSummaryCard: View {
    let measurement: BodyMeasurement
    let title: String
    let opensDetails: Bool

    var body: some View {
        Group {
            if opensDetails { recentSummary } else { compositionSummary }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(.white)
        .background(BodyMeasurementStyle.hero, in: RoundedRectangle(cornerRadius: 20))
    }

    private var recentSummary: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.footnote.weight(.semibold)).foregroundStyle(BodyMeasurementStyle.heroMuted)
            Text(BodyMeasurementFormat.day(measurement.date)).font(.title3.bold())

            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 14) {
                    weightBlock(centered: false)
                    Spacer(minLength: 0)
                    quickStats
                }
                VStack(alignment: .leading, spacing: 12) {
                    weightBlock(centered: false)
                    quickStats
                }
            }

            Rectangle().fill(.white.opacity(0.13)).frame(height: 1)
            HStack {
                Text("Открыть измерение")
                Spacer()
                Image(systemName: "arrow.right").accessibilityHidden(true)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(BodyMeasurementStyle.lime)
        }
    }

    private var quickStats: some View {
        VStack(spacing: 5) {
            quickStat(.muscles)
            quickStat(.bodyFatPercentage)
        }
        .padding(9)
        .background(BodyMeasurementStyle.heroPanel, in: RoundedRectangle(cornerRadius: 10))
    }

    private func quickStat(_ metric: BodyMeasurementMetric) -> some View {
        HStack(spacing: 8) {
            Text(metric.title).foregroundStyle(BodyMeasurementStyle.heroMuted)
            Text(BodyMeasurementFormat.value(measurement.metrics[metric])).fontWeight(.semibold)
        }
        .font(.caption)
        .monospacedDigit()
        .fixedSize(horizontal: true, vertical: false)
    }

    private var compositionSummary: some View {
        VStack(spacing: 14) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text("Состав тела").font(.title2.bold())
                    Spacer(minLength: 8)
                    score
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Состав тела").font(.title2.bold())
                    score
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            ZStack {
                ring
                weightBlock(centered: true)
                    .padding(22)
                    .minimumScaleFactor(0.6)
            }
            .frame(width: min(ringSize, 265), height: min(ringSize, 265))
            .frame(maxWidth: .infinity)
            legend
        }
    }

    @ViewBuilder
    private var score: some View {
        if let reading = measurement.metrics[.inBodyScore] {
            Text("InBody \(BodyMeasurementFormat.number(reading))")
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(BodyMeasurementStyle.lime, in: Capsule())
                .foregroundStyle(BodyMeasurementStyle.hero)
                .accessibilityLabel("Оценка InBody")
                .accessibilityValue(BodyMeasurementFormat.value(reading))
        }
    }

    private func weightBlock(centered: Bool) -> some View {
        let reading = measurement.metrics[.weight]
        let value = reading.map { BodyMeasurementFormat.number($0) } ?? "—"
        let unit = reading?.unit.abbreviation ?? ""
        return VStack(alignment: centered ? .center : .leading, spacing: 2) {
            Text("Вес").font(.footnote).foregroundStyle(BodyMeasurementStyle.heroMuted)
            if centered {
                Text(value).font(.largeTitle.bold()).lineLimit(1)
                if !unit.isEmpty { Text(unit).font(.caption.weight(.semibold)).foregroundStyle(BodyMeasurementStyle.heroMuted) }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(value).font(.largeTitle.bold()).lineLimit(1)
                    if !unit.isEmpty { Text(unit).font(.footnote.weight(.semibold)) }
                }
            }
        }
        .monospacedDigit()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Вес")
        .accessibilityValue(BodyMeasurementFormat.value(reading))
    }

    private var ring: some View {
        ZStack {
            Circle().strokeBorder(.white.opacity(0.12), lineWidth: 13)
            ForEach(compositionParts) { part in
                Circle().trim(from: part.start, to: part.end)
                    .stroke(measurement.metrics[part.metric] == nil ? .clear : part.color,
                            style: StrokeStyle(lineWidth: 13, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(6.5)
            }
        }
        .accessibilityHidden(true)
    }

    private var legend: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: legendWidth), spacing: 6)], spacing: 10) {
            ForEach(compositionParts) { part in
                VStack(spacing: 3) {
                    Circle().fill(part.color).frame(width: 7, height: 7).accessibilityHidden(true)
                    Text(part.metric == .bodyFatMass ? "Жир" : part.metric.title)
                        .font(.caption2).foregroundStyle(BodyMeasurementStyle.heroMuted)
                    Text(BodyMeasurementFormat.value(measurement.metrics[part.metric]))
                        .font(.caption.weight(.semibold)).monospacedDigit()
                        .multilineTextAlignment(.center)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(part.metric.title)
                .accessibilityValue(BodyMeasurementFormat.value(measurement.metrics[part.metric]))
            }
        }
    }

    @ScaledMetric(relativeTo: .caption) private var legendWidth: CGFloat = 51
    @ScaledMetric(relativeTo: .body) private var ringSize: CGFloat = 174

    private struct CompositionPart: Identifiable {
        let metric: BodyMeasurementMetric
        let color: Color
        let start: CGFloat
        let end: CGFloat
        var id: BodyMeasurementMetric { metric }
    }

    // The ring is a legend. Report components include overlapping quantities and have no common total.
    private var compositionParts: [CompositionPart] {
        [
            .init(metric: .muscles, color: BodyMeasurementStyle.lime, start: 0.81, end: 0.99),
            .init(metric: .bodyFatMass, color: Color(red: 0.98, green: 0.65, blue: 0.52), start: 0.68, end: 0.79),
            .init(metric: .water, color: Color(red: 0.41, green: 0.78, blue: 0.86), start: 0.32, end: 0.66),
            .init(metric: .protein, color: Color(red: 1, green: 0.78, blue: 0.43), start: 0.01, end: 0.18),
            .init(metric: .bones, color: Color(red: 0.25, green: 0.71, blue: 0.67), start: 0.20, end: 0.30)
        ]
    }
}

enum BodyMeasurementStyle {
    static let canvas = adaptive(light: 0xF3F6F8, dark: 0x10191D)
    static let surface = adaptive(light: 0xFFFFFF, dark: 0x19262B)
    static let ink = adaptive(light: 0x142C39, dark: 0xE9F3F4)
    static let muted = adaptive(light: 0x4F6571, dark: 0xA8C2C9)
    static let softAccent = adaptive(light: 0xE3F2F2, dark: 0x243B40)
    static let picker = adaptive(light: 0xE8F1F3, dark: 0x243B40)
    static let rule = adaptive(light: 0xDDE7EB, dark: 0x34494E)
    static let hero = adaptive(light: 0x123E49, dark: 0x123E49)
    static let heroPanel = adaptive(light: 0x205663, dark: 0x205663)
    static let lime = adaptive(light: 0xCAEF96, dark: 0xCAEF96)
    static let heroMuted = Color(red: 0.72, green: 0.84, blue: 0.86)

    static func inset(for width: CGFloat) -> CGFloat { width < 380 ? 16 : 20 }

    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((rgb >> 16) & 255) / 255,
                           green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }
}

struct BodyMeasurementBadge: View {
    let symbol: String
    var body: some View {
        Image(systemName: symbol)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Color.lifestyleAccent)
            .frame(width: 34, height: 34)
            .background(BodyMeasurementStyle.softAccent, in: RoundedRectangle(cornerRadius: 9))
            .accessibilityHidden(true)
    }
}

extension View {
    func bodyMeasurementCard() -> some View {
        let shape = RoundedRectangle(cornerRadius: 20)
        return background(BodyMeasurementStyle.surface, in: shape)
            .clipShape(shape)
            .overlay { shape.strokeBorder(BodyMeasurementStyle.rule, lineWidth: 1).allowsHitTesting(false) }
    }
}

private struct BodyMeasurementDeletionSheet: View {
    let measurement: BodyMeasurement
    let error: String?
    let cancel: () -> Void
    let delete: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Удалить запись?").font(.title2.bold())
            Text("Замер от \(BodyMeasurementFormat.dateAndTime(measurement.date)) и прикреплённый PDF будут удалены.")
                .foregroundStyle(.secondary)
            if let error { Text(error).foregroundStyle(.red).accessibilityIdentifier("body.deleteError") }
            HStack(spacing: 16) {
                Button("Нет", action: cancel).tint(.green).accessibilityIdentifier("body.cancelDelete")
                Button("Да", role: .destructive, action: delete).tint(.red).accessibilityIdentifier("body.confirmDelete")
            }
            .buttonStyle(.borderedProminent)
            .buttonSizing(.flexible)
            .controlSize(.large)
        }
        .padding(24)
        .presentationDetents([.height(300), .large])
        .presentationDragIndicator(.visible)
    }
}
