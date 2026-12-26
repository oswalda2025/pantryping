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
    @State private var portionsText = ""
    @State private var weightText = ""
    @State private var preparedDate = Date.now
    @State private var storage = StorageLocation.fridge
    @State private var hasUseByDate = false
    @State private var useByDate = Date.now
    @State private var source = ExpirationSource.entered
    @State private var entersNutritionManually = false
    @State private var manualPerPortion = true
    @State private var caloriesText = ""
    @State private var carbsText = ""
    @State private var proteinText = ""
    @State private var fatText = ""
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
        guard let meal else { return }
        _name = State(initialValue: meal.name)
        _ingredients = State(initialValue: (meal.ingredients ?? [])
            .sorted { $0.name < $1.name }
            .map(IngredientDraft.init(editing:)))
        _portionsText = State(initialValue: NumberInput.text(meal.totalPortions))
        _weightText = State(initialValue: NumberInput.text(meal.totalWeightGrams))
        _preparedDate = State(initialValue: meal.preparedDate)
        _storage = State(initialValue: meal.storageLocation)
        _hasUseByDate = State(initialValue: meal.expirationDate != nil)
        _useByDate = State(initialValue: meal.expirationDate ?? .now)
        _source = State(initialValue: meal.expirationSource)
        _notes = State(initialValue: meal.notes)
        // Typed-in nutrition is shown as the whole-batch values it was saved as.
        if meal.nutritionSource == .manual {
            _entersNutritionManually = State(initialValue: true)
            _manualPerPortion = State(initialValue: false)
            _caloriesText = State(initialValue: NumberInput.text(meal.calories))
            _carbsText = State(initialValue: NumberInput.text(meal.carbs))
            _proteinText = State(initialValue: NumberInput.text(meal.protein))
            _fatText = State(initialValue: NumberInput.text(meal.fat))
        }
    }

    private var isEditing: Bool { meal != nil }

    private var portions: Double? { NumberInput.double(portionsText).flatMap { $0 > 0 ? $0 : nil } }
    private var weight: Double? { NumberInput.double(weightText).flatMap { $0 > 0 ? $0 : nil } }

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
                    NumberField(title: "Portions", text: $portionsText)
                    NumberField(title: "Cooked weight", text: $weightText, suffix: "g")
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
                                  hasPastDateIngredients: ingredients.contains {
                                      $0.package?.expirationStatus(now: preparedDate) == .expired
                                  })

                Section {
                    if isEditing {
                        // Fixed once saved: the ingredients' uses are dated on this day.
                        LabeledContent("Prepared", value: preparedDate.formatted(date: .abbreviated, time: .omitted))
                    } else {
                        DatePicker("Prepared", selection: $preparedDate, in: ...Date.now, displayedComponents: .date)
                    }
                    TextField("Notes", text: $notes, axis: .vertical).lineLimit(1...4)
                }

                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(.red) }
                }
            }
            .navigationTitle(isEditing ? "Edit Meal" : "New Meal Prep")
            .navigationBarTitleDisplayMode(.inline)
            .keyboardDoneButton()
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
                 ? "Fixing a mistake? Tap an ingredient to change its amount. Only the difference goes back to, or comes out of, your kitchen. Removing an ingredient puts its amount back."
                 : "Optional. Ingredients from your kitchen are taken out of their items when you save. Tap one to change its amount.")
        }
    }

    private var nutritionSection: some View {
        Section {
            if !ingredients.isEmpty && !entersNutritionManually {
                let total = ingredientTotal
                LabeledContent("Batch calories", value: total.calories.text(unit: "kcal", digits: 0))
                if let calories = total.calories.completeValue {
                    if let portions {
                        LabeledContent("Per portion", value: NutritionFormat.calories(calories / portions))
                    }
                    if let weight {
                        LabeledContent("Per 100 g", value: NutritionFormat.calories(calories / weight * 100))
                    }
                }
            }
            Toggle("Enter nutrition by hand", isOn: $entersNutritionManually.animation())
            if entersNutritionManually {
                Picker("Values are", selection: $manualPerPortion) {
                    Text("Per portion").tag(true)
                    Text("Whole batch").tag(false)
                }
                .pickerStyle(.segmented)
                NumberField(title: "Calories", text: $caloriesText, suffix: "kcal")
                NumberField(title: "Carbohydrates", text: $carbsText, suffix: "g")
                NumberField(title: "Protein", text: $proteinText, suffix: "g")
                NumberField(title: "Fat", text: $fatText, suffix: "g")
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
        var manual: NutritionFacts?
        if entersNutritionManually {
            for text in [caloriesText, carbsText, proteinText, fatText] where !text.isEmpty {
                guard let value = NumberInput.double(text), value >= 0 else {
                    errorMessage = "Nutrition values must be numbers of zero or more."
                    return
                }
            }
            let entered = NutritionFacts(
                calories: NumberInput.double(caloriesText),
                carbs: NumberInput.double(carbsText),
                protein: NumberInput.double(proteinText),
                fat: NumberInput.double(fatText)
            )
            if manualPerPortion && !entered.isEmpty {
                guard let portions else {
                    errorMessage = "Enter the number of portions to use per-portion nutrition."
                    return
                }
                manual = entered.scaled(by: portions)
            } else {
                manual = entered
            }
        }
        isSaving = true
        do {
            if let meal {
                try MealPrep.correctMeal(
                    meal,
                    name: trimmed,
                    ingredients: ingredients,
                    yield: .init(portions: portions, cookedWeightGrams: weight),
                    manualBatchNutrition: entersNutritionManually ? manual : nil,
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
                yield: .init(portions: portions, cookedWeightGrams: weight),
                preparedDate: preparedDate,
                storageLocation: storage,
                expirationDate: hasUseByDate ? useByDate : nil,
                expirationSource: source,
                manualBatchNutrition: manual,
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

// Picks one ingredient: a package from the kitchen (soonest-expiring first) with an
// amount, or something not tracked in the kitchen.
struct IngredientPickerSheet: View {
    let onAdd: (IngredientDraft) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.now) private var now
    @Query(filter: #Predicate<GroceryItem> { $0.statusRaw == "active" }) private var packages: [GroceryItem]

    @State private var fromKitchen = true
    @State private var selected: GroceryItem?
    @State private var amountText = ""
    @State private var unit = MeasureUnit.serving
    @State private var otherName = ""
    @State private var searchText = ""
    // Whether the search field is active. Picking an ingredient closes it so the
    // Add button (hidden while searching) comes back.
    @State private var isSearching = false

    // Soonest-expiring first, narrowed by the search field.
    private var sortedPackages: [GroceryItem] {
        let matching = searchText.isEmpty
            ? packages
            : packages.filter { $0.displayName.localizedStandardContains(searchText) }
        return GroceryItem.sortedByUrgency(matching, now: now)
    }

    private var units: [MeasureUnit] {
        if fromKitchen, let selected { return selected.converter.enterableUnits }
        return [.serving, .piece] + MeasureUnit.labelUnits.filter { $0 != .piece }
    }

    // A message about the amount, or nil when it's fine.
    private var amountProblem: String? {
        guard let amount = NumberInput.double(amountText), amount > 0 else { return "Enter an amount." }
        guard fromKitchen, let selected else { return nil }
        do {
            let milli = try selected.milli(for: amount, unit: unit)
            return milli > selected.remainingAmountMilli ? "Only \(selected.remainingText) left." : nil
        } catch {
            return error.localizedDescription
        }
    }

    private var canAdd: Bool {
        amountProblem == nil && (fromKitchen ? selected != nil : !otherName.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    var body: some View {
        NavigationStack {
            Form {
                Picker("Source", selection: $fromKitchen) {
                    Text("From Kitchen").tag(true)
                    Text("Other").tag(false)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)

                if fromKitchen {
                    Section {
                        if sortedPackages.isEmpty {
                            Text(searchText.isEmpty ? "Nothing in your kitchen yet." : "No matches in your kitchen.")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(sortedPackages) { package in
                            Button {
                                selected = package
                                isSearching = false
                                if !package.converter.enterableUnits.contains(unit) {
                                    unit = package.converter.enterableUnits.first ?? package.quantityUnit
                                }
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(package.displayName).foregroundStyle(.primary)
                                        Text("\(package.remainingText) · \(package.freshnessText(now: now))")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if selected == package {
                                        Image(systemName: "checkmark").foregroundStyle(.tint)
                                    }
                                }
                            }
                            // Keeps row text in normal colors instead of button blue.
                            .tint(.primary)
                        }
                    } header: {
                        Text("Use Soonest First")
                    }
                } else {
                    Section {
                        TextField("Ingredient, e.g. Lemon", text: $otherName)
                    } footer: {
                        Text("Not taken from your kitchen and has no nutrition, so meal totals will be marked incomplete.")
                    }
                }

                Section {
                    AdaptiveStack {
                        TextField("Amount", text: $amountText)
                            .keyboardType(.decimalPad)
                            .accessibilityLabel("Amount")
                        Picker("Unit", selection: $unit) {
                            ForEach(units) { unit in
                                Text(unit.label(for: 2)).tag(unit)
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                } header: {
                    Text("Amount")
                } footer: {
                    if !amountText.isEmpty, let amountProblem {
                        Text(amountProblem).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Add Ingredient")
            .navigationBarTitleDisplayMode(.inline)
            .keyboardDoneButton()
            .searchable(text: $searchText, isPresented: $isSearching,
                        placement: .navigationBarDrawer(displayMode: .always), prompt: "Search your kitchen")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        guard let amount = NumberInput.double(amountText) else { return }
                        let draft = IngredientDraft(
                            name: fromKitchen ? (selected?.displayName ?? "") : otherName.trimmingCharacters(in: .whitespaces),
                            package: fromKitchen ? selected : nil,
                            amount: amount,
                            unit: unit
                        )
                        onAdd(draft)
                        dismiss()
                    }
                    .disabled(!canAdd)
                }
            }
            .onChange(of: fromKitchen) { _, isKitchen in
                if !units.contains(unit) { unit = units.first ?? .serving }
                if !isKitchen { selected = nil }
            }
        }
    }
}

// Changes one ingredient's amount in the meal form. The unit stays the one it was entered
// in, so a saved ingredient's correction is always compared like with like.
struct IngredientAmountSheet: View {
    let draft: IngredientDraft
    let onSave: (Double) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var amountText: String

    init(draft: IngredientDraft, onSave: @escaping (Double) -> Void) {
        self.draft = draft
        self.onSave = onSave
        _amountText = State(initialValue: "")
    }

    private var amount: Double? {
        NumberInput.double(amountText).flatMap { $0 > 0 && $0.isFinite ? $0 : nil }
    }

    // Most this ingredient can be: what's left in its item, plus what this meal already took.
    private var limitText: String? {
        guard let package = draft.package else { return nil }
        let alreadyInMeal = draft.existing?.usageEntry?.amountMilli ?? 0
        return package.amountText(milli: package.remainingAmountMilli + alreadyInMeal)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    AdaptiveStack {
                        // Starts empty with the current amount as the hint, so typing replaces it.
                        TextField(NumberInput.text(draft.amount), text: $amountText)
                            .keyboardType(.decimalPad)
                            .accessibilityLabel("Amount")
                        Text(draft.unit.label(for: 2))
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text(draft.package?.displayName ?? draft.name)
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Now \(Quantity.text(draft.amount, unit: draft.unit)).")
                        if !amountText.isEmpty && amount == nil {
                            Text("Enter an amount greater than zero.").foregroundStyle(.red)
                        } else if let limitText {
                            Text("Up to \(limitText) — what's left in your kitchen plus what this meal already used.")
                        }
                    }
                }
            }
            .navigationTitle("Ingredient Amount")
            .navigationBarTitleDisplayMode(.inline)
            .keyboardDoneButton()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let amount { onSave(amount) }
                        dismiss()
                    }
                    .disabled(amount == nil)
                }
            }
        }
        .presentationDetents([.medium])
    }
}
