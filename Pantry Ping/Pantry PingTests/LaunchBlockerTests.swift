//
//  LaunchBlockerTests.swift
//  Pantry PingTests
//
//  Regression tests for the launch blockers (P0) fixed before version 1.0: failed saves,
//  Start Fresh, purchases, reminders during recovery, freezer moves, and food-safety wording.
//

import Foundation
import SwiftData
import Testing
import UIKit
import UserNotifications
@testable import Pantry_Ping

private func temporaryFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

private func openStore(at url: URL, allowsSave: Bool = true) throws -> ModelContext {
    let container = try ModelContainer(for: Schema(versionedSchema: CurrentSchema.self),
                                       configurations: ModelConfiguration(url: url, allowsSave: allowsSave))
    let context = ModelContext(container)
    context.autosaveEnabled = false
    return context
}

// Runs `body` while no file in this process can grow. Saving then fails the way it does on a full
// disk (the exact error is "file too large").
// Only for quick, synchronous work: the limit applies to the whole process.
@MainActor
private func withFullDisk<T>(_ body: () throws -> T) rethrows -> T {
    let oldHandler = signal(SIGXFSZ, SIG_IGN)
    var old = rlimit()
    getrlimit(RLIMIT_FSIZE, &old)
    var full = rlimit(rlim_cur: 0, rlim_max: old.rlim_max)
    setrlimit(RLIMIT_FSIZE, &full)
    defer {
        setrlimit(RLIMIT_FSIZE, &old)
        signal(SIGXFSZ, oldHandler)
    }
    return try body()
}

