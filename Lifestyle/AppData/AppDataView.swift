import SwiftUI
import CoreTransferable
import UniformTypeIdentifiers

private struct BackupTransfer: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .data) { SentTransferredFile($0.url) }
            .suggestedFileName { _ in "Lifestyle.lifestylebackup" }
    }
}

struct AppDataView: View {
    let controller: AppDataController
    @Environment(\.dismiss) private var dismiss
    @State private var showExport = false
    @State private var showImport = false
    @State private var confirmRestore = false
    @State private var confirmDelete = false
    @State private var before = Date()
    @State private var deleteBody = false
    @State private var deleteEntries = true
    @State private var deletion: (Set<UUID>, Set<UUID>)?
    @State private var usage: Int64?
    @State private var bodyBytes: Int64?
    @State private var nutritionBytes: Int64?
    @State private var serviceBytes: Int64?
    @State private var issue: String?
    private var transfer: BackupTransfer? { controller.preparedExport.map { BackupTransfer(url: $0) } }
    var body: some View {
        Form {
            Section("Все данные Lifestyle") {
                if let usage { LabeledContent("Занято", value: "\(ByteCountFormatter.string(fromByteCount: usage, countStyle: .decimal)) из 1 ГБ") }
                else { Text("Размер пока недоступен") }
                DisclosureGroup("Подробнее о месте") {
                    LabeledContent("Состав тела", value: size(bodyBytes))
                    LabeledContent("Питание", value: size(nutritionBytes))
                    LabeledContent("Служебные и временные файлы", value: size(serviceBytes))
                    Text("Общий предел — 1 000 000 000 байт, включая оригиналы PDF и временные файлы. История автоматически не удаляется. Отдельного кэша сейчас нет.").font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Резервная копия всех данных") {
                Button("Сохранить копию в «Файлы»") { export(insurance: false) }.disabled(controller.preview != nil)
                Button("Выбрать копию для восстановления") { showImport = true }.disabled(controller.preview != nil)
                Text("Питание, состав тела и исходные PDF сохраняются вместе. Имена и другие сведения внутри оригиналов PDF остаются в них. Файл без пароля и шифрования содержит только данные приложения.").font(.callout)
                if let last = controller.nutrition?.preferences.lastExport { LabeledContent("Последний экспорт", value: Self.date(last)) }
                Text("Незаменимые данные включены в системное резервирование iOS. Его настройка и состояние доступны в настройках устройства; приложение не подтверждает завершение системной копии.").font(.caption).foregroundStyle(.secondary)
            }
            if let preview = controller.preview {
                Section("Предпросмотр копии") {
                    LabeledContent("Создана", value: Self.date(preview.header.createdAt))
                    LabeledContent("Замеры", value: "\(preview.measurements)")
                    LabeledContent("Записи питания", value: "\(preview.entries)")
                    LabeledContent("Продукты", value: "\(preview.products)")
                    LabeledContent("Рецепты", value: "\(preview.recipes)")
                    LabeledContent("Порции и упаковки", value: "\(preview.servings)")
                    LabeledContent("Версии целей", value: "\(preview.goals)")
                    LabeledContent("Черновики", value: "\(preview.drafts)")
                    if let first = preview.firstDay, let last = preview.lastDay { Text("Период: \(NutritionDay.title(first)) — \(NutritionDay.title(last))") }
                    Text("Восстановление полностью заменит данные всех модулей. Сначала сохраните страховочную копию текущего состояния.").foregroundStyle(.orange)
                    Button(controller.insuranceVerified ? "Страховочная копия проверена" : "Сохранить страховочную копию") { export(insurance: true) }.disabled(controller.insuranceVerified)
                    Button("Заменить все данные", role: .destructive) { confirmRestore = true }.disabled(!controller.insuranceVerified)
                    Button("Отменить восстановление", role: .cancel) { controller.cancelPreview(); refresh() }
                }
            } else {
                Section("Удаление старых записей") {
                    DatePicker("Раньше даты", selection: $before, displayedComponents: .date)
                    Toggle("Дневник питания", isOn: $deleteEntries)
                    Toggle("Замеры и их PDF", isOn: $deleteBody)
                    Text("Продукты, рецепты, порции и цели сохранятся. Удаление выполняется только после просмотра количества и подтверждения.").font(.caption).foregroundStyle(.secondary)
                    Button("Посмотреть, что удалить", role: .destructive) {
                        do {
                            deletion = try controller.deletionPreview(before: NutritionDay.key(before, zone: "Europe/Moscow"), body: deleteBody, entries: deleteEntries)
                            confirmDelete = true
                        } catch { issue = nutritionMessage(error) }
                    }.disabled(!deleteBody && !deleteEntries)
                }
            }
            if controller.busy { ProgressView("Обрабатываем данные…") }
            if let message = issue ?? controller.message { Section { Text(message).foregroundStyle(.secondary) } }
        }
        .disabled(controller.busy)
        .navigationTitle("Данные приложения")
        .navigationBarBackButtonHidden(controller.isMaintaining)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Готово") {
            controller.cleanupExport(); controller.cancelPreview(); dismiss()
        }.disabled(controller.busy) } }
        .interactiveDismissDisabled(controller.isMaintaining)
        .task { refresh() }
        .fileImporter(isPresented: $showImport, allowedContentTypes: [.data]) { result in
            switch result {
            case .success(let url): Task { await controller.inspect(url); refresh() }
            case .failure: issue = "Не удалось выбрать файл. Данные не изменены."
            }
        }
        .fileExporter(isPresented: $showExport, item: transfer, defaultFilename: controller.preparedExport?.lastPathComponent ?? "Lifestyle.lifestylebackup") { result in
            do {
                switch result { case .success(let url): try controller.exported(to: url); case .failure: throw NutritionError.invalid("Файл не сохранён. Повторите экспорт.") }
                issue = nil
            } catch { issue = nutritionMessage(error); controller.cleanupExport() }
            refresh()
        } onCancellation: { controller.cleanupExport(); refresh() }
        .confirmationDialog("Полностью заменить данные приложения?", isPresented: $confirmRestore, titleVisibility: .visible) {
            Button("Заменить все данные", role: .destructive) { controller.restore(); finishOperation() }
            Button("Отмена", role: .cancel) {}
        } message: { Text("Текущие записи всех модулей будут заменены содержимым проверенной копии. Страховочная копия останется в «Файлах».") }
        .confirmationDialog("Удалить выбранную историю?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Удалить записи", role: .destructive) {
                if let deletion { controller.deleteHistory(bodyIDs: deletion.0, entryIDs: deletion.1); finishOperation() }
            }.disabled(deletion?.0.isEmpty != false && deletion?.1.isEmpty != false)
            Button("Отмена", role: .cancel) {}
        } message: { Text("Замеры с PDF: \(deletion?.0.count ?? 0). Записи питания: \(deletion?.1.count ?? 0). Перед удалением можно отменить действие и сохранить резервную копию.") }
    }
    private func export(insurance: Bool) { issue = nil; Task { await controller.prepareExport(insurance: insurance); refresh(); showExport = controller.preparedExport != nil } }
    private func refresh() {
        usage = try? controller.budget.used()
        bodyBytes = try? AppStorageBudget.bytes(at: controller.paths.body.deletingLastPathComponent())
        nutritionBytes = try? AppStorageBudget.bytes(at: controller.paths.nutrition.deletingLastPathComponent())
        serviceBytes = try? AppStorageBudget.bytes(at: controller.paths.operations)
    }
    private func size(_ bytes: Int64?) -> String { bytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .decimal) } ?? "Размер неизвестен" }
    private func finishOperation() { refresh(); if controller.maintenanceFailed { dismiss() } }
    private static func date(_ value: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "ru_RU"); f.timeZone = TimeZone(identifier: "Europe/Moscow"); f.dateFormat = "d MMMM yyyy 'г. в' HH:mm:ss 'МСК'"; return f.string(from: value)
    }
}
