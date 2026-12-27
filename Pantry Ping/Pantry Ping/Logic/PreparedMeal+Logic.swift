//
//  PreparedMeal+Logic.swift
//  Pantry Ping
//

import Foundation
import SwiftData

// Where a meal's nutrition came from.
enum NutritionSource: String {
    case calculated, manual, none
}

extension PreparedMeal {
    var storageLocation: StorageLocation {
        get { StorageLocation(rawValue: storageLocationRaw) ?? .fridge }
        set { storageLocationRaw = newValue.rawValue }
    }

    var status: ItemStatus {
        get { ItemStatus(rawValue: statusRaw) ?? .active }
        set {
            statusRaw = newValue.rawValue
            dateResolved = newValue == .active ? nil : .now
        }
    }

    var expirationSource: ExpirationSource {
        get { ExpirationSource(rawValue: expirationSourceRaw) ?? .entered }
        set { expirationSourceRaw = newValue.rawValue }
    }

    var quantityUnit: MeasureUnit { MeasureUnit(rawValue: quantityUnitRaw) ?? .portion }

    var nutritionSource: NutritionSource { NutritionSource(rawValue: nutritionSourceRaw) ?? .none }

    // Nutrition for the whole batch (values may be nil = unknown).
    var batchNutrition: NutritionFacts {
        get { NutritionFacts(calories: calories, carbs: carbs, protein: protein, fat: fat) }
        set {
            calories = newValue.calories
            carbs = newValue.carbs
            protein = newValue.protein
            fat = newValue.fat
        }
    }

    // Known only when both the portion count and the cooked weight were entered.
    var gramsPerPortion: Double? {
        guard let totalWeightGrams, let totalPortions, totalWeightGrams > 0, totalPortions > 0 else { return nil }
        return totalWeightGrams / totalPortions
    }

    var perPortionNutrition: NutritionFacts? {
        guard let totalPortions, totalPortions > 0, !batchNutrition.isEmpty else { return nil }
        return batchNutrition.scaled(by: 1 / totalPortions)
    }

    var per100gNutrition: NutritionFacts? {
        guard let totalWeightGrams, totalWeightGrams > 0, !batchNutrition.isEmpty else { return nil }
        return batchNutrition.scaled(by: 100 / totalWeightGrams)
    }

    // A converter that treats one portion like a "serving" of the cooked weight.
    var converter: QuantityConverter {
        if quantityUnit == .gram {
            return QuantityConverter(baseUnit: .gram, servingSize: gramsPerPortion, servingUnit: .gram)
        }
        // Still counted in portions when the weight was added after some was eaten: that was recorded
        // in portions. Correcting the weight then changes the grams shown, never the portions.
        return QuantityConverter(baseUnit: .serving, servingSize: gramsPerPortion, servingUnit: .gram)
    }

    // Units that can be logged: portions and/or grams, depending on what's known.
    var enterableUnits: [MeasureUnit] {
        if gramsPerPortion != nil { return [.portion, .gram, .ounce] }
        return quantityUnit == .gram ? [.gram, .ounce] : [.portion]
    }

    // Base-unit value for a typed amount, treating "portion" as a serving of the batch.
    func milli(for value: Double, unit: MeasureUnit) throws -> Int {
        guard value > 0, value < Quantity.maximumValue else { throw InventoryError.invalidAmount }
        let base: Double?
        if unit == quantityUnit {
            base = value
        } else if unit == .portion {
            base = gramsPerPortion.map { value * $0 }
        } else {
            base = converter.toBase(value, from: unit)
        }
        guard let base else { throw InventoryError.noConversion(from: unit) }
        return Quantity.snapped(try Quantity.recordable(base), toRemaining: remainingAmountMilli,
                                uses: (usageEntries ?? []).count, unitSize: base / value)
    }

    var canRestoreToKitchen: Bool {
        status != .active && remainingAmountMilli > 0
    }

