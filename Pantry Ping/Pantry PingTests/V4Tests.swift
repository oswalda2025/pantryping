//
//  V4Tests.swift
//  Pantry PingTests
//
//  Database version 4 and the features it enables: the V3 → V4 upgrade, unknown purchase
//  dates, correcting an amount by hand, correcting a meal, and undoing a meal prep.
//

import Foundation
import SwiftData
import Testing
@testable import Pantry_Ping

// Opens a real on-disk version-3 database with the current app, as an update would.
@MainActor
struct MigrationV3Tests {
    @Test func v3DataUpgradesToV4WithEveryModelIntact() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "v3.store")
        defer { try? FileManager.default.removeItem(at: folder) }
        let bought = CalendarDay.noon(Calendar.current.date(byAdding: .day, value: -4, to: .now)!)
        let useBy = CalendarDay.noon(Calendar.current.date(byAdding: .day, value: 5, to: .now)!)
        let photo = Data([0xFF, 0xD8, 0xFF, 0x01, 0x02])

        // 1. Write V3 data with every kind of record, then close the database.
        do {
            let v3 = try ModelContainer(for: Schema(versionedSchema: SchemaV3.self),
                                        configurations: ModelConfiguration(url: url))
            let context = ModelContext(v3)
            let granola = SchemaV3.Product(name: "Granola")
            granola.servingSize = 62
            granola.servingUnitRaw = "g"
            granola.calories = 260
            granola.protein = 10
            granola.barcode = "016000275287"
            granola.nutritionSourceRaw = "usda"
            granola.photoData = photo

            let box = SchemaV3.GroceryItem(name: "Granola", purchaseDate: bought, expirationDate: useBy)
            box.product = granola
            box.quantityUnitRaw = "g"
            box.startingAmountMilli = 310_000
            box.remainingAmountMilli = 148_000
            box.price = Decimal(string: "4.99")

            let ate = SchemaV3.UsageEntry(date: .now, reason: .ate, amountMilli: 31_000, unit: .gram,
                                          itemName: "Granola", nutrition: NutritionFacts(calories: 130))
            ate.package = box
            let prep = SchemaV3.UsageEntry(date: .now, reason: .mealPrep, amountMilli: 131_000, unit: .gram,
                                           itemName: "Granola", nutrition: .empty)
            prep.package = box
            let event = SchemaV3.FoodEvent(kind: .purchased, date: bought, detail: "310 g")
            event.package = box

            let meal = SchemaV3.PreparedMeal(name: "Parfaits")
            meal.totalPortions = 4
            meal.quantityUnitRaw = "portion"
            meal.startingAmountMilli = 4000
            meal.remainingAmountMilli = 3000
            meal.calories = 1200
            meal.nutritionSourceRaw = "manual"
            let ingredient = SchemaV3.MealIngredient(name: "Granola", amountMilli: 131_000, unit: .gram,
                                                     fromInventory: true, nutrition: .empty)
            ingredient.meal = meal
            let eaten = SchemaV3.UsageEntry(date: .now, reason: .ate, amountMilli: 1000, unit: .portion,
                                            itemName: "Parfaits", nutrition: NutritionFacts(calories: 300))
            eaten.preparedMeal = meal

            let shopping = SchemaV3.ShoppingItem(name: "Granola", product: granola)
            context.insert(granola)
            context.insert(box)
            context.insert(meal)
            context.insert(shopping)
            try context.save()
        }

        #expect(DatabaseLoader.health(ofStoreAt: url) == .healthy, "an old store is not damaged")

        // 2. Open it with the current schema and migration plan.
        let container = try ModelContainer(for: Schema(versionedSchema: CurrentSchema.self),
                                           migrationPlan: PantryPingMigrationPlan.self,
                                           configurations: ModelConfiguration(url: url))
        let context = ModelContext(container)
        let product = try #require(try context.fetch(FetchDescriptor<Product>()).first)
        let box = try #require(try context.fetch(FetchDescriptor<GroceryItem>()).first)
        let meal = try #require(try context.fetch(FetchDescriptor<PreparedMeal>()).first)
        let entries = try context.fetch(FetchDescriptor<UsageEntry>())

        // Products: nutrition, barcode, source, photo.
        #expect(product.calories == 260 && product.protein == 10)
        #expect(product.barcode == "016000275287")
        #expect(product.nutritionSource == .usda)
        #expect(product.photoData == photo)
        // Packages: amounts, dates, price, links, history — and the purchase date stays known.
        // Shown with the phone's own decimal separator.
        #expect(box.remainingText == "148 g · \(2.39.formatted()) servings")
        #expect(box.purchaseDate == bought && box.purchaseDateKnown)
        #expect(box.knownPurchaseDate == bought)
        #expect(box.expirationDate == useBy && box.originalExpirationDate == useBy)
        #expect(box.price == Decimal(string: "4.99"))
        #expect(box.product === product)
        #expect(box.events?.count == 1)
        // Uses: all three survive, all exact, with their sources.
        #expect(entries.count == 3)
        #expect(entries.allSatisfy { !$0.isEstimate })
        #expect(entries.filter { $0.package === box }.count == 2)
        // Meals: yield, nutrition, ingredients, what was eaten. Older ingredients have no
        // link to a use, so they're locked against amount corrections (never guessed).
        #expect(meal.remainingText == "3 portions")
        #expect(meal.calories == 1200 && meal.nutritionSource == .manual)
        #expect(meal.ingredients?.count == 1)
        let ingredient = try #require(meal.ingredients?.first)
        #expect(ingredient.usageEntry == nil && ingredient.isLockedForCorrection)
        #expect(meal.usageEntries?.count == 1)
        // Shopping list keeps its product link.
        #expect(try context.fetch(FetchDescriptor<ShoppingItem>()).first?.product === product)
    }
}

