//
//  RemainingFindingsTests.swift
//  Pantry PingTests
//

import Foundation
import Testing
@testable import Pantry_Ping

@MainActor struct RemainingFindingsTests {
    // Cuba's clocks jump from midnight to 1:00 on 8 March 2026, so that day starts an hour late.
    @Test func theDayCountIsRightWhereMidnightIsSkipped() throws {
        var havana = Calendar(identifier: .gregorian)
        havana.timeZone = try #require(TimeZone(identifier: "America/Havana"))
        let today = try #require(havana.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 7)))
        let tomorrow = try #require(havana.date(from: DateComponents(year: 2026, month: 3, day: 9, hour: 12)))

        #expect(ExpirationStatus.daysRemaining(until: tomorrow, now: today, calendar: havana) == 1)
        let first = ExpirationReminders.plan(for: [ReminderItem(key: "package.x", name: "Milk", expirationDate: tomorrow)],
                                             now: today, calendar: havana).first
        #expect(first?.entries.first?.daysLeft == 1)
    }

    // An old unencrypted copy of the key must not replace one typed since.
    @Test func movingAnOldKeyNeverReplacesANewerOne() throws {
        let store = USDAKeyStore(service: "RemainingFindingsTests")
        let name = "RemainingFindingsTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { store.save(""); defaults.removePersistentDomain(forName: name) }
        #expect(store.save("newer"))
        defaults.set("older", forKey: USDAKeyStore.oldDefaultsKey)

        store.moveFromDefaults(defaults)

        #expect(store.read() == "newer")
        #expect(defaults.string(forKey: USDAKeyStore.oldDefaultsKey) == nil)
    }
}
