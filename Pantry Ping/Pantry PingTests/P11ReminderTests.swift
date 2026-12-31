//
//  P11ReminderTests.swift
//  Pantry PingTests
//
//  Reminders have to match what would be found if the app were closed right now: the food saved
//  on disk and the saved settings. These tests run the real screens with a stand-in for the
//  notification center, which (like iOS) keeps its reminders when the app is closed.
//

import Foundation
import SwiftData
import SwiftUI
import Testing
import UIKit
import UserNotifications
@testable import Pantry_Ping

// Remembers scheduled and delivered reminders the way iOS does.
@MainActor
final class FakeReminderCenter: ReminderCenter {
    private var pending: [String: UNNotificationRequest] = [:]
    var delivered: [String: DeliveredReminder] = [:]
    var status = UNAuthorizationStatus.authorized
    private(set) var permissionRequests = 0
    // Every name that was ever scheduled, even if only for a moment.
    private(set) var everScheduled: Set<String> = []
    var onRemovePending: () -> Void = {}
    // Called after every single change to the waiting reminders.
    var onChange: () -> Void = {}
    var onAdd: () async -> Void = {}
    var onAsk: () async -> Void = {}

    var pendingEntries: [[ReminderEntry]] {
        pending.values.map { ReminderEntry.list(from: $0.content.userInfo) ?? [] }
    }
    // The foods that still have a reminder coming, and the use-by days those are about.
    var names: Set<String> { Set(pendingEntries.joined().map(\.name)) }
    var keys: Set<String> { Set(pendingEntries.joined().map(\.key)) }

    func pendingNotificationRequests() async -> [UNNotificationRequest] { Array(pending.values) }
    func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {
        onRemovePending()
        identifiers.forEach { pending[$0] = nil }
        onChange()
    }
    func add(_ request: UNNotificationRequest) async throws {
        await onAdd()
        let entries = ReminderEntry.list(from: request.content.userInfo)
        everScheduled.formUnion((entries ?? []).map(\.name))
        if request.trigger == nil {
            delivered[request.identifier] = DeliveredReminder(identifier: request.identifier, entries: entries)
        } else {
            pending[request.identifier] = request
            onChange()
        }
    }
    func deliveredReminders() async -> [DeliveredReminder] { Array(delivered.values) }
    func removeDeliveredNotifications(withIdentifiers identifiers: [String]) {
        identifiers.forEach { delivered[$0] = nil }
    }
    func authorizationStatus() async -> UNAuthorizationStatus { status }
    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool {
        permissionRequests += 1
        await onAsk()
        status = .authorized
        return true
    }
}

// An iPhone with Pantry Ping on it: a database file, settings, and a notification center that
// all outlive the app. `launch()` runs the real screens; `terminate()` closes them.
@MainActor
final class TestPhone {
    let center = FakeReminderCenter()
    let screen = ScreenState()
    let defaults: UserDefaults
    private let suiteName = "P11ReminderTests-\(UUID().uuidString)"
    private let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private var url: URL { folder.appending(path: "kitchen.store") }
    private var window: UIWindow?
    private(set) var kitchen: SampleKitchen!
    // Reading an item after its database is released crashes, so all of them are kept.
    private static var openedContainers: [ModelContainer] = []

    var context: ModelContext { kitchen.realContainer.mainContext }

    init(remindersEnabled: Bool = true) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.set(true, forKey: ProfileKeys.hasCompletedOnboarding)
        defaults.set(remindersEnabled, forKey: "remindersEnabled")
        // Other tests leave a "database couldn't be opened" behind.
        _ = DatabaseLoader.openOrRecover(schema: Schema(versionedSchema: CurrentSchema.self),
                                         configuration: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    private func open() throws -> ModelContainer {
        let container = try ModelContainer(for: Schema(versionedSchema: CurrentSchema.self),
                                           configurations: ModelConfiguration(url: url))
        container.mainContext.autosaveEnabled = false
        Self.openedContainers.append(container)
        return container
    }

    func save(_ models: [any PersistentModel]) throws {
        let context = try open().mainContext
        models.forEach { context.insert($0) }
        try context.save()
    }

    func launch(temporary: ModelContainer? = nil) throws {
        if let temporary { Self.openedContainers.append(temporary) }
        kitchen = SampleKitchen(realContainer: try temporary ?? open(), defaults: defaults)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: PhasedRoot(kitchen: kitchen, screen: screen)
            .defaultAppStorage(defaults)
            .environment(\.reminderCenter, center))
        window.isHidden = false
        self.window = window
    }

