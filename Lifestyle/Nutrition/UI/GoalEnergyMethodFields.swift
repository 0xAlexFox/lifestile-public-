import SwiftUI

struct GoalEnergyMethodFields: View {
    @Binding var draft: GoalEditorDraft
    private var method: EnergyMethodID { draft.method?.id ?? .mifflin }
    private var estimate: EnergyEstimate? { try? EnergyMethods.estimate(draft.acceptingShownInputs().inputs()) }
    private var issue: String? {
        do { _ = try draft.acceptingShownInputs().inputs().calories(); return nil }
        catch { return nutritionMessage(error) }
    }
    var body: some View {
        Picker("Формула энергии покоя", selection: Binding(get: { method }, set: { draft.method = .init(id: $0) })) {
            ForEach(EnergyMethodID.allCases) { Text($0.title).tag($0) }
        }.accessibilityIdentifier("nutrition.energyMethod")
        Text("\(method.metric) · версия \(draft.method?.version ?? 1) · ккал/сутки").font(.subheadline)
        DisclosureGroup("О формуле и её ограничениях") {
            Text(method.help).font(.caption)
            Text("Технические пределы полей: масса до 700 кг, рост до 300 см. Это не границы исследования. Нет скрытых поправок на беременность, кормление, лечение или спортивную специализацию.").font(.caption).foregroundStyle(.secondary)
            ForEach(Array(method.sources.enumerated()), id: \.offset) { index, url in
                Link(method.sources.count == 1 ? "Первоисточник" : "Первоисточник \(index + 1)", destination: url)
            }
        }
        if method.needsSex {
            Picker("Пол для уравнения", selection: $draft.sex) {
                Text("Не выбран").tag(Optional<EquationSex>.none)
                ForEach(EquationSex.allCases) { Text($0.title).tag(Optional($0)) }
            }
        }
        TextField("Возраст, полных лет на дату расчёта", text: $draft.age).keyboardType(.numberPad)
            .accessibilityIdentifier("nutrition.goalAge")
        if draft.importedAge == draft.age {
            Text("Возраст взят из отчёта. Проверьте полные годы на дату расчёта перед «Готово».")
                .font(.caption).foregroundStyle(.secondary)
        }
        if method.needsHeight { TextField("Рост, см", text: $draft.height).keyboardType(.decimalPad) }
        TextField(method == .cunningham ? "Общая масса, кг (необязательно)" : "Масса тела, кг", text: $draft.weight).keyboardType(.decimalPad)
        if method == .cunningham { leanBodyMassFields }
        if draft.path == .habitual {
            TextField("Коэффициент привычной активности", text: $draft.coefficient).keyboardType(.decimalPad)
            Text("Учтите работу, ходьбу и тренировки. Коэффициент выбираете вы; скрытого значения по умолчанию нет.").font(.caption).foregroundStyle(.secondary)
            TextField("Поправка к цели, ккал (можно с минусом)", text: $draft.adjustment).keyboardType(.numbersAndPunctuation)
            Text("Пищевая цель = энергия покоя × коэффициент + ваша поправка. Для снижения или набора величину подтверждаете самостоятельно.").font(.caption).foregroundStyle(.secondary)
        }
        if let estimate {
            LabeledContent("Энергия покоя · \(estimate.metric)", value: "\(EnergyMethods.display(estimate.calories, digits: 1)) ккал")
        }
        if let issue { Text(issue).font(.caption).foregroundStyle(.orange).accessibilityIdentifier("nutrition.methodIssue") }
        Text("Оценка покоя не является измерением суточного расхода. «Готово» сохраняет показанные входы и цель; БЖУ считаются от этой калорийности.").font(.caption).foregroundStyle(.secondary)
    }
    private var leanBodyMassFields: some View {
        Group {
            TextField("LBM, кг", text: Binding(get: { draft.lbm ?? "" }, set: { draft.setLBM($0) }))
                .keyboardType(.decimalPad).accessibilityIdentifier("nutrition.lbm")
            TextField("Источник LBM", text: Binding(get: { draft.lbmSource ?? "" }, set: { draft.setLBMSource($0) }))
                .accessibilityIdentifier("nutrition.lbmSource")
            Text("Проверьте значение и источник LBM перед «Готово».").font(.caption).foregroundStyle(.secondary)
            Text("Общий вес, мышцы и поле InBody «Безжировая масса» не заменяют подтверждённый LBM. Если общая масса указана, LBM не может её превышать.").font(.caption).foregroundStyle(.secondary)
        }
    }
}