    // "3 portions · 450 g" when both are known.
    func amountText(milli: Int) -> String {
        let value = Quantity.value(milli)
        if quantityUnit == .gram {
            let grams = Quantity.text(value, unit: .gram)
            guard let perPortion = gramsPerPortion else { return grams }
            return "\(Quantity.text(value / perPortion, unit: .portion)) · \(grams)"
        }
        let portions = Quantity.text(value, unit: .portion)
        guard let perPortion = gramsPerPortion else { return portions }
        // Stored to a thousandth of a portion, so 100 g can come back as 100.05 g. A whole gram
        // that close (0.005 portions, as in `Quantity.snapped`) is what was meant.
        let grams = value * perPortion
        let whole = grams.rounded()
        return "\(portions) · \(Quantity.text(abs(grams - whole) <= 0.005 * perPortion ? whole : grams, unit: .gram))"
    }

    var remainingText: String { amountText(milli: remainingAmountMilli) }

    // Nutrition for part of the batch, as a share of the starting amount.
    func nutrition(forMilli milli: Int) -> NutritionFacts {
        guard startingAmountMilli > 0 else { return .empty }
        return batchNutrition.scaled(by: Double(milli) / Double(startingAmountMilli))
    }

    // Logs eating some of the meal. Counts toward the daily food log.
    @discardableResult
    func eat(_ milli: Int, on date: Date = .now) throws -> UsageEntry {
        guard status == .active else { throw InventoryError.notActive }
        guard milli > 0 else { throw InventoryError.invalidAmount }
        guard milli <= remainingAmountMilli else {
            throw InventoryError.notEnoughLeft(available: remainingText)
        }
        remainingAmountMilli -= milli
        let entry = UsageEntry(
            date: date,
            reason: .ate,
            amountMilli: milli,
            unit: quantityUnit,
            itemName: name,
            nutrition: nutrition(forMilli: milli)
        )
        entry.preparedMeal = self
        if remainingAmountMilli == 0 {
            status = .used
        }
        return entry
    }

    // Counts of ingredients that do and don't have calories, for the "incomplete" note.
    var ingredientsMissingCalories: Int {
        (ingredients ?? []).filter { $0.calories == nil }.count
    }

    // MARK: - Freshness (same rules as groceries)

    func daysRemaining(now: Date, calendar: Calendar = .current) -> Int? {
        ExpirationStatus.daysRemaining(until: expirationDate, now: now, calendar: calendar)
    }

    func expirationStatus(now: Date) -> ExpirationStatus {
        ExpirationStatus(daysRemaining: daysRemaining(now: now))
    }

    func freshnessText(now: Date) -> String {
        if let days = daysRemaining(now: now) {
            return ExpirationStatus.label(daysRemaining: days, isSuggested: expirationSource == .suggested,
                                          isFrozen: storageLocation == .freezer)
        }
        return "Made \(GroceryItem.relativeDayText(from: preparedDate, now: now))"
    }
}

extension MealIngredient {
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
    var amountText: String { Quantity.text(Quantity.value(amountMilli), unit: unit) }

    // The kitchen item this was taken from, while the use that took it still exists.
    var linkedPackage: GroceryItem? {
        guard let entry = usageEntry, let package = entry.package, entry.unit == package.quantityUnit else { return nil }
        return package
    }

    // Taken from the kitchen, but there's no use left to adjust: recorded before V4, or the
    // use was undone from the item's History. Its amount can't be corrected from the meal.
    var isLockedForCorrection: Bool {
        fromInventory && linkedPackage == nil
    }
}

// One ingredient in the meal form, before anything is saved.
// A struct is a value type: copying it copies the data, which suits form state.
struct IngredientDraft: Identifiable {
    let id = UUID()
    var name: String
    // The inventory package it comes from, or nil for something not tracked.
    var package: GroceryItem?
    var amount: Double
    var unit: MeasureUnit
    // When editing a saved meal: the ingredient this row started from (nil for a new row).
    var existing: MealIngredient? = nil
}

extension IngredientDraft {
    // A row for an ingredient already saved on a meal.
    init(editing ingredient: MealIngredient) {
        self.init(name: ingredient.name, package: ingredient.linkedPackage,
                  amount: Quantity.value(ingredient.amountMilli), unit: ingredient.unit, existing: ingredient)
    }
}

