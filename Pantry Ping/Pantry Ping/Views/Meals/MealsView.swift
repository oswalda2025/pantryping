//
//  MealsView.swift
//  Pantry Ping
//

import SwiftUI
import SwiftData

// Prepared meals: batches you've cooked, with their portions and dates.
struct MealsView: View {
    @Query(sort: \PreparedMeal.preparedDate, order: .reverse) private var meals: [PreparedMeal]
    @Environment(\.now) private var now
    @State private var isCreatingMeal = false
    @State private var mealToEat: PreparedMeal?

    // Active meals, soonest date first (undated last).
    private var activeMeals: [PreparedMeal] {
        meals.filter { $0.status == .active }.sorted { first, second in
            switch (first.daysRemaining(now: now), second.daysRemaining(now: now)) {
            case let (a?, b?): a < b
            case (.some, .none): true
            case (.none, .some): false
            default: first.preparedDate > second.preparedDate
            }
        }
    }

    private var pastMeals: [PreparedMeal] {
        meals.filter { $0.status != .active }
    }

    var body: some View {
        NavigationStack {
            List {
                if !activeMeals.isEmpty {
                    Section("In Your Kitchen") {
                        ForEach(activeMeals) { meal in
                            NavigationLink(value: meal) {
                                MealRow(meal: meal)
                            }
                            .swipeActions(edge: .leading) {
                                Button("Eat", systemImage: "fork.knife") { mealToEat = meal }
                                    .tint(.blue)
                            }
                        }
                    }
                }
                if !pastMeals.isEmpty {
                    Section("Past Meals") {
                        ForEach(pastMeals) { meal in
                            NavigationLink(value: meal) {
                                MealRow(meal: meal)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Meals")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("New Meal Prep", systemImage: "plus") { isCreatingMeal = true }
                }
            }
            .navigationDestination(for: PreparedMeal.self) { meal in
                MealDetailView(meal: meal)
            }
            .sheet(isPresented: $isCreatingMeal) {
                MealFormView()
            }
            .sheet(item: $mealToEat) { meal in
                EatPortionSheet(meal: meal)
            }
            .overlay {
                if meals.isEmpty {
                    ContentUnavailableView {
                        Label("No prepared meals", systemImage: "takeoutbag.and.cup.and.straw")
                    } description: {
                        Text("Record a meal-prep batch from items in your kitchen, or enter a meal by hand.")
                    } actions: {
                        Button("New Meal Prep") { isCreatingMeal = true }
                            .buttonStyle(.borderedProminent)
                    }
                }
            }
        }
    }
}

struct MealRow: View {
    let meal: PreparedMeal
    @Environment(\.now) private var now
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let status = meal.expirationStatus(now: now)
        Group {
            if typeSize.isAccessibilitySize {
                // Stacked at the largest text sizes, like the Kitchen rows.
                VStack(alignment: .leading, spacing: 4) {
                    details
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        icon(status)
                        countdown(status)
                    }
                }
            } else {
                HStack(spacing: 12) {
                    icon(status)
                        .frame(width: 28)
                    details
                    Spacer(minLength: 8)
                    countdown(status)
                        .multilineTextAlignment(.trailing)
                }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(meal.name)
                .font(.body.weight(.medium))
            Text(meal.status == .active
                 ? "\(meal.storageLocation.displayName) · \(meal.remainingText) left"
                 : meal.status.displayName)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                // Wrap rather than cut off at large text sizes.
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func icon(_ status: ExpirationStatus) -> some View {
        Image(systemName: meal.status == .active ? status.systemImage : "checkmark.circle")
            .font(.title3)
            .foregroundStyle(meal.status == .active ? status.tint : .secondary)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private func countdown(_ status: ExpirationStatus) -> some View {
        if meal.status == .active {
            FreshnessText(text: meal.freshnessText(now: now))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(status == .expired ? .red : status == .urgent ? .orange : .secondary)
        }
    }
}

// One prepared meal: what's left, nutrition, ingredients, and actions.
struct MealDetailView: View {
    let meal: PreparedMeal

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.now) private var now
    @State private var isEating = false
    @State private var isEditing = false
    @State private var isConfirmingDelete = false
    @State private var deleteWhenClosed = false
    @State private var isConfirmingUndo = false
    @AppStorage(AppMode.storageKey) private var mode = AppMode.defaultForExistingInstalls
    // Waiting for the "Did you eat the rest?" answer (Fitness Mode).
    @State private var mealToFinish: PreparedMeal?
    // Why the meal prep couldn't be undone.
    @State private var undoProblem: String?

    var body: some View {
        if meal.isDeleted || meal.modelContext == nil {
            ContentUnavailableView("Meal deleted", systemImage: "trash")
        } else {
            content
        }
    }

    private var content: some View {
        let status = meal.expirationStatus(now: now)
        return List {
            Section {
                Label {
                    Text(meal.freshnessText(now: now)).foregroundStyle(status.textColor)
                } icon: {
                    Image(systemName: status.systemImage).foregroundStyle(status.tint)
                }
                .font(.title3.weight(.semibold))
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(meal.remainingText) left")
                        .font(.headline)
                    ProgressView(value: Double(meal.remainingAmountMilli), total: Double(max(meal.startingAmountMilli, 1)))
                        .accessibilityHidden(true)
                    Text("of \(meal.amountText(milli: meal.startingAmountMilli))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                if meal.expirationSource == .suggested, meal.expirationDate != nil {
                    HStack(alignment: .top) {
                        SuggestedTag()
                        Text(StorageGuidance.caveat).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }

            if meal.status == .active {
                Section {
                    Button("Eat a Portion", systemImage: "fork.knife") { isEating = true }
                    Button("Used Up", systemImage: "checkmark.circle") {
                        if UsedUpFlow.asksAboutTheRest(meal, mode: mode) {
                            mealToFinish = meal
                        } else {
                            UsedUpFlow.finish(meal)
                            dismiss()
                        }
                    }
                    .tint(.green)
                    Button("Thrown Away", systemImage: "trash") {
                        meal.status = .discarded
                        dismiss()
                    }
                    .tint(.red)
                }
            } else {
                Section {
                    LabeledContent(meal.status.displayName,
                                   value: meal.dateResolved?.formatted(date: .abbreviated, time: .omitted) ?? "")
                    if meal.canRestoreToKitchen {
                        Button("Move Back to Kitchen", systemImage: "arrow.uturn.backward") { meal.status = .active }
                    }
                }
            }

            if mode.showsNutrition {
                nutritionSection
            }

            if let ingredients = meal.ingredients, !ingredients.isEmpty {
                Section("Ingredients") {
                    ForEach(ingredients.sorted { $0.name < $1.name }) { ingredient in
                        LabeledContent {
                            Text(ingredient.amountText)
                        } label: {
                            VStack(alignment: .leading) {
                                Text(ingredient.name)
                                Text(ingredient.isLockedForCorrection ? "From your kitchen · can't be changed here"
                                     : ingredient.fromInventory ? "From your kitchen" : "Not tracked")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }

            Section("Details") {
                LabeledContent("Prepared", value: meal.preparedDate.formatted(date: .abbreviated, time: .omitted))
                LabeledContent("Stored in", value: meal.storageLocation.displayName)
                LabeledContent {
                    HStack {
                        if meal.expirationSource == .suggested && meal.expirationDate != nil { SuggestedTag() }
                        Text(meal.expirationDate?.formatted(date: .abbreviated, time: .omitted) ?? "No date")
                    }
                } label: {
                    Text("Use by")
                }
                if let portions = meal.totalPortions {
                    LabeledContent("Portions made", value: Quantity.number(portions, maxFractionDigits: 2))
                }
                if let weight = meal.totalWeightGrams {
                    LabeledContent("Cooked weight", value: Quantity.text(weight, unit: .gram))
                }
                if !meal.notes.isEmpty {
                    LabeledContent("Notes", value: meal.notes)
                }
            }

            // A meal that can't be undone says why, instead of just missing a button. Meals that
            // are used up or thrown away already say so at the top.
            if meal.status == .active {
                Section {
                    if meal.offersUndoMealPrep {
                        Button("Undo Meal Prep", systemImage: "arrow.uturn.backward") { isConfirmingUndo = true }
                    }
                    if let blocker = meal.undoMealPrepBlocker {
                        Text(blocker)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Undo Meal Prep")
                } footer: {
                    if meal.offersUndoMealPrep {
                        Text("Recorded by mistake? This puts every ingredient back into the item it came from and removes the meal. Only possible before any of it is eaten.")
                    }
                }
            }

            Section {
                Button("Delete Meal", role: .destructive) { isConfirmingDelete = true }
            } footer: {
                Text("Deleting removes this meal's record. Its ingredients stay used — they were cooked into it — and what you've logged eating stays in your log. To fix an amount, tap Edit.")
            }
        }
        .navigationTitle(meal.name)
        .navigationBarTitleDisplayMode(.inline)
        .keyboardDoneButton()
        .toolbar {
            Button("Edit") { isEditing = true }
        }
        .sheet(isPresented: $isEating) {
            EatPortionSheet(meal: meal)
        }
        .sheet(isPresented: $isEditing) {
            MealFormView(meal: meal)
        }
        .usedUpQuestion(for: $mealToFinish) { dismiss() }
        .confirmationDialog("Delete \(meal.name)?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                deleteWhenClosed = true
                dismiss()
            }
        } message: {
            Text("Ingredients won't be put back.")
        }
        .confirmationDialog("Undo meal prep for \(meal.name)?", isPresented: $isConfirmingUndo, titleVisibility: .visible) {
            Button("Undo Meal Prep", role: .destructive) {
                // Done before closing the screen, so a problem can still be shown here.
                do {
                    try MealPrep.undoMealPrep(meal, in: modelContext)
                    dismiss()
                } catch {
                    undoProblem = error.localizedDescription
                }
            }
        } message: {
            Text(meal.undoMealPrepMessage)
        }
        .alert("Couldn't Undo Meal Prep", isPresented: Binding(
            get: { undoProblem != nil },
            set: { if !$0 { undoProblem = nil } }
        )) {
            Button("OK") {}
        } message: {
            Text(undoProblem ?? "")
        }
        .onDisappear {
            if deleteWhenClosed {
                modelContext.delete(meal)
            }
        }
    }

    private var nutritionSection: some View {
        Section {
            if meal.batchNutrition.isEmpty {
                Text("Not entered")
                    .foregroundStyle(.secondary)
            } else {
                if let perPortion = meal.perPortionNutrition {
                    nutritionRow("Per portion", perPortion)
                }
                if let per100g = meal.per100gNutrition {
                    nutritionRow("Per 100 g", per100g)
                }
                nutritionRow("Whole batch", meal.batchNutrition)
            }
        } header: {
            Text("Nutrition")
        } footer: {
            Text(nutritionNote)
        }
    }

    private func nutritionRow(_ title: String, _ facts: NutritionFacts) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.subheadline.weight(.medium))
            Text(NutritionFormat.summary(facts) ?? "Not entered")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if facts.calories == nil || facts.carbs == nil || facts.protein == nil || facts.fat == nil {
                Text("Some values not entered")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var nutritionNote: String {
        switch meal.nutritionSource {
        case .manual:
            return "Entered by hand."
        case .calculated:
            let missing = meal.ingredientsMissingCalories
            return missing == 0
                ? "Calculated from ingredients\(meal.ingredients?.contains { $0.fromInventory } == true ? " (may include database values — check against labels)" : "")."
                : "Calculated from ingredients. \(missing) ingredient\(missing == 1 ? " has" : "s have") no calories entered, so calories aren't shown."
        case .none:
            let count = meal.ingredients?.count ?? 0
            return count == 0
                ? "No nutrition was entered for this meal."
                : "Not enough ingredient nutrition to calculate this."
        }
    }
}

// Storage + use-by fields shared by the new-meal and edit-meal forms, including the
// "Use suggestion" option for refrigerated meals.
struct MealStorageFields: View {
    @Binding var storage: StorageLocation
    let preparedDate: Date
    @Binding var hasUseByDate: Bool
    @Binding var useByDate: Date
    @Binding var source: ExpirationSource
    // Whether any ingredient was past its date, and whether a date may still be suggested.
    var ingredientDates = IngredientDates()
    // The meal being edited (nil for a new one). Moving it in or out of the freezer means its
    // old date no longer fits.
    var savedMeal: PreparedMeal?
    @State private var dateRule: FreezerDateRule
    @Environment(\.now) private var now
    // The exact day that was filled in from the suggestion. A date only stays "suggested"
    // while it's still exactly this day.
    @State private var appliedSuggestionDate: Date?

    init(storage: Binding<StorageLocation>, preparedDate: Date, hasUseByDate: Binding<Bool>,
         useByDate: Binding<Date>, source: Binding<ExpirationSource>, savedMeal: PreparedMeal? = nil, ingredientDates: IngredientDates = IngredientDates()) {
        self.ingredientDates = ingredientDates
        self.savedMeal = savedMeal
        _dateRule = State(initialValue: FreezerDateRule(savedDate: savedMeal?.expirationDate))
        _storage = storage
        self.preparedDate = preparedDate
        _hasUseByDate = hasUseByDate
        _useByDate = useByDate
        _source = source
        _appliedSuggestionDate = State(initialValue: source.wrappedValue == .suggested ? useByDate.wrappedValue : nil)
    }

    private var suggestion: StorageSuggestion? {
        guard ingredientDates.allowsSuggestion else { return nil }
        guard let savedMeal else { return StorageGuidance.suggestion(forPreparedMealIn: storage) }
        return savedMeal.suggestion(movingTo: storage, now: now)?.suggestion
    }

    private var suggestionStart: Date {
        savedMeal?.suggestion(movingTo: storage, now: now)?.start ?? preparedDate
    }

    private var crossesFreezer: Bool { savedMeal?.crossesFreezer(movingTo: storage) ?? false }
    private var keepsPassedDate: Bool { savedMeal?.keepsDateWhenMoved(now: now) ?? false }

    private var moveNote: String? {
        guard crossesFreezer, let savedMeal else { return nil }
        return StorageGuidance.mealMoveNote(to: storage, hasDate: dateRule.isDateTurnedOff,
                                            datePassed: keepsPassedDate, isSuggested: savedMeal.expirationSource == .suggested)
    }

    var body: some View {
        Section("Stored In") {
            Picker("Stored In", selection: $storage) {
                ForEach(StorageLocation.allCases) { location in
                    Text(location.displayName).tag(location)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            // Attached here, not below: rows that are off screen may not be loaded.
            .onChange(of: storage) { _, _ in
                let wasTurnedOff = dateRule.isDateTurnedOff && !hasUseByDate
                withAnimation {
                    dateRule.update(crossesFreezer: crossesFreezer, keepsDate: keepsPassedDate,
                                    hasDate: &hasUseByDate, date: &useByDate)
                }
                if wasTurnedOff && hasUseByDate {
                    // Moved back: the saved date returns exactly as it was, "suggested" included.
                    source = savedMeal?.expirationSource ?? .entered
                    appliedSuggestionDate = source == .suggested ? useByDate : nil
                    // Unless an ingredient is risky: then a date isn't suggested again.
                    if source == .suggested && !ingredientDates.allowsSuggestion {
                        source = .entered
                        appliedSuggestionDate = nil
                        withAnimation { hasUseByDate = false }
                    }
                } else if !keepsPassedDate {
                    // A passed date survives every move; otherwise Pantry, then Freezer, erased it.
                    refreshSuggestion()
                }
            }
            if storage == .freezer {
                Text(StorageGuidance.freezerNote)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let moveNote {
                Text(moveNote)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }

        // On its own, not beside the suggestion: a freezer or pantry meal has none, and freezing
        // doesn't make old food safe either.
        if let warning = ingredientDates.warning(hasSuggestion: suggestion != nil,
                                                 showsSuggestedDate: hasUseByDate && source == .suggested) {
            Section {
                Label(warning, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
        }

        if let suggestion {
            Section {
                Text(suggestion.message).font(.callout)
                Button("Use Suggestion: \(suggestion.date(from: suggestionStart).formatted(date: .abbreviated, time: .omitted))") {
                    applySuggestion()
                }
            } header: {
                Text("General Guidance · \(suggestion.source)")
            } footer: {
                Text(StorageGuidance.caveat)
            }
        }

        Section("Use By") {
            Toggle("Use-by date", isOn: $hasUseByDate.animation())
            if hasUseByDate {
                HStack {
                    DatePicker("Date", selection: $useByDate, displayedComponents: .date)
                    if source == .suggested { SuggestedTag() }
                }
            }
        }
        // Editing a suggested date by hand makes it the user's own date.
        .onChange(of: useByDate) { _, newDate in
            if source == .suggested,
               !(appliedSuggestionDate.map { Calendar.current.isDate(newDate, inSameDayAs: $0) } ?? false) {
                source = .entered
                appliedSuggestionDate = nil
            }
        }
        // A suggestion depends on where the meal is stored and when it was made. If either
        // changes, recompute it — or remove it when the new storage has no general rule.
        .onChange(of: preparedDate) { _, _ in refreshSuggestion() }
    }

    private func applySuggestion() {
        guard let suggestion else { return }
        let date = suggestion.date(from: suggestionStart)
        appliedSuggestionDate = date
        source = .suggested
        withAnimation {
            useByDate = date
            hasUseByDate = true
        }
    }

    private func refreshSuggestion() {
        guard source == .suggested else { return }
        if crossesFreezer && keepsPassedDate { return }
        if suggestion != nil {
            applySuggestion()
        } else {
            appliedSuggestionDate = nil
            source = .entered
            withAnimation { hasUseByDate = false }
        }
    }
}
