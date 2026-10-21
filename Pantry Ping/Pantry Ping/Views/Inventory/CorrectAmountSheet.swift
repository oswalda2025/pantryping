//
//  CorrectAmountSheet.swift
//  Pantry Ping
//

import SwiftUI

// Fixes Pantry Ping's numbers when they don't match what's really there — for example
// after weighing the chicken. It's deliberately separate from Use Some: a correction
// isn't eating or using anything, so it never appears in the Food Log.
struct CorrectAmountSheet: View {
    let item: GroceryItem

    @Environment(\.dismiss) private var dismiss
    @State private var amountText = ""
    @State private var sizeText = ""
    @State private var unit: MeasureUnit
    @State private var errorMessage: String?
    @ScaledMetric(relativeTo: .body) private var fieldWidth = 90

    init(item: GroceryItem) {
        self.item = item
        // Starts in the unit the item is stored in, so "500 g" reads the same as elsewhere.
        _unit = State(initialValue: item.quantityUnit)
    }

    private var units: [MeasureUnit] {
        var units = item.converter.enterableUnits
        if !units.contains(item.quantityUnit) { units.insert(item.quantityUnit, at: 0) }
        return units
    }

    // The typed amount left, or the reason it can't be used.
    private var remaining: Result<Int, InventoryError>? {
        parse(amountText)
    }

    private var size: Result<Int, InventoryError>? {
        parse(sizeText)
    }

    private func parse(_ text: String) -> Result<Int, InventoryError>? {
        guard !text.isEmpty else { return nil }
        guard let value = NumberInput.double(text) else { return .failure(.invalidAmount) }
        do {
            return .success(try item.correctionMilli(for: value, unit: unit))
        } catch let error as InventoryError {
            return .failure(error)
        } catch {
            return .failure(.invalidAmount)
        }
    }

    private var problem: String? {
        if case .failure(let error)? = remaining { return error.localizedDescription }
        if case .failure(let error)? = size { return error.localizedDescription }
        if case .success(let newSize)? = size, newSize == 0 { return "The package size must be more than zero." }
        let newRemaining = (try? remaining?.get()) ?? item.remainingAmountMilli
        let newSize = (try? size?.get()) ?? item.startingAmountMilli
        if newRemaining > newSize {
            return InventoryError.moreThanPackageSize(size: item.amountText(milli: newSize)).localizedDescription
        }
        return nil
    }

    private var canSave: Bool {
        (remaining != nil || size != nil) && problem == nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Pantry Ping has", value: "\(item.remainingText) left")
                    LabeledContent("Package size", value: item.startingText)
                }

                Section {
                    FormRowLayout {
                        Text("Actually left")
                    } value: {
                        TextField(Quantity.number(Quantity.value(item.remainingAmountMilli), maxFractionDigits: 2), text: $amountText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: fieldWidth)
                            .accessibilityLabel("Actually left")
                        unitPicker
                    }
                    FormRowLayout {
                        Text("Package size")
                    } value: {
                        TextField("Unchanged", text: $sizeText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: fieldWidth)
                            .accessibilityLabel("Corrected package size")
                        Text(unit.label(for: 2)).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Correct To")
                } footer: {
                    if let problem {
                        Text(problem).foregroundStyle(.red)
                    } else {
                        Text("Use this when Pantry Ping's number is wrong, for example after weighing it. It isn't logged as eaten. To record food you ate or cooked with, use Use Some instead. Enter 0 if none is left.")
                    }
                }

                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(.red) }
                }
            }
            .navigationTitle("Correct Amount")
            .navigationBarTitleDisplayMode(.inline)
            .keyboardDoneButton()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(!canSave)
                }
            }
        }
    }

    @ViewBuilder
    private var unitPicker: some View {
        if units.count > 1 {
            Picker("Unit", selection: $unit) {
                ForEach(units) { unit in
                    Text(unit.label(for: 2)).tag(unit)
                }
            }
            .labelsHidden()
            .fixedSize()
        } else {
            Text(unit.label(for: 2)).foregroundStyle(.secondary)
        }
    }

    private func save() {
        guard canSave else { return }
        do {
            try item.correctAmount(
                remainingMilli: (try remaining?.get()) ?? item.remainingAmountMilli,
                packageSizeMilli: try size?.get()
            )
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