// Creating a prepared meal touches several packages at once, so it lives in one place.
enum MealPrep {
    struct Yield {
        var portions: Double?
        var cookedWeightGrams: Double?

        // Each number that was given must make sense by itself: a good portion count doesn't
        // excuse a cooked weight of 0, or the other way round.
        func check() throws {
            guard portions != nil || cookedWeightGrams != nil else { throw InventoryError.missingYield }
            for (name, value) in [("Portions", portions), ("Cooked weight", cookedWeightGrams)] {
                guard let value else { continue }
                guard value > 0 else { throw InventoryError.unreadable("\(name) must be more than zero.") }
                guard value < Quantity.maximumValue else { throw InventoryError.unreadable("\(name) is too large.") }
            }
        }
    }

    // Checks every ingredient amount FIRST, then takes them out of their packages, so a
    // problem part-way never leaves the inventory half-updated.
    static func makeMeal(
        name: String,
        ingredients: [IngredientDraft],
        yield: Yield,
        preparedDate: Date,
        storageLocation: StorageLocation,
        expirationDate: Date?,
        expirationSource: ExpirationSource,
        manualBatchNutrition: NutritionFacts?,
        notes: String,
        in context: ModelContext
    ) throws -> PreparedMeal {
        try yield.check()
        let portions = yield.portions
        let weight = yield.cookedWeightGrams
        let starting = try Quantity.recordable(weight ?? portions ?? 1)

        // 1. Validate: convert each amount and make sure no package is over-drawn,
        //    even when two ingredients come from the same package.
        var milliByDraft: [UUID: Int] = [:]
        var totalByPackage: [PersistentIdentifier: Int] = [:]
        for draft in ingredients {
            guard let package = draft.package else {
                _ = try untrackedMilli(draft)
                continue
            }
            guard package.status == .active else { throw InventoryError.notActive }
            // What earlier ingredients already take doesn't count as left, so two halves of one
            // bag really finish it, even when both halves round up.
            let left = package.remainingAmountMilli - totalByPackage[package.persistentModelID, default: 0]
            let milli = try package.milli(for: draft.amount, unit: draft.unit, available: left)
            milliByDraft[draft.id] = milli
            totalByPackage[package.persistentModelID, default: 0] += milli
            if totalByPackage[package.persistentModelID, default: 0] > package.remainingAmountMilli {
                throw InventoryError.notEnoughLeft(available: "\(package.displayName): \(package.remainingText)")
            }
        }

        // 2. Create the meal.
        // Stored at noon, like every other calendar-day date in the app.
        let meal = PreparedMeal(name: name, preparedDate: CalendarDay.noon(preparedDate), storageLocation: storageLocation)
        meal.totalPortions = portions
        meal.totalWeightGrams = weight
        meal.quantityUnitRaw = (weight != nil ? MeasureUnit.gram : MeasureUnit.portion).rawValue
        meal.startingAmountMilli = starting
        meal.remainingAmountMilli = starting
        meal.expirationDate = expirationDate.map { CalendarDay.noon($0) }
        meal.expirationSource = expirationDate == nil ? .entered : expirationSource
        meal.notes = notes

        // 3. Take ingredients out of inventory and record them on the meal.
        var total = NutritionTotal()
        for draft in ingredients {
            let ingredient: MealIngredient
            if let package = draft.package, let milli = milliByDraft[draft.id] {
                let entry = try package.use(milli, reason: .mealPrep, on: preparedDate)
                ingredient = MealIngredient(name: package.displayName, amountMilli: milli, unit: package.quantityUnit,
                                            fromInventory: true, nutrition: entry.nutrition)
                // Remembering the exact use lets a later correction move only the difference.
                ingredient.usageEntry = entry
            } else {
                // Not tracked in the kitchen: recorded as typed, with no nutrition.
                ingredient = MealIngredient(name: draft.name, amountMilli: Quantity.milli(draft.amount), unit: draft.unit,
                                            fromInventory: false, nutrition: .empty)
            }
            ingredient.meal = meal
            total.add(ingredient.nutrition)
        }

        // Inserted last, so nothing half-built is ever saved.
        context.insert(meal)

        // 4. Nutrition: typed-in values win; otherwise add up ingredients, keeping only
        //    values every ingredient had (an incomplete sum is never shown as exact).
        if let manual = manualBatchNutrition, !manual.isEmpty {
            meal.batchNutrition = manual
            meal.nutritionSourceRaw = NutritionSource.manual.rawValue
        } else if !ingredients.isEmpty, !total.completeFacts.isEmpty {
            meal.batchNutrition = total.completeFacts
            meal.nutritionSourceRaw = NutritionSource.calculated.rawValue
        }
        return meal
    }
}

