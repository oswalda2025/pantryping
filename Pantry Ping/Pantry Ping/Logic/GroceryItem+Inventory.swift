//
//  GroceryItem+Inventory.swift
//  Pantry Ping
//

import Foundation
import SwiftData

// Errors an inventory action can report. `LocalizedError` gives each one a message
// the UI can show directly.
enum InventoryError: LocalizedError, Equatable {
    case invalidAmount
    case notEnoughLeft(available: String)
    case noConversion(from: MeasureUnit)
    case notActive
    case missingYield
    case negativeAmount
    case moreThanPackageSize(size: String)
    case missingName
    case tooSmall
    case tooLarge
    // Text in a number field that can't be used, with the message to show.
    case unreadable(String)
    // A meal correction that can't be applied, with the reason to show.
    case cantCorrect(String)

    var errorDescription: String? {
        switch self {
        case .invalidAmount:
            "Enter an amount greater than zero."
        case .notEnoughLeft(let available):
            "That's more than what's left (\(available))."
        case .noConversion(let unit):
            "Pantry Ping doesn't know how many \(unit.label(for: 2)) this is. Add a serving size to the product, or use a different unit."
        case .notActive:
            "This item is no longer in your kitchen."
        case .missingYield:
            "Enter the number of portions or the cooked weight."
        case .negativeAmount:
            "Amounts can't be negative."
        case .moreThanPackageSize(let size):
            "That's more than the package size (\(size)). Change the package size too."
        case .missingName:
            "Enter a name."
        case .tooSmall:
            "That amount is too small to record."
        case .tooLarge:
            "That amount is too large to record."
        case .unreadable(let reason):
            reason
        case .cantCorrect(let reason):
            reason
        }
    }
}

extension GroceryItem {
    var converter: QuantityConverter {
        QuantityConverter(baseUnit: quantityUnit, servingSize: product?.servingSize, servingUnit: product?.servingUnit)
    }

    var remainingAmount: Double { Quantity.value(remainingAmountMilli) }

    var remainingServings: Double? {
        converter.servings(fromBase: remainingAmount)
    }

    // "279 g · 4.5 servings"
    func amountText(milli: Int) -> String {
        converter.text(forBase: Quantity.value(milli))
    }

    var remainingText: String { amountText(milli: remainingAmountMilli) }
    var startingText: String { amountText(milli: startingAmountMilli) }

    // A plain "1 piece" that was never used isn't worth showing on a row.
    var hasMeaningfulAmount: Bool {
        !(quantityUnit == .piece && startingAmountMilli == 1000 && remainingAmountMilli == 1000)
    }

    // Converts a typed amount (e.g. 31 g or 0.5 servings) into this package's milli-units.
    func milli(for value: Double, unit: MeasureUnit) throws -> Int {
        try milli(for: value, unit: unit, available: remainingAmountMilli)
    }

    // `available` is what the amount may take: what's left, plus what a meal being corrected
    // already took.
    func milli(for value: Double, unit: MeasureUnit, available: Int) throws -> Int {
        guard value > 0, value < Quantity.maximumValue else { throw InventoryError.invalidAmount }
        guard let base = converter.toBase(value, from: unit) else {
            throw InventoryError.noConversion(from: unit)
        }
        return Quantity.snapped(try Quantity.recordable(base), toRemaining: available,
                                uses: (usageEntries ?? []).count, unitSize: base / value)
    }

    // Nutrition for an amount of this package, scaled from the product's per-serving values.
    // Empty when the product has no nutrition or the amount can't be expressed in servings.
    func nutrition(forMilli milli: Int) -> NutritionFacts {
        guard let product, let servings = converter.servings(fromBase: Quantity.value(milli)) else {
            return .empty
        }
        return product.nutrition.scaled(by: servings)
    }

    // MARK: - Actions