    // Closed by iOS or the user: nothing gets a chance to save or tidy up.
    func terminate() {
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
        guard let kitchen else { return }
        // Closing the app loses unsaved changes. Without this, screens that are still going away
        // could save them, or fail to and leave the shared saver waiting during the next test.
        kitchen.realContainer.mainContext.rollback()
        ChangeSaver.shared.save(kitchen.realContainer.mainContext)
    }

    func setReminders(_ on: Bool) { defaults.set(on, forKey: "remindersEnabled") }

    func item(_ name: String) throws -> GroceryItem {
        try #require(try context.fetch(FetchDescriptor<GroceryItem>()).first { $0.name == name })
    }

    // The foods a relaunch would find in the kitchen, with their dates.
    func savedReminderItems() throws -> [ReminderItem] {
        let disk = try open().mainContext
        return ExpirationReminders.items(from: try disk.fetch(FetchDescriptor<GroceryItem>()),
                                         meals: try disk.fetch(FetchDescriptor<PreparedMeal>()))
    }
    func savedNames() throws -> Set<String> { Set(try savedReminderItems().map(\.name)) }
    func savedKeys() throws -> Set<String> {
        Set(try savedReminderItems().map { ExpirationReminders.entryKey(for: $0, calendar: .current) })
    }

    // Makes a change that can't be saved, as on a full iPhone, and answers the alert "Not Now".
    // Nothing else runs in between, so the automatic save can't get there first.
    func changeWithAFullDisk(_ change: () throws -> Void) rethrows {
        let oldHandler = signal(SIGXFSZ, SIG_IGN)
        var old = rlimit()
        getrlimit(RLIMIT_FSIZE, &old)
        var full = rlimit(rlim_cur: 0, rlim_max: old.rlim_max)
        setrlimit(RLIMIT_FSIZE, &full)
        defer {
            setrlimit(RLIMIT_FSIZE, &old)
            signal(SIGXFSZ, oldHandler)
        }
        try change()
        #expect(!ChangeSaver.shared.save(context), "The save was supposed to fail")
        ChangeSaver.shared.alertDismissed()
    }

    func cleanUp() {
        terminate()
        // Clears any failure left in the shared saver.
        if let clean = try? ModelContainer(for: Schema(versionedSchema: CurrentSchema.self),
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true)) {
            Self.openedContainers.append(clean)
            ChangeSaver.shared.save(clean.mainContext)
        }
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: folder)
    }

    // Waits until `condition` is true; false if it never is.
    func eventually(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<100 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }

    // Long enough for the screens and the once-a-second automatic save to react.
    func settle() async { try? await Task.sleep(for: .seconds(2)) }
}

@MainActor private func day(_ offset: Int) -> Date { Calendar.current.date(byAdding: .day, value: offset, to: .now)! }

@MainActor private func realMeal() -> PreparedMeal {
    let meal = PreparedMeal(name: "Real Stew")
    meal.expirationDate = day(2)
    return meal
}

// MARK: - Changes that couldn't be saved

@MainActor
@Suite(.serialized)
struct P11FailedSaveReminderTests {
    enum Change: CaseIterable { case usedUp, thrownAway, deleted }

    // A kitchen with Milk and Eggs, open on screen, with reminders scheduled for both.
    private func openPhone() async throws -> TestPhone {
        let phone = try TestPhone()
        try phone.save([GroceryItem(name: "Milk", expirationDate: day(2)), GroceryItem(name: "Eggs", expirationDate: day(6))])
        try phone.launch()
        try #require(await phone.eventually { phone.center.names == ["Milk", "Eggs"] })
        return phone
    }

    private func make(_ change: Change, _ item: GroceryItem, in context: ModelContext) {
        switch change {
        case .usedUp: item.finish()
        case .thrownAway: item.throwAway()
        case .deleted: item.delete(in: context)
        }
    }

    // Used to fail: if the app is closed now and not reopened, Milk is still in the kitchen but silent.
    @Test(arguments: Change.allCases)
    func foodStillOnDiskKeepsItsReminderWhenTheChangeCouldNotBeSaved(change: Change) async throws {
        let phone = try await openPhone()
        defer { phone.cleanUp() }
        let milk = try phone.item("Milk")
        phone.changeWithAFullDisk { make(change, milk, in: phone.context) }
        await phone.settle()
        #expect(try phone.savedNames() == ["Milk", "Eggs"])
        #expect(phone.center.names == ["Milk", "Eggs"])
    }

