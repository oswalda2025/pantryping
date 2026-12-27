//
//  MealFormView.swift
//  Pantry Ping
//

import SwiftUI
import SwiftData

// Records a meal-prep batch, or corrects a saved one. Ingredients from the kitchen are
// taken out of their items when it's saved. A meal can also be entered by hand with no
// ingredients. When correcting, only the difference in each amount moves (see
// `MealPrep.correctMeal`).
struct MealFormView: View {
    // nil = recording a new meal prep; otherwise the saved meal being corrected.
    var meal: PreparedMeal?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @AppStorage(AppMode.storageKey) private var mode = AppMode.defaultForExistingInstalls

    @State private var name = ""
    @State private var ingredients: [IngredientDraft] = []
    @State private var numbers: MealNumbers
    @State private var preparedDate = Date.now
    @State private var storage = StorageLocation.fridge
    @State private var hasUseByDate = false
    @State private var useByDate = Date.now
    @State private var source = ExpirationSource.entered
    @State private var notes = ""
    @State private var isAddingIngredient = false
    @State private var ingredientToResize: IngredientDraft?
    @State private var errorMessage: String?
    // Blocks a second tap on Save from creating the meal (and deducting ingredients) twice.
    @State private var isSaving = false

    // `@MainActor`: it reads the saved meal, which lives on the main actor.
    @MainActor
    init(meal: PreparedMeal? = nil) {
        self.meal = meal
        _numbers = State(initialValue: MealNumbers(meal: meal))
        guard let meal else { return }
        _name = State(initialValue: meal.name)
        _ingredients = State(initialValue: (meal.ingredients ?? [])
            .sorted { $0.name < $1.name }
            .map(IngredientDraft.init(editing:)))
        _preparedDate = State(initialValue: meal.preparedDate)
        _storage = State(initialValue: meal.storageLocation)
        _hasUseByDate = State(initialValue: meal.expirationDate != nil)
        _useByDate = State(initialValue: meal.expirationDate ?? .now)
        _source = State(initialValue: meal.expirationSource)
        _notes = State(initialValue: meal.notes)
    }

    private var isEditing: Bool { meal != nil }

    private var ingredientDates: IngredientDates { IngredientDates(ingredients, cookedOn: preparedDate) }

