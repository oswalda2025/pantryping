//
//  ExpirationReminders.swift
//  Pantry Ping
//
//  Plans and schedules local "use it soon" reminders.
//  The planning deliberately knows nothing about SwiftData or GroceryItem: it's handed
//  plain values, which keeps it pure and easy to unit test. See the end for where they come from.
//

import SwiftData
import SwiftUI
import UserNotifications

/// The minimum an item needs to contribute to a reminder.
/// `nonisolated` opts these plain value types out of the app target's default
/// MainActor isolation, so they can be created and compared from any context.
nonisolated struct ReminderItem: Equatable, Sendable {
    /// Stable identity of the grocery or meal (e.g. "package.<uuid>"), so a delivered
    /// reminder can later be matched to the item it was about.
    let key: String
    let name: String
    /// The item's current use-by day (stored at 12:00 local time).
    let expirationDate: Date
    /// True when the date came from general guidance rather than the user, so the
    /// reminder says "suggested" instead of "expires".
    var isSuggested = false
    /// In the freezer: the date is about quality, so the reminder says "best quality by".
    var isFrozen = false
}

/// One item mentioned in a reminder. `key` is the item's key plus the use-by day it was
/// about ("package.<uuid>@2026-10-24"), so a reminder about an old date is recognized as stale.
nonisolated struct ReminderEntry: Equatable, Sendable {
    let key: String
    let name: String
    let daysLeft: Int
    let isSuggested: Bool
    var isFrozen = false
}

/// One notification we intend to schedule.
nonisolated struct PlannedReminder: Equatable, Sendable {
    let identifier: String
    /// Floating local wall-clock time (no time zone), for a `UNCalendarNotificationTrigger`.
    let fireDate: DateComponents
    let title: String
    let body: String
    /// Who the reminder is about; saved in the notification so it can be cleaned up later.
    var entries: [ReminderEntry] = []
}

/// A reminder already showing in Notification Center. `entries` is nil for reminders from
/// versions that didn't record who they were about; those are left alone.
nonisolated struct DeliveredReminder: Equatable, Sendable {
    let identifier: String
    let entries: [ReminderEntry]?
}

/// What to do with delivered reminders after the kitchen changed.
nonisolated struct ReminderCleanup: Equatable, Sendable {
    /// Every item in them is gone, used up, or has a new date: remove them.
    var remove: [String] = []
    /// Some items still apply: replace them, quietly, with just those items.
    var replace: [PlannedReminder] = []
}

/// The part of the notification center that reminders use, so a test can stand in for it.
protocol ReminderCenter {
    func pendingNotificationRequests() async -> [UNNotificationRequest]
    func removePendingNotificationRequests(withIdentifiers identifiers: [String])
    func add(_ request: UNNotificationRequest) async throws
    func deliveredReminders() async -> [DeliveredReminder]
    func removeDeliveredNotifications(withIdentifiers identifiers: [String])
    func authorizationStatus() async -> UNAuthorizationStatus
    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool
}

extension UNUserNotificationCenter: ReminderCenter {
    /// Only Pantry Ping's own reminders, never other apps'.
    func deliveredReminders() async -> [DeliveredReminder] {
        await deliveredNotifications()
            .filter { $0.request.identifier.hasPrefix(ExpirationReminders.identifierPrefix) }
            .map { notification in
                DeliveredReminder(identifier: notification.request.identifier,
                                  entries: ReminderEntry.list(from: notification.request.content.userInfo))
            }
    }

    func authorizationStatus() async -> UNAuthorizationStatus {
        await notificationSettings().authorizationStatus
    }
}

extension EnvironmentValues {
    @Entry var reminderCenter: any ReminderCenter = UNUserNotificationCenter.current()
}

/// A caseless enum used as a namespace: it can't be instantiated, and its
/// static functions hold no state, so there is no "manager" object to keep alive.
enum ExpirationReminders {
    nonisolated static let identifierPrefix = "pantryping.reminder."
    nonisolated static let reminderHour = 9