@MainActor
@Suite(.serialized)
struct FailedSaveTests {
    @Test func aFailedSaveIsReportedAndKeepsTheChanges() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "kitchen.store")
        try openStore(at: url).save()

        let context = try openStore(at: url, allowsSave: false)
        context.insert(Product(name: "Milk"))
        let saver = ChangeSaver()
        #expect(!saver.save(context))
        #expect(saver.hasUnsavedFailure)
        #expect(saver.needsAlert)
        #expect(context.hasChanges, "The unsaved change must be kept so it can still be saved")
    }

    @Test func aWorkingSaveReportsNothing() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let context = try openStore(at: folder.appending(path: "kitchen.store"))
        context.insert(Product(name: "Milk"))
        let saver = ChangeSaver()
        #expect(saver.save(context))
        #expect(!saver.hasUnsavedFailure && !saver.needsAlert)
        #expect(!context.hasChanges)
    }

    // The important one: SwiftData stores new items twice when a failed save is simply retried.
    @Test func retryingAfterAFullDiskSavesEverythingExactlyOnce() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "kitchen.store")
        let context = try openStore(at: url)
        try context.save()

        let product = Product(name: "Rice")
        context.insert(product)
        let package = try product.makePackage(amount: 1000, unit: .gram, purchaseDate: .now, price: nil,
                                              expirationDate: nil, storageLocation: .pantry)
        context.insert(package)
        try package.use(200_000, reason: .ate)

        let saver = ChangeSaver()
        let results = withFullDisk { (saver.save(context), saver.save(context)) }
        #expect(results == (false, false))
        // What the Kitchen list shows once the automatic check has run: one row, not two.
        saver.saveAutomatically(context)
        #expect(context.hasChanges, "Too soon after a failure to try saving again")
        #expect(try context.fetch(FetchDescriptor<GroceryItem>()).count == 1)
        #expect(try context.fetch(FetchDescriptor<Product>()).count == 1)
        // An edit made while nothing could be saved.
        package.notes = "Top shelf"
        #expect(saver.save(context))
        #expect(!saver.hasUnsavedFailure)

        let disk = try openStore(at: url)
        #expect(try disk.fetchCount(FetchDescriptor<Product>()) == 1)
        #expect(try disk.fetchCount(FetchDescriptor<GroceryItem>()) == 1)
        #expect(try disk.fetchCount(FetchDescriptor<UsageEntry>()) == 1)
        #expect(try disk.fetchCount(FetchDescriptor<FoodEvent>()) == 1)
        let saved = try #require(try disk.fetch(FetchDescriptor<GroceryItem>()).first)
        #expect(saved.product?.name == "Rice")
        #expect(saved.usageEntries?.count == 1)
        #expect(saved.remainingAmountMilli == 800_000)
        #expect(saved.notes == "Top shelf")
    }

    // Random dots: the hardest picture to shrink.
    private func hardPhoto(_ width: Int, _ height: Int) throws -> UIImage {
        var generator = SystemRandomNumberGenerator()
        let dots = Data((0..<width * height * 4).map { _ in UInt8.random(in: 0...255, using: &generator) })
        let provider = try #require(CGDataProvider(data: dots as CFData))
        let image = try #require(CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                         bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                         provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        return UIImage(cgImage: image)
    }

    private func photoFiles(in folder: URL) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: folder.appending(path: ".kitchen_SUPPORT/_EXTERNAL_DATA").path)) ?? []
    }

    // Before the fix this crashed the whole app: iOS stores a big photo in its own file, and
    // crashes instead of reporting an error when the disk is full.
    @Test(arguments: [(1600, 1200), (900, 2400)])
    func aNewPhotoOnAFullDiskIsKeptAndSavedLater(width: Int, height: Int) throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "kitchen.store")
        let context = try openStore(at: url)
        let rice = Product(name: "Rice")
        context.insert(rice)
        try context.save()

        var draft = ProductDraft(product: rice)
        draft.photoData = ProductPhoto.jpegData(from: try hardPhoto(width, height))
        let photo = try #require(draft.photoData)
        #expect(photo.count <= ProductPhoto.maximumBytes)
        draft.apply(to: rice)
        let saver = ChangeSaver()
        let results = withFullDisk { (saver.save(context), saver.save(context)) }
        #expect(results == (false, false))
        #expect(saver.needsAlert)
        #expect(try openStore(at: url).fetch(FetchDescriptor<Product>()).map(\.name) == ["Rice"], "What was saved is still there")

        #expect(saver.save(context))
        let saved = try openStore(at: url).fetch(FetchDescriptor<Product>())
        #expect(saved.map(\.photoData) == [photo])
        #expect(photoFiles(in: folder).isEmpty, "A photo in its own file can crash the app when the disk is full")
    }

    // Kitchens from before the fix hold big photos. Editing such a product must not write the photo again.
    @Test func editingAProductWithAnOldBigPhotoOnAFullDiskIsSavedLater() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "kitchen.store")
        let photo = Data((0..<300_000).map { _ in UInt8.random(in: 0...255) })
        do {
            let context = try openStore(at: url)
            let rice = Product(name: "Rice")
            rice.photoData = photo
            context.insert(rice)
            try context.save()
        }
        let files = photoFiles(in: folder)
        #expect(files.count == 1)

        let context = try openStore(at: url)
        let rice = try #require(try context.fetch(FetchDescriptor<Product>()).first)
        var draft = ProductDraft(product: rice)
        draft.name = "Brown Rice"
        draft.apply(to: rice)
        let saver = ChangeSaver()
        #expect(!withFullDisk { saver.save(context) })
        #expect(saver.save(context))
        let saved = try #require(try openStore(at: url).fetch(FetchDescriptor<Product>()).first)
        #expect(saved.name == "Brown Rice")
        #expect(saved.photoData == photo)
        #expect(photoFiles(in: folder) == files)

        // Taking the photo away, or choosing a new one, writes no file either.
        for new in [ProductPhoto.jpegData(from: try hardPhoto(300, 300)), nil] {
            rice.photoData = photo
            try context.save()
            draft.photoData = new
            draft.apply(to: rice)
            #expect(!withFullDisk { saver.save(context) })
            #expect(saver.save(context))
            #expect(try openStore(at: url).fetch(FetchDescriptor<Product>()).map(\.photoData) == [new])
        }
    }

    @Test func aSimplePhotoKeepsItsSize() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let plain = UIGraphicsImageRenderer(size: CGSize(width: 2048, height: 1536), format: format).image {
            UIColor.orange.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: 2048, height: 1536))
        }
        let shrunk = try #require(ProductPhoto.jpegData(from: plain).flatMap(UIImage.init))
        #expect(shrunk.size == CGSize(width: 1024, height: 768))
    }

    @Test func automaticSavesWaitAfterAFailureAndAlertOnlyOnce() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "kitchen.store")
        let context = try openStore(at: url)
        try context.save()
        context.insert(Product(name: "Milk"))
        let saver = ChangeSaver()
        let start = Date.now
        withFullDisk { saver.saveAutomatically(context, now: start) }
        #expect(saver.needsAlert)
        // After "Not Now", quiet retries that fail don't alert again...
        saver.alertDismissed()
        withFullDisk { _ = saver.save(context, now: start) }
        #expect(saver.hasUnsavedFailure && !saver.needsAlert)
        // ...but coming back to the app does.
        withFullDisk { saver.retryAfterReturning(context, now: start) }
        #expect(saver.needsAlert)
        // The disk has space again, but the next automatic attempt waits its turn...
        saver.saveAutomatically(context, now: start.addingTimeInterval(1))
        #expect(context.hasChanges)
        // ...and then works.
        saver.saveAutomatically(context, now: start.addingTimeInterval(ChangeSaver.retryDelay))
        #expect(!context.hasChanges)
        #expect(!saver.hasUnsavedFailure)
    }
}

