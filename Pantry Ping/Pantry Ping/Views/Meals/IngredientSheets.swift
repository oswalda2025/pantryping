//
//  IngredientSheets.swift
//  Pantry Ping
//

import SwiftUI
import SwiftData

// Picks one ingredient: a package from the kitchen (soonest-expiring first) with an
// amount, or something not tracked in the kitchen.
struct IngredientPickerSheet: View {
    let onAdd: (IngredientDraft) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.now) private var now
    @Query(filter: #Predicate<GroceryItem> { $0.statusRaw == "active" }) private var packages: [GroceryItem]

    @State private var fromKitchen = true
    @State private var selected: GroceryItem?
    @State private var amountEntry = NumberEntry<Double>()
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
        if let problem = amountEntry.problem("Amount", .moreThanZero) { return problem }
        guard let amount = amountEntry.value, amount > 0 else { return "Enter an amount." }
        do {
            guard fromKitchen, let selected else {
                _ = try Quantity.recordable(amount)
                return nil
            }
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
                            .accessibilityAddTraits(selected == package ? .isSelected : [])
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
                        TextField("Amount", text: $amountEntry.text)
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
                    if !amountEntry.isBlank, let amountProblem {
                        Text(amountProblem).foregroundStyle(Color.dangerText)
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
                        guard let amount = amountEntry.value else { return }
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
    @State private var amountEntry = NumberEntry<Double>()

    // A message about the amount, or nil when it's blank or fine.
    private var amountProblem: String? {
        if let problem = amountEntry.problem("Amount", .moreThanZero) { return problem }
        guard let amount = amountEntry.value else { return nil }
        do {
            _ = try Quantity.recordable(amount)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private var amount: Double? { amountProblem == nil ? amountEntry.value : nil }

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
                        TextField(NumberInput.text(draft.amount), text: $amountEntry.text)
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
                        if let amountProblem {
                            Text(amountProblem).foregroundStyle(Color.dangerText)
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
        .presentationDetents([.medium, .large])
    }
}
