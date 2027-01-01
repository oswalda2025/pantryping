//
//  UseSomeSheet.swift
//  Pantry Ping
//

import SwiftUI

// Takes an amount out of a package: as servings or as a measured amount (g, oz, ...).
// In Casual Mode the usual way is a quick estimate ("Half"), saved and labeled as an
// estimate; an exact amount is still one tap away.
// When the product has several open packages, the one expiring first is suggested,
// but the user can pick any of them.
struct UseSomeSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.now) private var now
    @AppStorage(AppMode.storageKey) private var mode = AppMode.defaultForExistingInstalls
    @State private var estimate: QuickAmount?
    @State private var entersExactAmount = false

    @State private var package: GroceryItem
    @State private var amount: UseAmount
    @State private var reason = UsageReason.ate
    @State private var date = Date.now
    @State private var errorMessage: String?
    // Blocks a second tap on Save from taking the amount twice.
    @State private var isSaving = false

    init(package: GroceryItem) {
        _package = State(initialValue: package)
        _amount = State(initialValue: UseAmount(for: package))
    }

    // Other open packages of the same product, the one that expires first at the top.
    private var candidates: [GroceryItem] {
        let others = package.product?.activePackagesByExpiry ?? []
        return others.isEmpty ? [package] : others
    }

    private var suggestedPackage: GroceryItem? {
        candidates.count > 1 ? candidates.first : nil
    }

    // Casual Mode, choosing from the quick estimates rather than typing an amount.
    private var usesEstimate: Bool {
        mode == .casual && !entersExactAmount
    }

    // The amount in the package's stored unit, or an error explaining the problem.
    private var parsedMilli: Result<Int, InventoryError> {
        if usesEstimate {
            guard let estimate else { return .failure(.invalidAmount) }
            let milli = package.milli(for: estimate)
            return milli > 0 ? .success(milli) : .failure(.invalidAmount)
        }
        return amount.milli(from: package)
    }

    private var validMilli: Int? {
        if case .success(let milli) = parsedMilli { return milli }
        return nil
    }

    var body: some View {
        NavigationStack {
            Form {
                if candidates.count > 1 {
                    Section {
                        Picker("Item", selection: $package) {
                            ForEach(candidates) { candidate in
                                packageLabel(candidate).tag(candidate)
                            }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    } header: {
                        Text("Take From")
                    } footer: {
                        Text("The one that expires first is suggested, but you can choose any.")
                    }
                }

                if mode == .casual {
                    estimateSection
                }

                if !usesEstimate {
                    Section {
                        AdaptiveStack {
                            TextField("Amount", text: $amount.entry.text)
                                .keyboardType(.decimalPad)
                                .accessibilityLabel("Amount")
                            Picker("Unit", selection: $amount.unit) {
                                ForEach(package.converter.enterableUnits) { unit in
                                    Text(unit.label(for: 2)).tag(unit)
                                }
                            }
                            .labelsHidden()
                            .fixedSize()
                        }
                        Button("Use All (\(package.remainingText))") {
                            amount.useAll(of: package)
                        }
                    } header: {
                        Text("Amount")
                    } footer: {
                        amountFooter
                    }
                }

                if mode == .fitness {
                    Section {
                        Picker("Reason", selection: $reason) {
                            ForEach(UsageReason.allCases) { reason in
                                Label(reason.displayName, systemImage: reason.systemImage).tag(reason)
                            }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    } header: {
                        Text("Reason")
                    } footer: {
                        Text(reason == .ate ? "Counts toward your food log." : "Doesn't count toward your food log.")
                    }
                }

                if mode.showsNutrition && reason == .ate {
                    Section("Nutrition") {
                        Text(nutritionText)
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    DatePicker("When", selection: $date, in: ...Date.now)
                }

                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(Color.dangerText) }
                }
            }
            .navigationTitle("Use Some")
            .navigationBarTitleDisplayMode(.inline)
            .keyboardDoneButton()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(validMilli == nil || isSaving)
                }
            }
            .onChange(of: package) { _, newPackage in
                estimate = nil
                amount.switchPackage(to: newPackage)
            }
        }
    }

    // A little · Half · Most · All of it — shares of what's left, each with its rough amount.
    private var estimateSection: some View {
        Section {
            if usesEstimate {
                ForEach(QuickAmount.allCases) { option in
                    Button {
                        estimate = option
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(option.title).foregroundStyle(.primary)
                                if package.hasMeaningfulAmount {
                                    Text("About \(package.amountText(milli: package.milli(for: option)))")
                                        .font(.caption)
                                        // Not .secondary: inside a button that is a faint blue.
                                        .foregroundStyle(Color.primary)
                                }
                            }
                            Spacer()
                            if estimate == option {
                                Image(systemName: "checkmark").foregroundStyle(.tint)
                            }
                        }
                    }
                    .accessibilityAddTraits(estimate == option ? .isSelected : [])
                }
            }
            Toggle("Enter an exact amount", isOn: $entersExactAmount.animation())
        } header: {
            Text("How Much Did You Use?")
        } footer: {
            if usesEstimate {
                if let milli = validMilli {
                    Text("Leaves about \(package.amountText(milli: package.remainingAmountMilli - milli)). Saved as an estimate — a share of what's left.")
                } else {
                    Text("\(package.remainingText) left. Choices are shares of what's left.")
                }
            }
        }
    }

    @ViewBuilder
    private var amountFooter: some View {
        switch parsedMilli {
        case .success(let milli):
            Text("Leaves \(package.amountText(milli: package.remainingAmountMilli - milli)).")
        case .failure(let error):
            if amount.entry.isBlank {
                Text("\(package.remainingText) left.")
            } else {
                Text(error.localizedDescription).foregroundStyle(Color.dangerText)
            }
        }
    }

    private var nutritionText: String {
        guard let milli = validMilli else { return "Enter an amount to see nutrition." }
        let facts = package.nutrition(forMilli: milli)
        if let summary = NutritionFormat.summary(facts) {
            let text = facts.calories == nil ? "\(summary) · calories not entered" : summary
            // Database numbers are credited and flagged, never presented as certain.
            if let source = package.product?.nutritionSource, source != .entered {
                return "\(text)\nFrom \(source.displayName) — check against your package."
            }
            return text
        }
        return "Nutrition not entered for this item."
    }

    private func packageLabel(_ candidate: GroceryItem) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(candidate.purchaseLabel)
                if candidate == suggestedPackage {
                    Text("Expires first")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.warningText)
                }
            }
            Text("\(candidate.remainingText) · \(candidate.freshnessText(now: now))")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func save() {
        guard let milli = validMilli, !isSaving else { return }
        isSaving = true
        do {
            // Casual Mode doesn't keep a food log, so its uses never claim to be eaten.
            try package.use(milli, reason: mode == .fitness ? reason : .other, isEstimate: usesEstimate, on: date)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
            isSaving = false
        }
    }
}