    /// An item is mentioned on each of these days before (and on) its expiration day.
    private nonisolated static let leadDays = 0...3
    /// How far ahead we plan, in days after today.
    private nonisolated static let horizonDays = 60
    private nonisolated static let maxNamesInBody = 3

    // MARK: - Planning (pure)

    /// Builds one digest reminder per calendar day on which at least one item
    /// has 3, 2, 1 or 0 days left. Pure: same input, same output, no side effects.
    nonisolated static func plan(
        for items: [ReminderItem],
        now: Date,
        calendar: Calendar,
        hour: Int = reminderHour,
        maxCount: Int = 60
    ) -> [PlannedReminder] {
        guard maxCount > 0 else { return [] }
        let today = calendar.startOfDay(for: now)

        // Group items by the day (as an offset from today) on which they should be
        // mentioned. Working backwards from each expiration day means we only touch
        // the four relevant days per item instead of scanning the whole 60-day window.
        var itemsByDayOffset: [Int: [(item: ReminderItem, daysLeft: Int)]] = [:]
        for item in items {
            let expirationDay = CalendarDay.noon(item.expirationDate, calendar: calendar)
            // Count calendar days, not seconds / 86400: a DST change makes some days
            // 23 or 25 hours long, which would break the division.
            guard let expiryOffset = calendar.dateComponents([.day], from: CalendarDay.noon(now, calendar: calendar), to: expirationDay).day else {
                continue
            }
            for daysLeft in leadDays {
                let offset = expiryOffset - daysLeft
                // Negative offsets are days already gone; this also drops expired items.
                guard (0...horizonDays).contains(offset) else { continue }
                itemsByDayOffset[offset, default: []].append((item, daysLeft))
            }
        }

        var reminders: [PlannedReminder] = []
        for offset in itemsByDayOffset.keys.sorted() {
            guard reminders.count < maxCount else { break }
            guard
                let day = calendar.date(byAdding: .day, value: offset, to: today),
                let fireDate = fireComponents(for: day, hour: hour, calendar: calendar),
                let fireInstant = calendar.date(from: fireDate),
                fireInstant > now // e.g. it's already past 9:00 today
            else { continue }

            let entries = itemsByDayOffset[offset, default: []].sorted { lhs, rhs in
                if lhs.daysLeft != rhs.daysLeft { return lhs.daysLeft < rhs.daysLeft }
                return lhs.item.name < rhs.item.name
            }.map { entry in
                ReminderEntry(key: entryKey(for: entry.item, calendar: calendar), name: entry.item.name,
                              daysLeft: entry.daysLeft, isSuggested: entry.item.isSuggested, isFrozen: entry.item.isFrozen)
            }
            let (title, body) = message(for: entries)
            reminders.append(PlannedReminder(
                identifier: identifier(for: fireDate),
                fireDate: fireDate,
                title: title,
                body: body,
                entries: entries
            ))
        }
        return reminders
    }

    // MARK: - Cleaning up delivered reminders (pure)

    /// "package.<uuid>@2026-10-24": the item plus the use-by day a reminder was about.
    nonisolated static func entryKey(for item: ReminderItem, calendar: Calendar) -> String {
        let day = calendar.dateComponents([.year, .month, .day], from: item.expirationDate)
        return item.key + "@" + String(format: "%04d-%02d-%02d", day.year ?? 0, day.month ?? 0, day.day ?? 0)
    }