    // Takes an amount out of this package and records why. It refuses to take more than
    // what's left, so inventory can never go negative. Emptying the package finishes it.
    // `isEstimate` marks a quick estimate ("Half") rather than a measured amount.
    @discardableResult
    func use(_ milli: Int, reason: UsageReason, isEstimate: Bool = false, on date: Date = .now) throws -> UsageEntry {
        guard status == .active else { throw InventoryError.notActive }
        guard milli > 0 else { throw InventoryError.invalidAmount }
        guard milli <= remainingAmountMilli else {
            throw InventoryError.notEnoughLeft(available: remainingText)
        }
        remainingAmountMilli -= milli

        let entry = makeUsageEntry(milli, reason: reason, on: date)
        entry.isEstimate = isEstimate

        if remainingAmountMilli == 0 {
            finish(on: date, detail: "All used up")
        }
        return entry
    }

    // The record of taking `milli` out of this package. It doesn't change the amount left;
    // callers do that, so a meal correction can apply one net change per package.
    func makeUsageEntry(_ milli: Int, reason: UsageReason, on date: Date) -> UsageEntry {
        let entry = UsageEntry(
            date: date,
            reason: reason,
            amountMilli: milli,
            unit: quantityUnit,
            itemName: displayName,
            nutrition: nutrition(forMilli: milli)
        )
        entry.package = self
        return entry
    }

    // Finished or thrown away items leave the kitchen (and stop reminders) but keep their history.
    func finish(on date: Date = .now, detail: String = "") {
        // A second tap while the screen is closing must not add a second history line.
        guard status != .used else { return }
        status = .used
        addEvent(.finished, date: date, detail: detail)
    }

    func throwAway(on date: Date = .now) {
        guard status != .discarded else { return }
        status = .discarded
        addEvent(.discarded, date: date, detail: remainingAmountMilli > 0 ? "\(remainingText) left" : "")
    }

    // An emptied package has nothing to move back, so it can't be restored.
    var canRestoreToKitchen: Bool {
        status != .active && remainingAmountMilli > 0
    }

    func restoreToKitchen(on date: Date = .now) {
        guard remainingAmountMilli > 0 else { return }
        status = .active
        addEvent(.restored, date: date)
    }

    // Undoes a mis-tapped Used Up or Thrown Away right after it happened (the Undo banner):
    // back to the kitchen as if it never left, without a "Moved back" line in its history.
    func undoResolve(in context: ModelContext) {
        guard status != .active, remainingAmountMilli > 0 else { return }
        let kind: FoodEventKind = status == .used ? .finished : .discarded
        if let last = (events ?? []).filter({ $0.kindRaw == kind.rawValue }).max(by: { $0.date < $1.date }) {
            last.package = nil
            context.delete(last)
        }
        status = .active
    }

    // Permanently deletes this package. What was eaten stays in the Food Log; its other
    // use records (meal prep, other) belong only to this package, so they go with it.
    func delete(in context: ModelContext) {
        for entry in usageEntries ?? [] where entry.reason != .ate {
            context.delete(entry)
        }
        context.delete(self)
    }

    // MARK: - Correcting the amount

    // Converts a corrected amount (e.g. "347 g" after weighing) into milli-units. Unlike
    // `milli(for:unit:)`, zero is allowed — it means nothing is left.
    func correctionMilli(for value: Double, unit: MeasureUnit) throws -> Int {
        guard value.isFinite, value < Quantity.maximumValue else { throw InventoryError.invalidAmount }
        guard value >= 0 else { throw InventoryError.negativeAmount }
        guard let base = converter.toBase(value, from: unit) else {
            throw InventoryError.noConversion(from: unit)
        }
        // Only a typed 0 means nothing is left. An amount that merely becomes 0 when stored
        // (0.0004 g, or 10 billion kg) would otherwise mark the item Used Up.
        return value == 0 ? 0 : try Quantity.recordable(base)
    }

    // Whether `milli` fits back into the package. Stored amounts are rounded, so putting back
    // everything that was taken can come out slightly over (up to 0.05%, as in
    // `Quantity.snapped`); that isn't "too much".
    // Whoever puts it back must still stop at the package size.
    func canTakeBack(_ milli: Int) -> Bool {
        remainingAmountMilli + milli <= startingAmountMilli + max(5, startingAmountMilli / 2000, (usageEntries ?? []).count)
    }

