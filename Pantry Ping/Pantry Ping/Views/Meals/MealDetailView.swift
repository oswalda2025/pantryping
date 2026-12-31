//
//  MealDetailView.swift
//  Pantry Ping
//

import SwiftUI
import SwiftData

// One prepared meal: what's left, nutrition, ingredients, and actions.
struct MealDetailView: View {
    let meal: PreparedMeal
    // Called after Used Up or Thrown Away, so the Meals list can offer an Undo banner.
    let onResolved: (ResolvedNotice) -> Void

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
                            onResolved(ResolvedNotice(meal: meal))
                            dismiss()
                        }
                    }
                    .tint(Color.successText)
                    Button("Thrown Away", systemImage: "trash") {
                        meal.status = .discarded
                        onResolved(ResolvedNotice(meal: meal))
                        dismiss()
                    }
                    .tint(Color.dangerText)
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
        .usedUpQuestion(for: $mealToFinish) { notice in
            onResolved(notice)
            dismiss()
        }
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