// MARK: - Correcting a meal

extension MealPrep {
    // Fixes a saved meal: name, ingredients and their amounts, yield, nutrition, and details.
    // An edit corrects a mistake, so only the DIFFERENCE moves in or out of each item:
    // 200 g → 150 g of chicken puts 50 g back; 150 g → 200 g takes 50 g more. Removing an
    // ingredient puts its amount back; adding one takes it out. Like making a meal, every
    // change is checked first, and nothing is touched unless all of them are valid.
    // What was already eaten stays logged exactly as it was.
    // (Deleting a meal is different: it never puts anything back — see `undoMealPrep`.)
    static func correctMeal(
        _ meal: PreparedMeal,
        name: String,
        ingredients drafts: [IngredientDraft],
        yield: Yield,
        manualBatchNutrition: NutritionFacts?,
        storageLocation: StorageLocation,
        expirationDate: Date?,
        expirationSource: ExpirationSource,
        notes: String,
        on date: Date = .now,
        in context: ModelContext
    ) throws {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { throw InventoryError.missingName }

        // 1. Yield. Once something has been eaten, the unit the meal is tracked in (portions or
        //    grams) stays the same, because that was recorded in it. Before, it's chosen like a new meal's.
        try yield.check()
        let portions = yield.portions
        let weight = yield.cookedWeightGrams
        let alreadyGone = meal.startingAmountMilli - meal.remainingAmountMilli
        let isUntouched = alreadyGone == 0 && (meal.usageEntries ?? []).isEmpty
        let trackedUnit = isUntouched ? (weight != nil ? .gram : .portion) : meal.quantityUnit
        guard let trackedAmount = trackedUnit == .gram ? weight : portions else {
            throw InventoryError.cantCorrect(trackedUnit == .gram
                ? "This meal is tracked by its cooked weight, so the weight can't be left blank."
                : "This meal is tracked by portions, so the number of portions can't be left blank.")
        }
        let newStarting = try Quantity.recordable(trackedAmount)
        guard newStarting >= alreadyGone else {
            throw InventoryError.cantCorrect(
                "\(meal.amountText(milli: alreadyGone)) of this meal is already logged, so the yield can't be less than that.")
        }

        // 2. Ingredients: work out every change and the net effect on each item.
        struct AmountChange {
            let ingredient: MealIngredient
            let entry: UsageEntry
            let newMilli: Int
        }
        var amountChanges: [AmountChange] = []
        var untrackedEdits: [(ingredient: MealIngredient, draft: IngredientDraft)] = []
        var additions: [(draft: IngredientDraft, package: GroceryItem?, milli: Int)] = []
        // Positive = more taken out of the item, negative = put back.
        var netByPackage: [PersistentIdentifier: Int] = [:]
        var packages: [PersistentIdentifier: GroceryItem] = [:]
        func record(_ package: GroceryItem, _ delta: Int) {
            packages[package.persistentModelID] = package
            netByPackage[package.persistentModelID, default: 0] += delta
        }

        let current = meal.ingredients ?? []
        let keptIDs = Set(drafts.compactMap { $0.existing?.persistentModelID })
        let removed = current.filter { !keptIDs.contains($0.persistentModelID) }
        // First, so what they free can be used by the other ingredients.
        for ingredient in removed {
            if let package = ingredient.linkedPackage, let entry = ingredient.usageEntry {
                record(package, -entry.amountMilli)
            }
        }
        // What's in the item after the changes worked out so far.
        func left(in package: GroceryItem) -> Int {
            package.remainingAmountMilli - netByPackage[package.persistentModelID, default: 0]
        }

        for draft in drafts {
            if let ingredient = draft.existing {
                guard ingredient.meal?.persistentModelID == meal.persistentModelID else {
                    throw InventoryError.cantCorrect("\(ingredient.name) belongs to a different meal.")
                }
                // An amount nobody changed is left exactly as it is. Converting it again could
                // round it to "everything that's left" and take food this edit never mentioned.
                let isUnchanged = Quantity.milli(draft.amount) == ingredient.amountMilli && draft.unit == ingredient.unit
                if let package = ingredient.linkedPackage, let entry = ingredient.usageEntry {
                    if isUnchanged { continue }
                    let old = entry.amountMilli
                    let new = try package.milli(for: draft.amount, unit: draft.unit,
                                                available: left(in: package) + old)
                    if new != old {
                        amountChanges.append(AmountChange(ingredient: ingredient, entry: entry, newMilli: new))
                        record(package, new - old)
                    }
                } else if ingredient.fromInventory {
                    guard isUnchanged else {
                        throw InventoryError.cantCorrect(
                            "\(ingredient.name) can't be changed here because it's no longer linked to an item in your kitchen. To fix the amount, undo that use in the item's History.")
                    }
                } else {
                    if !isUnchanged { _ = try untrackedMilli(draft) }
                    untrackedEdits.append((ingredient, draft))
                }
            } else if let package = draft.package {
                guard package.status == .active else {
                    throw InventoryError.cantCorrect("\(package.displayName) is no longer in your kitchen.")
                }
                let new = try package.milli(for: draft.amount, unit: draft.unit, available: left(in: package))
                additions.append((draft, package, new))
                record(package, new)
            } else {
                additions.append((draft, nil, try untrackedMilli(draft)))
            }
        }

        // 3. Each item's net change must fit: never below zero, never above its package size.
        for (id, net) in netByPackage {
            guard let package = packages[id] else { continue }
            if net > 0 {
                guard package.status == .active else {
                    throw InventoryError.cantCorrect("\(package.displayName) is no longer in your kitchen, so no more can be taken from it.")
                }
                guard net <= package.remainingAmountMilli else {
                    throw InventoryError.notEnoughLeft(available: "\(package.displayName): \(package.remainingText)")
                }
            } else if net < 0, !package.canTakeBack(-net) {
                throw InventoryError.cantCorrect(
                    "That would put more back into \(package.displayName) than its package size (\(package.startingText)). Correct that item's amount first.")
            }
        }

        // 4. Everything is valid: apply it. One net change per item, so nothing is counted twice.
        for (id, net) in netByPackage where net != 0 {
            guard let package = packages[id] else { continue }
            let wasEmpty = package.remainingAmountMilli == 0
            let moved = package.amountText(milli: abs(net))
            package.remainingAmountMilli = min(package.startingAmountMilli, package.remainingAmountMilli - net)
            package.addEvent(.corrected, date: date,
                             detail: "Meal “\(trimmedName)”: \(net > 0 ? "\(moved) more used" : "\(moved) put back")")
            if package.remainingAmountMilli == 0 && package.status == .active {
                package.finish(on: date, detail: "All used up")
            } else if wasEmpty && package.remainingAmountMilli > 0 && package.status == .used {
                package.restoreToKitchen(on: date)
            }
        }
        for change in amountChanges {
            // Nutrition was saved for the old amount; scale it, so later product edits don't leak in.
            let factor = Double(change.newMilli) / Double(max(change.entry.amountMilli, 1))
            change.entry.nutrition = change.entry.nutrition.scaled(by: factor)
            change.entry.amountMilli = change.newMilli
            change.ingredient.amountMilli = change.newMilli
            change.ingredient.nutrition = change.entry.nutrition
        }
        for edit in untrackedEdits {
            let trimmed = edit.draft.name.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty { edit.ingredient.name = trimmed }
            edit.ingredient.amountMilli = Quantity.milli(edit.draft.amount)
            edit.ingredient.unitRaw = edit.draft.unit.rawValue
        }
        for ingredient in removed {
            // Its amount was put back above, so its use record goes too. Unlinking first
            // takes them out of the meal's and package's lists right away; SwiftData would
            // otherwise keep showing deleted objects there until the next save.
            if ingredient.linkedPackage != nil, let entry = ingredient.usageEntry {
                entry.package = nil
                context.delete(entry)
            }
            ingredient.meal = nil
            context.delete(ingredient)
        }
        var finalIngredients = current.filter { keptIDs.contains($0.persistentModelID) }
        for addition in additions {
            let ingredient: MealIngredient
            if let package = addition.package {
                let entry = package.makeUsageEntry(addition.milli, reason: .mealPrep, on: meal.preparedDate)
                ingredient = MealIngredient(name: package.displayName, amountMilli: addition.milli, unit: package.quantityUnit,
                                            fromInventory: true, nutrition: entry.nutrition)
                ingredient.usageEntry = entry
            } else {
                ingredient = MealIngredient(name: addition.draft.name, amountMilli: addition.milli, unit: addition.draft.unit,
                                            fromInventory: false, nutrition: .empty)
            }
            ingredient.meal = meal
            finalIngredients.append(ingredient)
        }

        // Yield: what's already been eaten stays eaten; the rest follows the new total.
        let mealWasEmpty = meal.remainingAmountMilli == 0
        meal.totalPortions = portions
        meal.totalWeightGrams = weight
        meal.quantityUnitRaw = trackedUnit.rawValue
        meal.startingAmountMilli = newStarting
        meal.remainingAmountMilli = newStarting - alreadyGone
        if meal.remainingAmountMilli == 0 && meal.status == .active {
            meal.status = .used
        } else if mealWasEmpty && meal.remainingAmountMilli > 0 && meal.status == .used {
            meal.status = .active
        }

        // Nutrition: typed-in values win; otherwise recalculated from the ingredients.
        if let manual = manualBatchNutrition, !manual.isEmpty {
            meal.batchNutrition = manual
            meal.nutritionSourceRaw = NutritionSource.manual.rawValue
        } else {
            var total = NutritionTotal()
            finalIngredients.forEach { total.add($0.nutrition) }
            let complete = finalIngredients.isEmpty ? NutritionFacts.empty : total.completeFacts
            meal.batchNutrition = complete
            meal.nutritionSourceRaw = (complete.isEmpty ? NutritionSource.none : .calculated).rawValue
        }

        meal.name = trimmedName
        meal.storageLocation = storageLocation
        meal.expirationDate = expirationDate.map { CalendarDay.noon($0) }
        meal.expirationSource = expirationDate == nil ? .entered : expirationSource
        meal.notes = notes
    }

