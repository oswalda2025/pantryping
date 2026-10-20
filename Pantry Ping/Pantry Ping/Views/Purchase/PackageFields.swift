//
//  PackageFields.swift
//  Pantry Ping
//

import SwiftUI

// The details of ONE purchased package: its size, price, dates, and where it's stored.
struct PackageDraft {
    var amountText = "1"
    var unit = MeasureUnit.piece
    var priceText = ""
    // Off means "I don't know when I bought it": the package saves the purchase date as unknown.
    var hasPurchaseDate = true
    var purchaseDate = Date.now
    var hasUseByDate = false
    var useByDate = Date.now
    var storageLocation: StorageLocation
    var notes = ""
    // True after a barcode scan. A barcode can't tell when this was bought or when it
    // expires, so both dates start empty and at least one must be entered before saving.
    var requiresADate = false

    // Starts from the product's usual package size, when it's known.
    init(product: Product?, afterScan: Bool = false) {
        let lastLocation = UserDefaults.standard.string(forKey: "lastStorageLocation")
        storageLocation = lastLocation.flatMap(StorageLocation.init(rawValue:)) ?? .fridge
        if afterScan {
            requiresADate = true
            hasPurchaseDate = false
        }
        if let servings = product?.servingsPerPackage {
            amountText = NumberInput.text(servings)
            unit = .serving
        } else if let servingUnit = product?.servingUnit, product?.servingSize != nil {
            // Default to the serving's own kind of unit (e.g. grams) so the size can be typed directly.
            unit = servingUnit.baseUnit
            amountText = ""
        }
    }

    static let missingDateMessage =
        "Enter when you bought this item, or its use-by date if you don't know when you bought it."

    var amount: Double? { NumberInput.double(amountText) }
    var price: Decimal? { NumberInput.decimal(priceText) }
    var expirationDate: Date? { hasUseByDate ? useByDate : nil }
    // nil = not entered; saved as an unknown purchase date, never as today.
    var confirmedPurchaseDate: Date? { hasPurchaseDate ? purchaseDate : nil }

    var isMissingADate: Bool {
        requiresADate && !hasPurchaseDate && !hasUseByDate
    }

    var problem: String? {
        if isMissingADate { return Self.missingDateMessage }
        guard let amount, amount > 0 else { return "Enter the package size." }
        if !priceText.isEmpty && price == nil { return "Enter the price as a number." }
        return nil
    }

    static func rememberLocation(_ location: StorageLocation) {
        UserDefaults.standard.set(location.rawValue, forKey: "lastStorageLocation")
    }
}

// Form sections for a package. `units` are the units its size can be entered in.
// `showsDates` is false when the form puts `PackageDateFields` somewhere else (at the top
// after a scan, so the required dates can't be missed).
struct PackageFields: View {
    @Binding var draft: PackageDraft
    let units: [MeasureUnit]
    var showsDates = true
    @ScaledMetric(relativeTo: .body) private var amountWidth = 80
    @ScaledMetric(relativeTo: .body) private var priceWidth = 90

    var body: some View {
        Section {
            FormRowLayout {
                Text("Package size")
            } value: {
                TextField("Amount", text: $draft.amountText)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: amountWidth)
                    .accessibilityLabel("Package size")
                Picker("Package unit", selection: $draft.unit) {
                    ForEach(units) { unit in
                        Text(unit.label(for: 2)).tag(unit)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
            FormRowLayout {
                Text("Price")
            } value: {
                Text(Money.symbol)
                    .foregroundStyle(.secondary)
                TextField("Optional", text: $draft.priceText)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: priceWidth)
                    .accessibilityLabel("Price")
            }
        } header: {
            Text("This Purchase")
        }

        if showsDates {
            PackageDateFields(draft: $draft)
        }

        Section("Stored In") {
            Picker("Stored In", selection: $draft.storageLocation) {
                ForEach(StorageLocation.allCases) { location in
                    Text(location.displayName).tag(location)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            TextField("Notes", text: $draft.notes, axis: .vertical)
                .lineLimit(1...4)
        }
    }
}

// When it was bought and when to use it by. After a scan both start empty, and the
// footer explains that one of them is needed.
struct PackageDateFields: View {
    @Binding var draft: PackageDraft
    @Environment(\.now) private var now

    var body: some View {
        Section {
            if draft.requiresADate {
                Toggle("Purchase date", isOn: $draft.hasPurchaseDate.animation())
                if draft.hasPurchaseDate {
                    DatePicker("Purchased", selection: $draft.purchaseDate, in: ...Date.now, displayedComponents: .date)
                }
            } else {
                DatePicker("Purchased", selection: $draft.purchaseDate, in: ...Date.now, displayedComponents: .date)
            }
            Toggle("Use-by date", isOn: $draft.hasUseByDate.animation())
            if draft.hasUseByDate {
                DatePicker("Use by", selection: $draft.useByDate, displayedComponents: .date)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    quickPick("Today", days: 0)
                    quickPick("+3 days", days: 3)
                    quickPick("+1 week", days: 7)
                    quickPick("+2 weeks", days: 14)
                }
            }
        } header: {
            Text("Dates")
        } footer: {
            footer
        }
    }

    @ViewBuilder
    private var footer: some View {
        if draft.isMissingADate {
            Label(PackageDraft.missingDateMessage, systemImage: "calendar.badge.exclamationmark")
                .foregroundStyle(.orange)
        } else if draft.hasUseByDate && draft.hasPurchaseDate
                    && Calendar.current.startOfDay(for: draft.useByDate) < Calendar.current.startOfDay(for: draft.purchaseDate) {
            // A warning, not a block: adding food you already had can legitimately be past date.
            Text("The use-by date is before the purchase date — double-check it.")
                .foregroundStyle(.orange)
        } else if draft.requiresADate && !draft.hasPurchaseDate {
            Text("The purchase date will be saved as “not entered”.")
        } else {
            Text("Use the date on the package. Leave it off for things like rice or canned goods.")
        }
    }

    private func quickPick(_ title: String, days: Int) -> some View {
        Button(title) {
            withAnimation {
                draft.useByDate = Calendar.current.date(byAdding: .day, value: days, to: now) ?? now
                draft.hasUseByDate = true
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }
}