    // How much undoing a use puts back. Normally all of it, but never more than fits: the package
    // size may have been corrected to a smaller one since. The undo and its confirmation both
    // use this, so the app does exactly what it says.
    func undoReturnMilli(for entry: UsageEntry) -> Int {
        guard entry.package === self, entry.unit == quantityUnit else { return 0 }
        return min(entry.amountMilli, max(0, startingAmountMilli - remainingAmountMilli))
    }

    // Fixes Pantry Ping's numbers when they don't match reality, e.g. the scale says 347 g
    // but the app says 500 g. This is NOT a use: nothing is logged as eaten, and the history
    // records it as a correction ("Amount left: 500 g → 347 g").
    // `packageSizeMilli` is nil to keep the package size as it is.
    func correctAmount(remainingMilli newRemaining: Int, packageSizeMilli newSize: Int? = nil, on date: Date = .now) throws {
        guard status == .active else { throw InventoryError.notActive }
        guard newRemaining >= 0 else { throw InventoryError.negativeAmount }
        if let newSize, newSize <= 0 { throw InventoryError.invalidAmount }
        let size = newSize ?? startingAmountMilli
        guard newRemaining <= size else {
            throw InventoryError.moreThanPackageSize(size: amountText(milli: size))
        }

        var changes: [String] = []
        if newRemaining != remainingAmountMilli {
            changes.append("Amount left: \(remainingText) → \(amountText(milli: newRemaining))")
        }
        if size != startingAmountMilli {
            changes.append("Package size: \(startingText) → \(amountText(milli: size))")
        }
        guard !changes.isEmpty else { return }

        startingAmountMilli = size
        remainingAmountMilli = newRemaining
        addEvent(.corrected, date: date, detail: changes.joined(separator: " · "))
        if newRemaining == 0 {
            finish(on: date, detail: "Corrected to nothing left")
        }
    }

    // Moves the package somewhere else and records it, e.g. from the edit form.
    func move(to location: StorageLocation, on date: Date = .now) {
        guard location != storageLocation else { return }
        addEvent(.moved, date: date, detail: "\(storageLocation.displayName) → \(location.displayName)")
        storageLocation = location
    }
}

extension UsageEntry {
    var reason: UsageReason { UsageReason(rawValue: reasonRaw) ?? .other }
    var unit: MeasureUnit { MeasureUnit(rawValue: unitRaw) ?? .serving }

    var nutrition: NutritionFacts {
        get { NutritionFacts(calories: calories, carbs: carbs, protein: protein, fat: fat) }
        set {
            calories = newValue.calories
            carbs = newValue.carbs
            protein = newValue.protein
            fat = newValue.fat
        }
    }

    // "31 g · 0.5 servings", using the source's conversions when it still exists.
    var amountText: String {
        let value = Quantity.value(amountMilli)
        if let package, package.quantityUnit == unit {
            return package.converter.text(forBase: value)
        }
        if let preparedMeal, preparedMeal.quantityUnit == unit {
            return preparedMeal.amountText(milli: amountMilli)
        }
        return Quantity.text(value, unit: unit)
    }

    // Deletes this entry and puts the amount back where it came from. If taking it had
    // emptied (and so finished) the source, the source comes back to the kitchen.
    func undo(in context: ModelContext) {
        if let package, package.quantityUnit == unit {
            let wasEmpty = package.remainingAmountMilli == 0
            package.remainingAmountMilli += package.undoReturnMilli(for: self)
            if wasEmpty && package.status == .used {
                package.restoreToKitchen()
            }
        }
        if let meal = preparedMeal, meal.quantityUnit == unit {
            let wasEmpty = meal.remainingAmountMilli == 0
            meal.remainingAmountMilli = min(meal.startingAmountMilli, meal.remainingAmountMilli + amountMilli)
            if wasEmpty && meal.status == .used {
                meal.status = .active
            }
        }
        // Unlinked first so lists showing the package's or meal's uses drop it immediately.
        package = nil
        preparedMeal = nil
        context.delete(self)
    }
}
