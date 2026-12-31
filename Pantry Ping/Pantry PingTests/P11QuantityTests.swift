//
//  P11QuantityTests.swift
//  Pantry PingTests
//
//  Two findings from an outside review: "the rest" taking food that's really there after many
//  exact uses, and a label's size being read as a different size. By an independent investigator.
//

import Foundation
import SwiftData
import Testing
@testable import Pantry_Ping

private let us = Locale(identifier: "en_US")

// "The rest" may only absorb rounding that really happened. An amount typed in the unit a
// package is stored in is exact, so 0.08 of the last 0.10 servings leaves 0.02.
@MainActor
struct P11LeftoverTests {
    private let context: ModelContext

    init() throws {
        context = ModelContext(try ModelContainer(for: Schema(versionedSchema: CurrentSchema.self),
                                                  configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
    }

    private func package(_ amount: Double, _ unit: MeasureUnit, serving: (Double, MeasureUnit)? = nil) throws -> GroceryItem {
        let product = Product(name: "Oats")
        product.servingSize = serving?.0
        product.servingUnit = serving?.1
        context.insert(product)
        let item = try product.makePackage(amount: amount, unit: unit, purchaseDate: .now, price: nil,
                                           expirationDate: nil, storageLocation: .pantry)
        context.insert(item)
        return item
    }

    private func meal(_ ingredients: [IngredientDraft] = [], portions: Double) throws -> PreparedMeal {
        try MealPrep.makeMeal(name: "Bowls", ingredients: ingredients, yield: .init(portions: portions),
                              preparedDate: .now, storageLocation: .fridge, expirationDate: nil,
                              expirationSource: .entered, manualBatchNutrition: nil, notes: "", in: context)
    }

    private func use(_ value: Double, _ unit: MeasureUnit, times: Int = 1, of item: GroceryItem) throws {
        for _ in 0..<times { try item.use(try item.milli(for: value, unit: unit), reason: .ate) }
    }

    // What Use Some makes of typed text.
    private func typed(_ text: String, _ unit: MeasureUnit, for item: GroceryItem) -> Result<Int, InventoryError> {
        var amount = UseAmount(for: item, locale: us)
        amount.unit = unit
        amount.entry.text = text
        return amount.milli(from: item)
    }

    // MARK: Food that's really there

    // The reported case, exactly as a user gets there.
    @Test func partOfTheLastServingLeavesTheRestAfterFortyExactUses() throws {
        let tub = try package(40.1, .serving)
        try use(1, .serving, times: 40, of: tub)
        #expect(tub.remainingAmountMilli == 100)
        let milli = try typed("0.08", .serving, for: tub).get()
        #expect(milli == 80)
        try tub.use(milli, reason: .ate)
        #expect(tub.remainingAmountMilli == 20)
        #expect(tub.status == .active)
    }

    @Test func partOfTheLastPieceLeavesTheRestAfterAHundredExactUses() throws {
        let box = try package(100.25, .piece)
        try use(1, .piece, times: 100, of: box)
        #expect(typed("0.2", .piece, for: box) == .success(200))
    }

    @Test func partOfTheLastGramsLeavesTheRestAfterFortyExactUses() throws {
        let saffron = try package(40.1, .gram)
        try use(1, .gram, times: 40, of: saffron)
        #expect(typed("0.08", .gram, for: saffron) == .success(80))
    }

    // Two crackers to a serving: the conversion is exact, so there's no rounding to allow for.
    @Test func servingsOfWholePiecesHaveNoRoundingToAllowFor() throws {
        let crackers = try package(80.1, .piece, serving: (2, .piece))
        try use(1, .serving, times: 40, of: crackers)
        #expect(crackers.remainingAmountMilli == 100)
        #expect(typed("0.04", .serving, for: crackers) == .success(80))
    }

    @Test func partOfTheLastPortionOfAMealLeavesTheRest() throws {
        let stew = try meal(portions: 40.1)
        for _ in 0..<40 { try stew.eat(try stew.milli(for: 1, unit: .portion)) }
        try stew.eat(try stew.milli(for: 0.08, unit: .portion))
        #expect(stew.remainingAmountMilli == 20)
        #expect(stew.status == .active)
    }

    @Test func aMealIngredientTakesOnlyItsAmountAfterManyExactUses() throws {
        let tub = try package(40.1, .serving)
        try use(1, .serving, times: 40, of: tub)
        let bowls = try meal([IngredientDraft(name: "Oats", package: tub, amount: 0.08, unit: .serving)], portions: 2)
        #expect(bowls.ingredients?.first?.amountMilli == 80)
        #expect(tub.remainingAmountMilli == 20)
        #expect(tub.status == .active)
    }

    // The other side: a fifth more than what's left is a mistake to point out, not "the rest".
    @Test func moreThanWhatIsLeftIsRefusedAfterManyExactUses() throws {
        let tub = try package(40.1, .serving)
        try use(1, .serving, times: 40, of: tub)
        #expect(typed("0.12", .serving, for: tub) == .failure(.notEnoughLeft(available: tub.remainingText)))
    }

    // MARK: Rounding that really happened (always worked, and must keep working)

    // 48 oz is 1360.777 g and each of 47 servings took 28.350 g, so 28.327 g is left for the last.
    @Test func theLastOunceOfThreePoundsIsTheRest() throws {
        let bag = try package(3, .pound, serving: (1, .ounce))
        try use(1, .serving, times: 47, of: bag)
        #expect(bag.remainingAmountMilli == 28_327)
        #expect(typed("1", .serving, for: bag) == .success(28_327))
        #expect(typed("1", .ounce, for: bag) == .success(28_327))
    }

    // A quarter of 28.35 g is 7.0875 g, stored as 7.088 g. The half at the end is exact by itself
    // (14.175 g), but 78 quarters before it weren't.
    @Test func quarterServingsFinishTheBox() throws {
        let quarters = try package(567, .gram, serving: (28.35, .gram))
        try use(0.25, .serving, times: 80, of: quarters)
        #expect(quarters.remainingAmountMilli == 0 && quarters.status == .used)

        let mixed = try package(567, .gram, serving: (28.35, .gram))
        try use(0.25, .serving, times: 78, of: mixed)
        #expect(mixed.remainingAmountMilli == 14_136)
        try use(0.5, .serving, of: mixed)
        #expect(mixed.remainingAmountMilli == 0 && mixed.status == .used)
    }

    // An eighth of 28.5 g is 3.5625 g, stored as 3.563 g, so 3.555 g is left for the sixteenth.
    @Test(arguments: [(28.5, ["0.125"], 16), (28.5, ["0.333", "0.333", "0.334"], 30), (37.5, ["0.125"], 16)])
    func smallPartsOfAServingFinishTheBox(grams: Double, parts: [String], uses: Int) throws {
        let servings = Double(uses) / Double(parts.count) * (parts.count == 1 ? 0.125 : 1)
        let box = try package(servings * grams, .gram, serving: (grams, .gram))
        for use in 0..<uses { try box.use(try typed(parts[use % parts.count], .serving, for: box).get(), reason: .ate) }
        #expect(box.remainingAmountMilli == 0 && box.status == .used)
    }

    // The last amounts can be rounded by less than the ones before them.
    @Test func ouncesThenThirdsOfAnOunceFinishTheBag() throws {
        let bag = try package(3, .pound)
        try use(1, .ounce, times: 47, of: bag)
        try use(1.0 / 3, .ounce, times: 3, of: bag)
        #expect(bag.remainingAmountMilli == 0 && bag.status == .used)
    }

    // A package counted in servings also has rounding once its product gets a serving size:
    // 10 g of a 62 g serving is 0.16129 servings.
    @Test func gramsFinishAPackageCountedInServings() throws {
        let box = try package(5, .serving)
        box.product?.servingSize = 62
        box.product?.servingUnit = .gram
        #expect(box.quantityUnit == .serving)
        try use(10, .gram, times: 31, of: box)
        #expect(box.remainingAmountMilli == 0 && box.status == .used)
    }

    // The screen shows 0.333 servings as "0.33", so typing that means the rest, however many uses.
    @Test func theAmountOnTheScreenIsStillTheRest() throws {
        let tub = try package(40.333, .serving)
        try use(1, .serving, times: 40, of: tub)
        #expect(tub.remainingText == "\(Quantity.number(0.33, maxFractionDigits: 2)) servings")
        #expect(typed("0.33", .serving, for: tub) == .success(333))
    }
}

// A size read from a label is either right or left blank for the user to type. Blank is always
// allowed here, so these tests don't care whether a fix reads "1/2 lb" or skips it.
@MainActor
struct P11LabelSizeTests {
    // The labels read as another size. `size` is the only right answer; nil when there's none.
    private func wrong(_ labels: [(text: String, size: (Double, MeasureUnit)?)]) -> [String] {
        labels.compactMap { label in
            guard let read = FoodLookup.parsePackageSize(label.text) else { return nil }
            if let size = label.size, size.1.dimension == read.1.dimension,
               abs(read.0 * read.1.factorToBase / (size.0 * size.1.factorToBase) - 1) < 0.001 { return nil }
            return "“\(label.text)” → \(read.0) \(read.1.rawValue)"
        }
    }

    // MARK: Never another size

    @Test func aDecimalWithoutAZeroIsNotAWholeNumber() {
        let found = wrong([(".5 lb", (0.5, .pound)), (",5 l", (0.5, .liter)), ("NET WT .75 OZ", (0.75, .ounce))])
        #expect(found.isEmpty, "\(found)")
    }

    @Test func aFractionIsNotItsBottomNumber() {
        let found = wrong([("1/2 lb", (0.5, .pound)), ("3/4 lb", (0.75, .pound)), ("1 / 2 lb", (0.5, .pound)),
                           ("1/4 LB PATTIES", (0.25, .pound)), ("1\u{2044}2 lb", (0.5, .pound))])
        #expect(found.isEmpty, "\(found)")
    }

    @Test func aMixedFractionIsNotItsBottomNumber() {
        let found = wrong([("1 1/2 lb", (1.5, .pound)), ("1-1/2 lb", (1.5, .pound)), ("16 1/2 oz", (16.5, .ounce)),
                           ("1 1\u{2044}2 lb", (1.5, .pound))])
        #expect(found.isEmpty, "\(found)")
    }

    @Test func poundsAndOuncesAreOneSize() {
        let found = wrong([("1 lb 8 oz", (24, .ounce)), ("2 lb 3.2 oz", (35.2, .ounce)), ("2 kg 500 g", (2500, .gram))])
        #expect(found.isEmpty, "\(found)")
    }

    @Test func aRangeOrANegativeNumberIsNotASize() {
        let found = wrong([("5-6 oz", nil), ("5\u{2013}6 oz", nil), ("5 - 6 oz", nil), ("-5 g", nil), ("\u{2212}5 g", nil)])
        #expect(found.isEmpty, "\(found)")
    }

    @Test func aBrokenNumberIsNotReadFromItsEnd() {
        let found = wrong(["1//2 lb", "/2 lb", "0/2 lb", "1/2/3 lb", "0. 5 lb", "1 .5 lb", "1:5 g", "1_5 g", "1e3 g", "0x10 g", "1 5 g"]
            .map { ($0, nil) })
        #expect(found.isEmpty, "\(found)")
    }

    @Test func aNumberThatEndsAWordIsNotASize() {
        let found = wrong(["A5 g", "No.5 g", "E500 g", "vitamin b12 g"].map { ($0, nil) })
        #expect(found.isEmpty, "\(found)")
    }

    @Test func arabicSeparatorsAreNotTheEndOfTheNumberBefore() {
        let found = wrong([("1\u{66B}5 kg", (1.5, .kilogram)), ("1\u{66C}500 g", (1500, .gram))])
        #expect(found.isEmpty, "\(found)")
    }

    // What the shopper sees: the New Item form with the wrong size already filled in.
    @Test(arguments: [(".5 LB", 0.5), ("1/2 LB", 0.5), ("1 1/2 LB", 1.5)])
    func theFormIsNeverFilledInWithAnotherSize(label: String, pounds: Double) throws {
        let usda = #"{"foods":[{"description":"BACON","gtinUpc":"00012345678905","servingSize":28,"servingSizeUnit":"GRM","packageWeight":"\#(label)"}]}"#
        let off = #"{"status":1,"product":{"product_name":"Bacon","quantity":"\#(label)","serving_quantity":28,"serving_quantity_unit":"g"}}"#
        for result in [try FoodLookup.parseUSDA(Data(usda.utf8), barcode: "012345678905"),
                       try FoodLookup.parseOpenFoodFacts(Data(off.utf8), barcode: "012345678905")] {
            var draft = PackageDraft(product: nil, afterScan: true, locale: us)
            draft.prefill(from: try #require(result))
            #expect(draft.amount == nil || (draft.amount == pounds && draft.unit == .pound),
                    "\(label) filled in as \(draft.amountText) \(draft.unit.rawValue)")
        }
    }

    // MARK: Clear sizes

    @Test(arguments: [("18 oz/510 g", 510.0, MeasureUnit.gram), ("18 oz (510 g)", 510, .gram), ("1 lb (454 g)", 454, .gram),
                      ("8oz/227g", 227, .gram), ("8 oz / 227 g", 227, .gram), ("1.5 LB/680 g", 680, .gram),
                      ("NET WT 15 OZ (425g)", 425, .gram), ("12 FL OZ (355 mL)", 355, .milliliter),
                      ("16 oz/1 lb", 16, .ounce), ("1 kg (2.2 lb)", 1, .kilogram), ("18 ONZ", 18, .ounce),
                      ("0.5 lb", 0.5, .pound), ("0,5 l", 0.5, .liter), ("1.75 L", 1.75, .liter), ("500g\u{212E}", 500, .gram),
                      ("6x330ml", 330, .milliliter), ("6 x 1,5 l", 1.5, .liter)])
    func commonLabelsAreStillRead(label: String, amount: Double, unit: MeasureUnit) throws {
        #expect(try #require(FoodLookup.parsePackageSize(label)) == (amount, unit))
    }

    // The unclear half of the label is skipped, not the whole label.
    @Test(arguments: [("1/2 lb (227 g)", 227.0), ("1½ lb (680 g)", 680), ("1 1/2 LB (680 g)", 680),
                      ("1 LB 8 OZ (680 g)", 680), ("1 LB. 2 OZ. (510 g)", 510)])
    func gramsBesideAFractionAreStillRead(label: String, grams: Double) throws {
        #expect(try #require(FoodLookup.parsePackageSize(label)) == (grams, .gram))
    }

    @Test func aDecimalWithoutAZeroIsRead() throws {
        #expect(try #require(FoodLookup.parsePackageSize(".5 lb")) == (0.5, .pound))
        #expect(try #require(FoodLookup.parsePackageSize("NET WT .75 OZ")) == (0.75, .ounce))
        #expect(try #require(FoodLookup.parsePackageSize(",5 l")) == (0.5, .liter))
    }

    // Part of a size must never stand in for all of it, even when that part is clear.
    @Test func aSizeInPartsIsLeftBlank() {
        let found = wrong(["1/2 lb 4 oz", "1½ lb 4 oz", "1 LB 15.5 OZ", "1 lb 15.9 oz", "1 kg 960 g", "1 pound 4 oz", "1 lb 8 ounces",
                           "1 QT 8 FL OZ", "1 pint 2 fl oz", "1 1/2 kg 200 g", "2 kg 500 g", "1 kg 500 grams", "1 kilogram 500 g",
                           "1 l 50 cl", "1 liter 500 ml", "4 to 5 lb", "5 to 6 oz", "6 or 8 oz", "3 x 80 g (240 g)", "5 g protein 500 g",
                           "500 g +20 g", "12/330 ml", "4 x 1/2 lb", "12 - 12 fl oz"].map { ($0, nil) })
        #expect(found.isEmpty, "\(found)")
    }

    @Test(arguments: [("Net weight:500 g", 500.0, MeasureUnit.gram), ("Cheerios - 500 g", 500, .gram), ("1 lb 8 oz (0.68 kg)", 0.68, .kilogram),
                      ("1 QT (946 mL)", 946, .milliliter), ("18 OZ-510 g", 18, .ounce), ("75 cl (25.4 fl oz)", 25.4, .fluidOunce),
                      ("2% 1 l", 1, .liter), ("7up 330 ml", 330, .milliliter), ("1 l (1000 ml)", 1, .liter)])
    func otherClearLabelsAreRead(label: String, amount: Double, unit: MeasureUnit) throws {
        #expect(try #require(FoodLookup.parsePackageSize(label)) == (amount, unit))
    }

    @Test func unclearLabelsStayBlankOrRight() {
        let found = wrong([("½ lb", (0.5, .pound)), ("1½ lb", (1.5, .pound)), ("1 ½ lb", (1.5, .pound)),
                           ("1..5 lb", nil), ("1.5.2 lb", nil), ("1/0 lb", nil), ("1,2,3 g", nil), ("1,,5 g", nil),
                           ("1.500 g", nil), ("1,500 g", nil), ("1 500 g", nil), ("1\u{A0}500 g", nil), ("1'500 g", nil),
                           ("٥٠٠ g", (500, .gram)), ("١٫٥ kg", (1.5, .kilogram)), ("12 ct", nil)])
        #expect(found.isEmpty, "\(found)")
    }
}
