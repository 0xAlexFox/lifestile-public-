import PDFKit
import SwiftUI

struct BodyMeasurementImportView: View {
    let session: BodyMeasurementImportSession
    let model: BodyMeasurementProgress

    var body: some View {
        NavigationStack {
            Group {
                switch session.phase {
                case .reading:
                    VStack(spacing: 16) {
                        BodyMeasurementBadge(symbol: "doc.text.viewfinder")
                        ProgressView("Читаем отчёт…")
                        Text("Извлекаем дату и показатели из PDF.").font(.subheadline)
                            .foregroundStyle(BodyMeasurementStyle.muted)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .review(let review):
                    BodyMeasurementReviewForm(review: review, fileName: session.fileName) { model.save(review) }
                case .sameDay(let review, let proposed, let existing):
                    sameDay(review, proposed: proposed, existing: existing)
                case .duplicate(let existing):
                    duplicate(existing)
                case .failure(let message):
                    failure(message)
                }
            }
            .background(BodyMeasurementStyle.canvas)
            .foregroundStyle(BodyMeasurementStyle.ink)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if case .sameDay(let review, _, _) = session.phase {
                        Button("Назад") { returnToReview(review) }
                    } else {
                        Button("Отмена") { model.closeImport() }
                            .accessibilityIdentifier("body.cancelImport")
                    }
                }
            }
        }
        .tint(.lifestyleAccent)
    }

    private var title: String {
        switch session.phase {
        case .review: "Проверьте результаты"
        case .sameDay: "Проверьте совпадение"
        default: "Импорт PDF"
        }
    }

    private func duplicate(_ measurement: BodyMeasurement) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    Image(systemName: "clock.arrow.circlepath")
                        .foregroundStyle(BodyMeasurementStyle.lime)
                        .padding(10)
                        .background(.white.opacity(0.13), in: RoundedRectangle(cornerRadius: 10))
                    Text("Этот отчёт уже добавлен").font(.title2.bold())
                    Text("Откройте сохранённый замер.").font(.subheadline)
                        .foregroundStyle(BodyMeasurementStyle.heroMuted)
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(.white)
                .background(BodyMeasurementStyle.hero, in: RoundedRectangle(cornerRadius: 20))

                VStack(alignment: .leading, spacing: 7) {
                    Text("Сохранённый замер").font(.footnote).foregroundStyle(BodyMeasurementStyle.muted)
                    Text(BodyMeasurementFormat.dateAndTime(measurement.date)).font(.headline)
                    Divider()
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 16) { quickMetrics(measurement) }
                        VStack(alignment: .leading, spacing: 8) { quickMetrics(measurement) }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .bodyMeasurementCard()
            }
            .padding(20)
        }
        .bodyImportFooter {
            BodyImportPrimaryButton("Открыть замер") { model.openAfterImport(measurement) }
                .accessibilityIdentifier("body.openDuplicate")
            Button("Выбрать другой PDF") { model.closeImport(then: .choosePDF) }
        }
    }

    private func sameDay(_ review: BodyMeasurementReview, proposed: BodyMeasurement, existing: [BodyMeasurement]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Замер за эту дату уже есть.").font(.title3.bold())
                Text(BodyMeasurementFormat.day(proposed.date)).font(.subheadline).foregroundStyle(BodyMeasurementStyle.muted)
                ForEach(existing) { saved in
                    comparison(proposed: proposed, saved: saved)
                }
                Label("Если PDF относится к другому замеру, его можно сохранить отдельно.", systemImage: "info.circle")
                    .font(.subheadline)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(BodyMeasurementStyle.softAccent, in: RoundedRectangle(cornerRadius: 14))
                if let error = review.saveError { BodyImportWarning(title: "Не удалось сохранить замер", message: error) }
            }
            .padding(20)
        }
        .bodyImportFooter {
            BodyImportPrimaryButton("Сохранить отдельно") { model.save(review, allowSameDay: true) }
                .accessibilityIdentifier("body.saveSeparately")
            Button("Отменить импорт") { model.closeImport() }
        }
    }

    private func returnToReview(_ review: BodyMeasurementReview) {
        review.saveError = nil
        session.phase = .review(review)
    }

    @ViewBuilder
    private func quickMetrics(_ measurement: BodyMeasurement) -> some View {
        ForEach([BodyMeasurementMetric.weight, .muscles, .bodyFatPercentage], id: \.self) { metric in
            VStack(alignment: .leading, spacing: 4) {
                Text(metric.title).font(.caption).foregroundStyle(BodyMeasurementStyle.muted)
                Text(BodyMeasurementFormat.value(measurement.metrics[metric])).font(.subheadline.bold()).monospacedDigit()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func comparison(proposed: BodyMeasurement, saved: BodyMeasurement) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
            GridRow {
                comparisonCell("Показатель")
                comparisonHeading("Сохранённый", date: saved.date)
                comparisonHeading("Новый", date: proposed.date)
                    .background(BodyMeasurementStyle.softAccent)
            }
            ForEach([BodyMeasurementMetric.weight, .muscles, .bodyFatPercentage, .water], id: \.self) { metric in
                Rectangle().fill(BodyMeasurementStyle.rule).frame(height: 1)
                    .gridCellColumns(3)
                GridRow {
                    comparisonCell(metric.title)
                    comparisonCell(BodyMeasurementFormat.value(saved.metrics[metric]))
                    comparisonCell(BodyMeasurementFormat.value(proposed.metrics[metric]))
                        .foregroundStyle(Color.lifestyleAccent)
                        .background(BodyMeasurementStyle.softAccent)
                }
            }
        }
        .bodyMeasurementCard()
    }

    private func comparisonHeading(_ title: String, date: BodyMeasurementDate) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
            if let time = BodyMeasurementFormat.clock(date) { Text(time).foregroundStyle(BodyMeasurementStyle.muted) }
        }
        .font(.caption.weight(.semibold))
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func comparisonCell(_ text: String) -> some View {
        Text(text)
            .font(.footnote.weight(.semibold))
            .monospacedDigit()
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func failure(_ message: String) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 16) {
                    BodyMeasurementBadge(symbol: "exclamationmark.triangle")
                    Text("Не удалось прочитать PDF").font(.title2.bold())
                    Text(message).font(.subheadline).foregroundStyle(BodyMeasurementStyle.muted)
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .bodyMeasurementCard()
                if session.fileName != nil {
                    BodyReportSourceCard(fileName: session.fileName)
                }
            }
            .padding(20)
        }
        .bodyImportFooter {
            BodyImportPrimaryButton("Выбрать другой PDF") { model.closeImport(then: .choosePDF) }
                .accessibilityIdentifier("body.chooseAnotherPDF")
            Button("Закрыть") { model.closeImport() }
        }
    }
}

