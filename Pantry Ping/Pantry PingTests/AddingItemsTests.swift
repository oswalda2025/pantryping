//
//  AddingItemsTests.swift
//  Pantry PingTests
//
//  Adding several of the same item at once, the long-shelf-life use-by shortcuts,
//  and the scanner's flashlight never failing loudly.
//

import AVFoundation
import Foundation
import SwiftData
import Testing
@testable import Pantry_Ping

@MainActor
struct QuantityTests {
    let context: ModelContext

    init() throws {
        let container = try ModelContainer(for: Schema(versionedSchema: CurrentSchema.self),
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        context = ModelContext(container)
    }

    private func beans() -> Product {
        let product = Product(name: "Black Beans", category: .dryCanned)
        product.servingSize = 130
        product.servingUnit = .gram
        context.insert(product)
        return product
    }

    private func buy(_ count: Int, of product: Product, purchaseDate: Date? = .now,
                     useBy: Date? = nil) throws -> [GroceryItem] {
        let packages = try product.makePackages(count: count, amount: 425, unit: .gram, purchaseDate: purchaseDate,
                                                price: Decimal(string: "1.29"), expirationDate: useBy,
                                                storageLocation: .pantry)
        packages.forEach(context.insert)
        return packages
    }

    @Test(arguments: [2, 3])
    func buyingSeveralMakesSeparatePackagesOfOneProduct(count: Int) throws {
        let product = beans()
        let cans = try buy(count, of: product)
        try context.save()

        #expect(cans.count == count)
        #expect(Set(cans.map(\.id)).count == count, "each is its own package")
        #expect(cans.allSatisfy { $0.product === product })
        #expect(product.activePackages.count == count)
        #expect(cans.allSatisfy { $0.startingAmountMilli == 425_000 && $0.remainingAmountMilli == 425_000 })
        #expect(cans.allSatisfy { $0.price == Decimal(string: "1.29") })
        // Inventory total is exactly count × 425 g.
        #expect(product.activePackages.reduce(0) { $0 + $1.remainingAmountMilli } == count * 425_000)
        // Each has its own history.
        #expect(cans.allSatisfy { ($0.events ?? []).map(\.kindRaw) == [FoodEventKind.purchased.rawValue] })
        #expect(try context.fetch(FetchDescriptor<Product>()).count == 1)
    }

    @Test func usingOneCanLeavesTheOthersUntouched() throws {
        let cans = try buy(3, of: beans())
        try cans[0].use(cans[0].remainingAmountMilli, reason: .ate)
        try cans[1].use(100_000, reason: .other)
        #expect(cans[0].status == .used)
        #expect(cans[1].remainingAmountMilli == 325_000)
        #expect(cans[2].remainingAmountMilli == 425_000)
        #expect((cans[2].usageEntries ?? []).isEmpty)
    }

    @Test func eachPackageGetsItsOwnReminderAndDateRules() throws {
        let useBy = Calendar.current.date(byAdding: .day, value: 2, to: .now)!
        // Scanned with only a use-by date: every package's purchase date stays unknown.
        let cans = try buy(2, of: beans(), purchaseDate: nil, useBy: useBy)
        #expect(cans.allSatisfy { !$0.purchaseDateKnown && $0.expirationDate == CalendarDay.noon(useBy) })
        let reminders = ExpirationReminders.items(from: cans, meals: [])
        #expect(reminders.count == 2)
        #expect(Set(reminders.map(\.key)).count == 2, "reminders are per package")
        // Finishing one stops only its reminders.
        cans[0].finish()
        #expect(ExpirationReminders.items(from: cans, meals: []).map(\.key) == ["package.\(cans[1].id.uuidString)"])
    }

    @Test func impossibleQuantitiesAreRejectedAndMakeNothing() throws {
        let product = beans()
        for count in [0, -1, Product.maxPackagesPerPurchase + 1] {
            #expect(throws: InventoryError.invalidAmount) { _ = try buy(count, of: product) }
        }
        // An invalid amount stops the whole purchase, not just some of it.
        #expect(throws: InventoryError.self) {
            _ = try product.makePackages(count: 3, amount: 0, unit: .gram, purchaseDate: .now, price: nil,
                                         expirationDate: nil, storageLocation: .pantry)
        }
        #expect(product.activePackages.isEmpty)
        #expect(try context.fetch(FetchDescriptor<GroceryItem>()).isEmpty)
    }

