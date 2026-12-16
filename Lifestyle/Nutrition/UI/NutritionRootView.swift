import SwiftUI

enum NutritionPresentation: Identifiable {
    case add(String, Meal), entry(EntryEditorDraft), food(FoodEditorDraft), goal(GoalEditorDraft), library, settings, data
    var id: String {
        switch self {
        case .add(let day, let meal): "add\(day)\(meal.rawValue)"
        case .entry(let d): d.id.uuidString
        case .food(let d): d.id.uuidString
        case .goal(let d): d.id.uuidString
        case .library: "library"
        case .settings: "settings"
        case .data: "data"
        }
    }
}
struct LifestyleRootView: View {
    @State private var data = AppDataController()
    @State private var tab = 0
    @State private var presentation: NutritionPresentation?
    var body: some View {
        ZStack {
            if data.maintenanceFailed {
                ContentUnavailableView {
                    Label("Данные временно недоступны", systemImage: "externaldrive.badge.exclamationmark")
                } description: { Text(data.message ?? "Повторите завершение операции.") }
                actions: { Button("Повторить восстановление", action: data.retryRecovery) }
            } else if let model = data.nutrition {
                TabView(selection: $tab) {
                    Tab("Питание", systemImage: "fork.knife", value: 0) {
                        NavigationStack { NutritionRootView(model: model, data: data, presentation: $presentation) }
                    }
                    Tab("Состав тела", systemImage: "figure.stand", value: 1) {
                        NavigationStack {
                            BodyCompositionView(model: data.bodyMeasurements)
                                .toolbar { ToolbarItem(placement: .secondaryAction) {
                                    Button("Данные приложения", systemImage: "externaldrive") { presentation = .data }
                                } }
                        }
                    }
                }
                .id(data.generation)
                .disabled(data.isMaintaining)
            } else { ProgressView("Открываем данные…") }
        }
        .tint(.lifestyleAccent)
        .task { data.start() }
        .sheet(item: $presentation) { item in
            NavigationStack {
                if let model = data.nutrition {
                    switch item {
                    case .add(let day, let meal): FoodPickerView(model: model, day: day, meal: meal) { presentation = nil }
                    case .entry(let draft): PortionEditorView(model: model, seed: draft) { presentation = nil }
                    case .food(let draft): FoodEditorView(model: model, seed: draft)
                    case .goal(let draft): GoalEditorView(model: model, measurements: data.bodyMeasurements.measurements, seed: draft)
                    case .library: FoodLibraryView(model: model)
                    case .settings: NutritionSettingsView(model: model, measurements: data.bodyMeasurements.measurements, dataController: data)
                    case .data: AppDataView(controller: data)
                    }
                } else { ProgressView("Переключаем данные…") }
            }.tint(.lifestyleAccent)
        }
    }
}

extension Color {
    static var lifestyleAccent: Color { Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.46, green: 0.81, blue: 0.82, alpha: 1) : UIColor(red: 0.03, green: 0.40, blue: 0.43, alpha: 1) }) }
    static let lifestyleHero = Color(red: 0.07, green: 0.24, blue: 0.29)
}
extension View {
    func lifestyleCard() -> some View {
        self.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
    }
}
func nutritionMessage(_ error: Error) -> String {
    error is NutritionError ? error.localizedDescription : "Не удалось сохранить данные. Введённые поля остаются в форме; попробуйте ещё раз."
}
struct PrimaryNutritionButton: View {
    let title: String
    let action: () -> Void
    var body: some View {
        Button(title, action: action).font(.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
            .buttonStyle(.borderedProminent)
    }
}
struct NutrientValuesView: View {
    let values: Nutrients
    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 8) {
            GridRow { Text("Калории"); Spacer(); Text("\(NutritionNumber.string(values.calories)) ккал").monospacedDigit() }
            ForEach(Nutrient.allCases) { n in
                GridRow { Text(n.title); Spacer(); Text("\(NutritionNumber.string(values[n])) г").monospacedDigit() }
            }
        }.font(.subheadline)
    }
}

struct NutritionRootView: View {
    let model: NutritionModel
    let data: AppDataController
    @Binding var presentation: NutritionPresentation?
    @State private var day: String
    @State private var showCalendar = false
    @State private var stopSuggestions = false
    @State private var message: String?
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("nutrition.activeEnergy.enabled") private var healthEnabled = false
    @AppStorage("nutrition.activeEnergy.source") private var sourceID = ""
    @State private var activityReader = NutritionActiveEnergyReader()
    @State private var activityReading: (ActivityRequest, NutritionActiveEnergyReading)?
    @State private var showActivitySettings = false

