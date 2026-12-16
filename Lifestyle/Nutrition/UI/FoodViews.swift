import SwiftUI

struct FoodPickerView: View {
    let model: NutritionModel
    let day: String
    let meal: Meal
    let onSaved: () -> Void
    @State private var query = ""
    @State private var filter = 0
    @State private var servingsOnly = false
    @State private var selected: EntryEditorDraft?
    private var foods: [FoodVersion] {
        let recent = Set(model.entries.map(\.food.versionID))
        let families = Set(model.foods.filter { recent.contains($0.id) }.map(\.familyID))
        return model.catalog.filter { f in
            (!servingsOnly || f.snapshot.kind.isServing) && (filter != 1 || families.contains(f.familyID)) && (filter != 2 || f.favorite) &&
            (query.isEmpty || f.snapshot.name.localizedStandardContains(query) || f.snapshot.brand.localizedStandardContains(query))
        }
    }
    var body: some View {
        List {
            Section {
                Text("\(meal.title) · \(NutritionDay.title(day))").foregroundStyle(.secondary)
                Picker("Подборка", selection: $filter) {
                    Text("Все").tag(0); Text("Недавние").tag(1); Text("Избранное").tag(2); Text("Моё").tag(3)
                }.pickerStyle(.segmented)
                Toggle("Порции и упаковки", isOn: $servingsOnly)
                NavigationLink("Создать свой продукт") { FoodEditorView(model: model, seed: FoodEditorDraft()) }
                NavigationLink("Создать порцию или упаковку") { FoodEditorView(model: model, seed: FoodEditorDraft(kind: .package)) }
            }
            Section("Сохранено на устройстве") {
                ForEach(foods) { f in
                    Button {
                        selected = EntryEditorDraft(food: f.snapshot, day: day, zone: model.zone(on: day), meal: meal)
                    } label: { FoodRow(food: f.snapshot) }.buttonStyle(.plain)
                }
                if foods.isEmpty {
                    Text(query.isEmpty ? "Здесь пока нет продуктов. Создайте карточку по этикетке или свой рецепт в «Моей еде»." : "Ничего не найдено. Можно создать свой продукт.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .searchable(text: $query, prompt: "Найти в моей еде")
        .navigationTitle("Добавить еду")
        .navigationDestination(item: $selected) { PortionEditorView(model: model, seed: $0, onSaved: onSaved) }
    }
}
struct FoodRow: View {
    let food: FoodSnapshot
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack { Text(food.name).font(.headline); Spacer(); Text("\(NutritionNumber.string(food.nutrients.calories)) ккал").monospacedDigit().foregroundStyle(Color.lifestyleAccent) }
            Text("\(food.kind.title) · \(NutritionNumber.string(food.basis)) \(food.unit.title) · \(food.preparation.isEmpty ? "Состояние не указано" : food.preparation)")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(.vertical, 5).accessibilityElement(children: .combine)
    }
}

struct PortionEditorView: View {
    let model: NutritionModel
    let seed: EntryEditorDraft
    let onSaved: () -> Void
    @State private var draft: EntryEditorDraft
    @State private var exact: Bool
    @State private var message: String?
    @State private var finished = false
    @State private var cleanup: NutritionDraftLifetime?
    @State private var confirmDelete = false
    @State private var servingDraft: FoodEditorDraft?
    @FocusState private var quantityFocused: Bool
    @Environment(\.dismiss) private var dismiss
    init(model: NutritionModel, seed: EntryEditorDraft, onSaved: @escaping () -> Void) {
        self.model = model; self.seed = seed; self.onSaved = onSaved; _draft = State(initialValue: seed)
        let n = try? NutritionNumber.parse(seed.amount)
        _exact = State(initialValue: seed.usesServingCount || n == nil || n! < 1 || n! > 1000 || seed.amount.contains(",") || seed.amount.contains("."))
    }
    private var canShowWheel: Bool {
        guard let value = try? NutritionNumber.parse(draft.amount), value >= 1, value <= 1000 else { return false }
        return Decimal(NSDecimalNumber(decimal: value).intValue) == value
    }
    private var entry: FoodEntry? { try? draft.entry() }
    var body: some View {
        Form {
            Section(draft.food.name) {
                Text("\(draft.food.source) · состав на \(NutritionNumber.string(draft.food.basis)) \(draft.food.unit.title)").font(.subheadline)
                Text(draft.food.preparation.isEmpty ? "Состояние не указано" : draft.food.preparation).foregroundStyle(.secondary)
                if draft.restored { Text("Восстановлен черновик. Нажмите «Готово», чтобы записать порцию.").foregroundStyle(.orange) }
                if draft.editing { Text("Снимок записанной еды. Изменение каталога его не заменяет.").font(.caption).foregroundStyle(.secondary) }
            }
            Section("Количество") {
                if draft.food.kind.isServing {
                    Picker("Способ", selection: $draft.usesServingCount) {
                        Text(draft.food.unit.title).tag(false); Text(draft.food.kind.title).tag(true)
                    }.pickerStyle(.segmented)
                }
                ZStack {
                    Picker("Количество, \(draft.food.unit.title)", selection: Binding(get: { min(1000, max(1, Int((try? NutritionNumber.parse(draft.amount)).map { NSDecimalNumber(decimal: $0).doubleValue } ?? 100))) }, set: { draft.amount = String($0) })) {
                        ForEach(1...1000, id: \.self) { Text("\($0) \(draft.food.unit.title)").tag($0) }
                    }.pickerStyle(.wheel).frame(height: 145)
                        .opacity(exact || draft.usesServingCount ? 0 : 1)
                        .allowsHitTesting(!exact && !draft.usesServingCount)
                        .accessibilityHidden(exact || draft.usesServingCount)
                    if exact || draft.usesServingCount {
                        TextField(draft.usesServingCount ? "Количество готовых единиц" : "Количество, \(draft.food.unit.title)", text: $draft.amount)
                            .keyboardType(.decimalPad).focused($quantityFocused).accessibilityIdentifier("nutrition.quantity")
                    }
                }.frame(height: 145)
                if !draft.usesServingCount {
                    Button(exact ? "Показать колёсико" : "Ввести точное количество") { exact.toggle(); quantityFocused = false }
                        .disabled(exact && !canShowWheel)
                    if exact && !canShowWheel { Text("Колёсико доступно для целого количества от 1 до 1000. Точное значение сохраняется без округления.").font(.caption).foregroundStyle(.secondary) }
                }
                if draft.usesServingCount { Text("1 \(draft.food.kind.title.lowercased()) = \(NutritionNumber.string(draft.food.basis)) \(draft.food.unit.title)").font(.caption) }
            }
            Section("Выбранная порция") { NutrientValuesView(values: entry?.nutrients ?? Nutrients()) }
            Section("День и приём") {
                DatePicker("Дата", selection: Binding(get: { NutritionDay.date(draft.day, zone: draft.timeZoneID) }, set: { draft.day = NutritionDay.key($0, zone: draft.timeZoneID) }), displayedComponents: .date)
                    .environment(\.timeZone, TimeZone(identifier: draft.timeZoneID)!)
                Picker("Приём", selection: $draft.meal) { ForEach(Meal.allCases) { Text($0.title).tag($0) } }
            }
            if let message { Section { Text(message).foregroundStyle(.orange).accessibilityIdentifier("nutrition.error") } }
            if draft.editing { Section { Button("Удалить запись", role: .destructive) { confirmDelete = true } } }
            Section {
                Button("Сохранить это количество как порцию") { if let entry { servingDraft = FoodEditorDraft(serving: entry) } }.disabled(entry == nil)
                Text("Готовая единица сохранит рассчитанные КБЖУ выбранного количества. В дневник еда попадёт после нажатия «Готово» в порции.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationDestination(item: $servingDraft) { FoodEditorView(model: model, seed: $0) }
        .navigationTitle(draft.editing ? "Запись дневника" : "Порция")
        .navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Закрыть", action: close) }
            ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Готово") { quantityFocused = false } }
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Готово", action: save).accessibilityIdentifier("nutrition.saveEntry")
            }
        }
        .onAppear { if cleanup == nil { cleanup = NutritionDraftLifetime(model: model, id: draft.id) } }
        .task(id: draft) {
            do { try await Task.sleep(for: .milliseconds(350)); guard !finished else { return }; try model.persistDraft(draft, id: draft.id, kind: "entry") }
            catch is CancellationError {} catch { message = "Черновик не сохранён. Поля остаются в форме." }
        }
        .onChange(of: draft.usesServingCount) { old, new in
            if let value = try? NutritionNumber.parse(draft.amount) { draft.amount = NutritionNumber.editable(new ? value / draft.food.basis : value * draft.food.basis) }
            exact = true
        }
        .confirmationDialog("Удалить эту запись из дневника?", isPresented: $confirmDelete) {
            Button("Удалить запись", role: .destructive) { do { try model.store.delete(ids: [draft.entryID, draft.id]); try model.reload(); finished = true; onSaved() } catch { message = nutritionMessage(error) } }
        }
    }
    private func close() {
        finished = true; cleanup?.finish()
        try? model.removeDraft(draft.id)
        dismiss()
    }
    private func save() {
        if draft.editing && draft == seed && !draft.restored { close(); return }
        do {
            let value = try draft.entry(zone: model.zone(on: draft.day))
            try model.save(value, draftID: draft.id)
            finished = true; cleanup?.finish(); onSaved()
        } catch { message = nutritionMessage(error) }
    }

}

struct FoodLibraryView: View {
    let model: NutritionModel
    @State private var kind = 0
    @State private var query = ""
    @State private var editing: FoodEditorDraft?
    @State private var archive: FoodVersion?
    @State private var message: String?
    var body: some View {
        List {
            Section {
                Picker("Раздел", selection: $kind) { Text("Продукты").tag(0); Text("Рецепты").tag(1); Text("Порции").tag(2) }.pickerStyle(.segmented)
                Button(kind == 1 ? "Создать рецепт" : kind == 2 ? "Создать порцию или упаковку" : "Создать продукт", systemImage: "plus") {
                    editing = FoodEditorDraft(kind: kind == 1 ? .recipe : kind == 2 ? .package : .product)
                }.accessibilityIdentifier("nutrition.createFood")
            }
            ForEach(model.catalog.filter { f in
                (kind == 0 ? f.snapshot.kind == .product : kind == 1 ? f.snapshot.kind == .recipe : f.snapshot.kind.isServing) &&
                (query.isEmpty || f.snapshot.name.localizedStandardContains(query))
            }) { f in
                Button { editing = FoodEditorDraft(food: f) } label: { FoodRow(food: f.snapshot) }.buttonStyle(.plain)
                    .swipeActions { Button("Архивировать", role: .destructive) { archive = f } }
                    .contextMenu { Button(f.favorite ? "Убрать из избранного" : "В избранное") { action { try model.changeCatalog(f) } } }
            }
            if let message { Text(message).foregroundStyle(.orange) }
        }
        .searchable(text: $query, prompt: "Моя еда").navigationTitle("Моя еда")
        .navigationDestination(item: $editing) { FoodEditorView(model: model, seed: $0) }
        .confirmationDialog("Архивировать? Записи дневника останутся.", isPresented: Binding(get: { archive != nil }, set: { if !$0 { archive = nil } })) {
            Button("Архивировать", role: .destructive) { if let archive { action { try model.changeCatalog(archive, archive: true) } }; archive = nil }
        }
    }
    private func action(_ work: () throws -> Void) { do { try work() } catch { message = nutritionMessage(error) } }
}

private enum IngredientModal: Identifiable {
    case picker, quantity(FoodSnapshot)
    var id: String { switch self { case .picker: "picker"; case .quantity(let f): f.versionID.uuidString } }
}
struct FoodEditorView: View {
    let model: NutritionModel
    let seed: FoodEditorDraft
    @State private var draft: FoodEditorDraft
    @State private var message: String?
    @State private var modal: IngredientModal?
    @State private var finished = false
    @State private var cleanup: NutritionDraftLifetime?
    @Environment(\.dismiss) private var dismiss
    init(model: NutritionModel, seed: FoodEditorDraft) { self.model = model; self.seed = seed; _draft = State(initialValue: seed) }
    var body: some View {
        Form {
            Section("Карточка") {
                if draft.restored { Text("Восстановлен черновик. Изменения ещё не сохранены.").foregroundStyle(.orange) }
                TextField("Название", text: $draft.name).accessibilityIdentifier("nutrition.foodName")
                Picker("Тип", selection: $draft.kind) { ForEach(FoodKind.allCases) { Text($0.title).tag($0) } }
                TextField("Бренд (необязательно)", text: $draft.brand)
                TextField("Состояние: сырой, готовый…", text: $draft.preparation)
                Picker("Единица", selection: $draft.unit) { ForEach(FoodUnit.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
            }
            if draft.kind == .recipe {
                Section("Ингредиенты") {
                    ForEach(draft.ingredients) { i in
                        VStack(alignment: .leading) { Text(i.food.name); Text("\(NutritionNumber.string(i.quantity)) \(i.food.unit.title)").font(.caption).foregroundStyle(.secondary) }
                        .contentShape(Rectangle()).onTapGesture {
                            draft.pendingIngredient = i.food; draft.pendingIngredientID = i.id
                            draft.pendingAmount = NutritionNumber.editable(i.quantity); modal = .quantity(i.food)
                        }
                    }.onDelete { draft.ingredients.remove(atOffsets: $0) }
                    Button("Добавить ингредиент") { draft.pendingIngredientID = nil; modal = .picker }
                    if let pending = draft.pendingIngredient { Button("Продолжить ввод ингредиента") { modal = .quantity(pending) } }
                }
                Section("Выход готового блюда") {
                    TextField("Фактический выход, \(draft.unit.title)", text: $draft.basis).keyboardType(.decimalPad)
                    Text("Измерьте готовое блюдо. Граммы и миллилитры ингредиентов не переводятся друг в друга и не суммируются как выход.").font(.caption).foregroundStyle(.secondary)
                    NutrientValuesView(values: Nutrients.sum(draft.ingredients.map(\.nutrients)))
                }
            } else {
                Section(draft.kind.isServing ? "Состав одной готовой единицы" : "Состав на указанную основу") {
                    TextField("Основа состава, \(draft.unit.title)", text: $draft.basis).keyboardType(.decimalPad)
                    TextField("Калории, ккал", text: $draft.calories).keyboardType(.decimalPad).accessibilityIdentifier("nutrition.foodCalories")
                    TextField("Белки, г", text: $draft.protein).keyboardType(.decimalPad)
                    TextField("Жиры, г", text: $draft.fat).keyboardType(.decimalPad)
                    TextField("Углеводы, г", text: $draft.carbohydrate).keyboardType(.decimalPad)
                    Text("Нет данных — оставьте поле пустым. Пустое значение не считается нулём.").font(.caption).foregroundStyle(.secondary)
                }
            }
            if draft.revision > 1 { Section { Text("Сохранится версия \(draft.revision). Прошлые порции и рецепты не изменятся.").font(.subheadline) } }
            if let message { Section { Text(message).foregroundStyle(.orange).accessibilityIdentifier("nutrition.error") } }
        }
        .navigationTitle(draft.kind == .recipe ? "Редактор рецепта" : "Свой продукт")
        .navigationBarBackButtonHidden()
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть", action: close) } }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Готово", action: save).accessibilityIdentifier("nutrition.saveFood")
            }
        }
        .onAppear { if cleanup == nil { cleanup = NutritionDraftLifetime(model: model, id: draft.id) } }
        .task(id: draft) {
            do { try await Task.sleep(for: .milliseconds(350)); guard !finished else { return }; try model.persistDraft(draft, id: draft.id, kind: "food") }
            catch is CancellationError {} catch { message = "Черновик не сохранён. Поля остаются в форме." }
        }
        .sheet(item: $modal, onDismiss: {
            draft.pendingIngredient = nil; draft.pendingIngredientID = nil; draft.pendingAmount = "100"
        }) { m in
            NavigationStack {
                switch m {
                case .picker:
                    List(model.catalog.filter { $0.snapshot.kind == .product }) { food in
                        Button { draft.pendingIngredient = food.snapshot; draft.pendingIngredientID = nil; draft.pendingAmount = "100"; modal = .quantity(food.snapshot) } label: { FoodRow(food: food.snapshot) }.buttonStyle(.plain)
                    }.navigationTitle("Ингредиент")
                        .toolbar { Button("Закрыть") { modal = nil } }
                case .quantity(let food):
                    Form {
                        Section(food.name) { TextField("Количество, \(food.unit.title)", text: $draft.pendingAmount).keyboardType(.decimalPad) }
                        if let value = try? NutritionNumber.parse(draft.pendingAmount), value > 0 { NutrientValuesView(values: food.nutrients.scaled(value / food.basis)) }
                        if let message { Text(message).foregroundStyle(.orange) }
                    }.navigationTitle("Количество ингредиента")
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { draft.pendingIngredient = nil; modal = nil } }
                            ToolbarItem(placement: .confirmationAction) { Button("Готово") {
                                do { let i = RecipeIngredient(food: food, quantity: try NutritionNumber.parse(draft.pendingAmount)); try i.validate(); if let id = draft.pendingIngredientID, let index = draft.ingredients.firstIndex(where: { $0.id == id }) {
                                    var updated = i; updated.id = id; draft.ingredients[index] = updated
                                } else { draft.ingredients.append(i) }
                                draft.pendingIngredientID = nil; draft.pendingIngredient = nil; modal = nil; message = nil }
                                catch { message = nutritionMessage(error) }
                            } }
                        }
                }
            }
        }
    }
    private func close() {
        finished = true; cleanup?.finish()
        try? model.removeDraft(draft.id)
        dismiss()
    }
    private func save() {
        if draft.isEmpty || (draft.revision > 1 && draft == seed && !draft.restored) { close(); return }
        do {
            try model.save(draft.food(), draftID: draft.id)
            finished = true; cleanup?.finish(); dismiss()
        } catch { message = nutritionMessage(error) }
    }
}