private struct BodyImportPrimaryButton: View {
    let title: String
    let action: () -> Void

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 34)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.roundedRectangle(radius: 13))
    }
}

private extension View {
    func bodyImportActionLabel() -> some View {
        font(.footnote.weight(.semibold))
            .foregroundStyle(Color.lifestyleAccent)
            .multilineTextAlignment(.center)
            .padding(10)
            .background(BodyMeasurementStyle.softAccent, in: RoundedRectangle(cornerRadius: 10))
    }

    func bodyImportFooter<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 8, content: content)
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .background(BodyMeasurementStyle.surface)
                .overlay(alignment: .top) { Rectangle().fill(BodyMeasurementStyle.rule).frame(height: 1) }
        }
    }
}

private struct BodyImportWarning: View {
    let title: String
    let message: String
    var messageIdentifier = "body.importWarning"

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline.bold())
                Text(message).font(.footnote).foregroundStyle(BodyMeasurementStyle.muted)
                    .accessibilityIdentifier(messageIdentifier)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } icon: {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
        }
        .padding(14)
        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))
    }
}

private struct BodyReportSourceCard: View {
    let fileName: String?
    var showOriginal: (() -> Void)?

    var body: some View {
        HStack(spacing: 10) {
            BodyMeasurementBadge(symbol: "doc.text")
            VStack(alignment: .leading, spacing: 3) {
                Text("Отчёт InBody").font(.subheadline.weight(.semibold))
                if let fileName {
                    Text(fileName).font(.caption).foregroundStyle(BodyMeasurementStyle.muted)
                        .lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer(minLength: 4)
            if let showOriginal {
                Button(action: showOriginal) { Text("Оригинал").bodyImportActionLabel() }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Оригинал PDF")
                    .accessibilityIdentifier("body.reviewOriginal")
            }
        }
        .padding(12)
        .bodyMeasurementCard()
    }
}

private struct BodyMeasurementReviewForm: View {
    let review: BodyMeasurementReview
    let fileName: String?
    let save: () -> Void
    @State private var activeField: BodyMeasurementFieldKey?
    @State private var isEditingDate = false
    @State private var preview: BodyPDFPreview?
    @State private var previewFailed = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                Text("Черновик замера").font(.subheadline).foregroundStyle(BodyMeasurementStyle.muted)
                BodyReportSourceCard(fileName: fileName) {
                    do { preview = try BodyPDFPreview(review.originalPDF) } catch { previewFailed = true }
                }
                Button { isEditingDate = true } label: {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Дата замера").font(.caption).foregroundStyle(BodyMeasurementStyle.muted)
                            Text(review.date.map(BodyMeasurementFormat.day) ?? "Дата неизвестна")
                                .font(.headline)
                                .foregroundStyle(review.date == nil ? Color.orange : BodyMeasurementStyle.ink)
                            if let date = review.date, let time = BodyMeasurementFormat.clock(date) {
                                Text("Время \(time)").font(.caption).foregroundStyle(BodyMeasurementStyle.muted)
                            }
                        }
                        Spacer()
                        Text(review.date == nil ? "Указать дату" : "Изменить")
                            .bodyImportActionLabel()
                    }
                    .padding(12)
                    .bodyMeasurementCard()
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("body.reviewDate")

                if let error = review.saveError {
                    BodyImportWarning(title: "Сохранение", message: error, messageIdentifier: "body.saveError")
                }
                if let field = review.groups.lazy.flatMap(\.fields).first(where: review.needsReview) {
                    VStack(alignment: .leading, spacing: 8) {
                        BodyImportWarning(title: "Нужно проверить значение", message: field.title)
                        Button("Уточнить") { activeField = field }
                            .font(.subheadline.weight(.semibold))
                            .padding(.leading, 14)
                    }
                }
                ForEach(review.groups) { group in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(group.title).font(.title3.bold()).accessibilityAddTraits(.isHeader)
                        VStack(spacing: 0) {
                            ForEach(group.fields) { field in
                                fieldRow(field)
                                if field != group.fields.last {
                                    Rectangle().fill(BodyMeasurementStyle.rule).frame(height: 1).padding(.horizontal, 12)
                                }
                            }
                        }
                        .bodyMeasurementCard()
                    }
                    .padding(.top, 8)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Готово", action: save)
                    .disabled((try? review.confirmedMeasurement()) == nil)
                    .accessibilityIdentifier("body.saveMeasurement")
            }
        }
        .navigationDestination(item: $activeField) { field in
            if let source = review.source(for: field) {
                BodyValueEditor(field: field, candidates: source.candidates, current: review.reading(for: field),
                                originalPDF: review.originalPDF, fileName: fileName) {
                    review.update(field, to: $0)
                }
            }
        }
        .navigationDestination(isPresented: $isEditingDate) {
            BodyDateEditor(current: review.date) {
                review.date = $0
                review.saveError = nil
            }
        }
        .sheet(item: $preview) { BodyPDFPreviewScreen(preview: $0) }
        .alert("Не удалось открыть оригинал", isPresented: $previewFailed) {
            Button("Понятно", role: .cancel) {}
        }
    }

    @ViewBuilder
    private func fieldRow(_ field: BodyMeasurementFieldKey) -> some View {
        let needsReview = review.needsReview(field)
        let value = BodyMeasurementFormat.value(review.reading(for: field))
        let editable = review.source(for: field) != nil
        let row = HStack(spacing: 8) {
            Text(field.title).foregroundStyle(BodyMeasurementStyle.ink)
            Spacer(minLength: 4)
            Text(needsReview ? "Уточнить" : value)
                .fontWeight(.semibold)
                .foregroundStyle(needsReview ? Color.orange : BodyMeasurementStyle.ink)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
            if editable {
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(BodyMeasurementStyle.muted)
            }
        }
        .font(.subheadline)
        .padding(12)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        if editable {
            Button { activeField = field } label: { row }.buttonStyle(.plain)
        } else {
            row
        }
    }
}