    // Used to fail: the reminders move to a date that isn't saved.
    @Test func anUnsavedNewDateDoesNotMoveReminders() async throws {
        let phone = try await openPhone()
        defer { phone.cleanUp() }
        let milk = try phone.item("Milk")
        phone.changeWithAFullDisk { milk.setUseByDate(day(20), isCorrection: false, source: .entered) }
        await phone.settle()
        #expect(phone.center.keys == (try phone.savedKeys()))
    }

    // Used to fail: a reminder for food a relaunch wouldn't find in the kitchen.
    @Test func foodThatCouldNotBeSavedGetsNoReminderYet() async throws {
        let phone = try await openPhone()
        defer { phone.cleanUp() }
        phone.changeWithAFullDisk { phone.context.insert(GroceryItem(name: "Yogurt", expirationDate: day(3))) }
        await phone.settle()
        #expect(try phone.savedNames() == ["Milk", "Eggs"])
        #expect(phone.center.names == ["Milk", "Eggs"])
    }

    // Used to fail: unlike a pending reminder, a delivered one can't be put back later.
    @Test func aDeliveredReminderStaysWhileItsFoodIsStillOnDisk() async throws {
        let phone = try await openPhone()
        defer { phone.cleanUp() }
        let milk = try phone.item("Milk")
        let reminderItem = try #require(ExpirationReminders.items(from: [milk], meals: []).first)
        let identifier = ExpirationReminders.identifierPrefix + "today"
        phone.center.delivered[identifier] = DeliveredReminder(identifier: identifier, entries: [
            ReminderEntry(key: ExpirationReminders.entryKey(for: reminderItem, calendar: .current), name: "Milk",
                          daysLeft: 2, isSuggested: false)
        ])
        phone.changeWithAFullDisk { milk.finish() }
        await phone.settle()
        #expect(phone.center.delivered[identifier] != nil)
    }

    @Test func aSavedChangeUpdatesReminders() async throws {
        let phone = try await openPhone()
        defer { phone.cleanUp() }
        try phone.item("Milk").finish()
        phone.context.insert(GroceryItem(name: "Yogurt", expirationDate: day(3)))
        #expect(await phone.eventually { phone.center.names == ["Eggs", "Yogurt"] })
        await phone.settle()
        #expect(phone.center.names == ["Eggs", "Yogurt"])
        #expect(try phone.savedNames() == ["Eggs", "Yogurt"])
    }

    enum Retry: CaseIterable { case tryAgain, returningToTheApp, automatic }

    // nothing in the kitchen changes when a retry works, so a fix that waits for a
    // successful save must notice the save itself.
    @Test(arguments: Retry.allCases)
    func remindersFollowOnceARetryWorks(retry: Retry) async throws {
        let phone = try await openPhone()
        defer { phone.cleanUp() }
        let milk = try phone.item("Milk")
        let stew = realMeal()
        phone.changeWithAFullDisk {
            milk.finish()
            phone.context.insert(GroceryItem(name: "Yogurt", expirationDate: day(3)))
            phone.context.insert(stew)
        }
        await phone.settle()
        switch retry {
        case .tryAgain: ChangeSaver.shared.save(phone.context)
        case .returningToTheApp: ChangeSaver.shared.retryAfterReturning(phone.context)
        case .automatic: ChangeSaver.shared.saveAutomatically(phone.context, now: .now + ChangeSaver.retryDelay)
        }
        #expect(!ChangeSaver.shared.hasUnsavedFailure)
        #expect(await phone.eventually { phone.center.names == ["Eggs", "Yogurt", "Real Stew"] })
        await phone.settle()
        #expect(phone.center.keys == (try phone.savedKeys()))
        // SwiftData can list new food twice after a failed save; a reminder must name it once.
        for entries in phone.center.pendingEntries { #expect(Set(entries.map(\.key)).count == entries.count) }
    }

    // off must always work, and on must bring reminders back, even while nothing can be
    // saved. Simply skipping updates after a failed save would break the second half.
    @Test func remindersCanBeTurnedOffAndOnWhileNothingCanBeSaved() async throws {
        let phone = try await openPhone()
        defer { phone.cleanUp() }
        let milk = try phone.item("Milk")
        phone.changeWithAFullDisk { milk.finish() }
        await phone.settle()
        phone.setReminders(false)
        #expect(await phone.eventually { phone.center.names.isEmpty })
        phone.setReminders(true)
        #expect(await phone.eventually { phone.center.names.contains("Eggs") })
    }

    // closing the app loses the unsaved change; reopening it repairs the reminders.
    @Test func reopeningAfterALostChangeBringsRemindersBack() async throws {
        let phone = try await openPhone()
        defer { phone.cleanUp() }
        let milk = try phone.item("Milk")
        phone.changeWithAFullDisk {
            milk.finish()
            phone.context.insert(GroceryItem(name: "Yogurt", expirationDate: day(3)))
        }
        await phone.settle()
        phone.terminate()
        try phone.launch()
        #expect(await phone.eventually { phone.center.names == ["Milk", "Eggs"] })
    }
}

// MARK: - The reminder setting inside the sample kitchen

// Samples are offered when no groceries are left, but a prepared meal can still have reminders.
@MainActor
@Suite(.serialized)
struct P11SampleKitchenReminderTests {
    private func openPhone(remindersEnabled: Bool = true) async throws -> TestPhone {
        let phone = try TestPhone(remindersEnabled: remindersEnabled)
        try phone.save([realMeal()])
        try phone.launch()
        if remindersEnabled {
            try #require(await phone.eventually { phone.center.names == ["Real Stew"] })
        } else {
            await phone.settle()
        }
        return phone
    }