@MainActor
@Suite(.serialized)
struct StartFreshTests {
    private let files = ["", "-wal", "-shm", "-journal"]

    // A broken store with its companion files, already refused by the app.
    private func brokenStore(in folder: URL) throws -> URL {
        let url = folder.appending(path: "kitchen.store")
        for suffix in files { try Data("old\(suffix)".utf8).write(to: URL(fileURLWithPath: url.path + suffix)) }
        _ = DatabaseLoader.openOrRecover(schema: Schema(versionedSchema: CurrentSchema.self),
                                         configuration: ModelConfiguration(url: url))
        try #require(DatabaseLoader.failedStoreURL == url)
        // Opening may touch the companions; start from known contents.
        for suffix in files { try Data("old\(suffix)".utf8).write(to: URL(fileURLWithPath: url.path + suffix)) }
        return url
    }

    @Test(arguments: ["", "-wal", "-shm", "-journal"])
    func aFailedMoveIsReportedAndEveryFileIsPutBack(failing: String) throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try brokenStore(in: folder)

        #expect(throws: DatabaseLoader.FreshStartError.nothingMoved) {
            try DatabaseLoader.moveAsideForFreshStart { source, destination in
                if source.path == url.path + failing { throw CocoaError(.fileWriteOutOfSpace) }
                try FileManager.default.moveItem(at: source, to: destination)
            }
        }
        for suffix in files {
            #expect(try Data(contentsOf: URL(fileURLWithPath: url.path + suffix)) == Data("old\(suffix)".utf8))
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 4)
    }

    @Test func aRealMoveKeepsEveryFileTogether() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try brokenStore(in: folder)
        var order: [String] = []
        let backup = try DatabaseLoader.moveAsideForFreshStart { source, destination in
            order.append(source.lastPathComponent)
            try FileManager.default.moveItem(at: source, to: destination)
        }
        // The main file goes last, so no new database can wipe a -wal file left behind.
        #expect(order.last == "kitchen.store")
        for suffix in files {
            #expect(!FileManager.default.fileExists(atPath: url.path + suffix))
            #expect(try Data(contentsOf: folder.appending(path: backup + suffix)) == Data("old\(suffix)".utf8))
        }
    }

    @Test func ifOneFileCannotBePutBackTheOthersStillAre() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try brokenStore(in: folder)
        #expect(throws: DatabaseLoader.FreshStartError.partlyMoved) {
            try DatabaseLoader.moveAsideForFreshStart { source, destination in
                // The main file can't be moved, and then the -shm file can't be put back.
                if source.path == url.path || destination.path == url.path + "-shm" { throw CocoaError(.fileWriteOutOfSpace) }
                try FileManager.default.moveItem(at: source, to: destination)
            }
        }
        // The -wal file holds the newest changes; losing it would silently lose them.
        #expect(try Data(contentsOf: URL(fileURLWithPath: url.path + "-wal")) == Data("old-wal".utf8))
    }
}

