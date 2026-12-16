import SwiftUI

struct NutritionActiveEnergyView: View {
    let day: String
    let zone: String
    let model: NutritionModel

    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("nutrition.activeEnergy.enabled") private var enabled = false
    @AppStorage("nutrition.activeEnergy.source") private var sourceID = ""
    @State private var reader = NutritionActiveEnergyReader()
    @State private var result: (Selection, NutritionActiveEnergyReading)?
    @State private var failedSelection: Selection?
    @State private var refresh = 0
    @State private var requestingAccess = false
    @State private var authorizationError = false

    private struct Selection: Equatable {
        let day: String
        let zone: String
        let sourceID: String
    }

    private struct Request: Equatable {
        let selection: Selection
        let enabled: Bool
        let refresh: Int
    }

    private var request: Request {
        Request(selection: Selection(day: day, zone: zone, sourceID: sourceID), enabled: enabled, refresh: refresh)
    }

    var body: some View {
        List {
            Section(NutritionDay.title(day)) {
                if !NutritionActiveEnergyReader.isAvailable {
                    Text("Apple Health недоступно на этом устройстве.")
                } else if enabled {
                    energyRows
                } else {
                    Text("Lifestyle может показать активные калории из Apple Health за выбранный день. Для просмотра выберите один источник данных.")
                    Button("Подключить Apple Health") { Task { await connect() } }
                        .disabled(requestingAccess)
                    if authorizationError {
                        Text("Не удалось подключиться к Apple Health. Попробуйте ещё раз.").foregroundStyle(.secondary)
                    }
                }
            }
            if enabled {
                Section {
                    Button("Обновить", systemImage: "arrow.clockwise") { refresh += 1 }
                    NavigationLink("Поправка по активности") { NutritionActivitySettingsView(model: model) }
                    Button("Отключить чтение в Lifestyle", role: .destructive) {
                        enabled = false
                        sourceID = ""
                        result = nil
                        failedSelection = nil
                    }
                } footer: {
                    Text("Системный доступ можно изменить в приложении «Здоровье». Поправка к цели включается отдельно.")
                }
            }
        }
        .navigationTitle("Активная энергия")
        .task(id: request) { [request] in await load(request) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, enabled { refresh += 1 }
        }
    }

    @ViewBuilder
    private var energyRows: some View {
        if NutritionActiveEnergyWindow(day: day, zone: zone, now: Date()) == nil {
            Text("За выбранный день пока нет данных.").foregroundStyle(.secondary)
        } else if let result, result.0 == request.selection {
            let reading = result.1
            if !reading.sources.isEmpty {
                Picker("Источник", selection: $sourceID) {
                    Text(reading.sources.count == 1 ? "Автоматически · \(reading.sources[0].name)" : "Автоматически").tag("")
                    if !sourceID.isEmpty, !reading.sources.contains(where: { $0.id == sourceID }) {
                        Text("Источник недоступен").tag(sourceID)
                    }
                    ForEach(reading.sources) { source in
                        Text(source.name).tag(source.id)
                    }
                }
            }
            if let value = reading.kilocalories {
                LabeledContent("Активные калории", value: "\(NutritionNumber.string(value)) ккал")
            } else if sourceID.isEmpty, reading.sources.count > 1 {
                Text("Выберите источник активных калорий.").foregroundStyle(.secondary)
            } else {
                Text("Нет доступных данных за выбранный день. Проверьте записи и доступ Lifestyle в Apple Health.")
                    .foregroundStyle(.secondary)
            }
            let window = reading.window
            if window.isReadable {
                Text("Период: \(time(window.start)) – \(window.isPartial ? time(window.end) : "24:00")\(window.isPartial ? " · неполный день" : "")")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if window.hasLimitedHistory {
                Text("В Apple Health ограничен период доступной истории.").font(.footnote).foregroundStyle(.secondary)
            }
            Text("Обновлено: \(time(reading.updatedAt))")
                .font(.footnote).foregroundStyle(.secondary)
            if failedSelection == request.selection {
                Text("Обновить данные не удалось. Показаны предыдущие данные.").foregroundStyle(.secondary)
            }
        } else if failedSelection == request.selection {
            Text("Не удалось прочитать данные Apple Health. Попробуйте обновить.").foregroundStyle(.secondary)
        } else {
            ProgressView("Чтение Apple Health")
        }
    }

    private func time(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.timeZone = TimeZone(identifier: zone)
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    private func connect() async {
        requestingAccess = true
        authorizationError = false
        defer { requestingAccess = false }
        do {
            try await reader.requestReadAccess()
            enabled = true
        } catch {
            authorizationError = true
        }
    }

    private func load(_ request: Request) async {
        guard request.enabled, NutritionActiveEnergyReader.isAvailable,
              let window = NutritionActiveEnergyWindow(day: request.selection.day, zone: request.selection.zone, now: Date()) else { return }
        do {
            let reading = try await reader.read(window: window, source: NutritionActiveEnergySelection(preferredSourceID: request.selection.sourceID))
            try Task.checkCancellation()
            guard request == self.request else { return }
            result = (request.selection, reading)
            failedSelection = nil
        } catch {
            guard !Task.isCancelled, request == self.request else { return }
            failedSelection = request.selection
        }
    }
}
