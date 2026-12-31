//
//  P1QuantityTests.swift
//  Pantry PingTests
//
//  Amounts that must never drift, vanish, or go back wrongly: the last serving of a package,
//  amounts too small or too large to record, editing a meal, and undoing a use.
//

import Foundation
import SwiftData
import Testing
@testable import Pantry_Ping

// Shared by the suites below: an empty in-memory kitchen and quick ways to fill it.
@MainActor
private struct Kitchen {
    let context: ModelContext

    init() throws {
        let container = try ModelContainer(for: Schema(versionedSchema: CurrentSchema.self),
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        context = ModelContext(container)
    }

    func package(_ amount: Double, _ unit: MeasureUnit, serving: (Double, MeasureUnit)? = nil,
                 named name: String = "Rice") throws -> GroceryItem {
        let product = Product(name: name)
        product.servingSize = serving?.0
        product.servingUnit = serving?.1
        context.insert(product)
        let item = try product.makePackage(amount: amount, unit: unit, purchaseDate: .now, price: nil,
                                           expirationDate: nil, storageLocation: .pantry)
        context.insert(item)
        return item
    }

    func meal(_ ingredients: [IngredientDraft] = [], portions: Double? = 4, weight: Double? = nil) throws -> PreparedMeal {
        try MealPrep.makeMeal(name: "Bowls", ingredients: ingredients,
                              yield: .init(portions: portions, cookedWeightGrams: weight),
                              preparedDate: .now, storageLocation: .fridge, expirationDate: nil,
                              expirationSource: .entered, manualBatchNutrition: nil, notes: "", in: context)
    }

    // Saves the meal again, as the Edit Meal form does.
    func correct(_ meal: PreparedMeal, name: String? = nil, _ drafts: [IngredientDraft]? = nil,
                 yield: MealPrep.Yield? = nil) throws {
        try MealPrep.correctMeal(meal, name: name ?? meal.name, ingredients: drafts ?? rows(meal),
                                 yield: yield ?? .init(portions: meal.totalPortions, cookedWeightGrams: meal.totalWeightGrams),
                                 manualBatchNutrition: nil, storageLocation: meal.storageLocation,
                                 expirationDate: nil, expirationSource: .entered, notes: "", in: context)
    }

    func rows(_ meal: PreparedMeal) -> [IngredientDraft] {
        (meal.ingredients ?? []).sorted { $0.name < $1.name }.map(IngredientDraft.init(editing:))
    }
}

// Every serving is rounded to a thousandth of a gram, so the error grows with the number of uses.
@MainActor
struct LastServingTests {
    private let kitchen: Kitchen

    init() throws { kitchen = try Kitchen() }

    @Test(arguments: [MeasureUnit.ounce, .pound, .fluidOunce, .tablespoon, .teaspoon])
    func everyServingOfAPackageCanBeUsed(unit: MeasureUnit) throws {
        // Collected into one failure: a wrong tolerance breaks hundreds of counts at once.
        var unfinished: [Int] = []
        for count in 1...200 {
            let bag = try kitchen.package(Double(count), .serving, serving: (1, unit))
            for _ in 1...count {
                let milli = try bag.milli(for: 1, unit: .serving)
                guard milli <= bag.remainingAmountMilli else { break }
                try bag.use(milli, reason: .ate)
            }
            if bag.remainingAmountMilli != 0 || bag.status != .used || bag.usageEntries?.count != count {
                unfinished.append(count)
            }
        }
        #expect(unfinished.isEmpty)
    }

    @Test(arguments: [1000.0, 750, 453.592, 100])
    func everyPortionOfAMealCanBeEaten(grams: Double) throws {
        var unfinished: [Int] = []
        for count in 1...200 {
            let stew = try kitchen.meal(portions: Double(count), weight: grams)
            for _ in 1...count {
                let milli = try stew.milli(for: 1, unit: .portion)
                guard milli <= stew.remainingAmountMilli else { break }
                try stew.eat(milli)
            }
            if stew.remainingAmountMilli != 0 || stew.status != .used || stew.usageEntries?.count != count {
                unfinished.append(count)
            }
        }
        #expect(unfinished.isEmpty)
    }

