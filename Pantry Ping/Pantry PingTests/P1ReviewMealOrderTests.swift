//
//  P1ReviewMealOrderTests.swift
//  Pantry PingTests
//
//  Several ingredients from one package, edited in any order. Written by a reviewer.
//

import Foundation
import SwiftData
import Testing
@testable import Pantry_Ping

@MainActor
struct MealOrderReviewTests {
    let context: ModelContext
    init() throws {
        context = ModelContext(try ModelContainer(for: Schema(versionedSchema: CurrentSchema.self),
                                                  configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
        context.autosaveEnabled = false
    }

    // One way of dividing a bag exactly: `count` steps of `step` units make the whole bag.
    struct Kind { let name: String; let size: Double; let sizeUnit: MeasureUnit; let step: Double; let unit: MeasureUnit; let count: Int; let serving: Double? }
    static let kinds = [
        Kind(name: "3 lb by 1/4 oz", size: 3, sizeUnit: .pound, step: 0.25, unit: .ounce, count: 192, serving: nil),
        Kind(name: "1 lb by 1/3 oz", size: 1, sizeUnit: .pound, step: 1.0 / 3, unit: .ounce, count: 48, serving: nil),
        Kind(name: "28.35 g half servings", size: 28.35 * 20, sizeUnit: .gram, step: 0.5, unit: .serving, count: 40, serving: 28.35),
        Kind(name: "1/3 of 100 g servings", size: 500, sizeUnit: .gram, step: 0.5, unit: .serving, count: 30, serving: 100.0 / 3),
        Kind(name: "1 kg by 0.1 g", size: 1000, sizeUnit: .gram, step: 0.1, unit: .gram, count: 10_000, serving: nil),
    ]

    private func bag(_ k: Kind) throws -> GroceryItem {
        let p = Product(name: k.name); if let s = k.serving { p.servingSize = s; p.servingUnit = .gram }; p.calories = 100
        context.insert(p)
        let b = try p.makePackage(amount: k.size, unit: k.sizeUnit, purchaseDate: .now, price: nil, expirationDate: nil, storageLocation: .pantry)
        context.insert(b); return b
    }
    private func split(_ total: Int, _ parts: Int, _ r: inout SeededRandom) -> [Int] {
        var cuts = Set<Int>(); while cuts.count < parts - 1 { cuts.insert(Int.random(in: 1..<total, using: &r)) }
        let s = [0] + cuts.sorted() + [total]
        return zip(s.dropFirst(), s).map { $0 - $1 }
    }
    private func correct(_ m: PreparedMeal, _ d: [IngredientDraft]) throws {
        try MealPrep.correctMeal(m, name: "Edited", ingredients: d, yield: .init(portions: 3), manualBatchNutrition: nil, storageLocation: .fridge,
                                 expirationDate: nil, expirationSource: .entered, notes: "", in: context)
    }

    // mode 0: the edit uses the whole bag; 1: leaves some; 2: asks for at least 1% too much.
    private func run(_ k: Kind, mode: Int, rounds: Int, seed: UInt64) throws -> (wrong: [String], refused: Int) {
        var r = SeededRandom(seed); var wrong: [String] = []; var refused = 0
        for round in 0..<rounds {
            let b = try bag(k)
            let first = split(k.count, Int.random(in: 2...5, using: &r), &r)
            let leaves = Bool.random(using: &r)
            let used = leaves ? Array(first.dropLast()) : first
            let m = try MealPrep.makeMeal(name: "Meal", ingredients: used.map { IngredientDraft(name: "x", package: b, amount: Double($0) * k.step, unit: k.unit) },
                                          yield: .init(portions: 3), preparedDate: .now, storageLocation: .fridge, expirationDate: nil, expirationSource: .entered,
                                          manualBatchNutrition: nil, notes: "", in: context)
            if !leaves && b.remainingAmountMilli != 0 { wrong.append("\(k.name) make \(used): \(b.remainingAmountMilli) left") }
            let target = mode == 0 ? k.count : mode == 1 ? k.count * 3 / 5 : k.count + max(1, k.count / 100)
            let new = split(target, Int.random(in: 1...5, using: &r), &r)
            var olds = (m.ingredients ?? []).map(IngredientDraft.init(editing:)); olds.shuffle(using: &r)
            let kept = Int.random(in: 0...min(olds.count, new.count), using: &r)
            var drafts: [IngredientDraft] = []
            for (i, n) in new.enumerated() {
                var d = i < kept ? olds[i] : IngredientDraft(name: "x", package: b, amount: 0, unit: k.unit)
                d.amount = Double(n) * k.step; d.unit = k.unit; drafts.append(d)
            }
            drafts.shuffle(using: &r)
            // Adding needs an item that's still in the kitchen; that rule is not what's tested here.
            if b.status != .active && kept < new.count { context.delete(m); continue }
            try context.save()
            let before = b.remainingAmountMilli
            do {
                try correct(m, drafts)
                if mode == 2 { wrong.append("\(k.name) #\(round) accepted too much") }
                let entries = (b.usageEntries ?? []).reduce(0) { $0 + $1.amountMilli }
                if b.remainingAmountMilli + entries != b.startingAmountMilli || b.remainingAmountMilli < 0 { wrong.append("\(k.name) #\(round) ledger \(b.remainingAmountMilli)+\(entries) != \(b.startingAmountMilli)") }
                if mode == 0 && (b.remainingAmountMilli != 0 || b.status != .used) { wrong.append("\(k.name) #\(round) not finished: \(b.remainingAmountMilli), rows \(drafts.map(\.amount))") }
                if mode == 1 && b.status != .active { wrong.append("\(k.name) #\(round) finished early") }
                if (m.ingredients ?? []).count != new.count || (m.ingredients ?? []).contains(where: { $0.usageEntry?.amountMilli != $0.amountMilli }) { wrong.append("\(k.name) #\(round) rows differ from uses") }
            } catch {
                refused += 1
                if mode != 2 { wrong.append("\(k.name) #\(round) refused, before \(before), rows \(drafts.map { "\($0.existing == nil ? "new" : "was \($0.existing!.amountMilli)")→\($0.amount)" }): \(error.localizedDescription)") }
                if context.hasChanges { wrong.append("\(k.name) #\(round) refused but changed something") }
            }
        }
        return (wrong, refused)
    }

    @Test(arguments: 0..<5) func wholeBagInAnyOrder(kind: Int) throws {
        let (w, _) = try run(Self.kinds[kind], mode: 0, rounds: 100, seed: 1); #expect(w.isEmpty, "\(w.count): \(w.prefix(4))")
    }
    @Test(arguments: 0..<5) func partOfTheBagInAnyOrder(kind: Int) throws {
        let (w, _) = try run(Self.kinds[kind], mode: 1, rounds: 100, seed: 2); #expect(w.isEmpty, "\(w.count): \(w.prefix(4))")
    }
    @Test(arguments: 0..<5) func tooMuchIsRefusedInAnyOrder(kind: Int) throws {
        let (w, n) = try run(Self.kinds[kind], mode: 2, rounds: 100, seed: 3); #expect(w.isEmpty && n > 15)
    }
}