    @Test func aDraftStartsAtOneAndCanGoToTheMaximum() {
        var draft = PackageDraft(product: nil)
        #expect(draft.count == 1)
        draft.count = Product.maxPackagesPerPurchase
        draft.amountText = "1"
        #expect(draft.problem == nil)
    }
}

@MainActor
struct LongShelfLifeShortcutTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    @Test func monthShortcutsUseCalendarMonths() {
        #expect(UseByShortcut.oneMonth.date(from: date(2026, 10, 27, 8), calendar: calendar) == date(2026, 11, 27))
        #expect(UseByShortcut.threeMonths.date(from: date(2026, 10, 27, 8), calendar: calendar) == date(2027, 1, 27))
        // The end of a long month lands on the end of a short one.
        #expect(UseByShortcut.oneMonth.date(from: date(2027, 1, 31), calendar: calendar) == date(2027, 2, 28))
        #expect(UseByShortcut.threeDays.date(from: date(2026, 10, 27, 8), calendar: calendar) == date(2026, 10, 30))
    }

    @Test(arguments: [UseByShortcut.oneMonth, .threeMonths])
    func longShortcutsLandInTheLowestUrgencyAndDontRemindEarly(shortcut: UseByShortcut) {
        let now = date(2026, 10, 27, 8)
        let useBy = shortcut.date(from: now, calendar: calendar)
        let days = ExpirationStatus.daysRemaining(until: useBy, now: now, calendar: calendar)
        #expect(ExpirationStatus(daysRemaining: days) == .fresh)       // "Your Food"
        // The first reminder comes 3 days before the date — none in the weeks before.
        let plan = ExpirationReminders.plan(for: [ReminderItem(key: "package.x", name: "Beans", expirationDate: useBy)],
                                            now: now, calendar: calendar)
        let firstReminder = plan.first.flatMap { calendar.date(from: $0.fireDate) }
        if let firstReminder {
            let daysBefore = ExpirationStatus.daysRemaining(until: useBy, now: firstReminder, calendar: calendar)
            #expect(daysBefore == 3)
        } else {
            // 3 months out is past the 60-day planning window: nothing scheduled yet.
            #expect(shortcut == .threeMonths)
        }
    }

    @Test func aShortcutDateIsTheUsersOwnNotSuggested() throws {
        let context = ModelContext(try ModelContainer(for: Schema(versionedSchema: CurrentSchema.self),
                                                      configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
        let product = Product(name: "Pasta Sauce")
        context.insert(product)
        let jar = try product.makePackage(amount: 1, unit: .piece, purchaseDate: .now, price: nil,
                                          expirationDate: UseByShortcut.threeMonths.date(from: .now),
                                          storageLocation: .pantry)
        #expect(jar.expirationSource == .entered)
        #expect(!jar.freshnessText(now: .now).contains("suggested"))
        // Frozen food keeps its quality wording.
        jar.storageLocation = .freezer
        #expect(jar.freshnessText(now: .now).hasPrefix("Best quality"))
    }
}

// The Simulator has no camera, like an iPhone whose torch is unavailable: the scanner must
// hide the button and every attempt must quietly fail instead of crashing.
// (On a real iPhone the torch exists, so this only runs in the Simulator.)
#if targetEnvironment(simulator)
struct TorchTests {
    @Test func withoutATorchNothingHappensAndNothingCrashes() {
        #expect(!Torch.isAvailable)
        #expect(!Torch.set(true, camera: nil))
        #expect(!Torch.set(false, camera: nil))
    }

    @Test func aScannerThatIsNotRunningHasNoCamera() {
        #expect(ScannerLink().camera == nil)
        // A preview deep inside other layers, before the scanner has given it a camera.
        let screen = CALayer(), box = CALayer()
        screen.addSublayer(CALayer())
        screen.addSublayer(box)
        box.addSublayer(AVCaptureVideoPreviewLayer(session: AVCaptureSession()))
        #expect(ScannerLink.camera(in: screen) == nil)
    }
}
#endif
