//
//  ReminderRaceTests.swift
//  Pantry PingTests
//
//  A save that fails and then works must still reach the reminders, however fast the user
//  leaves the app. Set PP_RACE_REPEATS (TEST_RUNNER_PP_RACE_REPEATS for xcodebuild) to run
//  each race many times.
//

import Foundation
import SwiftData
import SwiftUI
import Testing
import UserNotifications
@testable import Pantry_Ping

private let repeats = Int(ProcessInfo.processInfo.environment["PP_RACE_REPEATS"] ?? "") ?? 3

@MainActor private func day(_ offset: Int) -> Date { Calendar.current.date(byAdding: .day, value: offset, to: .now)! }

@MainActor private func milkAndEggsPhone() async throws -> TestPhone {
    let phone = try TestPhone()
    try phone.save([GroceryItem(name: "Milk", expirationDate: day(2)), GroceryItem(name: "Eggs", expirationDate: day(3))])
    try phone.launch()
    try #require(await phone.eventually { phone.center.names == ["Milk", "Eggs"] })
    return phone
}

@MainActor @Suite(.serialized)
struct ReminderRaceTests {
    // Leaves the app a varying number of scheduler turns after the failure, so the phase change
    // lands at every point around the moment the screen first notices it.
    @Test(arguments: 0..<repeats)
    func leavingAtEveryPointAroundTheFailure(attempt: Int) async throws {
        let phone = try await milkAndEggsPhone(); defer { phone.cleanUp() }
        let milk = try phone.item("Milk")
        phone.changeWithAFullDisk { milk.finish() }
        for _ in 0..<(attempt % 25) { await Task.yield() }
        phone.screen.phase = .background
        let updated = await phone.eventually { phone.center.names == ["Eggs"] }
        #expect(updated, "attempt \(attempt): the finished Milk kept its reminder")
    }

    // Leaves exactly while the outdated reschedule, started by the failure, is running.
    @Test(arguments: 0..<repeats)
    func theRetryWorksWhileTheOutdatedRescheduleRuns(attempt: Int) async throws {
        let phone = try await milkAndEggsPhone(); defer { phone.cleanUp() }
        let milk = try phone.item("Milk")
        var left = false
        phone.center.onAdd = {
            guard !left, ChangeSaver.shared.hasUnsavedFailure else { return }
            left = true
            phone.screen.phase = .background
        }
        phone.changeWithAFullDisk { milk.finish() }
        _ = await phone.eventually { left }
        #expect(await phone.eventually { phone.center.names == ["Eggs"] }, "attempt \(attempt)")
    }

    // A retry works, and another save fails before the screen's next look. The first change is on disk.
    @Test(arguments: 0..<repeats)
    func aRetryThatWorksRightBeforeAnotherFailure(attempt: Int) async throws {
        let phone = try await milkAndEggsPhone(); defer { phone.cleanUp() }
        let milk = try phone.item("Milk")
        phone.changeWithAFullDisk { milk.finish() }
        await phone.settle()
        #expect(ChangeSaver.shared.save(phone.context))
        phone.changeWithAFullDisk { phone.context.insert(ShoppingItem(name: "Bread")) }
        #expect(await phone.eventually { phone.center.names == ["Eggs"] }, "attempt \(attempt)")
    }

    // Rapid changes: the last one wins, and food that did not change never loses its reminder,
    // not even for a moment (iOS can stop the app between two steps of an update).
    @Test(arguments: 0..<repeats)
    func rapidChangesNeverTakeAnotherFoodsReminderAway(attempt: Int) async throws {
        let phone = try await milkAndEggsPhone(); defer { phone.cleanUp() }
        let milk = try phone.item("Milk")
        var eggsMissing = 0
        phone.center.onChange = { if !phone.center.names.contains("Eggs") { eggsMissing += 1 } }
        for offset in [5, 8, 4] {
            milk.setUseByDate(day(offset), isCorrection: false, source: .entered)
            ChangeSaver.shared.save(phone.context)
            for _ in 0..<(attempt % 10) { await Task.yield() }
        }
        milk.finish()
        #expect(await phone.eventually { phone.center.names == ["Eggs"] }, "attempt \(attempt)")
        await phone.settle()
        #expect(phone.center.keys == (try phone.savedKeys()), "attempt \(attempt)")
        #expect(eggsMissing == 0, "attempt \(attempt): Eggs had no reminder \(eggsMissing) times")
    }
}