private struct BodyDateEditor: View {
    private let current: BodyMeasurementDate?
    private let apply: (BodyMeasurementDate) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Date

    init(current: BodyMeasurementDate?, apply: @escaping (BodyMeasurementDate) -> Void) {
        self.current = current
        self.apply = apply
        _selected = State(initialValue: current.flatMap(BodyMeasurementFormat.calendarDate) ?? .now)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                DatePicker("Дата замера", selection: $selected, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                Text("Сверьте дату с оригиналом PDF.")
                    .font(.footnote).foregroundStyle(BodyMeasurementStyle.muted)
            }
            .padding(16)
            .bodyMeasurementCard()
            .padding(20)
        }
        .background(BodyMeasurementStyle.canvas)
        .navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Готово") {
                let pieces = BodyMeasurementFormat.calendar.dateComponents([.year, .month, .day], from: selected)
                guard let year = pieces.year, let month = pieces.month, let day = pieces.day,
                      let date = BodyMeasurementDate(year: year, month: month, day: day, time: current?.time) else { return }
                apply(date)
                dismiss()
            } }
        }
        .environment(\.calendar, BodyMeasurementFormat.calendar)
        .environment(\.timeZone, .gmt)
        .environment(\.locale, Locale(identifier: "ru_RU"))
        .navigationTitle("Дата замера")
    }
}