@MainActor
struct UnknownPurchaseDateTests {
    let context: ModelContext

    init() throws {
        let container = try ModelContainer(for: Schema(versionedSchema: CurrentSchema.self),
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        context = ModelContext(container)
    }

    @Test func onlyAUseByDateStoresThePurchaseDateAsUnknown() throws {
        let product = Product(name: "Cheerios")
        context.insert(product)
        let useBy = Calendar.current.date(byAdding: .day, value: 30, to: .now)!
        let box = try product.makePackage(amount: 510, unit: .gram, purchaseDate: nil, price: nil,
                                          expirationDate: useBy, storageLocation: .pantry)
        #expect(!box.purchaseDateKnown)
        #expect(box.knownPurchaseDate == nil)
        #expect(box.purchaseLabel.hasPrefix("Added "))
        // History says "Added", never "Bought" on a day nobody entered.
        let kinds = (box.events ?? []).map(\.kindRaw)
        #expect(kinds == [FoodEventKind.added.rawValue])
        #expect(box.expirationDate == CalendarDay.noon(useBy))
    }

    @Test func aGivenPurchaseDateIsKnownEvenWhenItIsToday() throws {
        let product = Product(name: "Milk")
        context.insert(product)
        let carton = try product.makePackage(amount: 1, unit: .piece, purchaseDate: .now, price: nil,
                                             expirationDate: nil, storageLocation: .fridge)
        #expect(carton.purchaseDateKnown)
        #expect(carton.knownPurchaseDate == CalendarDay.noon(.now))
        #expect((carton.events ?? []).map(\.kindRaw) == [FoodEventKind.purchased.rawValue])
    }
}

@MainActor
struct AmountCorrectionTests {
    let container: ModelContainer
    let context: ModelContext