// The exact amount being typed in Use Some, and its unit.
struct UseAmount {
    var entry: NumberEntry<Double>
    var unit: MeasureUnit {
        didSet {
            // "Use All" filled in a number of the old unit. 1500 g isn't 1500 oz, so it goes.
            if unit != oldValue && isAll { clear() }
        }
    }
    // True once "Use All" filled the field in; typing anything else ends it.
    private var filledByUseAll = false

    init(for package: GroceryItem, locale: Locale? = nil) {
        entry = NumberEntry(locale: locale)
        unit = package.converter.enterableUnits.first ?? package.quantityUnit
    }

    private var isAll: Bool { filledByUseAll && entry.isUntouched }

    private mutating func clear() {
        entry = NumberEntry(nil, like: entry)
        filledByUseAll = false
    }

    mutating func useAll(of package: GroceryItem) {
        filledByUseAll = false
        unit = package.quantityUnit
        entry = NumberEntry(package.remainingAmount, like: entry)
        filledByUseAll = true
    }

    mutating func switchPackage(to package: GroceryItem) {
        // "All" of the other package says nothing about how much to take from this one.
        if isAll { clear() }
        if !package.converter.enterableUnits.contains(unit) {
            unit = package.converter.enterableUnits.first ?? package.quantityUnit
        }
    }

    // The amount in the package's stored unit, or an error explaining the problem.
    func milli(from package: GroceryItem) -> Result<Int, InventoryError> {
        // Exactly what's left, avoiding any rounding from unit conversion.
        if isAll { return .success(package.remainingAmountMilli) }
        return entry.milli(left: package.remainingAmountMilli, leftText: package.remainingText) {
            try package.milli(for: $0, unit: unit)
        }
    }
}
