//
//  P11FixReviewTests.swift
//  Pantry PingTests
//
//  Found by trying to break the reminder fixes: timing, permission, and unreadable databases.
//

import Foundation
import SwiftData
import SwiftUI
import Testing
import UserNotifications
@testable import Pantry_Ping

@MainActor private func day(_ offset: Int) -> Date { Calendar.current.date(byAdding: .day, value: offset, to: .now)! }

@MainActor
@Suite(.serialized)
struct P11FixReviewTests {
    private func milkPhone() async throws -> TestPhone {
        let phone = try TestPhone()
        try phone.save([GroceryItem(name: "Milk", expirationDate: day(2))])
        try phone.launch()
        try #require(await phone.eventually { phone.center.names == ["Milk"] })
        return phone
    }

    @Test func everyChangeReachesRemindersWhateverTheTiming() async throws {
        let phone = try await milkPhone(); defer { phone.cleanUp() }
        for i in 0..<6 {
            try await Task.sleep(for: .milliseconds(170 * i))
            try phone.item("Milk").setUseByDate(day(3 + i), isCorrection: false, source: .entered)
            await phone.settle()
            #expect(phone.center.keys == (try phone.savedKeys()), "change \(i)")
        }
    }

    @Test(arguments: [0, 1, 5, 20, 50, 200, 700, 1500])
    func aFailureOfAnyLengthIsFollowedUp(milliseconds: Int) async throws {
        let phone = try await milkPhone(); defer { phone.cleanUp() }
        let milk = try phone.item("Milk")
        phone.changeWithAFullDisk { milk.finish() }
        if milliseconds > 0 { try await Task.sleep(for: .milliseconds(milliseconds)) }
        #expect(ChangeSaver.shared.save(phone.context))
        await phone.settle()
        #expect(phone.center.names.isEmpty)
    }

    // The save as the app leaves the screen works after a failure; iOS closes the app soon after.
    @Test(arguments: 0..<5)
    func aRetryThatWorksWhileLeavingTheApp(attempt: Int) async throws {
        let phone = try await milkPhone(); defer { phone.cleanUp() }
        let milk = try phone.item("Milk")
        phone.changeWithAFullDisk { milk.finish() }
        await phone.settle()
        #expect(phone.center.names == ["Milk"])
        phone.screen.phase = .background
        // Normally about 50 ms. It waits longer because a busy Mac can stall a test for seconds.
        #expect(await phone.eventually { phone.center.names.isEmpty })
        #expect(try phone.savedNames().isEmpty)
    }

    @Test func comingBackAfterFreeingSpace() async throws {
        let phone = try await milkPhone(); defer { phone.cleanUp() }
        let milk = try phone.item("Milk")
        phone.screen.phase = .inactive
        await phone.settle()
        phone.changeWithAFullDisk { milk.finish() }
        await phone.settle()
        phone.screen.phase = .active
        await phone.settle()
        #expect(try phone.savedNames().isEmpty)
        #expect(phone.center.names.isEmpty)
    }

    @Test func theTemporaryKitchenNeverAsks() async throws {
        let phone = try TestPhone(); defer { phone.cleanUp() }
        phone.center.status = .notDetermined
        let bad = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try Data("not a database".utf8).write(to: bad)
        let schema = Schema(versionedSchema: CurrentSchema.self)
        let temporary = DatabaseLoader.openOrRecover(schema: schema, configuration: ModelConfiguration(url: bad))
        defer { _ = DatabaseLoader.openOrRecover(schema: schema, configuration: ModelConfiguration(isStoredInMemoryOnly: true)) }
        temporary.mainContext.autosaveEnabled = false
        try phone.launch(temporary: temporary)
        temporary.mainContext.insert(GroceryItem(name: "Temporary", expirationDate: day(3)))
        await phone.settle()
        #expect(phone.center.permissionRequests == 0)
    }

    // Asks for food that isn't saved yet; it must still end up scheduled once it is.
    @Test func theFirstDatedItemCannotBeSavedAtFirst() async throws {
        let phone = try TestPhone(); defer { phone.cleanUp() }
        phone.center.status = .notDetermined
        try phone.save([GroceryItem(name: "Salt")])
        try phone.launch()
        await phone.settle()
        phone.changeWithAFullDisk { phone.context.insert(GroceryItem(name: "Milk", expirationDate: day(2))) }
        await phone.settle()
        #expect(phone.center.names.isEmpty)
        #expect(ChangeSaver.shared.save(phone.context))
        await phone.settle()
        #expect(phone.center.permissionRequests == 1)
        #expect(phone.center.names == ["Milk"])
    }