    @Test func threePoundBagOfOneOunceServingsFinishesAt48() throws {
        let bag = try kitchen.package(3, .pound, serving: (1, .ounce))
        for _ in 0..<48 { try bag.use(try bag.milli(for: 1, unit: .serving), reason: .ate) }
        #expect(bag.remainingAmountMilli == 0)
    }

    // The allowance for past uses must not grow until it swallows food that's really there.
    @Test func aSmallAmountIsNotRoundedUpAfterManyUses() throws {
        let jar = try kitchen.package(1002, .gram, named: "Yeast")
        for _ in 0..<1000 { try jar.use(1000, reason: .ate) }
        try jar.use(1000, reason: .ate)
        #expect(jar.remainingAmountMilli == 1000)
        #expect(try jar.milli(for: 0.5, unit: .gram) == 500)
    }
}

@MainActor
struct UnrecordableAmountTests {
    private let kitchen: Kitchen

    init() throws { kitchen = try Kitchen() }

    // 0.0004 g is stored as 0. Rounded to "what's left" first, it used to take the last 3 mg.
    @Test func anAmountTooSmallToRecordNeverTakesTheRest() throws {
        let rice = try kitchen.package(1000, .gram)
        try rice.correctAmount(remainingMilli: 3)
        #expect(throws: InventoryError.self) { try rice.milli(for: 0.0004, unit: .gram) }

        let stew = try kitchen.meal(portions: 4, weight: 1000)
        try stew.eat(999_997)
        #expect(throws: InventoryError.self) { try stew.milli(for: 0.0004, unit: .gram) }

        #expect(throws: InventoryError.self) {
            _ = try kitchen.meal([IngredientDraft(name: "Rice", package: rice, amount: 0.0004, unit: .gram)])
        }
        let bowls = try kitchen.meal()
        #expect(throws: InventoryError.self) {
            try kitchen.correct(bowls, [IngredientDraft(name: "Rice", package: rice, amount: 0.0004, unit: .gram)])
        }
        #expect(rice.remainingAmountMilli == 3)
    }

    // 10 billion kg fits in the field but not after converting to grams; it also became 0.
    @Test func anAmountTooLargeToRecordNeverTakesTheRest() throws {
        let rice = try kitchen.package(1000, .gram)
        try rice.correctAmount(remainingMilli: 3)
        #expect(throws: InventoryError.self) { try rice.milli(for: 10_000_000_000, unit: .kilogram) }
        let bowls = try kitchen.meal()
        #expect(throws: InventoryError.self) {
            try kitchen.correct(bowls, [IngredientDraft(name: "Rice", package: rice, amount: 10_000_000_000, unit: .kilogram)])
        }
        #expect(rice.remainingAmountMilli == 3)
    }

    @Test func aCorrectionOnlyMeansNothingLeftWhenZeroIsTyped() throws {
        let rice = try kitchen.package(1000, .gram)
        #expect(throws: InventoryError.self) { try rice.correctionMilli(for: 0.0004, unit: .gram) }
        #expect(throws: InventoryError.self) { try rice.correctionMilli(for: 10_000_000_000, unit: .kilogram) }
        #expect(try rice.correctionMilli(for: 0, unit: .gram) == 0)
        #expect(try rice.correctionMilli(for: 0.001, unit: .gram) == 1)
    }

    @Test func pinningAServingPackageNeverEmptiesIt() throws {
        let product = Product(name: "Bulk")
        kitchen.context.insert(product)
        let sack = try product.makePackage(amount: 10_000_000, unit: .serving, purchaseDate: .now, price: nil,
                                           expirationDate: nil, storageLocation: .pantry)
        kitchen.context.insert(sack)
        // 10 million servings of 1,000 kg is more grams than can be stored.
        product.servingSize = 1000
        product.servingUnit = .kilogram
        product.pinServingPackagesToMeasuredUnits()
        #expect(sack.startingAmountMilli == 10_000_000_000)
        #expect(sack.remainingAmountMilli == 10_000_000_000)
        #expect(sack.quantityUnit == .serving)
    }
}

@MainActor
struct MealEditSafetyTests {
    private let kitchen: Kitchen

    init() throws { kitchen = try Kitchen() }