@MainActor
struct PurchaseTests {
    @Test func buyingRemovesTheShoppingEntryInTheSameSave() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "kitchen.store")
        let context = try openStore(at: url)
        let entry = ShoppingItem(name: "Bananas")
        let other = ShoppingItem(name: "Milk")
        [entry, other].forEach(context.insert)
        try context.save()

        let product = Product(name: "Bananas")
        let packages = try product.makePackages(count: 2, amount: 1, unit: .piece, purchaseDate: .now, price: nil,
                                                expirationDate: nil, storageLocation: .pantry)
        var saves = 0
        let observer = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: context, queue: nil) { _ in
            saves += 1
        }
        Purchase.record(packages, newProduct: product, fulfilling: entry, in: context, saver: ChangeSaver())
        NotificationCenter.default.removeObserver(observer)
        #expect(saves == 1, "Two saves could be interrupted in between")

        // What a relaunch would find if the app were closed at this very moment.
        let disk = try openStore(at: url)
        #expect(try disk.fetchCount(FetchDescriptor<GroceryItem>()) == 2)
        #expect(try disk.fetchCount(FetchDescriptor<Product>()) == 1)
        #expect(try disk.fetch(FetchDescriptor<ShoppingItem>()).map(\.name) == ["Milk"])
    }
}

struct RecoveryReminderTests {
    private final class FakeCenter: ReminderCenter {
        var pending = [ExpirationReminders.identifierPrefix + "2026-12-27", "someone-else"].map {
            UNNotificationRequest(identifier: $0, content: UNMutableNotificationContent(), trigger: nil)
        }
        func pendingNotificationRequests() async -> [UNNotificationRequest] { pending }
        func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {
            pending.removeAll { identifiers.contains($0.identifier) }
        }
        func add(_ request: UNNotificationRequest) async throws { pending.append(request) }
        func deliveredReminders() async -> [DeliveredReminder] { [] }
        func removeDeliveredNotifications(withIdentifiers identifiers: [String]) {}
        func authorizationStatus() async -> UNAuthorizationStatus { .authorized }
        func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool { true }
    }

    @MainActor
    @Test func pendingRemindersSurviveRecoveryUntilRemindersAreTurnedOff() async {
        let center = FakeCenter()
        // The kitchen looks empty because the database can't be read.
        await ExpirationReminders.refresh(for: [], enabled: true, databaseIsReadable: false, center: center)
        #expect(center.pending.count == 2)
        await ExpirationReminders.refresh(for: [], enabled: false, databaseIsReadable: false, center: center)
        #expect(center.pending.map(\.identifier) == ["someone-else"])
    }

    @Test func remindersSurviveWhenTheDatabaseCannotBeRead() {
        #expect(ExpirationReminders.update(databaseIsReadable: false, enabled: true) == .leaveAlone)
    }

    @Test func turningRemindersOffStillWorksDuringRecovery() {
        #expect(ExpirationReminders.update(databaseIsReadable: false, enabled: false) == .clearPending)
    }

    @Test(arguments: [true, false])
    func aHealthyKitchenIsAlwaysRescheduled(enabled: Bool) {
        #expect(ExpirationReminders.update(databaseIsReadable: true, enabled: enabled) == .reschedule)
    }
}