    @Test func remindersSurviveAnUnreadableDatabaseOnScreen() async throws {
        let phone = try await milkPhone(); defer { phone.cleanUp() }
        phone.terminate()
        let bad = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try Data("not a database".utf8).write(to: bad)
        let schema = Schema(versionedSchema: CurrentSchema.self)
        let temporary = DatabaseLoader.openOrRecover(schema: schema, configuration: ModelConfiguration(url: bad))
        defer { _ = DatabaseLoader.openOrRecover(schema: schema, configuration: ModelConfiguration(isStoredInMemoryOnly: true)) }
        temporary.mainContext.autosaveEnabled = false
        try phone.launch(temporary: temporary)
        await phone.settle()
        #expect(phone.center.names == ["Milk"], "opening")
        temporary.mainContext.insert(GroceryItem(name: "Temporary", expirationDate: day(3)))
        await phone.settle()
        #expect(phone.center.names == ["Milk"], "adding food")
        phone.kitchen.enter()
        await phone.settle()
        #expect(phone.center.names == ["Milk"], "samples")
        phone.kitchen.exit()
        await phone.settle()
        #expect(phone.center.names == ["Milk"], "after samples")
        phone.setReminders(false)
        await phone.settle()
        #expect(phone.center.names.isEmpty, "off")
    }

    @Test func theFirstDatedItemAsksOnceAndIsScheduled() async throws {
        let phone = try TestPhone(); defer { phone.cleanUp() }
        phone.center.status = .notDetermined
        try phone.save([GroceryItem(name: "Salt")])
        try phone.launch()
        await phone.settle()
        #expect(phone.center.permissionRequests == 0)
        phone.context.insert(GroceryItem(name: "Milk", expirationDate: day(2)))
        await phone.settle()
        #expect(phone.center.permissionRequests == 1)
        #expect(phone.center.names == ["Milk"])
    }

    // Answers arrive newest first, the worst order.
    @Test func theKitchenChangesWhileTheQuestionIsShowing() async throws {
        let phone = try TestPhone(); defer { phone.cleanUp() }
        phone.center.status = .notDetermined
        var waiting: [CheckedContinuation<Void, Never>] = []
        phone.center.onAsk = { await withCheckedContinuation { waiting.append($0) } }
        try phone.save([GroceryItem(name: "Milk", expirationDate: day(2))])
        try phone.launch()
        #expect(await phone.eventually { waiting.count == 1 })
        phone.context.insert(GroceryItem(name: "Yogurt", expirationDate: day(3)))
        await phone.settle()
        while let next = waiting.popLast() { next.resume(); try await Task.sleep(for: .milliseconds(100)) }
        await phone.settle()
        #expect(phone.center.names == ["Milk", "Yogurt"])
    }

    @Test func finishingTheWelcomeScreensAsks() async throws {
        let phone = try TestPhone(); defer { phone.cleanUp() }
        phone.center.status = .notDetermined
        phone.defaults.set(false, forKey: ProfileKeys.hasCompletedOnboarding)
        try phone.save([GroceryItem(name: "Milk", expirationDate: day(2))])
        try phone.launch()
        await phone.settle()
        #expect(phone.center.permissionRequests == 0)
        phone.defaults.set(true, forKey: ProfileKeys.hasCompletedOnboarding)
        await phone.settle()
        #expect(phone.center.permissionRequests == 1)
        #expect(phone.center.names == ["Milk"])
    }

    @Test(arguments: [true, false])
    func enteringSamplesWhileRemindersAreBeingWritten(afterAFailure: Bool) async throws {
        let phone = try await milkPhone(); defer { phone.cleanUp() }
        phone.center.onAdd = { try? await Task.sleep(for: .milliseconds(60)) }
        let milk = try phone.item("Milk")
        let stew = PreparedMeal(name: "Real Stew"); stew.expirationDate = day(2)
        let change = { milk.finish(); phone.context.insert(stew) }
        if afterAFailure { phone.changeWithAFullDisk(change) } else { change() }
        try await Task.sleep(for: .milliseconds(80))
        phone.kitchen.enter()
        #expect(phone.kitchen.isOpen)
        await phone.settle()
        #expect(phone.center.names == ["Real Stew"], "in samples")
        phone.kitchen.exit()
        await phone.settle()
        #expect(phone.center.names == ["Real Stew"], "after samples")
        #expect(phone.center.everScheduled.isSubset(of: ["Milk", "Real Stew"]))
    }

    @Test func manyQuickChangesNeverLeaveHalfASchedule() async throws {
        let phone = try await milkPhone(); defer { phone.cleanUp() }
        phone.center.onAdd = { try? await Task.sleep(for: .milliseconds(20)) }
        for i in 0..<10 {
            phone.context.insert(GroceryItem(name: "Item \(i)", expirationDate: day(3 + i)))
            try await Task.sleep(for: .milliseconds(30))
        }
        await phone.settle(); await phone.settle()
        let expected = ExpirationReminders.plan(for: try phone.savedReminderItems(), now: .now, calendar: .current)
        #expect(phone.center.pendingEntries.count == expected.count)
        #expect(phone.center.keys == (try phone.savedKeys()))
        #expect(phone.center.names.count == 11)
    }

    @Test func nothingLoops() async throws {
        let phone = try await milkPhone(); defer { phone.cleanUp() }
        await phone.settle()
        var rewrites = 0
        phone.center.onRemovePending = { rewrites += 1 }
        await phone.settle(); await phone.settle()
        #expect(rewrites == 0)
        let milk = try phone.item("Milk")
        phone.changeWithAFullDisk { milk.finish() }
        await phone.settle(); await phone.settle()
        #expect(rewrites <= 3)
    }
}