    init() throws {
        container = try ModelContainer(for: Schema(versionedSchema: CurrentSchema.self),
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        context = ModelContext(container)
    }

    private func chicken(_ grams: Double = 500) throws -> GroceryItem {
        let product = Product(name: "Chicken")
        product.servingSize = 100
        product.servingUnit = .gram
        product.calories = 165
        context.insert(product)
        let pack = try product.makePackage(amount: grams, unit: .gram, purchaseDate: .now, price: nil,
                                           expirationDate: nil, storageLocation: .fridge)
        context.insert(pack)
        return pack
    }

    @Test func weighingItCorrects500gTo347gWithoutLoggingAnything() throws {
        let pack = try chicken()
        try pack.correctAmount(remainingMilli: try pack.correctionMilli(for: 347, unit: .gram))
        #expect(pack.remainingAmountMilli == 347_000)
        #expect(pack.startingAmountMilli == 500_000)
        #expect(pack.status == .active)
        // Not a use: nothing in the Food Log, nothing to undo.
        #expect((pack.usageEntries ?? []).isEmpty)
        #expect(try context.fetch(FetchDescriptor<UsageEntry>()).isEmpty)
        let correction = try #require(pack.events?.first { $0.kindRaw == FoodEventKind.corrected.rawValue })
        // Shown with the phone's own decimal separator.
        #expect(correction.detail == "Amount left: 500 g · 5 servings → 347 g · \(3.47.formatted()) servings")
    }

    @Test func correctingToZeroMeansNothingIsLeft() throws {
        let pack = try chicken()
        try pack.correctAmount(remainingMilli: 0)
        #expect(pack.remainingAmountMilli == 0)
        #expect(pack.status == .used)
    }

    @Test func negativeNonsenseAndImpossibleConversionsAreRejected() throws {
        let pack = try chicken()
        #expect(throws: InventoryError.negativeAmount) { try pack.correctionMilli(for: -5, unit: .gram) }
        #expect(throws: InventoryError.invalidAmount) { try pack.correctionMilli(for: .nan, unit: .gram) }
        #expect(throws: InventoryError.invalidAmount) { try pack.correctionMilli(for: .infinity, unit: .gram) }
        // Grams can't become millilitres without knowing the food's density.
        #expect(throws: InventoryError.noConversion(from: .milliliter)) { try pack.correctionMilli(for: 200, unit: .milliliter) }
        #expect(throws: InventoryError.negativeAmount) { try pack.correctAmount(remainingMilli: -1) }
        // More than the package holds needs the package size fixed too.
        #expect(throws: InventoryError.self) { try pack.correctAmount(remainingMilli: 600_000) }
        #expect(pack.remainingAmountMilli == 500_000)
        // Ounces convert; the package size can be corrected at the same time.
        try pack.correctAmount(remainingMilli: try pack.correctionMilli(for: 20, unit: .ounce),
                               packageSizeMilli: 600_000)
        #expect(pack.startingAmountMilli == 600_000)
        #expect(pack.remainingText.hasPrefix("567 g"))
    }

    @Test func aCorrectionSurvivesClosingAndReopeningTheDatabase() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "correction.store")
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            let disk = try ModelContainer(for: Schema(versionedSchema: CurrentSchema.self),
                                          migrationPlan: PantryPingMigrationPlan.self,
                                          configurations: ModelConfiguration(url: url))
            let context = ModelContext(disk)
            let product = Product(name: "Rice")
            context.insert(product)
            let bag = try product.makePackage(amount: 1000, unit: .gram, purchaseDate: .now, price: nil,
                                              expirationDate: nil, storageLocation: .pantry)
            context.insert(bag)
            try bag.correctAmount(remainingMilli: 640_000)
            try context.save()
        }
        let reopened = try ModelContainer(for: Schema(versionedSchema: CurrentSchema.self),
                                          migrationPlan: PantryPingMigrationPlan.self,
                                          configurations: ModelConfiguration(url: url))
        let bag = try #require(try ModelContext(reopened).fetch(FetchDescriptor<GroceryItem>()).first)
        #expect(bag.remainingAmountMilli == 640_000)
        #expect((bag.events ?? []).contains { $0.kindRaw == FoodEventKind.corrected.rawValue })
        #expect((bag.usageEntries ?? []).isEmpty)
    }
}

@MainActor
struct MealCorrectionTests {
    let context: ModelContext