@MainActor
struct FreezerMoveTests {
    private func day(_ offset: Int) -> Date { Calendar.current.date(byAdding: .day, value: offset, to: .now)! }

    @Test func movingFrozenFoodToTheFridgeThawsIt() {
        let chicken = GroceryItem(name: "Chicken", category: .meatSeafood)
        chicken.changeFoodState(to: .frozen, newExpirationDate: day(90), on: day(-10))
        chicken.applyEdit(location: .fridge, useByDate: nil)
        #expect(chicken.foodState == .thawed)
        #expect(chicken.dateThawed != nil)
        #expect(chicken.storageLocation == .fridge)
        #expect(chicken.expirationDate == nil)
        #expect(chicken.isPastDateRisky)
        #expect(chicken.shouldSuggestUseByDate)
        #expect((chicken.events ?? []).filter { $0.kindRaw == FoodEventKind.thawed.rawValue }.count == 1)
    }

    @Test func movingFoodToTheFreezerFreezesIt() {
        let bread = GroceryItem(name: "Bread", storageLocation: .pantry, expirationDate: day(3))
        bread.applyEdit(location: .freezer, useByDate: nil)
        #expect(bread.foodState == .frozen)
        #expect(bread.dateFrozen != nil)
        #expect(bread.storageLocation == .freezer)
        #expect(bread.originalExpirationDate != nil, "The date on the package is never lost")
    }

    @Test func thawingInThePantryStaysInThePantry() {
        let bread = GroceryItem(name: "Bread")
        bread.changeFoodState(to: .frozen, newExpirationDate: nil)
        bread.applyEdit(location: .pantry, useByDate: day(2))
        #expect(bread.foodState == .thawed)
        #expect(bread.storageLocation == .pantry)
        #expect(CalendarDay.isSame(bread.expirationDate, day(2)))
        #expect(bread.expirationSource == .entered)
    }

    @Test func foodBoughtFrozenThawsUnlessItWasAMistake() {
        let peas = GroceryItem(name: "Peas", storageLocation: .freezer, expirationDate: day(200))
        #expect(peas.isInFreezerWithoutBeingFrozen)
        #expect(peas.stateChange(movingTo: .fridge) == .thawed)
        peas.applyEdit(location: .fridge, useByDate: day(2))
        #expect(peas.foodState == .thawed)

        // The user said it was never frozen: only the location was wrong.
        let milk = GroceryItem(name: "Milk", storageLocation: .freezer, expirationDate: day(6))
        milk.applyEdit(location: .fridge, useByDate: milk.expirationDate, changesFoodState: false)
        #expect(milk.foodState == .fresh)
        #expect(CalendarDay.isSame(milk.expirationDate, day(6)))
        #expect(milk.dateThawed == nil)
    }

    @Test func movesThatDoNotTouchTheFreezerOnlyMove() {
        let jam = GroceryItem(name: "Jam", storageLocation: .pantry, expirationDate: day(30))
        jam.setUseByDate(day(20), isCorrection: false, source: .suggested)
        jam.applyEdit(location: .fridge, useByDate: jam.expirationDate)
        #expect(jam.foodState == .fresh)
        #expect(jam.storageLocation == .fridge)
        #expect(jam.expirationSource == .suggested, "An unchanged date keeps its source")
        // Correcting the date of a fresh item still corrects the original too.
        let rice = GroceryItem(name: "Rice", storageLocation: .pantry, expirationDate: day(30))
        rice.applyEdit(location: .pantry, useByDate: day(40))
        #expect(CalendarDay.isSame(rice.originalExpirationDate, day(40)))
    }