    private struct ActivityRequest: Equatable {
        let day: String
        let zone: String
        let sourceID: String
        let enabled: Bool
    }
    init(model: NutritionModel, data: AppDataController, presentation: Binding<NutritionPresentation?>) {
        self.model = model; self.data = data; _presentation = presentation
        _day = State(initialValue: NutritionDay.key(Date(), zone: model.preferences.timeZoneID))
    }
    private var entries: [FoodEntry] { model.dayEntries(day) }
    private var goal: GoalVersion? { model.goal(on: day) }
    private var activityRequest: ActivityRequest {
        ActivityRequest(day: day, zone: model.zone(on: day), sourceID: sourceID, enabled: healthEnabled && scenePhase == .active)
    }
    private var activeCalories: Decimal? {
        guard let (request, reading) = activityReading, request == activityRequest else { return nil }
        return reading.kilocalories
    }
    private var balance: NutritionCalorieBalance {
        NutritionCalorieBalance(base: try? goal?.calories(), eaten: known, missingEntries: missing, active: activeCalories,
                                includesActivity: model.preferences.includeActiveCalories == true)
    }
    private var macroTarget: MacroResult? {
        guard let target = balance.target else { return nil }
        return try? goal?.macros?.calculate(calories: target, weight: goal?.inputs.weight)
    }
    private var known: Decimal { entries.compactMap(\.nutrients.calories).reduce(0, +) }
    private var missing: Int { entries.filter { $0.nutrients.calories == nil }.count }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Button("Предыдущий день", systemImage: "chevron.left") { changeDay(-1) }.labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                    Spacer()
                    Button(NutritionDay.title(day), systemImage: "calendar") { showCalendar = true }.font(.subheadline.weight(.semibold))
                    Spacer()
                    Button("Следующий день", systemImage: "chevron.right") { changeDay(1) }.labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                }
                .padding(.horizontal, 6).background(.teal.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
                summary
                if let message { Text(message).foregroundStyle(.orange).accessibilityIdentifier("nutrition.error") }
                if !model.drafts.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Несохранённые черновики").font(.headline)
                        ForEach(model.drafts.sorted { $0.updatedAt > $1.updatedAt }) { d in
                            HStack {
                                Button("Продолжить: \(draftTitle(d.kind))") { resume(d) }
                                Spacer()
                                Button("Удалить черновик", systemImage: "trash") { perform { try model.removeDraft(d.id) } }.labelStyle(.iconOnly)
                            }.frame(minHeight: 44)
                        }
                    }.lifestyleCard()
                }
                Text("Приёмы пищи").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                ForEach(Meal.allCases) { meal in
                    let items = model.dayEntries(day, meal: meal)
                    HStack {
                        NavigationLink { MealView(model: model, day: day, meal: meal, presentation: $presentation) } label: {
                            HStack {
                                Image(systemName: "fork.knife").foregroundStyle(Color.lifestyleAccent).padding(10).background(.teal.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(meal.title).font(.headline)
                                    Text(items.isEmpty ? "Нет записей" : "Записей: \(items.count)").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if !items.isEmpty { Text("\(NutritionNumber.string(Nutrients.sum(items.map(\.nutrients)).calories)) ккал").font(.subheadline).monospacedDigit() }
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityIdentifier("nutrition.meal.\(meal.rawValue)")
                        Button { presentation = .add(day, meal) } label: { Image(systemName: "plus").frame(width: 44, height: 44).background(.teal.opacity(0.08), in: Circle()) }
                            .accessibilityLabel("Добавить еду в \(meal.title.lowercased())").accessibilityIdentifier("nutrition.add.\(meal.rawValue)")
                    }.lifestyleCard()
                }
                if let m = model.proposedMeasurement(in: data.bodyMeasurements.measurements) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Есть данные замера").font(.headline)
                        Text("\(BodyMeasurementFormat.dateAndTime(m.date)) · \(BodyMeasurementFormat.value(m.metrics[.weight]))").font(.subheadline)
                        Toggle("Больше не предлагать", isOn: $stopSuggestions)
                        Button("Взять в черновик цели") {
                            perform {
                                try model.handleMeasurement(m, stop: stopSuggestions)
                                var d = goalDraft(); d.take(m); presentation = .goal(d)
                            }
                        }
                        Button("Не сейчас") { perform { try model.handleMeasurement(m, stop: stopSuggestions) } }
                    }.lifestyleCard()
                }
                Button("Моя еда") { presentation = .library }.buttonStyle(.bordered).frame(maxWidth: .infinity)
            }.padding(20)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Питание").accessibilityIdentifier("nutrition.diary")
        .toolbar { ToolbarItem(placement: .primaryAction) {
            Menu("Действия питания", systemImage: "ellipsis.circle") {
                Button("Цели питания") { presentation = .goal(goalDraft()) }
                Button("Поправка по активности") { showActivitySettings = true }
                Button("Моя еда") { presentation = .library }
                Button("Настройки питания") { presentation = .settings }
                Button("Сегодня") { day = NutritionDay.key(Date(), zone: model.preferences.timeZoneID) }
            }
        } }
        .task(id: activityRequest) { [activityRequest] in await updateActivity(activityRequest) }
        .sheet(isPresented: $showActivitySettings) {
            NavigationStack {
                NutritionActivitySettingsView(model: model)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { showActivitySettings = false } } }
            }
        }
        .sheet(isPresented: $showCalendar) {
            NavigationStack {
                DatePicker("День дневника", selection: dateBinding, displayedComponents: .date).datePickerStyle(.graphical).padding()
                    .environment(\.timeZone, TimeZone(identifier: model.preferences.timeZoneID)!)
                    .navigationTitle("Выбрать день")
                    .toolbar { Button("Готово") { showCalendar = false } }
            }.presentationDetents([.medium, .large])
        }
    }
    private var summary: some View {
        let balance = self.balance
        return VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Сводка").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button(balance.target == nil ? "Задать цель" : "Изменить цели") { presentation = .goal(goalDraft()) }
                    .foregroundStyle(summaryAccent).font(.subheadline.weight(.semibold))
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { eatenMetric; remainingMetric(balance); activeMetric(balance) }
                VStack(spacing: 10) { remainingMetric(balance); HStack(spacing: 8) { eatenMetric; activeMetric(balance) } }
                VStack(spacing: 10) { remainingMetric(balance); eatenMetric; activeMetric(balance) }
            }
            if missing > 0 {
                Text("Записей без калорийности: \(missing)").font(.caption).foregroundStyle(.white.opacity(0.82))
            }
            Divider().overlay(.white.opacity(0.18))
            macroSummary
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(.white)
        .background(Color.lifestyleHero, in: RoundedRectangle(cornerRadius: 20))
    }

    private var summaryAccent: Color { Color(red: 0.79, green: 0.94, blue: 0.59) }

    private var eatenMetric: some View {
        summaryMetric(missing == 0 ? "Съедено" : "Известно съедено", value: known)
            .accessibilityIdentifier("nutrition.summary.eaten")
    }

    private func remainingMetric(_ balance: NutritionCalorieBalance) -> some View {
        let exceeded = (balance.remaining ?? 0) < 0
        return summaryMetric(exceeded ? "Превышено" : "Осталось", value: balance.remaining.map { abs($0) }, emphasized: true)
            .accessibilityIdentifier("nutrition.summary.remaining")
    }

    private func activeMetric(_ balance: NutritionCalorieBalance) -> some View {
        NavigationLink {
            NutritionActiveEnergyView(day: day, zone: activityRequest.zone, model: model)
        } label: {
            summaryMetric("Сожжено", value: balance.active, showsLink: true)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("nutrition.activeEnergy")
        .accessibilityHint("Открывает данные Apple Health и выбор источника")
    }

    private func summaryMetric(_ title: String, value: Decimal?, emphasized: Bool = false, showsLink: Bool = false) -> some View {
        VStack(spacing: 5) {
            Text(value.map { "\(NutritionNumber.string($0)) ккал" } ?? "—")
                .font(emphasized ? .title2.bold() : .subheadline.weight(.semibold))
                .monospacedDigit()
                .accessibilityIdentifier(emphasized ? "nutrition.summary.remainingValue" :
                    showsLink ? "nutrition.summary.activeValue" : "nutrition.summary.eatenValue")
            HStack(spacing: 3) {
                Text(title)
                if showsLink {
                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).accessibilityHidden(true)
                }
            }
            .font(.caption.weight(.medium)).foregroundStyle(.white.opacity(0.82))
        }
        .fixedSize(horizontal: true, vertical: false)
        .frame(maxWidth: .infinity, minHeight: 55)
        .padding(.vertical, 4)
        .padding(.horizontal, emphasized ? 8 : 0)
        .background(emphasized ? .white.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
    }

    private var macroSummary: some View {
        let values = Nutrients.sum(entries.map(\.nutrients))
        let targets = macroTarget?.grams ?? [:]
        let order: [Nutrient] = [.carbohydrate, .protein, .fat]
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(order) { macroMetric($0, eaten: values[$0], target: targets[$0]) }
            }
            VStack(spacing: 12) {
                ForEach(order) { macroMetric($0, eaten: values[$0], target: targets[$0]) }
            }
        }
    }

    private func macroMetric(_ nutrient: Nutrient, eaten: Decimal?, target: Decimal?) -> some View {
        VStack(spacing: 6) {
            Text(nutrient.title).font(.caption.weight(.semibold)).fixedSize(horizontal: true, vertical: false)
            let fraction = if let eaten, let target, target > 0 {
                min(1, max(0, NSDecimalNumber(decimal: eaten / target).doubleValue))
            } else { 0.0 }
            ProgressView(value: fraction).tint(summaryAccent).accessibilityHidden(true)
            Text("\(NutritionNumber.string(eaten)) / \(NutritionNumber.string(target)) г")
                .font(.caption).monospacedDigit().fixedSize(horizontal: true, vertical: false)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func updateActivity(_ request: ActivityRequest) async {
        guard request.enabled, NutritionActiveEnergyReader.isAvailable else { return }
        while !Task.isCancelled {
            let now = Date()
            if let window = NutritionActiveEnergyWindow(day: request.day, zone: request.zone, now: now) {
                do {
                    let reading = try await activityReader.read(window: window, source: NutritionActiveEnergySelection(preferredSourceID: request.sourceID))
                    try Task.checkCancellation()
                    guard request == activityRequest else { return }
                    activityReading = (request, reading)
                } catch {
                    guard !Task.isCancelled, request == activityRequest else { return }
                    activityReading = nil
                }
            }
            do { try await Task.sleep(for: .seconds(60)) }
            catch { return }
        }
    }
    private var dateBinding: Binding<Date> { Binding(get: { NutritionDay.date(day, zone: model.preferences.timeZoneID) }, set: { day = NutritionDay.key($0, zone: model.preferences.timeZoneID) }) }
    private func changeDay(_ delta: Int) {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: model.preferences.timeZoneID)!
        if let date = c.date(byAdding: .day, value: delta, to: dateBinding.wrappedValue) { dateBinding.wrappedValue = date }
    }
    private func goalDraft() -> GoalEditorDraft { GoalEditorDraft(day: day, zone: model.preferences.timeZoneID, revision: model.nextGoalRevision, goal: goal) }
    private func draftTitle(_ kind: String) -> String { kind == "entry" ? "порция" : kind == "food" ? "продукт или рецепт" : "цель" }
    private func resume(_ d: NutritionDraft) {
        perform {
            switch d.kind {
            case "food": var value = try NutritionCodec.decode(FoodEditorDraft.self, from: d.payload); value.restored = true; value.revision = (model.foods.filter { $0.familyID == value.familyID }.map(\.revision).max() ?? 0) + 1; presentation = .food(value)
            case "entry": var value = try NutritionCodec.decode(EntryEditorDraft.self, from: d.payload); value.restored = true; presentation = .entry(value)
            default: var value = try NutritionCodec.decode(GoalEditorDraft.self, from: d.payload); value.restored = true; value.revision = model.nextGoalRevision; presentation = .goal(value)
            }
        }
    }
    private func perform(_ action: () throws -> Void) { do { try action(); message = nil } catch { message = nutritionMessage(error) } }
}

struct MealView: View {
    let model: NutritionModel
    let day: String
    let meal: Meal
    @Binding var presentation: NutritionPresentation?
    var body: some View {
        let entries = model.dayEntries(day, meal: meal)
        List {
            Section(NutritionDay.title(day)) { NutrientValuesView(values: Nutrients.sum(entries.map(\.nutrients))) }
            Section("Записанные порции") {
                ForEach(entries) { e in
                    Button { presentation = .entry(EntryEditorDraft(entry: e)) } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(e.food.name).font(.headline).foregroundStyle(.primary)
                            Text("\(e.quantityText) · \(NutritionNumber.string(e.nutrients.calories)) ккал").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
                if entries.isEmpty { Text("Нет записей").foregroundStyle(.secondary) }
                Button("Добавить ещё", systemImage: "plus") { presentation = .add(day, meal) }
            }
        }.navigationTitle(meal.title)
    }
}