private struct BodyValueEditor: View {
    let field: BodyMeasurementFieldKey
    let candidates: [BodyMeasurementReading]
    let originalPDF: Data
    let fileName: String?
    let apply: (BodyMeasurementReading?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var original: BodyMeasurementReading?
    @State private var value: String
    @State private var preview: BodyPDFPreview?
    @State private var previewFailed = false

    init(field: BodyMeasurementFieldKey, candidates: [BodyMeasurementReading], current: BodyMeasurementReading?,
         originalPDF: Data, fileName: String?,
         apply: @escaping (BodyMeasurementReading?) -> Void) {
        self.field = field
        self.candidates = candidates
        self.originalPDF = originalPDF
        self.fileName = fileName
        self.apply = apply
        let template = current ?? (candidates.count == 1 ? candidates.first : nil)
        _original = State(initialValue: template)
        _value = State(initialValue: current.map { BodyMeasurementFormat.number($0, grouped: false) } ?? "")
    }

    private var corrected: BodyMeasurementReading? { original.flatMap { field.corrected(value, basedOn: $0) } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Сверьте с оригиналом").font(.headline)
                    ForEach(candidates.indices, id: \.self) { index in
                        let candidate = candidates[index]
                        let selected = original == candidate
                        Button {
                            original = candidate
                            value = BodyMeasurementFormat.number(candidate, grouped: false)
                        } label: {
                            HStack {
                                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                                    .foregroundStyle(Color.lifestyleAccent)
                                Text(BodyMeasurementFormat.value(candidate)).font(.subheadline.bold()).monospacedDigit()
                                Spacer()
                                if selected { Text("Выбрано").font(.caption).foregroundStyle(Color.lifestyleAccent) }
                            }
                            .padding(10)
                            .background(selected ? BodyMeasurementStyle.softAccent : .clear,
                                        in: RoundedRectangle(cornerRadius: 9))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(candidate.sourceLabel), \(BodyMeasurementFormat.value(candidate))")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .bodyMeasurementCard()
                BodyReportSourceCard(fileName: fileName) {
                    do { preview = try BodyPDFPreview(originalPDF) } catch { previewFailed = true }
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Значение в черновике").font(.subheadline.weight(.semibold))
                    HStack {
                        TextField("Введите число", text: $value)
                            .keyboardType(.numbersAndPunctuation)
                            .disabled(original == nil)
                            .font(.title3.bold())
                        if let original {
                            Text(original.unit.abbreviation).font(.footnote).foregroundStyle(BodyMeasurementStyle.muted)
                        }
                    }
                    .padding(10)
                    .background(BodyMeasurementStyle.softAccent, in: RoundedRectangle(cornerRadius: 9))
                    if original == nil {
                        Text("Выберите значение из отчёта, чтобы сохранить его единицу.")
                            .font(.footnote).foregroundStyle(BodyMeasurementStyle.muted)
                    }
                }
                .padding(16)
                .bodyMeasurementCard()
            }
            .padding(20)
        }
        .background(BodyMeasurementStyle.canvas)
        .navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Готово") { apply(corrected); dismiss() }.disabled(corrected == nil)
            }
            ToolbarItem(placement: .secondaryAction) {
                Button("Оставить пустым") { apply(nil); dismiss() }
            }
        }
        .sheet(item: $preview) { BodyPDFPreviewScreen(preview: $0) }
        .alert("Не удалось открыть оригинал", isPresented: $previewFailed) {
            Button("Понятно", role: .cancel) {}
        }
        .navigationTitle(field.title)
    }
}

struct BodyPDFPreview: Identifiable {
    let id = UUID()
    let document: PDFDocument

    init(_ data: Data) throws { document = try InBodyPDFSource.open(data) }
}

struct BodyPDFPreviewScreen: View {
    let preview: BodyPDFPreview
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            OriginalPDFView(document: preview.document)
                .accessibilityIdentifier("body.pdfPreview")
                .navigationTitle("Оригинал PDF")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Закрыть") { dismiss() }
                            .accessibilityIdentifier("body.closeOriginal")
                    }
                }
        }
    }
}

private struct OriginalPDFView: UIViewRepresentable {
    let document: PDFDocument

    final class Coordinator: NSObject, PDFViewDelegate {
        // This preview remains local even when an imported report contains external links.
        func pdfViewWillClick(onLink sender: PDFView, with url: URL) {}
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.delegate = context.coordinator
        view.autoScales = true
        view.document = document
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        if view.document !== document { view.document = document }
    }
}