    // Nutrition added up from the ingredients chosen so far (a live preview).
    private var ingredientTotal: NutritionTotal {
        ingredients.reduce(into: NutritionTotal()) { total, draft in
            if let existing = draft.existing, existing.amountMilli > 0 {
                // Saved ingredients keep the nutrition recorded for them, scaled to the new amount.
                total.add(existing.nutrition.scaled(by: Double(Quantity.milli(draft.amount)) / Double(existing.amountMilli)))
            } else if let package = draft.package, let milli = try? package.milli(for: draft.amount, unit: draft.unit) {
                total.add(package.nutrition(forMilli: milli))
            } else {
                total.add(.empty)
            }
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Meal name, e.g. Chicken Rice Bowls", text: $name, axis: .vertical)
                        .textInputAutocapitalization(.sentences)
                }

                ingredientsSection

                Section {
                    NumberField(title: "Portions", text: $numbers.portions.text)
                    NumberField(title: "Cooked weight", text: $numbers.weight.text, suffix: "g")
                } header: {
                    Text("Yield")
                } footer: {
                    Text("Enter the number of portions, the cooked weight, or both. With both, you can log eating by portion or by weight.")
                }

                // Casual Mode hides it; a meal's saved nutrition is kept (and still
                // recalculated from its ingredients) either way.
                if mode.showsNutrition {
                    nutritionSection
                }

                MealStorageFields(storage: $storage, preparedDate: preparedDate,
                                  hasUseByDate: $hasUseByDate, useByDate: $useByDate, source: $source,
                                  savedMeal: meal,
                                  ingredientDates: ingredientDates)

                Section {
                    if isEditing {
                        // Fixed once saved: the ingredients' uses are dated on this day.
                        LabeledContent("Prepared", value: preparedDate.formatted(date: .abbreviated, time: .omitted))
                    } else {
                        DatePicker("Prepared", selection: $preparedDate, in: ...Date.now, displayedComponents: .date)
                    }
                    TextField("Notes", text: $notes, axis: .vertical).lineLimit(1...4)
                }
            }
            .removesSuggestedDate(ifRisky: ingredientDates, hasDate: $hasUseByDate, source: $source)
            .navigationTitle(isEditing ? "Edit Meal" : "New Meal Prep")
            .navigationBarTitleDisplayMode(.inline)
            .keyboardDoneButton()
            .problemAlert($errorMessage)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || isSaving)
                }
            }
            .sheet(isPresented: $isAddingIngredient) {
                IngredientPickerSheet { draft in ingredients.append(draft) }
            }
            .sheet(item: $ingredientToResize) { draft in
                IngredientAmountSheet(draft: draft) { newAmount in
                    if let index = ingredients.firstIndex(where: { $0.id == draft.id }) {
                        ingredients[index].amount = newAmount
                    }
                }
            }
        }
    }

    private var ingredientsSection: some View {
        Section {
            ForEach(ingredients) { draft in
                let isLocked = draft.existing?.isLockedForCorrection == true
                Button {
                    ingredientToResize = draft
                } label: {
                    LabeledContent {
                        Text(Quantity.text(draft.amount, unit: draft.unit))
                    } label: {
                        VStack(alignment: .leading) {
                            Text(draft.package?.displayName ?? draft.name)
                            Text(isLocked ? "From your kitchen · can't be changed here"
                                 : draft.package == nil && draft.existing?.fromInventory != true ? "Not tracked" : "From your kitchen")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .tint(.primary)
                .disabled(isLocked)
                .accessibilityHint(isLocked ? "" : "Change the amount")
            }
            .onDelete { ingredients.remove(atOffsets: $0) }
            Button("Add Ingredient", systemImage: "plus.circle") { isAddingIngredient = true }
        } header: {
            Text("Ingredients")
        } footer: {
            Text(isEditing
                 ? Self.editingFooter(for: meal)
                 : "Optional. Ingredients from your kitchen are taken out of their items when you save. Tap one to change its amount.")
        }
    }

    // Uses the saved meal's ingredients, so it still explains one that was just swiped away.
    static func editingFooter(for meal: PreparedMeal?) -> String {
        let text = "Fixing a mistake? Tap an ingredient to change its amount. Only the difference goes back into, or comes out of, the item it came from. Removing an ingredient puts its amount back."
        // With no use left to undo, there's no way to know what to put back, or it already was.
        guard (meal?.ingredients ?? []).contains(where: \.isLockedForCorrection) else { return text }
        return text + " Ingredients marked “can't be changed here” are different: removing one only takes it off this meal, and nothing goes back into your kitchen."
    }

    private var nutritionSection: some View {
        Section {
            if !ingredients.isEmpty && !numbers.entersNutrition {
                let total = ingredientTotal
                LabeledContent("Batch calories", value: total.calories.text(unit: "kcal", digits: 0))
                if let calories = total.calories.completeValue {
                    if let portions = numbers.portions.value, portions > 0 {
                        LabeledContent("Per portion", value: NutritionFormat.calories(calories / portions))
                    }
                    if let weight = numbers.weight.value, weight > 0 {
                        LabeledContent("Per 100 g", value: NutritionFormat.calories(calories / weight * 100))
                    }
                }
            }
            Toggle("Enter nutrition by hand", isOn: $numbers.entersNutrition.animation())
            if numbers.entersNutrition {
                Picker("Values are", selection: $numbers.nutritionIsPerPortion) {
                    Text("Per portion").tag(true)
                    Text("Whole batch").tag(false)
                }
                .pickerStyle(.segmented)
                NumberField(title: "Calories", text: $numbers.calories.text, suffix: "kcal")
                NumberField(title: "Carbohydrates", text: $numbers.carbs.text, suffix: "g")
                NumberField(title: "Protein", text: $numbers.protein.text, suffix: "g")
                NumberField(title: "Fat", text: $numbers.fat.text, suffix: "g")
            }
        } header: {
            Text("Nutrition")
        } footer: {
            Text("Optional. Calculated values only include nutrients every ingredient has; missing values are never counted as zero.")
        }
    }

    private func save() {
        guard !isSaving else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let problem = numbers.problem(in: mode) {
            errorMessage = problem
            return
        }
        isSaving = true
        do {
            if let meal {
                try MealPrep.correctMeal(
                    meal,
                    name: trimmed,
                    ingredients: ingredients,
                    yield: numbers.yield,
                    manualBatchNutrition: numbers.batchNutrition,
                    storageLocation: storage,
                    expirationDate: hasUseByDate ? useByDate : nil,
                    expirationSource: source,
                    notes: notes,
                    in: modelContext
                )
                dismiss()
                return
            }
            _ = try MealPrep.makeMeal(
                name: trimmed,
                ingredients: ingredients,
                yield: numbers.yield,
                preparedDate: preparedDate,
                storageLocation: storage,
                expirationDate: hasUseByDate ? useByDate : nil,
                expirationSource: source,
                manualBatchNutrition: numbers.batchNutrition,
                notes: notes,
                in: modelContext
            )
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
            isSaving = false
        }
    }
}

// The numbers in the meal form: how much it made, and nutrition typed by hand.
struct MealNumbers {
    var portions: NumberEntry<Double>
    var weight: NumberEntry<Double>
    var entersNutrition = false
    var nutritionIsPerPortion = true
    var calories: NumberEntry<Double>
    var carbs: NumberEntry<Double>
    var protein: NumberEntry<Double>
    var fat: NumberEntry<Double>

    // `meal` is the saved meal being corrected, or nil for a new one.
    // `locale`: the region the numbers are typed in; nil means the phone's.
    init(meal: PreparedMeal?, locale: Locale? = nil) {
        portions = NumberEntry(meal?.totalPortions, locale: locale)
        weight = NumberEntry(meal?.totalWeightGrams, locale: locale)
        var typed = NutritionFacts.empty
        if let meal, meal.nutritionSource == .manual {
            // Typed-in nutrition is shown as the whole-batch values it was saved as.
            typed = meal.batchNutrition
            entersNutrition = true
            nutritionIsPerPortion = false
        }
        calories = NumberEntry(typed.calories, locale: locale)
        carbs = NumberEntry(typed.carbs, locale: locale)
        protein = NumberEntry(typed.protein, locale: locale)
        fat = NumberEntry(typed.fat, locale: locale)
    }

    // A message explaining what's wrong, or nil when the numbers can be saved. Portions and
    // weight are each checked, so a good one never hides a mistake in the other.
    // Casual Mode hides the nutrition fields, so it never complains about them.
    func problem(in mode: AppMode) -> String? {
        if let problem = portions.problem("Portions", .moreThanZero)
            ?? weight.problem("Cooked weight", .moreThanZero) { return problem }
        guard entersNutrition, mode.showsNutrition else { return nil }
        if let problem = calories.problem("Calories", .zeroOrMore)
            ?? carbs.problem("Carbohydrates", .zeroOrMore)
            ?? protein.problem("Protein", .zeroOrMore)
            ?? fat.problem("Fat", .zeroOrMore) { return problem }
        if nutritionIsPerPortion && !typedNutrition.isEmpty && portions.value == nil {
            return "Enter the number of portions to use per-portion nutrition."
        }
        return nil
    }

    var yield: MealPrep.Yield { .init(portions: portions.value, cookedWeightGrams: weight.value) }

    private var typedNutrition: NutritionFacts {
        NutritionFacts(calories: calories.valueOrSaved, carbs: carbs.valueOrSaved,
                       protein: protein.valueOrSaved, fat: fat.valueOrSaved)
    }

    // Typed-in nutrition for the whole batch, or nil when it's worked out from the ingredients.
    var batchNutrition: NutritionFacts? {
        guard entersNutrition else { return nil }
        guard nutritionIsPerPortion else { return typedNutrition }
        return portions.value.map { typedNutrition.scaled(by: $0) }
    }
}
