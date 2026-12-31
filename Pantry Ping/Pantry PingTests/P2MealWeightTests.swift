//
//  P2MealWeightTests.swift
//  Pantry PingTests
//

import Foundation
import SwiftData
import Testing
@testable import Pantry_Ping

// A meal saved with portions only, given a cooked weight later in Edit. The form promises that
// with both numbers a meal can be logged by portion or by weight.
@MainActor
struct P2MealWeightTests {
    // Kept here, because a container's main context doesn't keep the container alive.
    let container: ModelContainer
    var context: ModelContext { container.mainContext }

    init() throws {
        container = try ModelContainer(for: Schema(versionedSchema: CurrentSchema.self),
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        container.mainContext.autosaveEnabled = false
    }

    private func meal(portions: Double) throws -> PreparedMeal {
        try MealPrep.makeMeal(name: "Stew", ingredients: [], yield: .init(portions: portions),
                              preparedDate: .now, storageLocation: .fridge, expirationDate: nil, expirationSource: .entered,
                              manualBatchNutrition: NutritionFacts(calories: 800), notes: "", in: context)
    }

    private func edit(_ meal: PreparedMeal, portions: Double?, weight: Double?) throws {
        try MealPrep.correctMeal(meal, name: meal.name, ingredients: [], yield: .init(portions: portions, cookedWeightGrams: weight),
                                 manualBatchNutrition: NutritionFacts(calories: 800), storageLocation: .fridge,
                                 expirationDate: nil, expirationSource: .entered, notes: "", in: context)
    }

    // The same amount of food left, but weighed only after a portion was eaten, so it's still
    // counted in portions.
    private func partlyEatenMeal(portions: Double, weight: Double) throws -> PreparedMeal {
        let stew = try meal(portions: portions + 1)
        try stew.eat(1000)
        try edit(stew, portions: portions + 1, weight: weight / portions * (portions + 1))
        #expect(stew.quantityUnit == .portion)
        return stew
    }

    private func weighedMeal(portions: Double, weight: Double) throws -> PreparedMeal {
        let stew = try meal(portions: portions)
        try edit(stew, portions: portions, weight: weight)
        #expect(stew.quantityUnit == .gram)
        return stew
    }

    @Test func aWeightAddedLaterLetsTheMealBeLoggedByWeight() throws {
        let stew = try meal(portions: 4)
        let first = try stew.eat(stew.milli(for: 1, unit: .portion))
        try edit(stew, portions: 4, weight: 600)
        #expect(stew.enterableUnits == [.portion, .gram, .ounce])
        #expect(stew.remainingText == "3 portions · 450 g")

        let second = try stew.eat(stew.milli(for: 150, unit: .gram))
        #expect(stew.remainingText == "2 portions · 300 g")
        #expect(second.calories == 200)
        // What was logged before the edit is exactly as it was.
        #expect(first.amountMilli == 1000 && first.unit == .portion && first.calories == 200)

        second.undo(in: context)
        first.undo(in: context)
        #expect(stew.remainingAmountMilli == stew.startingAmountMilli && stew.status == .active)
    }

    @Test func theRestCanBeEatenByWeightAndUndone() throws {
        for (portions, weight) in [(3.0, 1000.0), (7, 1234.5), (4, 600), (1, 2500)] {
            for stew in [try weighedMeal(portions: portions, weight: weight), try partlyEatenMeal(portions: portions, weight: weight)] {
                let before = stew.remainingAmountMilli
                let last = try stew.eat(stew.milli(for: weight, unit: .gram))
                #expect(stew.remainingAmountMilli == 0 && stew.status == .used)
                last.undo(in: context)
                #expect(stew.remainingAmountMilli == before && stew.status == .active)
            }
        }
    }

    @Test func moreThanWhatIsLeftIsRefusedInGramsToo() throws {
        let stew = try meal(portions: 4)
        try stew.eat(3000)
        try edit(stew, portions: 4, weight: 600)
        let tooMuch = try stew.milli(for: 160, unit: .gram)
        #expect(throws: InventoryError.self) { try stew.eat(tooMuch) }
        #expect(stew.remainingAmountMilli == 1000)
    }

    // Without a weight there's nothing to convert with, so it's never guessed.
    @Test func gramsAreNeverGuessedWithoutAWeight() throws {
        let stew = try meal(portions: 4)
        #expect(stew.enterableUnits == [.portion])
        #expect(throws: InventoryError.noConversion(from: .gram)) { try stew.milli(for: 100, unit: .gram) }
        try edit(stew, portions: 4, weight: 600)
        try edit(stew, portions: 4, weight: nil)
        #expect(stew.enterableUnits == [.portion] && stew.remainingText == "4 portions")
    }

    // 100 g of a 150 g portion is stored as 0.667, but it still reads as 100 g every time.
    @Test func weightsThatDoNotDivideEvenlyStillAddUp() throws {
        let stew = try partlyEatenMeal(portions: 4, weight: 600)
        var left: [String] = []
        for _ in 0..<6 {
            let entry = try stew.eat(stew.milli(for: 100, unit: .gram))
            #expect(entry.amountText.hasSuffix("· 100 g"))
            left.append(stew.remainingText)
        }
        #expect(left.map { $0.components(separatedBy: " · ").last } == ["500 g", "400 g", "300 g", "200 g", "100 g", "0 g"])
        #expect(stew.status == .used)
        for entry in stew.usageEntries ?? [] { entry.undo(in: context) }
        #expect(stew.remainingAmountMilli == stew.startingAmountMilli && stew.status == .active)
    }

    @Test func ouncesWorkAndCanBeUndone() throws {
        let stew = try partlyEatenMeal(portions: 4, weight: 600)
        let entry = try stew.eat(stew.milli(for: 3, unit: .ounce))
        #expect(entry.amountText == "\(0.57.formatted()) portions · 85 g" && stew.remainingText == "\(3.43.formatted()) portions · 515 g")
        entry.undo(in: context)
        #expect(stew.remainingText == "4 portions · 600 g")
    }

    // Weighed before any was eaten, the meal is tracked by weight, like one weighed from the start:
    // correcting a mistyped weight or the portions never changes the grams already logged.
    @Test func gramsAlreadyLoggedSurviveLaterCorrections() throws {
        let stew = try meal(portions: 4)
        try edit(stew, portions: 4, weight: 6000)
        let entry = try stew.eat(stew.milli(for: 150, unit: .gram))
        for portions in [4.0, 6] {
            try edit(stew, portions: portions, weight: 600)
            #expect(entry.amountMilli == 150_000 && entry.unit == .gram && stew.remainingAmountMilli == 450_000)
        }
        // Now that some was eaten by weight, the weight can't be taken away.
        #expect(throws: InventoryError.self) { try edit(stew, portions: 4, weight: nil) }
    }

    // A mistyped weight, a new portion count, or no weight at all leaves the eaten portion alone.
    @Test func laterEditsNeverChangeWhatWasEaten() throws {
        let stew = try meal(portions: 4)
        let first = try stew.eat(1000)
        for (portions, weight, left) in [(4.0, 60.0, "3 portions · 45 g"), (4, 600, "3 portions · 450 g"),
                                         (6, 600, "5 portions · 500 g")] {
            try edit(stew, portions: portions, weight: weight)
            #expect(stew.remainingText == left && first.amountMilli == 1000)
        }
        try edit(stew, portions: 6, weight: nil)
        #expect(stew.remainingText == "5 portions" && first.amountText == "1 portion")
    }

    // The other way round already worked: a meal tracked by weight that gains portions.
    @Test func portionsAddedLaterToAMealTrackedByWeightWork() throws {
        let stew = try MealPrep.makeMeal(name: "Stew", ingredients: [], yield: .init(cookedWeightGrams: 600),
                                         preparedDate: .now, storageLocation: .fridge, expirationDate: nil,
                                         expirationSource: .entered, manualBatchNutrition: nil, notes: "", in: context)
        let first = try stew.eat(stew.milli(for: 150, unit: .gram))
        try edit(stew, portions: 4, weight: 600)
        #expect(stew.remainingText == "3 portions · 450 g")
        try stew.eat(stew.milli(for: 1, unit: .portion))
        #expect(stew.remainingText == "2 portions · 300 g" && first.amountMilli == 150_000)
    }

    @Test func theUnitMatchesTheNumberShown() {
        #expect(Quantity.text(1.003, unit: .portion) == "1 portion")
        #expect(Quantity.text(1.04, unit: .cup) == "1 cup")
        #expect(Quantity.text(1.5, unit: .cup).hasSuffix(" cups"))
        #expect(Quantity.text(0, unit: .portion) == "0 portions")
    }
}
