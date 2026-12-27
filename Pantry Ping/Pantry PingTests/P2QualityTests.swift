//
//  P2QualityTests.swift
//  Pantry PingTests
//

import Foundation
import SwiftData
import Testing
@testable import Pantry_Ping

// The Kitchen's order, Undo for meals, and what happens to items when their saved product changes.
@MainActor
struct P2QualityTests {
    // Kept here, because a container's main context doesn't keep the container alive.
    let container: ModelContainer
    var context: ModelContext { container.mainContext }

    init() throws {
        container = try ModelContainer(for: Schema(versionedSchema: CurrentSchema.self),
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        container.mainContext.autosaveEnabled = false
    }

    // MARK: - Sorting

    // How the order was worked out before each item's days were calculated only once.
    private func comesFirst(_ first: GroceryItem, _ second: GroceryItem, now: Date) -> Bool {
        switch (first.daysRemaining(now: now), second.daysRemaining(now: now)) {
        case let (a?, b?) where a != b: a < b
        case (.some, .none): true
        case (.none, .some): false
        case (.none, .none) where first.shouldSuggestUseByDate != second.shouldSuggestUseByDate: first.shouldSuggestUseByDate
        default: first.dateAdded < second.dateAdded
        }
    }

    @Test(arguments: [false, true])
    func theOrderIsExactlyWhatItWas(allAddedTogether: Bool) {
        let now = Date.now
        let items = (0..<300).map { index -> GroceryItem in
            let days = index % 4 == 0 ? nil : (index * 7) % 23 - 6
            let item = GroceryItem(name: "Item \(index)", expirationDate: days.map { now.addingTimeInterval(Double($0) * 86_400) })
            if index % 8 == 0 { item.foodState = .opened }
            item.dateAdded = allAddedTogether ? now : now.addingTimeInterval(-Double((index * 31) % 50) * 3600)
            context.insert(item)
            return item
        }.shuffled()
        let expected = items.sorted { comesFirst($0, $1, now: now) }
        #expect(GroceryItem.sortedByUrgency(items, now: now).map(\.name) == expected.map(\.name))
    }

    // MARK: - Undo after a meal leaves the kitchen

    private func meal() throws -> PreparedMeal {
        try MealPrep.makeMeal(name: "Chili", ingredients: [], yield: .init(portions: 4), preparedDate: .now,
                              storageLocation: .fridge, expirationDate: nil, expirationSource: .entered,
                              manualBatchNutrition: nil, notes: "", in: context)
    }

    @Test func aMealMarkedByMistakeComesBack() throws {
        let chili = try meal()
        try chili.eat(1000)
        for status in [ItemStatus.used, .discarded] {
            chili.status = status
            let notice = ResolvedNotice(meal: chili)
            #expect(notice.message == "Chili: \(status.displayName)")
            notice.undo(in: context)
            #expect(chili.status == .active && chili.dateResolved == nil && chili.remainingAmountMilli == 3000)
        }
        #expect(chili.usageEntries?.count == 1)
    }

    @Test func undoingAMealsLoggedRestRemovesOnlyThatEntry() throws {
        let chili = try meal()
        try chili.eat(1000)
        let rest = try #require(UsedUpFlow.logTheRest(of: chili))
        let notice = ResolvedNotice(meal: chili, loggedRest: rest)
        notice.undo(in: context)
        #expect(chili.status == .active && chili.remainingAmountMilli == 3000 && chili.usageEntries?.count == 1)
        // A second tap while the banner is closing.
        notice.undo(in: context)
        #expect(chili.remainingAmountMilli == 3000 && chili.usageEntries?.count == 1)
    }

    // MARK: - Items whose saved product changed or is gone

    private func product(_ name: String = "Granola", serving: Double? = 62) -> Product {
        let product = Product(name: name, category: .dryCanned)
        product.servingSize = serving
        product.servingUnit = serving == nil ? nil : .gram
        product.barcode = "0123456789012"
        context.insert(product)
        return product
    }

    private func box(of product: Product, _ amount: Double = 310, _ unit: MeasureUnit = .gram) throws -> GroceryItem {
        let item = try product.makePackage(amount: amount, unit: unit, purchaseDate: .now, price: nil,
                                           expirationDate: nil, storageLocation: .pantry)
        context.insert(item)
        return item
    }

    // Each box used to get a blank product of its own, so the catalog filled up with copies.
    @Test func buyingAgainAfterTheProductWasDeletedMakesNoCopies() throws {
        let old = product()
        let first = try box(of: old), second = try box(of: old)
        try context.save()
        context.delete(old)
        try context.save()

        let made = Product.saved(for: first, in: context)
        #expect(made.name == "Granola" && made.category == .dryCanned && first.product === made)
        #expect(Product.saved(for: second, in: context) === made)
        #expect(Product.saved(for: first, in: context) === made)
        #expect(try context.fetchCount(FetchDescriptor<Product>()) == 1)
    }

    // The product saved now may have another serving size, so the old box doesn't adopt it.
    @Test func reusingAProductWithTheSameNameNeverChangesTheOldItem() throws {
        let old = product()
        let item = try box(of: old)
        try context.save()
        context.delete(old)
        try context.save()
        let rescanned = product("granola", serving: 50)
        #expect(Product.saved(for: item, in: context) === rescanned)
        #expect(item.product == nil && item.remainingText == "310 g")
    }

    @Test func changingTheKindOfServingWarnsOnlyWhenItemsLoseSomething() throws {
        let granola = product()
        #expect(!granola.losesServings(changingTo: 62, .milliliter), "Nothing bought yet")
        _ = try box(of: granola)
        #expect(granola.losesServings(changingTo: 62, .milliliter))
        #expect(granola.losesServings(changingTo: nil, .gram))
        #expect(!granola.losesServings(changingTo: 50, .gram))
        #expect(!granola.losesServings(changingTo: 2, .ounce))

        let eggs = product("Eggs", serving: nil)
        _ = try box(of: eggs, 12, .piece)
        #expect(!eggs.losesServings(changingTo: 50, .gram), "It never had any servings")
    }

    // MARK: - One day of the Food Log

    // In Santiago and Beirut the clocks change at midnight, so some days start at 1 AM.
    @Test(arguments: ["America/New_York", "America/Santiago", "Asia/Beirut", "Australia/Lord_Howe", "Asia/Kolkata"])
    func aDayOfTheLogHoldsExactlyThatDay(zone: String) throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: zone))
        var day = try #require(calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 12)))
        var days: [Date] = []
        for _ in 0..<366 {
            let length = try #require(calendar.dateInterval(of: .day, for: day)?.duration)
            // An ordinary day or two, and every day the clocks change.
            if length != 86_400 || days.count < 2 { days.append(day) }
            day = try #require(calendar.date(byAdding: .day, value: 1, to: day))
        }
        for day in days {
            let bounds = try #require(calendar.dateInterval(of: .day, for: day))
            let moments = [bounds.start - 1, bounds.start, day, bounds.end - 1, bounds.end]
            let entries = moments.flatMap { moment in
                [UsageReason.ate, .other].map {
                    UsageEntry(date: moment, reason: $0, amountMilli: 1000, unit: .gram, itemName: "Rice", nutrition: .empty)
                }
            }
            entries.forEach(context.insert)
            let expected = moments.filter { calendar.isDate($0, inSameDayAs: day) }.sorted(by: >)
            #expect(expected.count == 3)
            #expect(try context.fetch(UsageEntry.eaten(on: day, calendar: calendar)).map(\.date) == expected)
            entries.forEach(context.delete)
            try context.save()
        }
    }

    @Test func theLogIsFreshAfterAnEntryAndItsUndo() throws {
        let chili = try meal()
        let entry = try chili.eat(1000)
        #expect(try context.fetch(UsageEntry.eaten(on: .now)).count == 1)
        entry.undo(in: context)
        #expect(try context.fetch(UsageEntry.eaten(on: .now)).isEmpty)
    }
}
