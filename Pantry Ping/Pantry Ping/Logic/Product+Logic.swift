//
//  Product+Logic.swift
//  Pantry Ping
//

import Foundation
import SwiftData

extension Product {
    // The saved product to buy `item` again from. Its own may have been deleted: then one saved
    // under the same name is reused, and only if there's none is a new one made.
    static func saved(for item: GroceryItem, in context: ModelContext) -> Product {
        if let product = item.product { return product }
        let products = (try? context.fetch(FetchDescriptor<Product>())) ?? []
        // Not linked to the item: its serving size may not be the one this package had.
        if let match = products.first(where: { $0.name.caseInsensitiveCompare(item.name) == .orderedSame }) { return match }
        let product = Product(name: item.name, category: item.category)
        context.insert(product)
        item.product = product
        return product
    }

    var category: GroceryCategory {
        get { GroceryCategory(rawValue: categoryRaw) ?? .other }
        set { categoryRaw = newValue.rawValue }
    }

    // `flatMap` unwraps the optional raw string and converts it, giving nil if either fails.
    var servingUnit: MeasureUnit? {
        get { servingUnitRaw.flatMap(MeasureUnit.init(rawValue:)) }
        set { servingUnitRaw = newValue?.rawValue }
    }

    // Where the nutrition numbers came from (nil when none were entered).
    var nutritionSource: NutritionDataSource? {
        get { nutritionSourceRaw.flatMap(NutritionDataSource.init(rawValue:)) }
        set { nutritionSourceRaw = newValue?.rawValue }
    }

    // Nutrition for one serving.
    var nutrition: NutritionFacts {
        get { NutritionFacts(calories: calories, carbs: carbs, protein: protein, fat: fat) }
        set {
            calories = newValue.calories
            carbs = newValue.carbs
            protein = newValue.protein
            fat = newValue.fat
        }
    }

    // "62 g", "1 cup" — or nil when the label's serving size wasn't entered.
    var servingDescription: String? {
        guard let servingSize, let servingUnit else { return nil }
        return Quantity.text(servingSize, unit: servingUnit)
    }

    var activePackages: [GroceryItem] {
        (packages ?? []).filter { $0.status == .active }
    }

    // Active packages, the one that expires first at the top (the suggested one to use).
    var activePackagesByExpiry: [GroceryItem] {
        GroceryItem.sortedByUrgency(activePackages, now: .now)
    }

    // A converter for a package stored in `baseUnit`.
    func converter(baseUnit: MeasureUnit) -> QuantityConverter {
        QuantityConverter(baseUnit: baseUnit, servingSize: servingSize, servingUnit: servingUnit)
    }

    // Which base unit a new package should be stored in, given the unit its size was typed in.
    // Prefers the serving's kind of unit, so "5 servings" of 62 g servings becomes 310 g.
    func packageBaseUnit(forEnteredUnit unit: MeasureUnit) throws -> MeasureUnit {
        let servingBase = (servingSize != nil) ? servingUnit?.baseUnit : nil
        if unit == .serving {
            return servingBase ?? .serving
        }
        guard let servingBase else {
            return unit.baseUnit
        }
        guard servingBase.dimension == unit.dimension else {
            throw InventoryError.noConversion(from: unit)
        }
        return servingBase
    }

    // Packages counted in servings depend on this product's serving size: "5 servings" of a
    // 62 g serving is 310 g. Before the serving size or unit changes (or the product is
    // deleted), those packages are converted to the serving's own unit, with their uses, so
    // the same box can't silently become 10 servings — or lose its conversions — later.
    // Packages already stored in g, ml, or pieces don't depend on the serving and stay as they are.
    func pinServingPackagesToMeasuredUnits(on date: Date = .now) {
        guard let servingSize, let servingUnit, servingSize > 0, servingUnit.dimension != .serving else { return }
        let base = servingUnit.baseUnit
        let perServing = servingSize * servingUnit.factorToBase / base.factorToBase
        // Never 0 for food that's really there: a trace stays the smallest amount there is.
        func convert(_ milli: Int) -> Int {
            milli > 0 ? max(1, Quantity.milli(Quantity.value(milli) * perServing)) : milli
        }

        for package in packages ?? [] where package.quantityUnit == .serving {
            // Too many grams to store: it stays in servings. An impossible size is better kept
            // as it was typed than turned into an empty package.
            let largest = (package.usageEntries ?? []).map(\.amountMilli).reduce(package.startingAmountMilli, max)
            guard Quantity.value(largest) * perServing < Quantity.maximumValue else { continue }
            let before = package.startingText
            package.startingAmountMilli = convert(package.startingAmountMilli)
            package.remainingAmountMilli = min(convert(package.remainingAmountMilli), package.startingAmountMilli)
            for entry in package.usageEntries ?? [] where entry.unit == .serving {
                entry.amountMilli = convert(entry.amountMilli)
                entry.unitRaw = base.rawValue
                if let ingredient = entry.mealIngredient, ingredient.unit == .serving {
                    ingredient.amountMilli = entry.amountMilli
                    ingredient.unitRaw = base.rawValue
                }
            }
            package.quantityUnit = base
            package.addEvent(.note, date: date,
                             detail: "\(before) recorded as \(Quantity.text(Quantity.value(package.startingAmountMilli), unit: base)), so later label changes don't alter it")
        }
    }

