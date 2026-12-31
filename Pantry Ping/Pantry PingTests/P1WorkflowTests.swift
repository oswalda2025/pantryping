//
//  P1WorkflowTests.swift
//  Pantry PingTests
//
//  The sample kitchen staying apart from real food, "Did you eat the rest?", the camera
//  message, meals made from past-date ingredients, and what undoing a use promises.
//

import AVFoundation
import Foundation
import SwiftData
import Testing
@testable import Pantry_Ping

@MainActor
private func inMemoryContainer() throws -> ModelContainer {
    let container = try ModelContainer(for: Schema(versionedSchema: CurrentSchema.self),
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    container.mainContext.autosaveEnabled = false
    return container
}

private func day(_ offset: Int) -> Date {
    Calendar.current.date(byAdding: .day, value: offset, to: .now)!
}

// MARK: - Sample kitchen

@MainActor
@Suite(.serialized)
struct SampleKitchenTests {
    // How many of everything a kitchen holds, so "untouched" covers every kind of record.
    private func counts(_ context: ModelContext) throws -> [Int] {
        [try context.fetchCount(FetchDescriptor<GroceryItem>()), try context.fetchCount(FetchDescriptor<Product>()),
         try context.fetchCount(FetchDescriptor<UsageEntry>()), try context.fetchCount(FetchDescriptor<FoodEvent>()),
         try context.fetchCount(FetchDescriptor<PreparedMeal>()), try context.fetchCount(FetchDescriptor<MealIngredient>()),
         try context.fetchCount(FetchDescriptor<ShoppingItem>())]
    }

    private func realKitchen(at url: URL, allowsSave: Bool = true) throws -> ModelContainer {
        let container = try ModelContainer(for: Schema(versionedSchema: CurrentSchema.self),
                                           configurations: ModelConfiguration(url: url, allowsSave: allowsSave))
        container.mainContext.autosaveEnabled = false
        return container
    }

    private func withFolder(_ body: (URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try body(folder.appending(path: "kitchen.store"))
    }

    @Test func realFoodIsUntouchedByEnteringUsingAndLeaving() throws {
        try withFolder { url in
            let real = try realKitchen(at: url)
            // Everything real has been used up, which is when the button is offered.
            let milk = GroceryItem(name: "Milk")
            real.mainContext.insert(milk)
            try milk.use(1000, reason: .ate)
            try real.mainContext.save()
            let before = try counts(real.mainContext)

            let kitchen = SampleKitchen(realContainer: real, saver: ChangeSaver())
            kitchen.enter()
            #expect(kitchen.isOpen)
            let sample = kitchen.container.mainContext
            let items = try sample.fetch(FetchDescriptor<GroceryItem>())
            #expect(items.count == 11)
            #expect(try counts(real.mainContext) == before)

            // Use the samples like a person would.
            let eggs = try #require(items.first { $0.name == "Eggs" })
            try eggs.use(eggs.remainingAmountMilli, reason: .ate)
            sample.insert(ShoppingItem(name: "Jam"))
            try sample.save()
            #expect(try counts(real.mainContext) == before)

            kitchen.exit()
            #expect(!kitchen.isOpen)
            #expect(kitchen.container === real)
            #expect(!real.mainContext.hasChanges)
            #expect(try counts(real.mainContext) == before)
            // What a relaunch would find in the file.
            let reopened = try realKitchen(at: url)
            #expect(try counts(reopened.mainContext) == before)
        }
    }

    @Test func everyVisitStartsWithOneFreshSetOfSamples() throws {
        let kitchen = SampleKitchen(realContainer: try inMemoryContainer(), saver: ChangeSaver())
        kitchen.enter()
        let first = try counts(kitchen.container.mainContext)
        let eggs = try #require(try kitchen.container.mainContext.fetch(FetchDescriptor<GroceryItem>()).first { $0.name == "Eggs" })
        eggs.finish()
        kitchen.exit()

        kitchen.enter()
        #expect(try counts(kitchen.container.mainContext) == first)
        // Also straight from an emptied sample kitchen, whose empty screen offers the button again.
        for item in try kitchen.container.mainContext.fetch(FetchDescriptor<GroceryItem>()) { item.finish() }
        kitchen.enter()
        #expect(try counts(kitchen.container.mainContext) == first)
        #expect(try kitchen.container.mainContext.fetch(FetchDescriptor<GroceryItem>()).allSatisfy { $0.status == .active })
    }

    @Test func everyMoveBetweenKitchensRebuildsTheScreens() throws {
        let kitchen = SampleKitchen(realContainer: try inMemoryContainer(), saver: ChangeSaver())
        var visits = [kitchen.visit]
        kitchen.enter()
        visits.append(kitchen.visit)
        kitchen.enter()
        visits.append(kitchen.visit)
        kitchen.exit()
        visits.append(kitchen.visit)
        #expect(Set(visits).count == 4)
    }

    @Test func unsavedRealChangesAreSavedBeforeEntering() throws {
        try withFolder { url in
            let real = try realKitchen(at: url)
            real.mainContext.insert(ShoppingItem(name: "Bananas"))
            let kitchen = SampleKitchen(realContainer: real, saver: ChangeSaver())
            kitchen.enter()
            #expect(kitchen.isOpen)
            // Held on to: reading an item after its database is released crashes.
            let reopened = try realKitchen(at: url)
            #expect(try reopened.mainContext.fetch(FetchDescriptor<ShoppingItem>()).map(\.name) == ["Bananas"])
        }
    }

    // The unsaved change would be out of sight in the sample kitchen, so the user stays with it.
    @Test func aFailedSaveKeepsTheUserInTheRealKitchenAndTellsThemEveryTime() throws {
        try withFolder { url in
            let new = try realKitchen(at: url)
            try new.mainContext.save()
            let real = try realKitchen(at: url, allowsSave: false)
            real.mainContext.insert(ShoppingItem(name: "Bananas"))
            let saver = ChangeSaver()
            let kitchen = SampleKitchen(realContainer: real, saver: saver)
            kitchen.enter()
            #expect(!kitchen.isOpen)
            #expect(saver.needsAlert)
            #expect(real.mainContext.hasChanges, "The change must be kept so it can still be saved")

            // "Not Now", then the button again: it must not look like nothing happened.
            saver.alertDismissed()
            kitchen.enter()
            #expect(!kitchen.isOpen)
            #expect(saver.needsAlert)
        }
    }

    @Test func aFailureInTheSampleKitchenIsNotCarriedBackToTheRealOne() throws {
        try withFolder { url in
            let saver = ChangeSaver()
            let kitchen = SampleKitchen(realContainer: try inMemoryContainer(), saver: saver)
            kitchen.enter()
            // Stands in for any save that failed during the visit.
            let new = try realKitchen(at: url)
            try new.mainContext.save()
            let broken = try realKitchen(at: url, allowsSave: false)
            broken.mainContext.insert(ShoppingItem(name: "Jam"))
            #expect(!saver.save(broken.mainContext))
            kitchen.exit()
            #expect(!saver.hasUnsavedFailure && !saver.needsAlert)
        }
    }

    @Test func theRememberedStorageLocationComesBackAfterwards() throws {
        let name = "SampleKitchenTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let kitchen = SampleKitchen(realContainer: try inMemoryContainer(), saver: ChangeSaver(), defaults: defaults)
        for saved in ["pantry", nil] {
            defaults.set(saved, forKey: "lastStorageLocation")
            kitchen.enter()
            defaults.set("freezer", forKey: "lastStorageLocation")
            kitchen.enter()
            kitchen.exit()
            #expect(defaults.string(forKey: "lastStorageLocation") == saved)
        }
    }

    @Test func samplesAreOnlyEverSeededIntoATestDatabase() {
        #expect(!DatabaseLoader.seedsSamples(arguments: ["-seedSamples"]))
        #expect(!DatabaseLoader.seedsSamples(arguments: ["-uiTestingDiskStore"]))
        #expect(DatabaseLoader.seedsSamples(arguments: ["-uiTestingDiskStore", "-seedSamples"]))
        #expect(DatabaseLoader.seedsSamples(arguments: ["-uiTesting", "-seedSamples"]))
    }
}

// MARK: - "Did you eat the rest?"

@MainActor
struct LogTheRestTests {
    let container: ModelContainer
    var context: ModelContext { container.mainContext }

    init() throws { container = try inMemoryContainer() }

    private func meal(portions: Double = 4) throws -> PreparedMeal {
        try MealPrep.makeMeal(name: "Chili", ingredients: [], yield: .init(portions: portions, cookedWeightGrams: nil),
                              preparedDate: .now, storageLocation: .fridge, expirationDate: nil, expirationSource: .entered,
                              manualBatchNutrition: NutritionFacts(calories: 2000), notes: "", in: context)
    }

    // One banana, eaten as "1 piece" servings.
    private func banana(calories: Double?, servingUnit: MeasureUnit? = .piece) -> GroceryItem {
        let product = Product(name: "Banana", category: .produce)
        if let servingUnit {
            product.servingSize = 1
            product.servingUnit = servingUnit
        }
        product.calories = calories
        context.insert(product)
        let item = GroceryItem(name: "Banana")
        item.product = product
        context.insert(item)
        return item
    }

    @Test func aMealWithPortionsLeftAsksInFitnessModeOnly() throws {
        let chili = try meal()
        #expect(UsedUpFlow.asksAboutTheRest(chili, mode: .fitness))
        #expect(!UsedUpFlow.asksAboutTheRest(chili, mode: .casual))
        try chili.eat(4000)
        #expect(!UsedUpFlow.asksAboutTheRest(chili, mode: .fitness))
    }

    @Test func yesLogsExactlyTheRestOfAMealOnce() throws {
        let chili = try meal()
        try chili.eat(1000)
        let entry = try #require(UsedUpFlow.logTheRest(of: chili))
        #expect(entry.reason == .ate)
        #expect(entry.amountMilli == 3000)
        #expect(entry.calories == 1500)
        #expect(chili.status == .used && chili.remainingAmountMilli == 0)
        // A second tap that slips in while the question is closing.
        #expect(UsedUpFlow.logTheRest(of: chili) == nil)
        #expect(chili.usageEntries?.count == 2)
    }

    @Test func noLogsNothingAndKeepsTheRestOnRecord() throws {
        let chili = try meal()
        UsedUpFlow.finish(chili)
        #expect(chili.status == .used)
        #expect(chili.remainingAmountMilli == 4000)
        #expect((chili.usageEntries ?? []).isEmpty)

        // A second tap must not add a second "Used up" line to an item's history.
        let item = banana(calories: 105)
        UsedUpFlow.finish(item)
        UsedUpFlow.finish(item)
        #expect((item.events ?? []).filter { $0.kindRaw == FoodEventKind.finished.rawValue }.count == 1)
        #expect((item.usageEntries ?? []).isEmpty)
    }

    @Test func aSinglePieceAsksOnlyWhenItsNutritionIsKnown() {
        #expect(UsedUpFlow.asksAboutTheRest(banana(calories: 105), mode: .fitness))
        #expect(!UsedUpFlow.asksAboutTheRest(banana(calories: 105), mode: .casual))
        #expect(!UsedUpFlow.asksAboutTheRest(banana(calories: nil), mode: .fitness))
        // Calories per 100 g say nothing about one piece.
        #expect(!UsedUpFlow.asksAboutTheRest(banana(calories: 105, servingUnit: .gram), mode: .fitness))
        let plain = GroceryItem(name: "Milk")
        context.insert(plain)
        #expect(!UsedUpFlow.asksAboutTheRest(plain, mode: .fitness))
    }

    @Test func anItemWithAnAmountStillAsksWithoutNutrition() {
        let eggs = GroceryItem(name: "Eggs", quantity: 12)
        context.insert(eggs)
        #expect(UsedUpFlow.asksAboutTheRest(eggs, mode: .fitness))
        #expect(!UsedUpFlow.asksAboutTheRest(eggs, mode: .casual))
    }

    @Test func yesLogsTheRestOfAnItemOnceWithItsNutrition() throws {
        let item = banana(calories: 105)
        let entry = try #require(UsedUpFlow.logTheRest(of: item))
        #expect(entry.calories == 105)
        #expect(entry.amountMilli == 1000)
        #expect(item.status == .used)
        #expect(UsedUpFlow.logTheRest(of: item) == nil)
        #expect(item.usageEntries?.count == 1)
    }
}

// MARK: - Camera

@MainActor
struct CameraStateTests {
    private typealias Camera = ScanBarcodeView

    // Every combination: "Camera access is off" may only be said when access was refused.
    @Test(arguments: [AVAuthorizationStatus.notDetermined, .authorized, .denied, .restricted], [true, false])
    func theMessageMatchesTheReason(status: AVAuthorizationStatus, isSupported: Bool) {
        for granted in [true, false] {
            for isAvailable in [true, false] {
                let state = Camera.cameraState(isSupported: isSupported, status: status, granted: granted, isAvailable: isAvailable)
                let hasAccess = status == .authorized || (status == .notDetermined && granted)
                let expected: Camera.CameraState = !isSupported ? .unavailable
                    : !hasAccess ? .denied
                    : isAvailable ? .ready : .unavailable
                #expect(state == expected, "supported \(isSupported), status \(status.rawValue), granted \(granted), available \(isAvailable)")
            }
        }
    }
}

// MARK: - Meals made from past-date ingredients

@MainActor
struct IngredientDatesTests {
    let container: ModelContainer

    init() throws { container = try inMemoryContainer() }

    private func item(_ name: String, _ category: GroceryCategory = .other, state: FoodState = .fresh, date: Date?) -> GroceryItem {
        let item = GroceryItem(name: name, category: category, expirationDate: date)
        item.foodState = state
        container.mainContext.insert(item)
        return item
    }

    private func dates(_ items: GroceryItem?..., cookedOn cookingDay: Date = .now) -> IngredientDates {
        IngredientDates(items.map { IngredientDraft(name: "Food", package: $0, amount: 1, unit: .piece) }, cookedOn: cookingDay)
    }

    @Test func freshAndUntrackedIngredientsChangeNothing() {
        let check = dates(item("Rice", date: nil), item("Milk", date: day(2)), nil)
        #expect(!check.hasPastDate && check.allowsSuggestion)
        #expect(check.warning(hasSuggestion: true) == nil)
        #expect(check.warning(hasSuggestion: false) == nil)
    }

    // In the freezer or pantry there's no suggestion to sit beside, but the food is no safer.
    @Test(arguments: [true, false])
    func aPastDateIngredientAlwaysWarns(hasSuggestion: Bool) throws {
        let check = dates(item("Milk", .dairyEggs, date: day(-2)))
        #expect(check.allowsSuggestion, "An ordinary passed date may only be about quality")
        let warning = try #require(check.warning(hasSuggestion: hasSuggestion))
        #expect(warning.contains(StorageGuidance.cookingWarning))
        #expect(warning.contains("This suggestion") == hasSuggestion)
    }

    @Test func riskyIngredientsGetNoSuggestedDate() throws {
        let risky = [item("Mince", .meatSeafood, date: day(-1)),
                     item("Soup", .leftovers, state: .cooked, date: day(-1)),
                     item("Fish", .meatSeafood, state: .thawed, date: day(-1))]
        for ingredient in risky {
            let check = dates(item("Rice", date: nil), ingredient)
            #expect(!check.allowsSuggestion)
            let warning = try #require(check.warning(hasSuggestion: false))
            #expect(warning.contains("no date is suggested"))
        }
        // The same foods in date are fine.
        #expect(dates(item("Mince", .meatSeafood, date: day(1))).allowsSuggestion)
    }

    // What counts is whether the date had passed when it was cooked.
    @Test func datesAreJudgedOnTheCookingDay() {
        let mince = item("Mince", .meatSeafood, date: day(-1))
        #expect(dates(mince, cookedOn: day(-2)).allowsSuggestion)
        #expect(!dates(mince, cookedOn: day(-2)).hasPastDate)
        #expect(!dates(mince, cookedOn: .now).allowsSuggestion)
    }
}

// MARK: - What undoing a use promises

@MainActor
struct UndoUseQuestionTests {
    let container: ModelContainer

    init() throws { container = try inMemoryContainer() }

    private func rice() throws -> (item: GroceryItem, use: UsageEntry) {
        let product = Product(name: "Rice")
        container.mainContext.insert(product)
        let item = try product.makePackage(amount: 1000, unit: .gram, purchaseDate: .now, price: nil,
                                           expirationDate: nil, storageLocation: .pantry)
        container.mainContext.insert(item)
        return (item, try item.use(200_000, reason: .mealPrep))
    }

    @Test func theFullAmountIsPromisedWhenItFits() throws {
        let (item, use) = try rice()
        let question = UndoUseQuestion(use, in: item, returning: 200_000)
        #expect(question.title == "Put 200 g back?")
        #expect(question.message == "The amount goes back into this item. The meal it was used in keeps its ingredient list.")
    }

    @Test func aCappedAmountIsNamedWithTheReason() throws {
        let (item, use) = try rice()
        try item.correctAmount(remainingMilli: 800_000, packageSizeMilli: 850_000)
        let question = UndoUseQuestion(use, in: item, returning: 50_000)
        #expect(question.title == "Put 50 g back?")
        #expect(question.message.contains("Only 50 g of the 200 g"))
        #expect(question.message.contains("package size is \(item.startingText)"))
    }

    @Test func nothingIsPromisedWhenNothingFits() throws {
        let (item, use) = try rice()
        try item.correctAmount(remainingMilli: 800_000, packageSizeMilli: 800_000)
        let question = UndoUseQuestion(use, in: item, returning: 0)
        #expect(!question.title.contains("back"))
        #expect(question.message.contains("Nothing goes back"))
    }
}