    /// Decides which delivered reminders no longer fit the kitchen. `items` are the items that
    /// still deserve reminders (in the kitchen, with a date): anything a reminder mentions that
    /// isn't among them — used up, thrown away, deleted, or now with a different date — is stale.
    /// Reminders about only stale items are removed; mixed ones are rewritten with the rest;
    /// reminders that are still fully right (and ones from older versions) are left alone.
    nonisolated static func cleanup(delivered: [DeliveredReminder], items: [ReminderItem], calendar: Calendar) -> ReminderCleanup {
        let current = Set(items.map { entryKey(for: $0, calendar: calendar) })
        var result = ReminderCleanup()
        for reminder in delivered {
            guard let entries = reminder.entries, !entries.isEmpty else { continue }
            let stillValid = entries.filter { current.contains($0.key) }
            if stillValid.count == entries.count { continue }
            if stillValid.isEmpty {
                result.remove.append(reminder.identifier)
            } else {
                let (title, body) = message(for: stillValid)
                result.replace.append(PlannedReminder(identifier: reminder.identifier, fireDate: DateComponents(),
                                                      title: title, body: body, entries: stillValid))
            }
        }
        return result
    }

    // MARK: - What to do now (pure)

    nonisolated enum Update: Equatable, Sendable { case reschedule, leaveAlone, clearPending }

    /// When the saved database can't be read, the kitchen looks empty but isn't: rescheduling
    /// would silently delete every real reminder, and nothing could rebuild them. Turning
    /// reminders off still works.
    nonisolated static func update(databaseIsReadable: Bool, enabled: Bool) -> Update {
        if databaseIsReadable { return .reschedule }
        return enabled ? .leaveAlone : .clearPending
    }

    // MARK: - Scheduling (system)

    /// Asks for permission only if the user hasn't decided yet; returns whether alerts are allowed.
    /// `async` lets the caller `await` the system prompt without blocking the main thread.
    static func requestAuthorizationIfNeeded(center: any ReminderCenter) async -> Bool {
        switch await center.authorizationStatus() {
        case .notDetermined:
            return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        case .authorized, .provisional, .ephemeral:
            return true
        case .denied:
            return false
        @unknown default:
            return false
        }
    }

    // The reschedule currently running, so each new one waits for the previous one to
    // finish. Without this, an older run could add reminders after a newer run cleared them
    // (e.g. for an item that was just finished).
    private static var latestReschedule: Task<Void, Never>?

    /// Brings our pending reminders in line with a fresh plan.
    /// Turning reminders off (or losing permission) clears them.
    static func reschedule(for items: [ReminderItem], enabled: Bool,
                           center: any ReminderCenter = UNUserNotificationCenter.current()) async {
        let previous = latestReschedule
        let current = Task {
            await previous?.value
            await performReschedule(for: items, enabled: enabled, center: center)
        }
        latestReschedule = current
        await current.value
    }

    /// Brings reminders in line with the kitchen, or leaves them alone if it can't be read.
    static func refresh(for items: [ReminderItem], enabled: Bool, databaseIsReadable: Bool,
                        center: any ReminderCenter = UNUserNotificationCenter.current()) async {
        switch update(databaseIsReadable: databaseIsReadable, enabled: enabled) {
        case .reschedule: await reschedule(for: items, enabled: enabled, center: center)
        case .clearPending:
            await latestReschedule?.value
            await removePending(from: center)
        case .leaveAlone: break
        }
    }

    /// Removes our pending reminders, except those in `keeping`, and nothing else.
    private static func removePending(from center: any ReminderCenter, keeping: Set<String> = []) async {
        let ours = await center.pendingNotificationRequests()
            .map(\.identifier)
            .filter { $0.hasPrefix(identifierPrefix) && !keeping.contains($0) }
        center.removePendingNotificationRequests(withIdentifiers: ours)
    }

