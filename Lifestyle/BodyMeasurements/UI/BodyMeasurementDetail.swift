import SwiftUI

struct BodyMeasurementDetail: View {
    let measurement: BodyMeasurement
    let measurements: [BodyMeasurement]
    let readOriginal: (BodyMeasurement) throws -> Data
    @State private var original: BodyPDFPreview?
    @State private var originalFailed = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                Text(BodyMeasurementFormat.clock(measurement.date).map { $0 + " · InBody" } ?? "InBody")
                    .font(.subheadline)
                    .foregroundStyle(BodyMeasurementStyle.muted)
                MeasurementSummaryCard(measurement: measurement, title: "Измерение InBody", opensDetails: false)
                NavigationLink {
                    BodyMeasurementHistoryView(measurements: measurements, selectedID: measurement.id, readOriginal: readOriginal)
                } label: {
                    HStack(spacing: 12) {
                        BodyMeasurementBadge(symbol: "clock")
                        VStack(alignment: .leading, spacing: 3) {
                            Text("История измерений").font(.headline).foregroundStyle(Color.lifestyleAccent)
                            Text("Значения и динамика по датам")
                                .font(.subheadline).foregroundStyle(BodyMeasurementStyle.muted)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Color.lifestyleAccent)
                    }
                    .padding(12)
                    .bodyMeasurementCard()
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("body.openHistory")
                ForEach(BodyMeasurementGroup.all) { group in
                    fields(in: group.includingOptionalFields { measurement.reading(for: $0) != nil })
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
        .background(BodyMeasurementStyle.canvas)
        .foregroundStyle(BodyMeasurementStyle.ink)
        .navigationTitle(BodyMeasurementFormat.day(measurement.date))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Оригинал PDF", systemImage: "doc.text") {
                    do { original = try BodyPDFPreview(readOriginal(measurement)) }
                    catch { originalFailed = true }
                }
                .labelStyle(.iconOnly)
                .accessibilityIdentifier("body.savedOriginal")
            }
        }
        .sheet(item: $original) { BodyPDFPreviewScreen(preview: $0) }
        .alert("Не удалось открыть оригинал", isPresented: $originalFailed) {
            Button("Понятно", role: .cancel) {}
        }
    }

    private func fields(in group: BodyMeasurementGroup) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(group.title)
                .font(.title3.bold())
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                ForEach(group.fields) { field in
                    fieldRow(field)
                    if field != group.fields.last {
                        Rectangle().fill(BodyMeasurementStyle.rule).frame(height: 1).padding(.leading, 54)
                    }
                }
            }
            .bodyMeasurementCard()
        }
        .padding(.top, 8)
    }

    private func fieldRow(_ field: BodyMeasurementFieldKey) -> some View {
        let reading = measurement.reading(for: field)
        return HStack(alignment: .top, spacing: 10) {
            BodyMeasurementBadge(symbol: rowSymbol(field))
            VStack(alignment: .leading, spacing: 5) {
                LabeledContent {
                    Text(BodyMeasurementFormat.value(reading)).font(.subheadline.bold()).monospacedDigit()
                        .foregroundStyle(BodyMeasurementStyle.ink)
                } label: {
                    Text(field.title).font(.subheadline.weight(.semibold))
                }
                if let status = reading?.referenceStatus {
                    Text(statusTitle(status)).font(.caption).foregroundStyle(BodyMeasurementStyle.muted)
                }
                if let range = reading?.referenceRange {
                    let lower = range.lower.formatted(.number.locale(Locale(identifier: "ru_RU")))
                    let upper = range.upper.formatted(.number.locale(Locale(identifier: "ru_RU")))
                    Text("Референс \(lower)–\(upper)").font(.caption).foregroundStyle(BodyMeasurementStyle.muted)
                }
            }
            .frame(minHeight: 34, alignment: .center)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .accessibilityElement(children: .combine)
    }

    private func rowSymbol(_ field: BodyMeasurementFieldKey) -> String {
        switch field {
        case .metric(.weight), .metric(.targetWeight): "scalemass"
        case .metric(.muscles), .metric(.protein), .metric(.segmentMuscleTotal): "figure.strengthtraining.traditional"
        case .metric(.water), .metric(.bodyFatMass), .metric(.bodyFatPercentage): "drop"
        case .metric(.height): "ruler"
        case .metric(.age): "calendar"
        case .segment: "figure.stand"
        default: "chart.bar"
        }
    }

    private func statusTitle(_ status: BodyReferenceStatus) -> String {
        switch status {
        case .below: "Ниже нормы"
        case .within: "Норма"
        case .above: "Выше нормы"
        }
    }
}