    @Test func theFormTurnsTheOldDateOffAndMovingBackRestoresIt() {
        var rule = FreezerDateRule(savedDate: day(90))
        var hasDate = true
        var date = day(90)
        rule.update(crossesFreezer: true, keepsDate: false, hasDate: &hasDate, date: &date)
        #expect(!hasDate)
        rule.update(crossesFreezer: false, keepsDate: false, hasDate: &hasDate, date: &date)
        #expect(hasDate && CalendarDay.isSame(date, day(90)))
    }

    @Test func aDateTheUserJustPickedIsNeverTouched() {
        var rule = FreezerDateRule(savedDate: day(90))
        var hasDate = true
        var date = day(2)
        // Picked before moving.
        rule.update(crossesFreezer: true, keepsDate: false, hasDate: &hasDate, date: &date)
        #expect(hasDate && CalendarDay.isSame(date, day(2)))
        // Picked after moving, then moved back.
        date = day(90)
        rule.update(crossesFreezer: true, keepsDate: false, hasDate: &hasDate, date: &date)
        hasDate = true
        date = day(5)
        rule.update(crossesFreezer: false, keepsDate: false, hasDate: &hasDate, date: &date)
        #expect(hasDate && CalendarDay.isSame(date, day(5)))
    }

    @Test func aDateThatHadPassedIsKeptBecauseFreezingDoesNotResetFood() {
        var rule = FreezerDateRule(savedDate: day(-2))
        var hasDate = true
        var date = day(-2)
        rule.update(crossesFreezer: true, keepsDate: true, hasDate: &hasDate, date: &date)
        #expect(hasDate)

        let mince = GroceryItem(name: "Mince", category: .meatSeafood, expirationDate: day(-2))
        mince.applyEdit(location: .freezer, useByDate: mince.expirationDate)
        #expect(mince.foodState == .frozen)
        #expect(mince.expirationStatus(now: .now) == .expired)
        #expect(mince.datePassedBeforeFreezing())
        #expect(mince.pastDateGuidance == FoodState.expiredGuidance, "It must not be told that frozen food stays safe")
        #expect(!mince.freshnessText(now: .now).contains("best-quality"))
    }

    @Test func cookedFoodPastItsDateStillGetsTheStrictAdviceInTheFreezer() {
        let soup = GroceryItem(name: "Soup")
        soup.changeFoodState(to: .cooked, newExpirationDate: day(-2), on: day(-6))
        soup.applyEdit(location: .freezer, useByDate: soup.expirationDate)
        #expect(soup.foodState == .frozen)
        #expect(soup.pastDateGuidance == FoodState.expiredLeftoverGuidance)
    }

    @Test func aThawedMealNeverGetsAFreshDateAfterItsOwnHadPassed() {
        let meal = PreparedMeal(name: "Stew", preparedDate: day(-20), storageLocation: .freezer)
        for source in [ExpirationSource.entered, .suggested] {
            meal.expirationDate = day(-10)
            meal.expirationSource = source
            #expect(meal.keepsDateWhenMoved(now: .now))
            #expect(meal.suggestion(movingTo: .fridge, now: .now) == nil)
        }
    }

    @Test func aMealThawedInTimeCountsFromTodayNotFromWhenItWasCooked() throws {
        let meal = PreparedMeal(name: "Stew", preparedDate: day(-20), storageLocation: .freezer)
        meal.expirationDate = day(60)
        #expect(!meal.keepsDateWhenMoved(now: .now))
        let thawed = try #require(meal.suggestion(movingTo: .fridge, now: .now))
        #expect(CalendarDay.isSame(thawed.start, .now))
        // Staying in the fridge still counts from the day it was made.
        meal.storageLocation = .fridge
        let kept = try #require(meal.suggestion(movingTo: .fridge, now: .now))
        #expect(CalendarDay.isSame(kept.start, day(-20)))
    }

