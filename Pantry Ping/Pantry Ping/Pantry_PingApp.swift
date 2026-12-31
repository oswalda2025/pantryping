//
//  Pantry_PingApp.swift
//  Pantry Ping
//
//  Created by Dhiren Oswal on 22/09/26.
//

import SQLite3
import SwiftUI
import SwiftData
import UserNotifications

// Launch options for automated tests. They can empty the profile or swap the database, so the
// App Store version ignores them completely.
nonisolated enum TestArguments {
    static var all: [String] {
        #if DEBUG
        ProcessInfo.processInfo.arguments
        #else
        []
        #endif
    }
}

@main
struct Pantry_PingApp: App {
    // The ModelContainer is the app's on-device database. It's created once at launch
    // and shared with every screen below.
    let modelContainer: ModelContainer
    // Decides whether the screens show the real kitchen or the sample one.
    let sampleKitchen: SampleKitchen

    init() {
        let arguments = TestArguments.all
        // UI tests pass "-resetProfile" to see the first-launch welcome screens again.
        if arguments.contains("-resetProfile") {
            for key in [ProfileKeys.hasCompletedOnboarding, ProfileKeys.name, ProfileKeys.householdType, AppMode.storageKey] {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        // UI tests that switch modes in Settings start from the default mode.
        if arguments.contains("-resetMode") {
            UserDefaults.standard.removeObject(forKey: AppMode.storageKey)
        }
        USDAKeyStore.shared.moveFromDefaults()
        modelContainer = DatabaseLoader.makeContainer(arguments: arguments)
        // All saving goes through ChangeSaver, which notices failures; autosave hides them.
        modelContainer.mainContext.autosaveEnabled = false
        sampleKitchen = SampleKitchen(realContainer: modelContainer)
        if DatabaseLoader.seedsSamples(arguments: arguments) {
            SampleData.insertSampleGroceries(into: modelContainer.mainContext)
            try? modelContainer.mainContext.save()
        }
        // Without a delegate, iOS hides a reminder that arrives while the app is open.
        UNUserNotificationCenter.current().delegate = ForegroundNotifications.shared
    }

    var body: some Scene {
        WindowGroup {
            KitchenRoot(sampleKitchen: sampleKitchen)
        }
    }
}

// Shows the real kitchen, or the sample one after "Try Sample Items".
struct KitchenRoot: View {
    let sampleKitchen: SampleKitchen

    var body: some View {
        ContentView(announcesDatabaseProblem: sampleKitchen.visit == 0)
            // A new identity rebuilds every screen, so no search, open item, or timer carries
            // over from one kitchen to the other.
            .id(sampleKitchen.visit)
            // Makes the database available to every view via @Query and @Environment(\.modelContext).
            .modelContainer(sampleKitchen.container)
            .environment(sampleKitchen)
    }
}

// Opens the database, upgrading older versions through the migration plan.
// If the saved database can't be opened or is damaged (a future update with a migration bug,
// a full disk, a bad page in the file), the app must neither crash nor hide the user's data.
// It leaves the file exactly as it is, runs on a temporary in-memory database, and asks the user.
enum DatabaseLoader {
    // Why the saved database couldn't be used. It decides what the user is told and offered.
    enum Problem: Equatable {
        case damaged, storageFull, other

        var message: String {
            switch self {
            case .damaged:
                "Part of your saved data is damaged. It has been left as it is, and nothing has been deleted. Changes you make now won't be saved. Start Fresh sets the damaged data aside in a backup file and starts an empty kitchen."
            case .storageFull:
                "Your iPhone is almost full. Your saved data hasn't been changed. Free up some space, then open Pantry Ping again. Until then, changes you make won't be saved."
            case .other:
                "Nothing has been deleted. Pantry Ping will try again next time it opens — an app update may fix this. Until then, changes you make won't be saved."
            }
        }

        // A full iPhone doesn't mean bad data: setting it aside would only hide good food.
        var offersFreshStart: Bool { self != .storageFull }
    }

    // Set when the saved database couldn't be used this launch.
    private(set) static var failedStoreURL: URL?
    private(set) static var problem = Problem.other

    // Below this much free space, a database that won't open is put down to the full iPhone.
    static let almostFull = 100_000_000

    static func makeContainer(arguments: [String]) -> ModelContainer {
        let schema = Schema(versionedSchema: CurrentSchema.self)
        let configuration: ModelConfiguration
        if arguments.contains("-uiTesting") {
            // Automated UI tests start from an empty, throwaway in-memory database.
            configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        } else if arguments.contains("-uiTestingDiskStore") {
            // Restart tests need a real file that survives relaunching, kept apart from real data.
            let url = URL.temporaryDirectory.appending(path: "PantryPingUITest.store")
            if arguments.contains("-resetStore") {
                for suffix in ["", "-wal", "-shm"] {
                    try? FileManager.default.removeItem(atPath: url.path + suffix)
                }
            }
            // Lets a test check what happens when the saved database can't be opened.
            if arguments.contains("-breakStore") {
                try? Data("not a database".utf8).write(to: url)
            }
            // A read-only database makes every save fail, like a full iPhone does.
            configuration = ModelConfiguration(url: url, allowsSave: !arguments.contains("-failSaves"))
        } else {
            configuration = ModelConfiguration()
        }
        return openOrRecover(schema: schema, configuration: configuration)
    }

    // UI tests that need food to survive a restart pass "-seedSamples". It writes to the open
    // database, so it only ever works together with one of the two throwaway test databases.
    static func seedsSamples(arguments: [String]) -> Bool {
        arguments.contains("-seedSamples") && failedStoreURL == nil
            && (arguments.contains("-uiTesting") || arguments.contains("-uiTestingDiskStore"))
    }

    // Separate so tests can point it at a deliberately broken file.
    static func openOrRecover(schema: Schema, configuration: ModelConfiguration,
                              freeBytes: (URL) -> Int? = freeBytes(near:)) -> ModelContainer {
        failedStoreURL = nil
        // Checked before anything else holds the file. SwiftData opens a damaged file without
        // complaint, then crashes or shows an empty kitchen when it reaches the bad page.
        if !configuration.isStoredInMemoryOnly && isDamaged(storeAt: configuration.url) {
            logStorageFailure("database damaged")
            return temporaryContainer(schema: schema, insteadOf: configuration.url, because: .damaged)
        }
        // `do`/`catch` handles code that can fail (`try`).
        do {
            return try ModelContainer(for: schema, migrationPlan: PantryPingMigrationPlan.self,
                                      configurations: configuration)
        } catch {
            // Don't touch the file: the problem may be temporary or fixed by an update.
            logStorageFailure("database did not open", error)
            let isFull = freeBytes(configuration.url).map { $0 < almostFull } ?? false
            return temporaryContainer(schema: schema, insteadOf: configuration.url,
                                      because: isFull ? .storageFull : .other)
        }
    }

    private static func temporaryContainer(schema: Schema, insteadOf url: URL, because reason: Problem) -> ModelContainer {
        failedStoreURL = url
        problem = reason
        do {
            return try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        } catch {
            // Even an in-memory database failed, which means the app itself is broken.
            fatalError("Could not create the Pantry Ping database: \(error)")
        }
    }

    // SQLite's own check of every page, on a read-only connection so the file can't change.
    // Only a clear "this is damaged" counts: a busy, locked or unreadable file, or a full disk,
    // is not damage.
    // shortcut: reads the whole file at each launch (about 12 ms for 62 MB on a Mac); check
    // less often if launch gets slow on a phone with a very large kitchen.
    static func isDamaged(storeAt url: URL) -> Bool {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        // Apple's SQLite can't open read-only without a "-wal" file. With none there is nothing
        // pending, so the main file can be read as it stands ("immutable").
        let hasChangesFile = FileManager.default.fileExists(atPath: url.path + "-wal")
        let name = url.absoluteString + (hasChangesFile ? "" : "?immutable=1")
        guard sqlite3_open_v2(name, &database, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else { return false }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        var result = sqlite3_prepare_v2(database, "PRAGMA quick_check(1)", -1, &statement, nil)
        if result == SQLITE_OK {
            result = sqlite3_step(statement)
            if result == SQLITE_ROW {
                return sqlite3_column_text(statement, 0).map { String(cString: $0) } != "ok"
            }
        }
        return result == SQLITE_CORRUPT || result == SQLITE_NOTADB
    }

    nonisolated static func freeBytes(near url: URL) -> Int? {
        try? url.deletingLastPathComponent().resourceValues(forKeys: [.volumeAvailableCapacityKey])
            .volumeAvailableCapacity
    }

    // Only when the user chooses "Start Fresh": the unreadable file is renamed (never deleted),
    // so a brand-new database is created on the next launch. Returns the backup's file name.
    // Throws if the data couldn't be set aside completely; the old files are then put back.
    static func moveAsideForFreshStart(
        move: (URL, URL) throws -> Void = { try FileManager.default.moveItem(at: $0, to: $1) }
    ) throws -> String {
        guard let url = failedStoreURL else { throw FreshStartError.nothingMoved }
        return try moveAside(storeAt: url, move: move)
    }

    enum FreshStartError: Error, Equatable {
        case nothingMoved
        // Some files were moved and couldn't be put back.
        case partlyMoved
    }

    // Renames the store and its companion files (-wal, -shm) to "…-unreadable-<time>".
    // The companions hold the newest changes, and a new database would wipe a -wal file left
    // behind by an old one. So the main file goes last (nothing new is created while it's still
    // there), and if any move fails, the earlier ones are undone.
    private static func moveAside(storeAt url: URL, move: (URL, URL) throws -> Void) throws -> String {
        let stamp = Int(Date.now.timeIntervalSince1970)
        let fileManager = FileManager.default
        let backup = URL(fileURLWithPath: url.path + "-unreadable-\(stamp)")
        var moved: [(from: URL, to: URL)] = []
        do {
            for suffix in ["-wal", "-shm", ""] {
                let source = URL(fileURLWithPath: url.path + suffix)
                // A missing companion is normal. A missing main file isn't: there'd be no backup.
                guard fileManager.fileExists(atPath: source.path) || suffix.isEmpty else { continue }
                let destination = URL(fileURLWithPath: backup.path + suffix)
                try move(source, destination)
                moved.append((source, destination))
            }
        } catch {
            // Put back every file that can be, even if one can't: the -wal holds the newest changes.
            var stuck = false
            for file in moved.reversed() {
                do { try move(file.to, file.from) } catch { stuck = true }
            }
            throw stuck ? FreshStartError.partlyMoved : .nothingMoved
        }
        return backup.lastPathComponent
    }
}

// Shows the 9 AM reminder as a banner even when Pantry Ping is open at that moment.
// The delegate must stay alive, hence the shared instance.
final class ForegroundNotifications: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ForegroundNotifications()

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions {
        // A quiet replacement of a stale reminder only updates the list — no banner, no sound.
        if notification.request.content.userInfo[ExpirationReminders.quietUpdateKey] as? Bool == true {
            return [.list]
        }
        return [.banner, .list, .sound]
    }
}