    init() throws {
        let container = try ModelContainer(for: Schema(versionedSchema: CurrentSchema.self),
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        context = ModelContext(container)
    }

    private func package(_ name: String, grams: Double, calories: Double? = nil) throws -> GroceryItem {
        let product = Product(name: name)
        product.servingSize = 100
        product.servingUnit = .gram
        product.calories = calories
        context.insert(product)
        let item = try product.makePackage(amount: grams, unit: .gram, purchaseDate: .now, price: nil,
                                           expirationDate: nil, storageLocation: .fridge)
        context.insert(item)
        return item
    }

    private func makeMeal(_ ingredients: [IngredientDraft], portions: Double = 4) throws -> PreparedMeal {
        try MealPrep.makeMeal(name: "Chicken Rice", ingredients: ingredients, yield: .init(portions: portions),
                              preparedDate: .now, storageLocation: .fridge, expirationDate: nil,
                              expirationSource: .entered, manualBatchNutrition: nil, notes: "", in: context)
    }

    // Re-saves the meal with these ingredient rows (and its current yield unless given).
    private func correct(_ meal: PreparedMeal, _ drafts: [IngredientDraft], portions: Double? = nil,
                         name: String? = nil) throws {
        try MealPrep.correctMeal(meal, name: name ?? meal.name, ingredients: drafts,
                                 yield: .init(portions: portions ?? meal.totalPortions, cookedWeightGrams: meal.totalWeightGrams),
                                 manualBatchNutrition: nil, storageLocation: meal.storageLocation,
                                 expirationDate: meal.expirationDate, expirationSource: meal.expirationSource,
                                 notes: meal.notes, in: context)
    }

    private func rows(_ meal: PreparedMeal) -> [IngredientDraft] {
        (meal.ingredients ?? []).sorted { $0.name < $1.name }.map(IngredientDraft.init(editing:))
    }

    private func setAmount(_ grams: Double, of name: String, in drafts: [IngredientDraft]) -> [IngredientDraft] {
        drafts.map { draft in
            var copy = draft
            if draft.name == name { copy.amount = grams; copy.unit = .gram }
            return copy
        }
    }

    @Test func newMealIngredientsAreLinkedToTheirUses() throws {
        let chicken = try package("Chicken", grams: 500)
        let meal = try makeMeal([IngredientDraft(name: "Chicken", package: chicken, amount: 200, unit: .gram)])
        let ingredient = try #require(meal.ingredients?.first)
        #expect(ingredient.usageEntry?.package === chicken)
        #expect(ingredient.usageEntry?.reason == .mealPrep)
        #expect(!ingredient.isLockedForCorrection)
    }

    @Test func correcting200gTo150gPutsBack50g() throws {
        let chicken = try package("Chicken", grams: 500, calories: 165)
        let meal = try makeMeal([IngredientDraft(name: "Chicken", package: chicken, amount: 200, unit: .gram)])
        #expect(chicken.remainingAmountMilli == 300_000)
        try correct(meal, setAmount(150, of: "Chicken", in: rows(meal)))
        #expect(chicken.remainingAmountMilli == 350_000)
        // The use itself now says 150 g, with nutrition for 150 g.
        let entry = try #require(chicken.usageEntries?.first)
        #expect(entry.amountMilli == 150_000)
        #expect(abs((entry.calories ?? 0) - 247.5) < 0.001)
        #expect(meal.calories.map { abs($0 - 247.5) < 0.001 } == true)
        #expect((chicken.usageEntries ?? []).count == 1)
    }

    @Test func correcting150gTo200gTakesOnly50gMore() throws {
        let chicken = try package("Chicken", grams: 500)
        let meal = try makeMeal([IngredientDraft(name: "Chicken", package: chicken, amount: 150, unit: .gram)])
        try correct(meal, setAmount(200, of: "Chicken", in: rows(meal)))
        #expect(chicken.remainingAmountMilli == 300_000)
    }

    @Test func correctingTheSameMealAgainAndAgainNeverDoubleCounts() throws {
        let chicken = try package("Chicken", grams: 500)
        let meal = try makeMeal([IngredientDraft(name: "Chicken", package: chicken, amount: 200, unit: .gram)])
        for grams in [150.0, 180, 180, 120, 200] {
            try correct(meal, setAmount(grams, of: "Chicken", in: rows(meal)))
            #expect(chicken.remainingAmountMilli == Quantity.milli(500 - grams))
        }
    }

    @Test func aCorrectionCantTakeMoreThanIsLeft() throws {
        let chicken = try package("Chicken", grams: 500)
        let meal = try makeMeal([IngredientDraft(name: "Chicken", package: chicken, amount: 200, unit: .gram)])
        // 200 g used + 300 g left = 500 g at most.
        #expect(throws: InventoryError.self) { try correct(meal, setAmount(501, of: "Chicken", in: rows(meal))) }
        #expect(chicken.remainingAmountMilli == 300_000)
        try correct(meal, setAmount(500, of: "Chicken", in: rows(meal)))
        #expect(chicken.remainingAmountMilli == 0)
        #expect(chicken.status == .used)
    }

    @Test func oneInvalidIngredientMeansNothingChanges() throws {
        let chicken = try package("Chicken", grams: 500)
        let rice = try package("Rice", grams: 300)
        let meal = try makeMeal([
            IngredientDraft(name: "Chicken", package: chicken, amount: 200, unit: .gram),
            IngredientDraft(name: "Rice", package: rice, amount: 150, unit: .gram),
        ])
        var drafts = setAmount(100, of: "Chicken", in: rows(meal))   // fine on its own
        drafts = setAmount(999, of: "Rice", in: drafts)               // far too much
        #expect(throws: InventoryError.self) { try correct(meal, drafts, name: "Renamed") }
        #expect(chicken.remainingAmountMilli == 300_000)
        #expect(rice.remainingAmountMilli == 150_000)
        #expect(meal.name == "Chicken Rice")
        #expect(meal.ingredients?.map(\.amountMilli).sorted() == [150_000, 200_000])
        #expect((chicken.events ?? []).allSatisfy { $0.kindRaw != FoodEventKind.corrected.rawValue })
    }

    @Test func removingAndAddingIngredientsMovesExactlyTheirAmounts() throws {
        let chicken = try package("Chicken", grams: 500)
        let rice = try package("Rice", grams: 300)
        let meal = try makeMeal([IngredientDraft(name: "Chicken", package: chicken, amount: 200, unit: .gram)])
        // Chicken wasn't in it after all; rice was.
        try correct(meal, [IngredientDraft(name: "Rice", package: rice, amount: 120, unit: .gram)])
        #expect(chicken.remainingAmountMilli == 500_000)
        #expect((chicken.usageEntries ?? []).isEmpty)
        #expect(rice.remainingAmountMilli == 180_000)
        #expect(meal.ingredients?.count == 1)
        #expect(meal.ingredients?.first?.usageEntry?.package === rice)
    }

    @Test func yieldCanChangeButNotBelowWhatWasEaten() throws {
        let meal = try makeMeal([], portions: 4)
        try meal.eat(2000)
        #expect(throws: InventoryError.self) { try correct(meal, [], portions: 1) }
        try correct(meal, [], portions: 5)
        #expect(meal.remainingText == "3 portions")
        #expect(meal.status == .active)
        try correct(meal, [], portions: 2)
        #expect(meal.remainingAmountMilli == 0)
        #expect(meal.status == .used)
        // What was eaten stays logged exactly as it was.
        #expect(meal.usageEntries?.first?.amountMilli == 2000)
    }

    @Test func deletingAMealNeverPutsIngredientsBack() throws {
        let chicken = try package("Chicken", grams: 500)
        let meal = try makeMeal([IngredientDraft(name: "Chicken", package: chicken, amount: 200, unit: .gram)])
        try meal.eat(1000)
        context.delete(meal)
        try context.save()
        #expect(chicken.remainingAmountMilli == 300_000)
        // The meal-prep use stays on the package (the chicken really was used)...
        let uses = chicken.usageEntries ?? []
        #expect(uses.count == 1 && uses.first?.reason == .mealPrep)
        #expect(uses.first?.mealIngredient == nil)
        // ...and what was eaten stays in the Food Log.
        let eaten = try context.fetch(FetchDescriptor<UsageEntry>()).filter { $0.reason == .ate }
        #expect(eaten.count == 1)
        // Undoing that use later puts the 200 g back once — not twice.
        try #require(uses.first).undo(in: context)
        #expect(chicken.remainingAmountMilli == 500_000)
    }

    @Test func undoMealPrepPutsEverythingBackOnlyWhileNothingIsEaten() throws {
        let chicken = try package("Chicken", grams: 500)
        let meal = try makeMeal([IngredientDraft(name: "Chicken", package: chicken, amount: 500, unit: .gram)])
        #expect(chicken.status == .used)
        #expect(meal.canUndoMealPrep)
        try MealPrep.undoMealPrep(meal, in: context)
        try context.save()
        #expect(chicken.remainingAmountMilli == 500_000)
        #expect(chicken.status == .active)
        #expect((chicken.usageEntries ?? []).isEmpty)
        #expect(try context.fetch(FetchDescriptor<PreparedMeal>()).isEmpty)

        let rice = try package("Rice", grams: 300)
        let eatenMeal = try makeMeal([IngredientDraft(name: "Rice", package: rice, amount: 100, unit: .gram)])
        try eatenMeal.eat(1000)
        #expect(!eatenMeal.canUndoMealPrep)
        #expect(eatenMeal.undoMealPrepBlocker != nil)
        #expect(throws: InventoryError.self) { try MealPrep.undoMealPrep(eatenMeal, in: context) }
        #expect(rice.remainingAmountMilli == 200_000)
    }

    @Test func undoingAnIngredientsUseFromItsPackageLocksItInTheMeal() throws {
        let chicken = try package("Chicken", grams: 500)
        let meal = try makeMeal([IngredientDraft(name: "Chicken", package: chicken, amount: 200, unit: .gram)])
        try #require(chicken.usageEntries?.first).undo(in: context)
        try context.save()
        let ingredient = try #require(meal.ingredients?.first)
        #expect(ingredient.isLockedForCorrection)
        // The amount was already put back, so the meal can't move it again.
        #expect(throws: InventoryError.self) { try correct(meal, setAmount(100, of: "Chicken", in: rows(meal))) }
        #expect(chicken.remainingAmountMilli == 500_000)
    }
}

// After a scan, a purchase date or a use-by date must be entered — never assumed.
@MainActor
struct ScanDateRuleTests {
    private func scannedDraft() -> PackageDraft {
        var draft = PackageDraft(product: nil, afterScan: true)
        draft.amountText = "510"
        draft.unit = .gram
        return draft
    }

