//
//  P1ReviewStockTests.swift
//  Pantry PingTests
//
//  Stock, meals, corrections and upgrades, by a reviewer who didn't write that code.
//

import Foundation
import SwiftData
import Testing
@testable import Pantry_Ping

@MainActor
struct StockReviewTests {
    let context: ModelContext
    init() throws {
        context = ModelContext(try ModelContainer(for: Schema(versionedSchema: CurrentSchema.self),
                                                  configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
    }

    private func pack(_ amount: Double, _ unit: MeasureUnit, serving: (Double, MeasureUnit)? = nil, _ name: String = "Oats") throws -> GroceryItem {
        let p = Product(name: name); p.servingSize = serving?.0; p.servingUnit = serving?.1; p.calories = 100
        context.insert(p)
        let i = try p.makePackage(amount: amount, unit: unit, purchaseDate: .now, price: nil, expirationDate: nil, storageLocation: .pantry)
        context.insert(i); return i
    }
    private func meal(_ d: [IngredientDraft], portions: Double? = 3, weight: Double? = nil) throws -> PreparedMeal {
        try MealPrep.makeMeal(name: "Chili", ingredients: d, yield: .init(portions: portions, cookedWeightGrams: weight), preparedDate: .now,
                              storageLocation: .fridge, expirationDate: nil, expirationSource: .entered, manualBatchNutrition: nil, notes: "", in: context)
    }
    private func correct(_ m: PreparedMeal, _ d: [IngredientDraft], name: String = "Chili 2") throws {
        try MealPrep.correctMeal(m, name: name, ingredients: d, yield: .init(portions: m.totalPortions, cookedWeightGrams: m.totalWeightGrams),
                                 manualBatchNutrition: nil, storageLocation: .fridge, expirationDate: nil, expirationSource: .entered, notes: "", in: context)
    }
    private func rows(_ m: PreparedMeal) -> [IngredientDraft] { (m.ingredients ?? []).map(IngredientDraft.init(editing:)) }
    private func d(_ p: GroceryItem, _ a: Double, _ u: MeasureUnit = .gram) -> IngredientDraft { IngredientDraft(name: p.name, package: p, amount: a, unit: u) }

    // Awkward serving sizes and mixed whole/half servings, until empty.
    @Test func randomPackagesFinish() throws {
        var r = SeededRandom(7); var bad: [String] = []
        let units: [MeasureUnit] = [.gram, .ounce, .milliliter, .cup, .tablespoon, .teaspoon, .fluidOunce]
        for _ in 0..<400 {
            let size = Double(Int.random(in: 3...2500, using: &r)) / 7, unit = units.randomElement(using: &r)!, halves = Int.random(in: 2...160, using: &r)
            let bag = try pack(Double(halves) / 2, .serving, serving: (size, unit)); var left = halves
            while left > 0 {
                let take = min(left, Int.random(in: 1...3, using: &r))
                let m = try bag.milli(for: Double(take) / 2, unit: .serving)
                guard m <= bag.remainingAmountMilli else { break }
                if m == bag.remainingAmountMilli && left > take { break }
                try bag.use(m, reason: .other); left -= take
            }
            if left != 0 || bag.remainingAmountMilli != 0 || bag.status != .used { bad.append("\(size) \(unit.rawValue) ×\(halves)/2 stuck at \(left), left \(bag.remainingAmountMilli)") }
        }
        #expect(bad.isEmpty, "\(bad.count): \(bad.prefix(6))")
    }

    // Random uses, undos and corrections against an independent ledger.
    @Test func randomUseUndoCorrectKeepsStockHonest() throws {
        var r = SeededRandom(8)
        for _ in 0..<60 {
            let bag = try pack(Double(Int.random(in: 50...3000, using: &r)), .gram, serving: (28.35, .gram)); var corrected = false
            for step in 0..<70 {
                let live = bag.usageEntries ?? []
                switch Int.random(in: 0...9, using: &r) {
                case 0...5 where bag.status == .active:
                    let (v, u) = Bool.random(using: &r) ? (Double.random(in: 0.01...80, using: &r), MeasureUnit.gram) : (Double.random(in: 0.05...2, using: &r), .serving)
                    let exact = u == .gram ? v : v * 28.35, uses = live.count, before = bag.remainingAmountMilli
                    guard let m = try? bag.milli(for: v, unit: u) else { continue }
                    // Grams are stored as typed, so past uses are no reason to change them.
                    let drift = u == .gram ? 0 : min(Double(uses + 2) / 2, exact * 250)
                    let allowed = max(5, exact * 1000 / 2000, drift) + 1
                    #expect(abs(Double(m) - exact * 1000) <= allowed, "typed \(exact) g took \(m), uses \(uses), left \(before)")
                    if m <= before { try bag.use(m, reason: .ate) } else { #expect(throws: InventoryError.self) { try bag.use(m, reason: .ate) } }
                case 6...8: if let e = live.randomElement(using: &r) {
                    let said = bag.undoReturnMilli(for: e), before = bag.remainingAmountMilli
                    e.undo(in: context); #expect(bag.remainingAmountMilli == before + said)
                    if !corrected { #expect(said == e.amountMilli) }
                }
                default: if step > 40, bag.status == .active, bag.remainingAmountMilli > 10 {
                    let size = Int.random(in: bag.remainingAmountMilli...(bag.startingAmountMilli + 5000), using: &r)
                    try bag.correctAmount(remainingMilli: Int.random(in: 1...bag.remainingAmountMilli, using: &r), packageSizeMilli: size); corrected = true
                }
                }
                #expect(bag.remainingAmountMilli >= 0 && bag.remainingAmountMilli <= bag.startingAmountMilli)
                if !corrected { #expect(bag.remainingAmountMilli + (bag.usageEntries ?? []).reduce(0) { $0 + $1.amountMilli } == bag.startingAmountMilli) }
                #expect(bag.status != .used || bag.remainingAmountMilli == 0)
            }
        }
    }

    // How much real food can "the rest" swallow after many uses?
    @Test func theRestNeverSwallowsMuch() throws {
        for (label, uses, left, unit) in [("oil 5 g", 90, 5.0, MeasureUnit.gram), ("protein scoops", 74, 1, .serving), ("tea bags", 99, 1, .piece), ("spice 0.5 g", 300, 0.5, .gram)] {
            let each = unit == .gram ? 5.0 : 1
            let bag = try pack(Double(uses) * each + left, unit)
            for _ in 0..<uses { try bag.use(Int(each * 1000), reason: .other) }
            var worst = 0.0
            for i in 1..<1000 { let v = left * Double(i) / 1000; if let m = try? bag.milli(for: v, unit: unit), m == bag.remainingAmountMilli { worst = max(worst, left - v) } }
            // Every use here is exact, so only the 0.005 for typing what the screen shows is allowed,
            // plus half a thousandth because the typed amount is itself rounded (0.4945 → 0.495).
            #expect(worst < 0.0056, "\(label): \(worst) of \(left)")
        }
    }

    @Test func thirdsOfOneBagAcrossMeals() throws {
        let bag = try pack(1, .pound)
        for _ in 0..<3 { _ = try meal([d(bag, 16.0 / 3, .ounce)]) }
        #expect(bag.remainingAmountMilli == 0 && bag.status == .used)
    }

    @Test func editingTwoIngredientsOfOnePackage() throws {
        let bag = try pack(900, .gram)
        let m = try meal([d(bag, 410), d(bag, 230)])
        try correct(m, rows(m)); #expect(bag.remainingAmountMilli == 260_000)
        // Swap food between the two rows: needs what the other row frees.
        var r = rows(m); let big = r.firstIndex { $0.amount == 410 }!, small = 1 - big
        r[big].amount = 50; r[small].amount = 850
        try correct(m, r)
        #expect(bag.remainingAmountMilli == 0 && bag.status == .used)
        // One changed row only.
        r = rows(m); r[r.firstIndex { $0.amount == 850 }!].amount = 100
        try correct(m, r)
        #expect(bag.remainingAmountMilli == 750_000 && bag.status == .active)
        #expect((bag.usageEntries ?? []).reduce(0) { $0 + $1.amountMilli } == 150_000)
        // One row too large: nothing moves, including the valid row, name and yield.
        r = rows(m); let i = r.firstIndex { $0.amount == 100 }!; r[i].amount = 951; r[1 - i].amount = 10
        #expect(throws: InventoryError.self) { try correct(m, r, name: "Broken") }
        #expect(m.name == "Chili 2" && bag.remainingAmountMilli == 750_000 && Set((m.ingredients ?? []).map(\.amountMilli)) == [100_000, 50_000])
        try MealPrep.undoMealPrep(m, in: context)
        #expect(bag.remainingAmountMilli == 900_000)
    }

    @Test func lockedIngredientAndShrunkPackage() throws {
        let bag = try pack(700, .gram), other = try pack(300, .gram, "Beans")
        let m = try meal([d(bag, 500), d(other, 120)])
        bag.usageEntries!.first!.undo(in: context)
        try context.save()
        #expect(bag.remainingAmountMilli == 700_000 && !m.canUndoMealPrep)
        var r = rows(m); let locked = r.firstIndex { $0.name == "Oats" }!
        r[1 - locked].amount = 100; try correct(m, r)
        #expect(other.remainingAmountMilli == 200_000 && bag.remainingAmountMilli == 700_000)
        r = rows(m); r[r.firstIndex { $0.name == "Oats" }!].amount = 1
        #expect(throws: InventoryError.self) { try correct(m, r) }

        // Package corrected smaller, then the meal edited down so far it can't fit.
        let rice = try pack(800, .gram, "Rice"); let m2 = try meal([d(rice, 600)])
        try rice.correctAmount(remainingMilli: 150_000, packageSizeMilli: 250_000)
        #expect(!m2.canUndoMealPrep && m2.undoMealPrepBlocker?.contains("Correct Amount") == true)
        r = rows(m2); r[0].amount = 450
        #expect(throws: InventoryError.self) { try correct(m2, r) }
        #expect(rice.remainingAmountMilli == 150_000)
        r[0].amount = 520; try correct(m2, r); #expect(rice.remainingAmountMilli == 230_000)
        // Following the advice in the message unblocks it.
        try rice.correctAmount(remainingMilli: 230_000, packageSizeMilli: 800_000)
        try MealPrep.undoMealPrep(m2, in: context); #expect(rice.remainingAmountMilli == 750_000)
    }

    @Test func corrections() throws {
        let bag = try pack(640, .gram, serving: (80, .gram))
        #expect(try bag.correctionMilli(for: 0, unit: .pound) == 0)
        #expect(throws: InventoryError.tooSmall) { try bag.correctionMilli(for: 0.00001, unit: .ounce) }
        #expect(try bag.correctionMilli(for: 0.0006, unit: .gram) == 1)
        for (v, u) in [(5e9, MeasureUnit.pound), (2e10, .serving), (9.99e11, .kilogram), (1e12, .gram), (Double.greatestFiniteMagnitude, .gram)] {
            #expect(throws: InventoryError.self) { try bag.correctionMilli(for: v, unit: u) }
        }
        #expect(throws: InventoryError.self) { try bag.correctAmount(remainingMilli: 640_001) }
        #expect(throws: InventoryError.self) { try bag.correctAmount(remainingMilli: 640_000, packageSizeMilli: 639_999) }
        #expect(bag.status == .active && bag.remainingAmountMilli == 640_000 && (bag.events ?? []).filter { $0.kindRaw == FoodEventKind.corrected.rawValue }.isEmpty)
        try bag.correctAmount(remainingMilli: 640_000, packageSizeMilli: 640_000)
        #expect((bag.events ?? []).filter { $0.kindRaw == FoodEventKind.corrected.rawValue }.isEmpty)
    }

    @Test func pinningKeepsTotalsAndMealsTogether() throws {
        let bag = try pack(9, .serving); let p = bag.product!
        #expect(bag.quantityUnit == .serving)
        let m = try meal([d(bag, 2, .serving), d(bag, 1.5, .serving)])
        try bag.use(500, reason: .ate); #expect(bag.remainingAmountMilli == 5000)
        p.servingSize = 33.3333; p.servingUnit = .gram
        var draft = ProductDraft(product: p, locale: Locale(identifier: "pt_BR")); draft.servingSizeText = "2,5"; draft.servingUnit = .ounce
        #expect(draft.problem(in: .casual) == nil); draft.apply(to: p)
        #expect(bag.quantityUnit == .gram && bag.startingAmountMilli == 300_000 && bag.remainingAmountMilli == 166_667)
        let used = (bag.usageEntries ?? []).reduce(0) { $0 + $1.amountMilli }
        #expect(abs(bag.remainingAmountMilli + used - bag.startingAmountMilli) <= 4)
        #expect((m.ingredients ?? []).allSatisfy { !$0.isLockedForCorrection && $0.unit == .gram })
        try correct(m, rows(m)); #expect(bag.remainingAmountMilli == 166_667)
        try MealPrep.undoMealPrep(m, in: context)
        for e in bag.usageEntries ?? [] { e.undo(in: context) }
        #expect(abs(bag.remainingAmountMilli - 300_000) <= 4, "\(bag.remainingAmountMilli)")
        #expect(p.servingSize == 2.5 && p.servingUnit == .ounce)
    }
}

// Real on-disk V1, V2 and V3 files, upgraded, then edited in decimal-comma regions.
@MainActor
struct UpgradeReviewTests {
    private func folder<T>(_ body: (URL) throws -> T) throws -> T {
        let f = FileManager.default.temporaryDirectory.appending(path: "review-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: f) }
        return try body(f.appending(path: "review.store"))
    }
    private func current(_ url: URL, _ work: (ModelContext) throws -> Void) throws {
        let c = ModelContext(try ModelContainer(for: Schema(versionedSchema: CurrentSchema.self), migrationPlan: PantryPingMigrationPlan.self,
                                                configurations: ModelConfiguration(url: url)))
        try work(c); try c.save()
    }

    @Test(arguments: ["pt_BR", "sv_SE", "es_ES"]) func v1(region: String) throws {
        try folder { url in
            do {
                let c = ModelContext(try ModelContainer(for: Schema(versionedSchema: SchemaV1.self), configurations: ModelConfiguration(url: url)))
                let cans = SchemaV1.GroceryItem(name: "Tomatoes"); cans.quantity = 1500; c.insert(cans); try c.save()
            }
            try current(url) { c in
                let item = try #require(try c.fetch(FetchDescriptor<GroceryItem>()).first)
                #expect(item.remainingAmountMilli == 1_500_000)
                var use = UseAmount(for: item, locale: Locale(identifier: region)); use.entry.text = "2,5"
                try item.use(try use.milli(from: item).get(), reason: .other)
                use = UseAmount(for: item, locale: Locale(identifier: region)); use.useAll(of: item)
                #expect(use.entry.text == "1497,5"); #expect(try use.milli(from: item).get() == 1_497_500)
            }
            try current(url) { c in
                let saved = try c.fetch(FetchDescriptor<GroceryItem>()).first
                #expect(saved?.remainingAmountMilli == 1_497_500)
            }
        }
    }

    @Test(arguments: ["pt_BR", "sv_SE", "es_ES"]) func v2(region: String) throws {
        try folder { url in
            do {
                let c = ModelContext(try ModelContainer(for: Schema(versionedSchema: SchemaV2.self), configurations: ModelConfiguration(url: url)))
                let p = SchemaV2.Product(name: "Flour"); p.servingSize = 1250.0625; p.servingUnitRaw = "g"; p.calories = 4550.125; p.servingsPerPackage = 1.125
                let b = SchemaV2.GroceryItem(name: "Flour"); b.product = p; b.quantityUnitRaw = "g"; b.startingAmountMilli = 2_750_000; b.remainingAmountMilli = 2_000_000
                b.price = Decimal(string: "1249.5")
                let e = SchemaV2.UsageEntry(date: .now, reason: .mealPrep, amountMilli: 750_000, unit: .gram, itemName: "Flour", nutrition: .empty); e.package = b
                let m = SchemaV2.PreparedMeal(name: "Bread"); m.totalPortions = 3; m.totalWeightGrams = 1100.4567; m.quantityUnitRaw = "g"
                m.startingAmountMilli = 1_100_457; m.remainingAmountMilli = 1_100_457
                let i = SchemaV2.MealIngredient(name: "Flour", amountMilli: 750_000, unit: .gram, fromInventory: true, nutrition: .empty); i.meal = m
                c.insert(p); c.insert(b); c.insert(m); try c.save()
            }
            try editUpgraded(url, region: region, serving: 1250.0625, calories: 4550.125, price: Decimal(string: "1249.5")!, mealWeight: 1100.4567)
        }
    }

    @Test(arguments: ["pt_BR", "sv_SE", "es_ES"]) func v3(region: String) throws {
        try folder { url in
            do {
                let c = ModelContext(try ModelContainer(for: Schema(versionedSchema: SchemaV3.self), configurations: ModelConfiguration(url: url)))
                let p = SchemaV3.Product(name: "Flour"); p.servingSize = 1250.0625; p.servingUnitRaw = "g"; p.calories = 4550.125; p.servingsPerPackage = 1.125
                p.barcode = "4006381333931"; p.nutritionSourceRaw = "usda"
                let b = SchemaV3.GroceryItem(name: "Flour"); b.product = p; b.quantityUnitRaw = "g"; b.startingAmountMilli = 2_750_000; b.remainingAmountMilli = 2_000_000
                b.price = Decimal(string: "1249.5")
                let e = SchemaV3.UsageEntry(date: .now, reason: .mealPrep, amountMilli: 750_000, unit: .gram, itemName: "Flour", nutrition: .empty); e.package = b
                let m = SchemaV3.PreparedMeal(name: "Bread"); m.totalPortions = 3; m.totalWeightGrams = 1100.4567; m.quantityUnitRaw = "g"
                m.startingAmountMilli = 1_100_457; m.remainingAmountMilli = 1_100_457
                let i = SchemaV3.MealIngredient(name: "Flour", amountMilli: 750_000, unit: .gram, fromInventory: true, nutrition: .empty); i.meal = m
                c.insert(p); c.insert(b); c.insert(m); try c.save()
            }
            try editUpgraded(url, region: region, serving: 1250.0625, calories: 4550.125, price: Decimal(string: "1249.5")!, mealWeight: 1100.4567)
            try current(url) { c in
                let saved = try c.fetch(FetchDescriptor<Product>()).first
                #expect(saved?.nutritionSource == .usda)
            }
        }
    }

    private func editUpgraded(_ url: URL, region: String, serving: Double, calories: Double, price: Decimal, mealWeight: Double) throws {
        let locale = Locale(identifier: region)
        try current(url) { c in
            let p = try #require(try c.fetch(FetchDescriptor<Product>()).first), b = try #require(try c.fetch(FetchDescriptor<GroceryItem>()).first)
            let m = try #require(try c.fetch(FetchDescriptor<PreparedMeal>()).first)
            #expect(!m.canUndoMealPrep)
            var draft = ProductDraft(product: p, locale: locale); #expect(draft.servingSizeText.contains(",") && !draft.servingSizeText.contains("."))
            draft.name = "Mehl"; draft.servingsPerPackageText = "2,2"
            #expect(draft.problem(in: .fitness) == nil); draft.apply(to: p)
            b.price = NumberEntry(b.price, locale: locale).value
            var left = NumberEntry<Double>(locale: locale); left.text = "1234,5"
            try b.correctAmount(remainingMilli: try left.milli { try b.correctionMilli(for: $0, unit: .gram) }.get())
            var n = MealNumbers(meal: m, locale: locale); n.portions.text = "4,5"; #expect(n.problem(in: .fitness) == nil)
            try MealPrep.correctMeal(m, name: "Brot", ingredients: (m.ingredients ?? []).map(IngredientDraft.init(editing:)), yield: n.yield,
                                     manualBatchNutrition: n.batchNutrition, storageLocation: .fridge, expirationDate: nil, expirationSource: .entered, notes: "", in: c)
        }
        try current(url) { c in
            let p = try #require(try c.fetch(FetchDescriptor<Product>()).first), b = try #require(try c.fetch(FetchDescriptor<GroceryItem>()).first)
            let m = try #require(try c.fetch(FetchDescriptor<PreparedMeal>()).first)
            #expect(p.name == "Mehl" && p.servingSize == serving && p.calories == calories && p.servingsPerPackage == 2.2)
            #expect(b.price == price && b.remainingAmountMilli == 1_234_500 && b.startingAmountMilli == 2_750_000)
            #expect(m.name == "Brot" && m.totalPortions == 4.5 && m.totalWeightGrams == mealWeight && m.remainingAmountMilli == 1_100_457)
            #expect(m.ingredients?.first?.amountMilli == 750_000)
        }
    }
}

@MainActor
struct ServingSizeReviewTests {
    // Item bought in servings; a meal and another use; the serving size is changed; the other use is
    // undone. Then the meal's ingredients must still fit back.
    @Test func mealIngredientsStillFitBackAfterANewServingSize() throws {
        let context = ModelContext(try ModelContainer(for: Schema(versionedSchema: CurrentSchema.self),
                                                      configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
        var undoRefused = 0, removeRefused = 0
        func setUp(_ size: Double, _ other: Int) throws -> (GroceryItem, PreparedMeal) {
            let p = Product(name: "Oats"); context.insert(p)
            let bag = try p.makePackage(amount: 7, unit: .serving, purchaseDate: .now, price: nil, expirationDate: nil, storageLocation: .pantry)
            context.insert(bag)
            let rows = [1.5, Double(4500 - other) / 1000].map { IngredientDraft(name: "Oats", package: bag, amount: $0, unit: .serving) }
            let m = try MealPrep.makeMeal(name: "Bars", ingredients: rows, yield: .init(portions: 3), preparedDate: .now, storageLocation: .fridge,
                                          expirationDate: nil, expirationSource: .entered, manualBatchNutrition: nil, notes: "", in: context)
            let use = try bag.use(other, reason: .other)
            p.servingSize = size; p.servingUnit = .gram; p.pinServingPackagesToMeasuredUnits()
            use.undo(in: context)
            return (bag, m)
        }
        for size in stride(from: 10.0001, through: 40, by: 0.7777) { for other in [500, 1500, 2500] {
            let (_, m) = try setUp(size, other)
            if (try? MealPrep.undoMealPrep(m, in: context)) == nil { undoRefused += 1 }
            let (_, m2) = try setUp(size, other)
            if (try? MealPrep.correctMeal(m2, name: "Bars", ingredients: [], yield: .init(portions: 3), manualBatchNutrition: nil, storageLocation: .fridge,
                                          expirationDate: nil, expirationSource: .entered, notes: "", in: context)) == nil { removeRefused += 1 }
        } }
        #expect(undoRefused == 0 && removeRefused == 0)
    }
}