    // Meals don't record when they were frozen, so without a date nobody knows how old it was.
    @Test func anUndatedMealLeavingTheFreezerGetsNoSuggestedDate() {
        let meal = PreparedMeal(name: "Stew", preparedDate: day(-25), storageLocation: .freezer)
        #expect(meal.expirationDate == nil)
        #expect(meal.suggestion(movingTo: .fridge, now: .now) == nil)
    }

    @Test func cookingRiskyFoodPastItsDateGetsNoSuggestedDate() {
        let chicken = GroceryItem(name: "Chicken")
        chicken.changeFoodState(to: .thawed, newExpirationDate: day(-2), on: day(-4))
        #expect(chicken.isPastDateRisky)
        #expect(chicken.suggestion(for: .cooked, now: .now) == nil)
        chicken.expirationDate = day(1)
        #expect(chicken.suggestion(for: .cooked, now: .now) != nil)
        // Raw meat counts too, even though its own printed date isn't a "leftovers" date.
        let mince = GroceryItem(name: "Mince", category: .meatSeafood, expirationDate: day(-2))
        #expect(mince.suggestion(for: .cooked, now: .now) == nil)
    }

    @Test func moveNotesOnlyMentionADateWhenThereIsOne() {
        for state in [FoodState.frozen, .thawed] {
            for location in StorageLocation.allCases {
                let undated = StorageGuidance.moveNote(for: state, from: .fresh, to: location, hasDate: false, datePassed: false)
                #expect(!undated.contains("turned off"))
            }
        }
        for location in StorageLocation.allCases {
            let undated = StorageGuidance.mealMoveNote(to: location, hasDate: false, datePassed: false, isSuggested: false)
            #expect(undated?.contains("turned off") != true)
            // A passed date is kept, so the note must not say it was turned off.
            let passed = StorageGuidance.mealMoveNote(to: location, hasDate: true, datePassed: true, isSuggested: false)
            #expect(passed?.contains("turned off") == false)
            #expect(passed?.contains("reset") == true)
        }
    }
}

@MainActor
struct FoodSafetyWordingTests {
    @Test func noAdviceEverUsesLookOrSmellAsASafetyCheck() {
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: .now)!
        for state in FoodState.allCases {
            for location in StorageLocation.allCases {
                for source in [ExpirationSource.entered, .suggested] {
                    let item = GroceryItem(name: "Food", storageLocation: location, expirationDate: yesterday)
                    item.foodState = state
                    item.expirationSource = source
                    let advice = item.pastDateGuidance.lowercased()
                    // "It can look and smell fine and still make you sick" is right; telling
                    // someone to look at it or smell it to decide is not.
                    #expect(advice.firstMatch(of: /(check|see|if|how) (how )?(it )?(looks|smells)|smell it|look at it/) == nil,
                            "\(state) in \(location)")
                }
            }
        }
    }

    @Test func pastDateAdviceSaysLookAndSmellAreNotEnoughAndMentionsFormula() {
        #expect(FoodState.expiredGuidance.contains("can look and smell fine and still make you sick"))
        #expect(FoodState.expiredGuidance.contains("Infant formula"))
        // It still doesn't claim that every passed date means the food is bad.
        #expect(FoodState.expiredGuidance.contains("about quality"))
    }

    @Test func frozenFoodPastItsDateGetsQualityAdvice() {
        let lastWeek = Calendar.current.date(byAdding: .day, value: -7, to: .now)!
        let peas = GroceryItem(name: "Peas", storageLocation: .freezer, expirationDate: lastWeek)
        peas.dateAdded = Calendar.current.date(byAdding: .day, value: -30, to: .now)!
        #expect(peas.pastDateGuidance == FoodState.expiredFrozenGuidance)

        // Already past its date when it was added to the freezer: freezing didn't make it safe.
        let mince = GroceryItem(name: "Mince", category: .meatSeafood, storageLocation: .freezer, expirationDate: lastWeek)
        #expect(mince.pastDateGuidance == FoodState.expiredGuidance)
        #expect(!mince.freshnessText(now: .now).contains("best-quality"))
    }
}