    // The amount of an ingredient that isn't tracked in the kitchen, kept in the unit it was typed in.
    private static func untrackedMilli(_ draft: IngredientDraft) throws -> Int {
        guard draft.amount > 0, draft.amount < Quantity.maximumValue else { throw InventoryError.invalidAmount }
        return try Quantity.recordable(draft.amount)
    }
}

// MARK: - Undoing a meal prep

extension PreparedMeal {
    // "Undo Meal Prep" is for a meal that was recorded by mistake. It's only offered while
    // nothing has been eaten: once some is eaten, the rest is cooked food in your fridge,
    // and putting raw ingredients back would count the same food twice.
    var canUndoMealPrep: Bool { undoMealPrepBlocker == nil }

    // Why "Undo Meal Prep" isn't available, or nil when it is. This is the only check there is:
    // `undoMealPrep` uses it too, so an undo that's offered always works.
    var undoMealPrepBlocker: String? {
        if status != .active { return "This meal is no longer in your kitchen." }
        if remainingAmountMilli != startingAmountMilli || !(usageEntries ?? []).isEmpty {
            return "Some of this meal has been eaten, so its ingredients can't go back — the rest is cooked food now."
        }
        if (ingredients ?? []).contains(where: \.isLockedForCorrection) {
            return "Some ingredients are no longer linked to items in your kitchen (recorded before this update, or already put back)."
        }
        // The package size may have been corrected to a smaller one since the meal was made.
        // One that has left the kitchen comes first: fixing the others wouldn't help then.
        let conflicts = amountsToPutBack.filter { !$0.package.canTakeBack($0.milli) }
        if let (package, milli) = conflicts.first(where: { $0.package.status != .active }) ?? conflicts.first {
            let conflict = "Putting \(package.amountText(milli: milli)) back into \(package.displayName) would be more than its package size (\(package.startingText))."
            // Correct Amount only works on food that's still in the kitchen.
            guard package.status == .active else {
                return "\(conflict) \(package.displayName) is no longer in your kitchen, so this meal prep can't be undone."
            }
            return "\(conflict) Open \(package.displayName), tap Correct Amount, and fix its package size or what's left. Then try again."
        }
        return nil
    }