    private func enterSamples(on phone: TestPhone) async throws {
        phone.kitchen.enter()
        try #require(phone.kitchen.isOpen)
        await phone.settle()
    }

    // Used to fail: closed before leaving the samples, the setting says on but nothing is scheduled.
    @Test func turningRemindersOffAndOnInSamplesKeepsRealReminders() async throws {
        let phone = try await openPhone()
        defer { phone.cleanUp() }
        try await enterSamples(on: phone)
        #expect(phone.center.names == ["Real Stew"], "Just visiting must not change reminders")
        phone.setReminders(false)
        #expect(await phone.eventually { phone.center.names.isEmpty })
        phone.setReminders(true)
        await phone.settle()
        phone.terminate()
        #expect(phone.center.names == ["Real Stew"])
    }

    // Used to fail: the same, for someone who had reminders off before.
    @Test func turningRemindersOnInSamplesSchedulesRealFood() async throws {
        let phone = try await openPhone(remindersEnabled: false)
        defer { phone.cleanUp() }
        try await enterSamples(on: phone)
        #expect(phone.center.names.isEmpty)
        phone.setReminders(true)
        await phone.settle()
        phone.terminate()
        #expect(phone.center.names == ["Real Stew"])
    }

    @Test func turningRemindersOffInSamplesLastsAfterwards() async throws {
        let phone = try await openPhone()
        defer { phone.cleanUp() }
        try await enterSamples(on: phone)
        phone.setReminders(false)
        #expect(await phone.eventually { phone.center.names.isEmpty })
        phone.kitchen.exit()
        await phone.settle()
        #expect(phone.center.names.isEmpty)
        phone.terminate()
        try phone.launch()
        await phone.settle()
        #expect(phone.center.names.isEmpty)
    }

    // leaving, or reopening the app, repairs the reminders.
    @Test(arguments: [true, false])
    func leavingOrReopeningBringsRealRemindersBack(exits: Bool) async throws {
        let phone = try await openPhone()
        defer { phone.cleanUp() }
        try await enterSamples(on: phone)
        phone.setReminders(false)
        #expect(await phone.eventually { phone.center.names.isEmpty })
        phone.setReminders(true)
        await phone.settle()
        if exits {
            phone.kitchen.exit()
        } else {
            phone.terminate()
            try phone.launch()
        }
        #expect(await phone.eventually { phone.center.names == ["Real Stew"] })
    }

    // samples never ask for permission and are never scheduled, even when reminders are
    // turned on during the visit and real food is waiting for an answer.
    @Test func samplesNeverAskForPermissionOrGetReminders() async throws {
        let phone = try await openPhone(remindersEnabled: false)
        defer { phone.cleanUp() }
        phone.center.status = .notDetermined
        try await enterSamples(on: phone)
        phone.setReminders(true)
        await phone.settle()
        #expect(phone.center.permissionRequests == 0)
        phone.center.status = .authorized
        phone.setReminders(false)
        await phone.settle()
        phone.setReminders(true)
        await phone.settle()
        #expect(phone.center.everScheduled.subtracting(["Real Stew"]).isEmpty)
        #expect(try phone.savedNames() == ["Real Stew"])
    }
}

@MainActor @Observable final class ScreenState { var phase = ScenePhase.active }
private struct PhasedRoot: View {
    let kitchen: SampleKitchen
    let screen: ScreenState
    var body: some View { KitchenRoot(sampleKitchen: kitchen).environment(\.scenePhase, screen.phase) }
}