    // Whether a new label serving would leave packages already bought without servings and
    // nutrition: nothing converts grams to millilitres.
    func losesServings(changingTo size: Double?, _ unit: MeasureUnit) -> Bool {
        (packages ?? []).contains { package in
            // One counted in servings is about to be stored in the current serving's unit.
            let base = package.quantityUnit == .serving ? servingUnit?.baseUnit ?? .serving : package.quantityUnit
            return converter(baseUnit: base).baseUnitsPerServing != nil
                && QuantityConverter(baseUnit: base, servingSize: size, servingUnit: unit).baseUnitsPerServing == nil
        }
    }

    // The most packages one purchase can add at once (e.g. "3 cans of beans").
    static let maxPackagesPerPurchase = 20

    // Buying several of the same thing: `count` separate packages of this product, each with
    // its own amount left, dates, history, and reminders. All are checked before any is made.
    func makePackages(
        count: Int,
        amount: Double,
        unit: MeasureUnit,
        purchaseDate: Date?,
        price: Decimal?,
        expirationDate: Date?,
        expirationSource: ExpirationSource = .entered,
        storageLocation: StorageLocation,
        notes: String = ""
    ) throws -> [GroceryItem] {
        guard (1...Self.maxPackagesPerPurchase).contains(count) else { throw InventoryError.invalidAmount }
        return try (0..<count).map { _ in
            try makePackage(amount: amount, unit: unit, purchaseDate: purchaseDate, price: price,
                            expirationDate: expirationDate, expirationSource: expirationSource,
                            storageLocation: storageLocation, notes: notes)
        }
    }

    // Buying again always creates a NEW package; older packages are never changed.
    // `throws` means this can fail (e.g. an amount with no known conversion) — callers use `try`.
    // A nil `purchaseDate` means the user didn't say when it was bought (e.g. after a scan):
    // the package records that it's unknown instead of inventing a date.
    func makePackage(
        amount: Double,
        unit: MeasureUnit,
        purchaseDate: Date?,
        price: Decimal?,
        expirationDate: Date?,
        expirationSource: ExpirationSource = .entered,
        storageLocation: StorageLocation,
        notes: String = ""
    ) throws -> GroceryItem {
        guard amount > 0, amount < Quantity.maximumValue else { throw InventoryError.invalidAmount }
        let baseUnit = try packageBaseUnit(forEnteredUnit: unit)
        guard let baseAmount = converter(baseUnit: baseUnit).toBase(amount, from: unit) else {
            throw InventoryError.noConversion(from: unit)
        }
        let milli = try Quantity.recordable(baseAmount)

        let package = GroceryItem(
            name: name,
            category: category,
            storageLocation: storageLocation,
            // Unknown: the stored day is only a placeholder for sorting (see `knownPurchaseDate`).
            purchaseDate: purchaseDate ?? .now,
            expirationDate: expirationDate,
            notes: notes
        )
        package.product = self
        package.purchaseDateKnown = purchaseDate != nil
        package.quantityUnit = baseUnit
        package.startingAmountMilli = milli
        package.remainingAmountMilli = milli
        package.price = price
        package.expirationSource = expirationDate == nil ? .entered : expirationSource
        let size = Quantity.text(baseAmount, unit: baseUnit)
        if purchaseDate != nil {
            package.addEvent(.purchased, date: package.purchaseDate, detail: size)
        } else {
            package.addEvent(.added, date: .now, detail: "\(size) · purchase date not entered")
        }
        return package
    }
}