    @Test func aScannedItemStartsWithNoDatesAndCantBeSaved() {
        let draft = scannedDraft()
        #expect(!draft.hasPurchaseDate && !draft.hasUseByDate)
        #expect(draft.confirmedPurchaseDate == nil)
        #expect(draft.isMissingADate)
        #expect(draft.problem == PackageDraft.missingDateMessage)
    }

    @Test func aPurchaseDateAloneIsEnough() {
        var draft = scannedDraft()
        draft.hasPurchaseDate = true
        #expect(draft.problem == nil)
        #expect(draft.confirmedPurchaseDate != nil && draft.expirationDate == nil)
    }

    @Test func aUseByDateAloneIsEnoughAndLeavesThePurchaseDateUnknown() {
        var draft = scannedDraft()
        draft.hasUseByDate = true
        #expect(draft.problem == nil)
        #expect(draft.confirmedPurchaseDate == nil && draft.expirationDate != nil)
    }

    @Test func bothDatesAreFine() {
        var draft = scannedDraft()
        draft.hasPurchaseDate = true
        draft.hasUseByDate = true
        #expect(draft.problem == nil)
    }

    @Test func manuallyAddedItemsKeepWorkingAsBefore() {
        var draft = PackageDraft(product: nil)
        draft.amountText = "1"
        #expect(!draft.requiresADate)
        #expect(draft.hasPurchaseDate && draft.confirmedPurchaseDate != nil)
        // Rice or canned goods: no use-by date is fine when typed by hand.
        #expect(draft.problem == nil)
    }
}

@MainActor
struct ModeAndEstimateTests {
    let context: ModelContext

