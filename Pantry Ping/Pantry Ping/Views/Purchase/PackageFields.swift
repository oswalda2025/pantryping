//
//  PackageFields.swift
//  Pantry Ping
//

import SwiftUI

// The details of ONE purchased package: its size, price, dates, and where it's stored.
struct PackageDraft {
    private(set) var amountEntry: NumberEntry<Double>
    var unit = MeasureUnit.piece
    private(set) var priceEntry: NumberEntry<Decimal>
    // Off means "I don't know when I bought it": the package saves the purchase date as unknown.
    var hasPurchaseDate = true
    var purchaseDate = Date.now
    var hasUseByDate = false
    var useByDate = Date.now
    var storageLocation: StorageLocation
    var notes = ""
    // How many identical packages were bought; each is tracked on its own.
    var count = 1
    // True after a barcode scan. A barcode can't tell when this was bought or when it
    // expires, so both dates start empty and at least one must be entered before saving.
    var requiresADate = false

    // What `followServings` last filled in, so it knows the size wasn't edited by hand.
    private(set) var filledAmountText: String?

    // Starts from the product's usual package size, when it's known.
    // `locale`: the region the numbers are typed in; nil means the phone's.
    init(product: Product?, afterScan: Bool = false, locale: Locale? = nil) {
        amountEntry = NumberEntry(1, locale: locale)
        priceEntry = NumberEntry(locale: locale)
        let lastLocation = UserDefaults.standard.string(forKey: "lastStorageLocation")
        storageLocation = lastLocation.flatMap(StorageLocation.init(rawValue:)) ?? .fridge
        if afterScan {
            requiresADate = true
            hasPurchaseDate = false
        }
        if let servings = product?.servingsPerPackage {
            // Left alone, it's the exact saved number even when the text is rounded.
            amountEntry = NumberEntry(servings, locale: locale)
            unit = .serving
        } else if let servingUnit = product?.servingUnit, product?.servingSize != nil {
            // Default to the serving's own kind of unit (e.g. grams) so the size can be typed directly.
            unit = servingUnit.baseUnit
            amountText = ""
        }
    }

    static let missingDateMessage =
        "Enter when you bought this item, or its use-by date if you don't know when you bought it."

    // What the text fields edit.
    var amountText: String { get { amountEntry.text } set { amountEntry.text = newValue } }
    var priceText: String { get { priceEntry.text } set { priceEntry.text = newValue } }

    var amount: Double? { amountEntry.value }
    var price: Decimal? { priceEntry.value }
    var expirationDate: Date? { hasUseByDate ? useByDate : nil }
    // nil = not entered; saved as an unknown purchase date, never as today.
    var confirmedPurchaseDate: Date? { hasPurchaseDate ? purchaseDate : nil }

    var isMissingADate: Bool {
        requiresADate && !hasPurchaseDate && !hasUseByDate
    }

    var problem: String? {
        if isMissingADate { return Self.missingDateMessage }
        if amountEntry.isBlank { return "Enter the package size." }
        if let problem = amountEntry.problem("Package size", .moreThanZero) { return problem }
        // Also for a size nobody typed, because a new package can't be empty.
        guard let amount, amount > 0 else { return "Package size must be more than zero." }
        return priceEntry.problem("Price", .zeroOrMore)
    }

    // Uses the package size a barcode lookup found, when it's in the same kind of unit as the
    // serving (e.g. 510 g of 39 g servings). Otherwise the size is left for the user to enter.
    mutating func prefill(from lookup: FoodLookupResult) {
        if let amount = lookup.packageAmount, let unit = lookup.packageUnit,
           unit.dimension == lookup.servingUnit.dimension {
            amountEntry = NumberEntry(amount, like: amountEntry)
            self.unit = unit
        } else {
            amountText = ""
            unit = .serving
        }
    }

    // When "servings per package" is typed and the package size hasn't been edited by hand,
    // fills it in so the user doesn't type it twice. It keeps following along as more digits
    // are typed ("5" → "50").
    mutating func followServings(_ servings: NumberEntry<Double>) {
        let untouched = filledAmountText == nil
            ? ((amountText == "1" && unit == .piece) || amountText.isEmpty)
            : amountText == filledAmountText
        guard untouched else { return }
        if servings.value != nil {
            // The whole entry, so the size is read exactly as the servings are.
            amountEntry = servings
            unit = .serving
            filledAmountText = servings.text
        } else if filledAmountText != nil {
            // Servings per package was cleared, so the size it filled in no longer applies.
            amountText = ""
            filledAmountText = nil
        }
    }

    // Typing a serving size (e.g. 62 g) changes which units make sense. Rather than silently
    // turning the default "1 piece" into "1 serving", asks for the real size.
    mutating func followUnits(_ units: [MeasureUnit], product: ProductDraft) {
        guard !units.contains(unit) else { return }
        let weightOrVolume = product.servingSize != nil ? product.servingUnit.baseUnit : nil
        unit = weightOrVolume.flatMap { units.contains($0) ? $0 : nil } ?? .serving
        if amountText == "1" && filledAmountText == nil {
            amountText = ""
        }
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
            Stepper(value: $draft.count, in: 1...Product.maxPackagesPerPurchase) {
                LabeledContent("How many", value: "\(draft.count)")
            }
            .accessibilityValue("\(draft.count)")
            FormRowLayout {
                Text(draft.count > 1 ? "Price each" : "Price")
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
        } footer: {
            if draft.count > 1 {
                Text("Adds \(draft.count) separate items, each with its own amount left, dates, and reminders.")
            }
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
            UseByShortcuts(date: $draft.useByDate, hasDate: $draft.hasUseByDate)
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
                .foregroundStyle(Color.warningText)
        } else if draft.hasUseByDate && draft.hasPurchaseDate
                    && Calendar.current.startOfDay(for: draft.useByDate) < Calendar.current.startOfDay(for: draft.purchaseDate) {
            // A warning, not a block: adding food you already had can legitimately be past date.
            Text("The use-by date is before the purchase date — double-check it.")
                .foregroundStyle(Color.warningText)
        } else if draft.requiresADate && !draft.hasPurchaseDate {
            Text("The purchase date will be saved as “not entered”.")
        } else {
            Text("Use the date on the package. For long-lasting packaged food, “1 month+” or “3 months+” keeps it at the bottom of your list without early reminders.")
        }
    }
}

// A row of one-tap use-by dates (see `UseByShortcut`), shared by every date form.
// Tapping one turns the use-by date on and sets it; the date picker shows the exact day.
struct UseByShortcuts: View {
    @Binding var date: Date
    @Binding var hasDate: Bool
    @Environment(\.now) private var now

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                ForEach(UseByShortcut.allCases) { shortcut in
                    Button {
                        withAnimation {
                            date = shortcut.date(from: now)
                            hasDate = true
                        }
                    } label: {
                        // With the pill's own padding, at least 44 points to tap.
                        Text(shortcut.title).frame(minHeight: 34)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
    }
}
