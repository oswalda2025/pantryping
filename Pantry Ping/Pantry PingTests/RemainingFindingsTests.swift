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

    // An old copy still there (its move failed) must not bring back a key the user cleared.
    @Test(arguments: ["", "replacement"])
    func anOldCopyNeverOutlivesTheUsersChoice(choice: String) throws {
        let store = USDAKeyStore(service: "RemainingFindingsTests.choice\(choice)")
        let name = "RemainingFindingsTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { store.save(""); defaults.removePersistentDomain(forName: name) }
        defaults.set("older", forKey: USDAKeyStore.oldDefaultsKey)

        #expect(store.save(choice, replacing: defaults))
        // Gone at once, not only after the next launch.
        #expect(defaults.string(forKey: USDAKeyStore.oldDefaultsKey) == nil)
        store.moveFromDefaults(defaults) // the next launch

        #expect(store.read() == choice)
        #expect(defaults.string(forKey: USDAKeyStore.oldDefaultsKey) == nil)
    }

    // If the Keychain refuses, the old copy is the only key there is.
    @Test func aRefusedSaveKeepsTheOldCopy() throws {
        let store = USDAKeyStore(service: "RemainingFindingsTests.refused", accessGroup: "not.a.group.of.this.app")
        let name = "RemainingFindingsTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("older", forKey: USDAKeyStore.oldDefaultsKey)

        #expect(!store.save("replacement", replacing: defaults))
        store.moveFromDefaults(defaults)

        #expect(defaults.string(forKey: USDAKeyStore.oldDefaultsKey) == "older")
    }
}