    @Test func renamingAMealLeavesTheLastTenthOfAGramAlone() throws {
        let rice = try kitchen.package(1000, .gram)
        let meal = try kitchen.meal([IngredientDraft(name: "Rice", package: rice, amount: 500, unit: .gram)])
        try rice.correctAmount(remainingMilli: 100)
        for name in ["One", "Two", "Three", "Four"] {
            try kitchen.correct(meal, name: name)
            #expect(rice.remainingAmountMilli == 100)
            #expect(rice.status == .active)
            #expect(meal.ingredients?.first?.amountMilli == 500_000)
            #expect(rice.usageEntries?.first?.amountMilli == 500_000)
        }
        #expect(meal.name == "Four")
    }

    @Test func undoMealPrepIsNotOfferedWhenThePackageIsNowTooSmall() throws {
        let rice = try kitchen.package(1000, .gram)
        let meal = try kitchen.meal([IngredientDraft(name: "Rice", package: rice, amount: 500, unit: .gram)])
        try rice.correctAmount(remainingMilli: 100_000, packageSizeMilli: 300_000)
        #expect(!meal.canUndoMealPrep)
        let blocker = try #require(meal.undoMealPrepBlocker)
        #expect(blocker.contains("Rice") && blocker.contains("Correct Amount"))
        #expect(throws: InventoryError.self) { try MealPrep.undoMealPrep(meal, in: kitchen.context) }
        #expect(rice.remainingAmountMilli == 100_000)

        // Doing what the message says makes it possible again.
        try rice.correctAmount(remainingMilli: 100_000, packageSizeMilli: 600_000)
        #expect(meal.canUndoMealPrep && meal.undoMealPrepBlocker == nil)
        try MealPrep.undoMealPrep(meal, in: kitchen.context)
        #expect(rice.remainingAmountMilli == 600_000)
    }

    // Correct Amount doesn't work on food that's gone, so the message mustn't suggest it.
    @Test func undoMealPrepDoesntSuggestCorrectingFoodThatsGone() throws {
        let rice = try kitchen.package(1000, .gram)
        let meal = try kitchen.meal([IngredientDraft(name: "Rice", package: rice, amount: 500, unit: .gram)])
        try rice.correctAmount(remainingMilli: 100_000, packageSizeMilli: 300_000)
        try rice.use(100_000, reason: .ate)
        let blocker = try #require(meal.undoMealPrepBlocker)
        #expect(blocker.contains("no longer in your kitchen") && !blocker.contains("Correct Amount"))
    }

    // Two ingredients can fit one at a time but not together.
    @Test func undoMealPrepAddsUpIngredientsFromTheSamePackage() throws {
        let rice = try kitchen.package(1000, .gram)
        let meal = try kitchen.meal([
            IngredientDraft(name: "Rice", package: rice, amount: 200, unit: .gram),
            IngredientDraft(name: "Rice", package: rice, amount: 200, unit: .gram),
        ])
        try rice.correctAmount(remainingMilli: 100_000, packageSizeMilli: 400_000)
        #expect(!meal.canUndoMealPrep)
    }