    private static func performReschedule(for items: [ReminderItem], enabled: Bool, center: any ReminderCenter) async {
        var planned: [PlannedReminder] = []
        if enabled {
            let status = await center.authorizationStatus()
            if status == .authorized || status == .provisional || status == .ephemeral {
                planned = plan(for: items, now: Date(), calendar: .current)
            }
        }
        // Only what is no longer planned is removed. iOS replaces a request that has the same
        // identifier, so stopping halfway never leaves food without a reminder.
        await removePending(from: center, keeping: Set(planned.map(\.identifier)))
        await cleanUpDelivered(for: items, enabled: enabled, center: center)

        for reminder in planned {
            let content = UNMutableNotificationContent()
            content.title = reminder.title
            content.body = reminder.body
            content.sound = .default
            content.userInfo = [entriesKey: reminder.entries.map(\.userInfo)]

            // A DateComponents trigger with no time zone fires at that wall-clock time
            // wherever the user is, and stays at 9:00 across DST changes.
            let trigger = UNCalendarNotificationTrigger(dateMatching: reminder.fireDate, repeats: false)
            let request = UNNotificationRequest(identifier: reminder.identifier, content: content, trigger: trigger)
            // One failed add (rare) shouldn't stop the rest from being scheduled.
            try? await center.add(request)
        }
    }

    nonisolated static let entriesKey = "entries"
    /// Marks a quiet replacement, so the app shows it in the list without a banner or sound.
    nonisolated static let quietUpdateKey = "quietUpdate"

    /// Removes delivered reminders about items that no longer need them, and rewrites mixed
    /// ones. Only Pantry Ping's own reminders are looked at — never other apps'.
    private static func cleanUpDelivered(for items: [ReminderItem], enabled: Bool, center: any ReminderCenter) async {
        let delivered = await center.deliveredReminders()
        guard !delivered.isEmpty else { return }
        let cleanup = cleanup(delivered: delivered, items: items, calendar: .current)
        // With reminders turned off, nothing new is posted: mixed reminders are just removed.
        let replacements = enabled ? cleanup.replace : []
        let toRemove = cleanup.remove + cleanup.replace.map(\.identifier)
        guard !toRemove.isEmpty else { return }
        center.removeDeliveredNotifications(withIdentifiers: toRemove)

        for reminder in replacements {
            let content = UNMutableNotificationContent()
            content.title = reminder.title
            content.body = reminder.body
            // Passive: added to Notification Center without lighting the screen or a sound.
            content.interruptionLevel = .passive
            content.userInfo = [entriesKey: reminder.entries.map(\.userInfo), quietUpdateKey: true]
            // No trigger means "deliver now", replacing the stale one in the list.
            let request = UNNotificationRequest(identifier: reminder.identifier, content: content, trigger: nil)
            try? await center.add(request)
        }
    }

    // MARK: - Helpers

    private nonisolated static func fireComponents(for day: Date, hour: Int, calendar: Calendar) -> DateComponents? {
        let ymd = calendar.dateComponents([.year, .month, .day], from: day)
        guard let year = ymd.year, let month = ymd.month, let dayOfMonth = ymd.day else { return nil }
        return DateComponents(year: year, month: month, day: dayOfMonth, hour: hour, minute: 0)
    }

    /// "pantryping.reminder.yyyy-MM-dd", built from numbers so it never depends on
    /// the user's locale or calendar settings (unlike a DateFormatter).
    private nonisolated static func identifier(for components: DateComponents) -> String {
        let year = components.year ?? 0, month = components.month ?? 0, day = components.day ?? 0
        return identifierPrefix + String(format: "%04d-%02d-%02d", year, month, day)
    }

    private nonisolated static func dayPhrase(_ daysLeft: Int) -> String {
        switch daysLeft {
        case 0: "today"
        case 1: "tomorrow"
        default: "in \(daysLeft) days"
        }
    }

