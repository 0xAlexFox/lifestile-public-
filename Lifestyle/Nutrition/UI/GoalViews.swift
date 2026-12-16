import SwiftUI

struct GoalEditorView: View {
    let model: NutritionModel
    let measurements: [BodyMeasurement]
    let seed: GoalEditorDraft
    @State private var draft: GoalEditorDraft
    @State private var message: String?
    @State private var finished = false
    @State private var choosingMeasurement = false
    @State private var cleanup: NutritionDraftLifetime?
    @Environment(\.dismiss) private var dismiss
    init(model: NutritionModel, measurements: [BodyMeasurement], seed: GoalEditorDraft) {
        self.model = model; self.measurements = measurements; self.seed = seed; _draft = State(initialValue: seed)
    }
    private var inputs: GoalInputs? { try? draft.acceptingShownInputs().inputs() }
    private var calories: Decimal? { try? inputs?.calories() }
    private var macros: MacroResult? {
        guard let calories else { return nil }
        return try? draft.macroPlan().calculate(calories: calories, weight: inputs?.weight)
    }
    var body: some View {
        Form {
            Section("Калорийная цель") {
                if draft.restored { Text("Восстановлен черновик. Цель ещё не изменена.").foregroundStyle(.orange) }
                Picker("Способ", selection: $draft.path) { ForEach(CaloriePath.allCases) { Text($0.title).tag($0) } }.accessibilityIdentifier("nutrition.goalPath")
                if draft.path == .manual {
                    TextField("Ккал в день", text: $draft.manual).keyboardType(.decimalPad).accessibilityIdentifier("nutrition.manualCalories")
                } else {
                    GoalEnergyMethodFields(draft: $draft)
                }
                LabeledContent("Получается в день", value: "\(EnergyMethods.display(calories)) ккал")
            }
            Section("Данные замеров") {
                Button("Взять данные из замера") { choosingMeasurement = true }
                if let day = draft.measurementDay { Text("В черновик взят замер от \(NutritionDay.title(day)). Проверьте поля и нажмите «Готово». Возраст относится к дате отчёта: уточните полные годы на дату расчёта.").font(.caption) }
                if let inputs {
                    ForEach(draft.inputSources(inputs).filter { $0.origin == "measurement" }, id: \.field) { source in
                        let title = ["weight": "Масса", "height": "Рост", "age": "Возраст"][source.field] ?? source.field
                        let deleted = source.measurementID.map { id in !measurements.contains { $0.id == id } } ?? false
                        Text("\(title): из \(deleted ? "удалённого замера" : "замера") от \(NutritionDay.title(source.measurementDay ?? ""))").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if draft.path == .manual { TextField("Подтверждённый вес для г/кг, кг", text: $draft.weight).keyboardType(.decimalPad) }
            }
            Section("Белки, жиры, углеводы") {
                Toggle("Задать план БЖУ", isOn: $draft.macroEnabled)
                if !draft.macroEnabled { Text("Можно сохранить калорийную цель и настроить БЖУ позднее. Отсутствие плана не означает нулевые нормы.").font(.caption).foregroundStyle(.secondary) }
                else { macroFields }
            }
            if draft.macroEnabled {
                Section("Результат БЖУ") {
                    ForEach(Nutrient.allCases) { n in
                        let grams = macros?.grams[n]
                        VStack(alignment: .leading, spacing: 4) {
                            LabeledContent(n.title, value: "\(NutritionNumber.string(grams)) г")
                            if let grams, let calories, calories > 0 {
                                Text("\(NutritionNumber.string(grams * n.energy)) ккал · \(NutritionNumber.string(grams * n.energy / calories * 100, digits: 2))% энергии").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if let macros, !macros.isComplete { Text("Нераспределено: \(NutritionNumber.string(macros.unallocatedCalories)) ккал. Завершите план.").foregroundStyle(.orange) }
                    if let issue = macroIssue { Text(issue).foregroundStyle(.orange) }
                }
            }
            Section("Дата действия") {
                DatePicker("Применять с", selection: Binding(get: { NutritionDay.date(draft.day, zone: draft.zone) }, set: { draft.day = NutritionDay.key($0, zone: draft.zone) }), displayedComponents: .date)
                    .environment(\.timeZone, TimeZone(identifier: draft.zone)!)
                Text("Сохранится новая версия с выбранного дня. Более ранние дни и снимки еды останутся прежними.").font(.caption).foregroundStyle(.secondary)
            }
            if let message { Text(message).foregroundStyle(.orange).accessibilityIdentifier("nutrition.error") }
        }
        .navigationTitle("Цели питания")
        .navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Закрыть", action: close) }
            ToolbarItem(placement: .confirmationAction) {
                Button("Готово", action: save).accessibilityIdentifier("nutrition.saveGoal")
            }
        }
        .onAppear { if cleanup == nil { cleanup = NutritionDraftLifetime(model: model, id: draft.id) } }
        .task(id: draft) {
            do { try await Task.sleep(for: .milliseconds(350)); guard !finished else { return }; try model.persistDraft(draft, id: draft.id, kind: "goal") }
            catch is CancellationError {} catch { message = "Черновик не сохранён. Поля остаются в форме." }
        }
        .sheet(isPresented: $choosingMeasurement) {
            NavigationStack {
                List {
                    ForEach(measurements.filter { $0.metrics[.weight]?.unit == .kilograms }) { m in
                        Button {
                            // Selecting a dated source is explicit confirmation of copying into this draft only.
                            draft.take(m); choosingMeasurement = false
                        } label: {
                            VStack(alignment: .leading) { Text(BodyMeasurementFormat.dateAndTime(m.date)); Text(BodyMeasurementFormat.value(m.metrics[.weight])).foregroundStyle(.secondary) }
                        }
                    }
                    if measurements.isEmpty { Text("Нет сохранённых замеров. Поля можно заполнить вручную.") }
                }.navigationTitle("Выберите замер").toolbar { Button("Отмена") { choosingMeasurement = false } }
            }
        }
    }
    private func close() {
        finished = true
        cleanup?.finish()
        try? model.removeDraft(draft.id)
        dismiss()
    }
    private func save() {
        if draft.isEmpty || (draft == seed && model.goal(on: seed.day) != nil && !draft.restored) { close(); return }
        do {
            try model.save(draft.acceptingShownInputs().goal(), draftID: draft.id)
            finished = true; cleanup?.finish(); dismiss()
        } catch { message = nutritionMessage(error) }
    }
    @ViewBuilder private var macroFields: some View {
        Picker("Режим", selection: $draft.mode) { ForEach(MacroMode.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
        if draft.mode == .remainder {
            Picker("Считать автоматически по остатку", selection: $draft.remainder) { ForEach(Nutrient.allCases) { Text($0.title).tag($0) } }
            ForEach(Nutrient.allCases.filter { $0 != draft.remainder }) { n in
                VStack(alignment: .leading) {
                    Text(n.title).font(.headline)
                    Picker("Способ ввода \(n.title)", selection: Binding(get: { draft.macroUnits[n] ?? .grams }, set: { draft.macroUnits[n] = $0 })) {
                        ForEach(MacroUnit.allCases) { Text($0.title).tag($0) }
                    }
                    TextField("Значение", text: Binding(get: { draft.macroValues[n] ?? "" }, set: { draft.macroValues[n] = $0 })).keyboardType(.decimalPad)
                }
            }
        } else {
            ForEach(Nutrient.allCases) { n in
                TextField("\(n.title), %", text: Binding(get: { draft.percentages[n] ?? "" }, set: { draft.percentages[n] = $0 })).keyboardType(.decimalPad).accessibilityIdentifier("nutrition.percent.\(n.rawValue)")
            }
            let sum = Nutrient.allCases.compactMap { try? NutritionNumber.parse(draft.percentages[$0] ?? "") }.reduce(Decimal(0), +)
            Text("Задано: \(NutritionNumber.string(sum))% из 100%")
            Text("Сумма — ровно 100%. Проценты не выравниваются автоматически.").font(.caption).foregroundStyle(.secondary)
        }
    }
    private var macroIssue: String? {
        guard let calories else { return nil }
        do { _ = try draft.macroPlan().calculate(calories: calories, weight: inputs?.weight); return nil }
        catch { return nutritionMessage(error) }
    }
}

struct NutritionSettingsView: View {
    let model: NutritionModel
    let measurements: [BodyMeasurement]
    let dataController: AppDataController
    @State private var message: String?
    @State private var goalDraft: GoalEditorDraft?
    var body: some View {
        Form {
            Section("Данные состава тела") {
                Toggle("Предлагать новые замеры", isOn: Binding(get: { model.preferences.suggestMeasurements }, set: { enabled in
                    action {
                        var p = model.preferences; p.suggestMeasurements = enabled
                        if enabled { for m in measurements { p.handledMeasurements.insert(model.measurementToken(m)) } }
                        try model.savePreferences(p)
                    }
                }))
                Button("Взять данные из замера") {
                    let day = NutritionDay.key(Date(), zone: model.preferences.timeZoneID)
                    goalDraft = GoalEditorDraft(day: day, zone: model.preferences.timeZoneID, revision: model.nextGoalRevision, goal: model.goal(on: day))
                }
                Text("Ручной выбор доступен и при выключенных предложениях. Значения попадают только в черновик цели.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Часовой пояс новых дней") {
                Picker("Часовой пояс", selection: Binding(get: { model.preferences.timeZoneID }, set: { zone in action { var p = model.preferences; p.timeZoneID = zone; try model.savePreferences(p) } })) {
                    ForEach(TimeZone.knownTimeZoneIdentifiers, id: \.self) { id in
                        Text("\(TimeZone(identifier: id)?.localizedName(for: .standard, locale: Locale(identifier: "ru_RU")) ?? id) · \(id)").tag(id)
                    }
                }
                Text("Прошлые записи остаются на своих календарных датах и в сохранённых поясах.").font(.caption).foregroundStyle(.secondary)
            }
            Section {
                NavigationLink { AppDataView(controller: dataController) } label: {
                    Label("Данные приложения", systemImage: "externaldrive")
                }
            }
            if let message { Text(message).foregroundStyle(.orange) }
        }.navigationTitle("Настройки питания")
            .navigationDestination(item: $goalDraft) { GoalEditorView(model: model, measurements: measurements, seed: $0) }
    }
    private func action(_ work: () throws -> Void) { do { try work(); message = nil } catch { message = nutritionMessage(error) } }
}
