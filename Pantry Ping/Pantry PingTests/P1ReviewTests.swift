//
//  P1ReviewTests.swift
//  Pantry PingTests
//

import Foundation
import SwiftData
import Testing
@testable import Pantry_Ping

// Cases found by independently reviewing the number, stock, and sample-kitchen fixes.
@MainActor
struct P1ReviewTests {
    // Kept here, because a container's main context doesn't keep the container alive.
    let container: ModelContainer
    var context: ModelContext { container.mainContext }

    init() throws {
        container = try ModelContainer(for: Schema(versionedSchema: CurrentSchema.self),
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        container.mainContext.autosaveEnabled = false
    }

    private func package(_ amount: Double, _ unit: MeasureUnit, name: String = "Oats") throws -> GroceryItem {
        let product = Product(name: name)
        context.insert(product)
        let item = try product.makePackage(amount: amount, unit: unit, purchaseDate: .now, price: nil,
                                           expirationDate: nil, storageLocation: .pantry)
        context.insert(item)
        return item
    }

    private func draft(_ item: GroceryItem, _ amount: Double, _ unit: MeasureUnit) -> IngredientDraft {
        IngredientDraft(name: item.name, package: item, amount: amount, unit: unit)
    }

    private func meal(_ drafts: [IngredientDraft]) throws -> PreparedMeal {
        try MealPrep.makeMeal(name: "Chili", ingredients: drafts, yield: .init(portions: 3), preparedDate: .now,
                              storageLocation: .fridge, expirationDate: nil, expirationSource: .entered,
                              manualBatchNutrition: nil, notes: "", in: context)
    }

    private func correct(_ meal: PreparedMeal, _ drafts: [IngredientDraft]) throws {
        try MealPrep.correctMeal(meal, name: meal.name, ingredients: drafts, yield: .init(portions: 3),
                                 manualBatchNutrition: nil, storageLocation: .fridge, expirationDate: nil,
                                 expirationSource: .entered, notes: "", in: context)
    }

    // MARK: - One bag used twice in a meal

    // 24 oz is 680.3885 g, so two rounded halves are a thousandth more than the 3 lb bag.
    @Test func twoHalvesOfABagInOneMealFinishIt() throws {
        let bag = try package(3, .pound)
        let chili = try meal([draft(bag, 24, .ounce), draft(bag, 24, .ounce)])
        #expect(bag.remainingAmountMilli == 0 && bag.status == .used)
        #expect((chili.ingredients ?? []).reduce(0) { $0 + $1.amountMilli } == bag.startingAmountMilli)
        try MealPrep.undoMealPrep(chili, in: context)
        #expect(bag.remainingAmountMilli == bag.startingAmountMilli && bag.status == .active)
    }

    @Test func twoHalvesCanBeAddedWhileEditingAMeal() throws {
        let bag = try package(3, .pound), beans = try package(500, .gram, name: "Beans")
        let chili = try meal([draft(beans, 100, .gram)])
        try correct(chili, (chili.ingredients ?? []).map(IngredientDraft.init(editing:))
                    + [draft(bag, 24, .ounce), draft(bag, 24, .ounce)])
        #expect(bag.remainingAmountMilli == 0 && beans.remainingAmountMilli == 400_000)
    }

    @Test func reallyTooMuchFromOneBagIsStillRefused() throws {
        let bag = try package(3, .pound)
        #expect(throws: InventoryError.self) { try meal([draft(bag, 24, .ounce), draft(bag, 24.1, .ounce)]) }
        #expect(throws: InventoryError.self) { try meal([draft(bag, 48, .ounce), draft(bag, 0.1, .ounce)]) }
        #expect(bag.remainingAmountMilli == bag.startingAmountMilli && (bag.usageEntries ?? []).isEmpty)
        #expect(try context.fetchCount(FetchDescriptor<PreparedMeal>()) == 0)
    }

    // MARK: - Putting food back

    // A new serving size turns servings into grams and rounds each amount by itself, so
    // everything together can be a thousandth or two more than the package.
    @Test func aMealCanBeUndoneAfterTheServingSizeChanged() throws {
        for size in stride(from: 10.0001, through: 40, by: 0.7777) {
            for eaten in [500, 1500, 2500] {
                let bag = try package(7, .serving)
                let chili = try meal([draft(bag, 1.5, .serving), draft(bag, 4.5 - Double(eaten) / 1000, .serving)])
                try bag.use(eaten, reason: .other)
                let other = try #require(bag.usageEntries?.first { $0.reason == .other })
                bag.product?.servingSize = size
                bag.product?.servingUnit = .gram
                bag.product?.pinServingPackagesToMeasuredUnits()
                other.undo(in: context)
                try MealPrep.undoMealPrep(chili, in: context)
                #expect(bag.remainingAmountMilli <= bag.startingAmountMilli)
                #expect(bag.startingAmountMilli - bag.remainingAmountMilli <= 5, "size \(size), eaten \(eaten)")
            }
        }
    }

    // The allowance must not shrink as other uses are undone first.
    @Test func undoingManyOtherUsesFirstDoesNotBlockTheMeal() throws {
        for size in [28.35, 33.3333, 62.001, 28.349523125] {
            for others in [4, 10, 24, 40] {
                let bag = try package(30, .serving)
                let chili = try meal([draft(bag, 1.25, .serving), draft(bag, 0.25, .serving)])
                for _ in 0..<others { try bag.use(250, reason: .other) }
                bag.product?.servingSize = size
                bag.product?.servingUnit = .gram
                bag.product?.pinServingPackagesToMeasuredUnits()
                for entry in bag.usageEntries ?? [] where entry.reason == .other { entry.undo(in: context) }
                try MealPrep.undoMealPrep(chili, in: context)
                #expect(bag.remainingAmountMilli <= bag.startingAmountMilli)
            }
        }
    }

    @Test func onlyRoundingIsForgivenWhenPuttingFoodBack() throws {
        let bag = try package(500, .gram)
        let chili = try meal([draft(bag, 200, .gram)])
        try bag.correctAmount(remainingMilli: 300_000, packageSizeMilli: 499_700)
        #expect(!chili.canUndoMealPrep)
        try bag.correctAmount(remainingMilli: 300_000, packageSizeMilli: 499_996)
        #expect(chili.canUndoMealPrep)
        try MealPrep.undoMealPrep(chili, in: context)
        #expect(bag.remainingAmountMilli == 499_996)
    }

    // The meal was recorded by mistake, so the food was still in the bag when that was thrown
    // away. The record is put right, but the question mustn't promise food in the kitchen.
    @Test func undoingAMealSaysWhenAnItemIsNoLongerInTheKitchen() throws {
        let bag = try package(500, .gram), beans = try package(100, .gram, name: "Beans")
        let chili = try meal([draft(bag, 200, .gram), draft(beans, 100, .gram)])
        // Beans were used up by this meal, so they really do come back.
        #expect(beans.status == .used)
        #expect(chili.undoMealPrepMessage.contains("goes back into your kitchen"))
        bag.throwAway()
        #expect(chili.undoMealPrepMessage.contains("Oats is no longer in your kitchen"))
        #expect(!chili.undoMealPrepMessage.contains("Beans"))
        try MealPrep.undoMealPrep(chili, in: context)
        #expect(bag.status == .discarded && bag.remainingAmountMilli == 500_000)
        #expect(beans.status == .active && beans.remainingAmountMilli == 100_000)
    }

    // MARK: - Buttons and history

    @Test func undoMealPrepIsOnlyOfferedWhenItCanStillWork() throws {
        let bag = try package(500, .gram)
        let chili = try meal([draft(bag, 200, .gram)])
        #expect(chili.offersUndoMealPrep)
        // Too full to take 200 g back: fixable while the bag is in the kitchen, not after.
        try bag.correctAmount(remainingMilli: 300_000, packageSizeMilli: 300_000)
        #expect(chili.offersUndoMealPrep && !chili.canUndoMealPrep)
        bag.throwAway()
        #expect(!chili.offersUndoMealPrep)
        #expect(chili.undoMealPrepBlocker?.contains("can't be undone") == true)
    }

    // Apples could be fixed, but Rice is gone for good, so Rice is the reason to give.
    @Test func aPackageThatLeftTheKitchenIsTheReasonGivenFirst() throws {
        let apples = try package(500, .gram, name: "Apples"), rice = try package(500, .gram, name: "Rice")
        let chili = try meal([draft(apples, 200, .gram), draft(rice, 200, .gram)])
        for item in [apples, rice] { try item.correctAmount(remainingMilli: 300_000, packageSizeMilli: 300_000) }
        #expect(chili.undoMealPrepBlocker?.contains("Open Apples") == true)
        rice.throwAway()
        #expect(!chili.offersUndoMealPrep)
        #expect(chili.undoMealPrepBlocker?.contains("Rice is no longer in your kitchen") == true)
    }

    @Test func aSecondTapAddsNoSecondHistoryLine() throws {
        let eggs = GroceryItem(name: "Eggs", quantity: 12), milk = GroceryItem(name: "Milk")
        context.insert(eggs)
        context.insert(milk)
        eggs.finish(); eggs.finish()
        milk.throwAway(); milk.throwAway()
        #expect((eggs.events ?? []).filter { $0.kindRaw == FoodEventKind.finished.rawValue }.count == 1)
        #expect((milk.events ?? []).filter { $0.kindRaw == FoodEventKind.discarded.rawValue }.count == 1)
    }

    @Test func aSavedSuggestedDateIsNotContradictedByTheWarning() throws {
        let soup = GroceryItem(name: "Soup", category: .leftovers,
                               expirationDate: Calendar.current.date(byAdding: .day, value: -1, to: .now))
        soup.foodState = .cooked
        context.insert(soup)
        let dates = IngredientDates([draft(soup, 1, .piece)], cookedOn: .now)
        let saved = try #require(dates.warning(hasSuggestion: false, showsSuggestedDate: true))
        #expect(saved.contains("don't rely on it") && !saved.contains("no date is suggested"))
        let none = try #require(dates.warning(hasSuggestion: false, showsSuggestedDate: false))
        #expect(none.contains("no date is suggested"))
    }

    // MARK: - The Undo banner

    @Test func theBannerDoesNothingWhenTheEntryWasAlreadyUndone() throws {
        let eggs = GroceryItem(name: "Eggs", quantity: 12)
        context.insert(eggs)
        let entry = try #require(UsedUpFlow.logTheRest(of: eggs))
        let notice = ResolvedNotice(item: eggs, loggedRest: entry)
        try context.save()
        entry.undo(in: context)
        try context.save()
        notice.undo(in: context)
        try context.save()
        #expect(eggs.status == .active && eggs.remainingAmountMilli == 12_000)
    }

    @Test func theBannerDoesNothingWhenTheItemWasDeleted() throws {
        let eggs = GroceryItem(name: "Eggs", quantity: 12)
        context.insert(eggs)
        UsedUpFlow.finish(eggs)
        let notice = ResolvedNotice(item: eggs)
        try context.save()
        eggs.delete(in: context)
        try context.save()
        notice.undo(in: context)
        try context.save()
        #expect(try context.fetchCount(FetchDescriptor<GroceryItem>()) == 0)
    }

    // MARK: - Forms

    // "1 kg" read from a barcode is a real size, not the form's untouched "1 piece".
    @Test func aScannedOneKiloPackageIsNotOverwrittenByServings() {
        let locale = Locale(identifier: "en_US")
        var package = PackageDraft(product: nil, afterScan: true, locale: locale)
        package.prefill(from: FoodLookupResult(barcode: "4006381333931", name: "Rice", servingSize: 50, servingUnit: .gram,
                                               nutrition: .empty, packageAmount: 1, packageUnit: .kilogram, source: .openFoodFacts))
        var product = ProductDraft(name: "Rice", locale: locale)
        product.servingsPerPackageText = "20"
        package.followServings(product.servingsPerPackageEntry)
        #expect(package.amount == 1 && package.unit == .kilogram)

        var plain = PackageDraft(product: nil, locale: locale)
        plain.followServings(product.servingsPerPackageEntry)
        #expect(plain.amount == 20 && plain.unit == .serving)
    }

    // MARK: - Sample kitchen

    // Screens that are still closing react to the next save, so a second quick visit must not
    // take the first one's database away. It used to, and that crashed the app.
    @Test func databasesOfEarlierVisitsStayOpen() throws {
        let kitchen = SampleKitchen(realContainer: container, saver: ChangeSaver())
        weak var first: ModelContainer?
        autoreleasepool {
            kitchen.enter()
            first = kitchen.container
        }
        kitchen.exit()
        kitchen.enter()
        kitchen.exit()
        #expect(first != nil && first !== container)
    }

    // The app can be closed inside the sample kitchen, so leaving it never runs.
    @Test func theRealStorageLocationComesBackAtTheNextLaunch() throws {
        let name = "P1ReviewTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        for saved in ["pantry", nil] {
            defaults.set(saved, forKey: "lastStorageLocation")
            let first = SampleKitchen(realContainer: container, saver: ChangeSaver(), defaults: defaults)
            first.enter()
            defaults.set("freezer", forKey: "lastStorageLocation")
            _ = SampleKitchen(realContainer: container, saver: ChangeSaver(), defaults: defaults)
            #expect(defaults.string(forKey: "lastStorageLocation") == saved)
        }
        // With no visit to undo, a launch leaves the real choice alone.
        defaults.set("fridge", forKey: "lastStorageLocation")
        _ = SampleKitchen(realContainer: container, saver: ChangeSaver(), defaults: defaults)
        #expect(defaults.string(forKey: "lastStorageLocation") == "fridge")
    }
}