    init() throws {
        let container = try ModelContainer(for: Schema(versionedSchema: CurrentSchema.self),
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        context = ModelContext(container)
    }

    private func granola() throws -> GroceryItem {
        let product = Product(name: "Granola")
        product.servingSize = 62
        product.servingUnit = .gram
        product.nutrition = NutritionFacts(calories: 260, carbs: 44, protein: 10, fat: 7)
        context.insert(product)
        let box = try product.makePackage(amount: 5, unit: .serving, purchaseDate: .now, price: nil,
                                          expirationDate: nil, storageLocation: .pantry)
        context.insert(box)
        return box
    }

    @Test func quickEstimatesAreSharesOfWhatsLeftNotOfThePackage() throws {
        let box = try granola()                       // 310 g
        try box.use(30_000, reason: .ate)             // 280 g left
        #expect(box.milli(for: .half) == 140_000)
        #expect(box.milli(for: .little) == 70_000)
        #expect(box.milli(for: .most) == 210_000)
        #expect(box.milli(for: .all) == 280_000)
    }

    @Test func anEstimatedUseIsFlaggedAndUsingAllFinishesIt() throws {
        let box = try granola()
        let half = try box.use(box.milli(for: .half), reason: .other, isEstimate: true)
        #expect(half.isEstimate)
        #expect(box.remainingAmountMilli == 155_000)
        try box.use(box.milli(for: .all), reason: .other, isEstimate: true)
        #expect(box.remainingAmountMilli == 0)
        #expect(box.status == .used)
        // A typed amount stays exact.
        let other = try granola()
        #expect(try !other.use(31_000, reason: .ate).isEstimate)
    }

    @Test func hiddenNutritionSurvivesEditingTheProduct() throws {
        // Casual Mode hides the nutrition fields but the draft still carries them, so saving
        // an edit (e.g. a new name) never wipes them.
        let box = try granola()
        let product = try #require(box.product)
        var draft = ProductDraft(product: product)
        draft.name = "Crunchy Granola"
        draft.apply(to: product)
        #expect(product.nutrition == NutritionFacts(calories: 260, carbs: 44, protein: 10, fat: 7))
        #expect(product.servingSize == 62)
    }

    @Test func undoAfterUsedUpOrThrownAwayRestoresItCleanly() throws {
        let box = try granola()
        box.finish()
        box.undoResolve(in: context)
        try context.save()
        #expect(box.status == .active && box.dateResolved == nil)
        #expect((box.events ?? []).allSatisfy { $0.kindRaw != FoodEventKind.finished.rawValue })
        box.throwAway()
        box.undoResolve(in: context)
        #expect(box.status == .active)
        // Logging the rest as eaten is undone by undoing that entry instead.
        let rest = try box.use(box.remainingAmountMilli, reason: .ate)
        #expect(box.status == .used)
        ResolvedNotice(item: box, loggedRest: rest).undo(in: context)
        #expect(box.status == .active && box.remainingAmountMilli == 310_000)
    }

    @Test func changingTheServingSizeDoesntChangePackagesAlreadyBought() throws {
        // Bought before any serving size was known: counted in servings.
        let product = Product(name: "Cereal")
        context.insert(product)
        let box = try product.makePackage(amount: 5, unit: .serving, purchaseDate: .now, price: nil,
                                          expirationDate: nil, storageLocation: .pantry)
        context.insert(box)
        #expect(box.quantityUnit == .serving)
        // Adding the label serving later just adds conversions.
        var draft = ProductDraft(product: product)
        draft.servingSizeText = "62"
        draft.servingUnit = .gram
        draft.apply(to: product)
        #expect(box.quantityUnit == .serving)
        #expect(box.remainingText == "5 servings")
        try box.use(1000, reason: .ate)                 // 1 serving = 62 g
        // Changing it from 62 g to 31 g must not double what's in the box.
        draft = ProductDraft(product: product)
        draft.servingSizeText = "31"
        draft.apply(to: product)
        #expect(box.quantityUnit == .gram)
        #expect(box.startingAmountMilli == 310_000)
        #expect(box.remainingAmountMilli == 248_000)
        // Its earlier use converts too, so undoing it still puts back exactly 62 g.
        let entry = try #require(box.usageEntries?.first)
        #expect(entry.unit == .gram && entry.amountMilli == 62_000)
        entry.undo(in: context)
        #expect(box.remainingAmountMilli == 310_000)
    }
}