    // Whether to show the button. Not the same as `canUndoMealPrep`: when only the size of a
    // package in the kitchen is in the way, the user can fix that, so the button stays and
    // tapping it says what to do. It's hidden when undoing is out for good.
    var offersUndoMealPrep: Bool {
        status == .active && remainingAmountMilli == startingAmountMilli && (usageEntries ?? []).isEmpty
            && !(ingredients ?? []).contains(where: \.isLockedForCorrection)
            && amountsToPutBack.allSatisfy { $0.package.status == .active || $0.package.canTakeBack($0.milli) }
    }

    // What the "Undo Meal Prep" question says. An item that was used up or thrown away since
    // stays where it is, so its food doesn't come back into the kitchen.
    var undoMealPrepMessage: String {
        let gone = amountsToPutBack.map(\.package).filter { package in
            package.status != .active && !(package.status == .used && package.remainingAmountMilli == 0)
        }
        guard !gone.isEmpty else { return "Every ingredient goes back into your kitchen and the meal is removed." }
        let names = gone.map(\.displayName).formatted(.list(type: .and))
        return "The ingredients go back into their items and the meal is removed. \(names) \(gone.count == 1 ? "is" : "are") no longer in your kitchen, so that amount only goes back into the item's record in History."
    }

    // What undoing the meal prep returns, added up per package, because two ingredients can come
    // from the same one.
    fileprivate var amountsToPutBack: [(package: GroceryItem, milli: Int)] {
        var amounts: [PersistentIdentifier: (package: GroceryItem, milli: Int)] = [:]
        for ingredient in ingredients ?? [] {
            guard let package = ingredient.linkedPackage, let entry = ingredient.usageEntry else { continue }
            amounts[package.persistentModelID, default: (package, 0)].milli += entry.amountMilli
        }
        // Same order every time, so the message doesn't switch between two packages.
        return amounts.values.sorted { $0.package.displayName < $1.package.displayName }
    }
}

extension MealPrep {
    // Puts every kitchen ingredient back exactly as it was taken, then deletes the meal.
    // Checks everything first; on any problem nothing changes.
    static func undoMealPrep(_ meal: PreparedMeal, on date: Date = .now, in context: ModelContext) throws {
        if let blocker = meal.undoMealPrepBlocker { throw InventoryError.cantCorrect(blocker) }
        for (package, milli) in meal.amountsToPutBack {
            let wasEmpty = package.remainingAmountMilli == 0
            package.remainingAmountMilli = min(package.startingAmountMilli, package.remainingAmountMilli + milli)
            package.addEvent(.corrected, date: date,
                             detail: "Meal prep “\(meal.name)” undone: \(package.amountText(milli: milli)) put back")
            if wasEmpty && package.status == .used {
                package.restoreToKitchen(on: date)
            }
        }
        for ingredient in meal.ingredients ?? [] {
            if ingredient.linkedPackage != nil, let entry = ingredient.usageEntry {
                entry.package = nil
                context.delete(entry)
            }
        }
        context.delete(meal)
    }
}
