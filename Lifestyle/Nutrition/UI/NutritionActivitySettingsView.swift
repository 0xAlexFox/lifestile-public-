import SwiftUI

struct NutritionActivitySettingsView: View {
    let model: NutritionModel
    @State private var error: String?

    private var includesActivity: Binding<Bool> {
        Binding {
            model.preferences.includeActiveCalories == true
        } set: { enabled in
            var preferences = model.preferences
            preferences.includeActiveCalories = enabled ? true : nil
            do {
                try model.savePreferences(preferences)
                error = nil
            } catch {
                self.error = nutritionMessage(error)
            }
        }
    }

    var body: some View {
        Form {
            Section {
                Toggle("Учитывать активные калории", isOn: includesActivity)
                    .accessibilityIdentifier("nutrition.includeActiveCalories")
                if let error { Text(error).foregroundStyle(.secondary) }
            } footer: {
                Text("При включении активные калории добавляются к дневной цели. Источник Apple Health выбирается в плитке «Сожжено».")
            }
        }
        .navigationTitle("Поправка по активности")
    }
}