    /// Wording talks about the date only; we never claim food is unsafe or spoiled.
    private nonisolated static func message(for entries: [ReminderEntry]) -> (title: String, body: String) {
        if entries.count == 1, let only = entries.first {
            let name = only.name
            let title: String
            if only.isFrozen && !only.isSuggested {
                title = "\(name): best quality by \(dayPhrase(only.daysLeft))"
            } else if only.isSuggested {
                title = "\(name): suggested use-by \(dayPhrase(only.daysLeft))"
            } else {
                switch only.daysLeft {
                case 0: title = "\(name) expires today"
                case 1: title = "\(name) expires tomorrow"
                default: title = "\(name): \(only.daysLeft) days left"
                }
            }
            return (title, "Open Pantry Ping to use it, freeze it, or mark it Used Up.")
        }

        var parts = entries.prefix(maxNamesInBody).map { entry -> String in
            if entry.isSuggested {
                return "\(entry.name) suggested use-by \(dayPhrase(entry.daysLeft))"
            }
            if entry.isFrozen {
                return "\(entry.name) best quality by \(dayPhrase(entry.daysLeft))"
            }
            switch entry.daysLeft {
            case 0: return "\(entry.name) expires today"
            case 1: return "\(entry.name) expires tomorrow"
            default: return "\(entry.name) in \(entry.daysLeft) days"
            }
        }
        let remaining = entries.count - maxNamesInBody
        if remaining > 0 {
            parts.append("and \(remaining) more")
        }
        return ("\(entries.count) items need attention", parts.joined(separator: " · "))
    }
}

// Turning groceries and meals into reminder items lives here (not in a view) so it can be
// tested. Only items still in the kitchen with a date qualify — finishing or throwing
// something away is what stops its reminders.
extension ExpirationReminders {
    /// What a relaunch would find in the kitchen. Reminders outlive the app, so they follow this
    /// and not the screens: a new context can't see changes that couldn't be saved, and those are
    /// lost when the app closes.
    static func savedItems(in container: ModelContainer) throws -> [ReminderItem] {
        let saved = ModelContext(container)
        return items(
            from: try saved.fetch(FetchDescriptor<GroceryItem>(predicate: #Predicate { $0.statusRaw == "active" && $0.expirationDate != nil })),
            meals: try saved.fetch(FetchDescriptor<PreparedMeal>(predicate: #Predicate { $0.statusRaw == "active" && $0.expirationDate != nil }))
        )
    }

    static func items(from packages: [GroceryItem], meals: [PreparedMeal]) -> [ReminderItem] {
        let groceries = packages.compactMap { item -> ReminderItem? in
            guard item.status == .active, let date = item.expirationDate else { return nil }
            return ReminderItem(key: "package.\(item.id.uuidString)", name: item.displayName, expirationDate: date,
                                isSuggested: item.expirationSource == .suggested, isFrozen: item.storageLocation == .freezer)
        }
        let prepared = meals.compactMap { meal -> ReminderItem? in
            guard meal.status == .active, let date = meal.expirationDate else { return nil }
            return ReminderItem(key: "meal.\(meal.id.uuidString)", name: meal.name, expirationDate: date,
                                isSuggested: meal.expirationSource == .suggested, isFrozen: meal.storageLocation == .freezer)
        }
        return groceries + prepared
    }
}

// Saving entries inside a notification's `userInfo`, which only holds property-list values.
extension ReminderEntry {
    nonisolated var userInfo: [String: Any] {
        ["key": key, "name": name, "daysLeft": daysLeft, "suggested": isSuggested, "frozen": isFrozen]
    }

    /// nil when the notification has no entries (posted by an older version).
    nonisolated static func list(from userInfo: [AnyHashable: Any]) -> [ReminderEntry]? {
        guard let raw = userInfo[ExpirationReminders.entriesKey] as? [[String: Any]] else { return nil }
        return raw.compactMap { dictionary in
            guard let key = dictionary["key"] as? String, let name = dictionary["name"] as? String,
                  let daysLeft = dictionary["daysLeft"] as? Int else { return nil }
            return ReminderEntry(key: key, name: name, daysLeft: daysLeft, isSuggested: dictionary["suggested"] as? Bool ?? false,
                                 isFrozen: dictionary["frozen"] as? Bool ?? false)
        }
    }
}
