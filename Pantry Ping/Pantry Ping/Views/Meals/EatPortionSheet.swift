//
//  EatPortionSheet.swift
//  Pantry Ping
//

import SwiftUI

// Logs eating some of a prepared meal, by portion or by weight, and reduces what's left.
struct EatPortionSheet: View {
    let meal: PreparedMeal

    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppMode.storageKey) private var mode = AppMode.defaultForExistingInstalls
    @State private var amount: NumberEntry<Double>
    @State private var unit: MeasureUnit
    @State private var date = Date.now
    @State private var errorMessage: String?
    // Blocks a second tap on Save from logging the portion twice.
    @State private var isSaving = false

    init(meal: PreparedMeal) {
        self.meal = meal
        let firstUnit = meal.enterableUnits.first ?? meal.quantityUnit
        _unit = State(initialValue: firstUnit)
        // One portion is the common case; weights start empty.
        _amount = State(initialValue: NumberEntry(firstUnit == .portion ? 1 : nil))
    }

    private var parsedMilli: Result<Int, InventoryError> {
        amount.milli(left: meal.remainingAmountMilli, leftText: meal.remainingText) {
            try meal.milli(for: $0, unit: unit)
        }
    }

    private var validMilli: Int? {
        if case .success(let milli) = parsedMilli { return milli }
        return nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    AdaptiveStack {
                        TextField("Amount", text: $amount.text)
                            .keyboardType(.decimalPad)
                            .accessibilityLabel("Amount")
                        Picker("Unit", selection: $unit) {
                            ForEach(meal.enterableUnits) { unit in
                                Text(unit.label(for: 2)).tag(unit)
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                } header: {
                    Text("How Much")
                } footer: {
                    switch parsedMilli {
                    case .success(let milli):
                        Text("Leaves \(meal.amountText(milli: meal.remainingAmountMilli - milli)).")
                    case .failure(let error):
                        Text(amount.isBlank ? "\(meal.remainingText) left." : error.localizedDescription)
                            .foregroundStyle(amount.isBlank ? Color.secondary : Color.dangerText)
                    }
                }

                if mode.showsNutrition {
                    Section("Nutrition") {
                        if let milli = validMilli, let summary = NutritionFormat.summary(meal.nutrition(forMilli: milli)) {
                            Text(summary).foregroundStyle(.secondary)
                        } else {
                            Text(meal.batchNutrition.isEmpty ? "Nutrition not entered for this meal." : "Enter an amount to see nutrition.")
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section {
                    DatePicker("When", selection: $date, in: ...Date.now)
                } footer: {
                    if mode == .fitness {
                        Text("Counts toward your food log.")
                    }
                }

                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(Color.dangerText) }
                }
            }
            .navigationTitle("Eat \(meal.name)")
            .navigationBarTitleDisplayMode(.inline)
            .keyboardDoneButton()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let milli = validMilli, !isSaving else { return }
                        isSaving = true
                        do {
                            try meal.eat(milli, on: date)
                            dismiss()
                        } catch {
                            errorMessage = error.localizedDescription
                            isSaving = false
                        }
                    }
                    .disabled(validMilli == nil || isSaving)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