    // A good portion count used to hide a cooked weight of 0 (and the other way round).
    @Test func portionsAndWeightAreCheckedSeparately() throws {
        for yield in [MealPrep.Yield(portions: 4, cookedWeightGrams: 0), .init(portions: 4, cookedWeightGrams: -1),
                      .init(portions: 0, cookedWeightGrams: 500), .init(portions: .nan, cookedWeightGrams: 500)] {
            #expect(throws: InventoryError.self, "\(yield)") {
                _ = try kitchen.meal(portions: yield.portions, weight: yield.cookedWeightGrams)
            }
        }
        let meal = try kitchen.meal(portions: 4, weight: 800)
        #expect(throws: InventoryError.self) { try kitchen.correct(meal, yield: .init(portions: 0, cookedWeightGrams: 800)) }
        #expect(throws: InventoryError.self) { try kitchen.correct(meal, yield: .init(portions: 4, cookedWeightGrams: 0)) }
        #expect(meal.totalPortions == 4 && meal.totalWeightGrams == 800)
    }

    @Test func aFailedMealChangesNothingAndTryingAgainMakesOne() throws {
        let rice = try kitchen.package(1000, .gram)
        let beans = try kitchen.package(100, .gram, named: "Beans")
        var drafts = [IngredientDraft(name: "Rice", package: rice, amount: 200, unit: .gram),
                      IngredientDraft(name: "Beans", package: beans, amount: 150, unit: .gram)]
        try kitchen.context.save()
        for _ in 0..<2 {
            #expect(throws: InventoryError.self) { _ = try kitchen.meal(drafts) }
            // Neither the ingredients nor the yield may leave anything behind.
            #expect(throws: InventoryError.self) { _ = try kitchen.meal([drafts[0]], portions: 0, weight: 5) }
        }
        #expect(!kitchen.context.hasChanges)
        #expect(rice.remainingAmountMilli == 1_000_000 && beans.remainingAmountMilli == 100_000)

        drafts[1].amount = 50
        let meal = try kitchen.meal(drafts)
        try kitchen.context.save()
        #expect(try kitchen.context.fetchCount(FetchDescriptor<PreparedMeal>()) == 1)
        #expect(try kitchen.context.fetchCount(FetchDescriptor<MealIngredient>()) == 2)
        #expect(try kitchen.context.fetchCount(FetchDescriptor<UsageEntry>()) == 2)

        // The same for editing: one bad row stops the good one too.
        var edited = kitchen.rows(meal)
        for index in edited.indices { edited[index].amount = edited[index].name == "Rice" ? 300 : 999 }
        edited.append(IngredientDraft(name: "Lemon", package: nil, amount: 1, unit: .piece))
        #expect(throws: InventoryError.self) { try kitchen.correct(meal, name: "Changed", edited) }
        #expect(!kitchen.context.hasChanges)
        for index in edited.indices where edited[index].name == "Beans" { edited[index].amount = 60 }
        try kitchen.correct(meal, name: "Changed", edited)
        try kitchen.context.save()
        #expect(rice.remainingAmountMilli == 700_000 && beans.remainingAmountMilli == 40_000)
        #expect(try kitchen.context.fetchCount(FetchDescriptor<MealIngredient>()) == 3)
        #expect(try kitchen.context.fetchCount(FetchDescriptor<UsageEntry>()) == 2)
    }

    @Test func theEditFormOnlyPromisesToPutBackWhatItCan() throws {
        let rice = try kitchen.package(1000, .gram)
        let meal = try kitchen.meal([IngredientDraft(name: "Rice", package: rice, amount: 200, unit: .gram)])
        #expect(!MealFormView.editingFooter(for: meal).contains("nothing goes back"))
        // Undone from the item's History, so the meal has no use left to return.
        try #require(rice.usageEntries?.first).undo(in: kitchen.context)
        #expect(MealFormView.editingFooter(for: meal).contains("nothing goes back"))
        // Removing it is still allowed, and really puts nothing back.
        try kitchen.correct(meal, [])
        #expect(rice.remainingAmountMilli == 1_000_000)
        #expect((meal.ingredients ?? []).isEmpty)
    }
}

@MainActor
struct UndoReturnTests {
    private let kitchen: Kitchen

    init() throws { kitchen = try Kitchen() }

    @Test func undoNormallyPutsTheWholeAmountBack() throws {
        let rice = try kitchen.package(1000, .gram)
        let entry = try rice.use(400_000, reason: .ate)
        #expect(rice.undoReturnMilli(for: entry) == 400_000)
        entry.undo(in: kitchen.context)
        #expect(rice.remainingAmountMilli == 1_000_000)
    }

    @Test func undoSaysHowMuchFitsAfterThePackageWasCorrectedSmaller() throws {
        let rice = try kitchen.package(1000, .gram)
        let entry = try rice.use(400_000, reason: .ate)
        try rice.correctAmount(remainingMilli: 300_000, packageSizeMilli: 500_000)
        #expect(rice.undoReturnMilli(for: entry) == 200_000)
        entry.undo(in: kitchen.context)
        #expect(rice.remainingAmountMilli == 500_000)
    }

    @Test func aFullPackageOrAnotherPackagesUseReturnsNothing() throws {
        let rice = try kitchen.package(1000, .gram), beans = try kitchen.package(1000, .gram, named: "Beans")
        let entry = try rice.use(400_000, reason: .ate)
        #expect(beans.undoReturnMilli(for: entry) == 0)
        try rice.correctAmount(remainingMilli: 500_000, packageSizeMilli: 500_000)
        #expect(rice.undoReturnMilli(for: entry) == 0)
    }
}
