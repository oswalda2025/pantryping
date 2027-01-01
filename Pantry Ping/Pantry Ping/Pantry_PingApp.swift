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
                "Your saved data hasn't been changed, and nothing has been deleted. Close Pantry Ping and open it again. If this keeps happening, an app update may fix it. Until then, changes you make won't be saved."
            }
        }

        // Only for damage that's certain. Otherwise setting the data aside would hide good food.
        var offersFreshStart: Bool { self == .damaged }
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
                              freeBytes: (URL) -> Int? = freeBytes(near:),
                              health: (URL) -> Health = { health(ofStoreAt: $0) }) -> ModelContainer {
        failedStoreURL = nil
        let url = configuration.url
        // A full iPhone, if it is one, explains better than anything else why reading failed.
        func problemUnlessFull() -> Problem { freeBytes(url).map { $0 < almostFull } == true ? .storageFull : .other }
        // Checked before anything else holds the file. SwiftData opens a damaged file without
        // complaint, then crashes or shows an empty kitchen when it reaches the bad page.
        switch configuration.isStoredInMemoryOnly ? .notChecked : health(url) {
        case .damaged:
            logStorageFailure("database damaged")
            return temporaryContainer(schema: schema, insteadOf: url, because: .damaged)
        case .unconfirmed:
            logStorageFailure("database could not be verified")
            return temporaryContainer(schema: schema, insteadOf: url, because: problemUnlessFull())
        case .healthy, .notChecked:
            break
        }
        // `do`/`catch` handles code that can fail (`try`).
        do {
            return try ModelContainer(for: schema, migrationPlan: PantryPingMigrationPlan.self,
                                      configurations: configuration)
        } catch {
            // Don't touch the file: the problem may be temporary or fixed by an update.
            logStorageFailure("database did not open", error)
            return temporaryContainer(schema: schema, insteadOf: url, because: problemUnlessFull())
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

    // What could be learned about a database file.
    enum Health: Equatable {
        case healthy, damaged
        // Something looks wrong, but it can't be told apart from a disk that won't read.
        case unconfirmed
        // The check couldn't run (no file yet, busy, locked, no room): opening it will tell.
        case notChecked
    }

    // A failed read makes SQLite report damage that isn't there, so "damaged" needs proof:
    // the same report twice, from a file that can be read from end to end.
    // shortcut: every launch reads the whole file, photos (up to 100 KB each) included. Whole
    // cold launch in a Mac simulator: about 1.7 s for 150 MB, 12 s for 600 MB (6,000 photos),
    // much of it not this check. Check off the main thread, or less often, if real kitchens
    // get that big.
    static func health(ofStoreAt url: URL, vfs: String? = nil,
                       isReadable: (URL) -> Bool = readsCompletely) -> Health {
        // Reading the file straight through first makes the check, which jumps around in it,
        // much faster on a cold launch. The answer doesn't matter here.
        _ = isReadable(url)
        let first = quickCheck(url, vfs: vfs)
        guard case .damage = first else { return first == .ok ? .healthy : .notChecked }
        // Between the two checks: a disk that is failing through both fails this as well.
        let readable = isReadable(url)
        let second = quickCheck(url, vfs: vfs)
        if second == .ok { return .healthy }
        return readable && second == first ? .damaged : .unconfirmed
    }

    private enum CheckResult: Equatable {
        case ok, notRun
        case damage(String)
    }

    // SQLite's own check of every page, on a read-only connection so the file can't change.
    private static func quickCheck(_ url: URL, vfs: String?) -> CheckResult {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        // Apple's SQLite can't open read-only without a "-wal" file. With none there is nothing
        // pending, so the main file can be read as it stands ("immutable"). A "-journal" file is
        // pending too: ignoring it would show a half-written file.
        let hasPending = ["-wal", "-journal"].contains { FileManager.default.fileExists(atPath: url.path + $0) }
        let name = url.absoluteString + (hasPending ? "" : "?immutable=1")
        guard sqlite3_open_v2(name, &database, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, vfs) == SQLITE_OK else { return .notRun }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        var result = sqlite3_prepare_v2(database, "PRAGMA quick_check(1)", -1, &statement, nil)
        if result == SQLITE_OK {
            result = sqlite3_step(statement)
            if result == SQLITE_ROW {
                let report = sqlite3_column_text(statement, 0).map { String(cString: $0) } ?? ""
                return report == "ok" ? .ok : .damage(report)
            }
        }
        if result == SQLITE_CORRUPT || result == SQLITE_NOTADB { return .damage("code \(result)") }
        // A plain "error" means many things. It is damage only when the file itself shows why.
        return result == SQLITE_ERROR && hasUnknownSchemaFormat(url) ? .damage("schema format") : .notRun
    }

    // Byte 47 of the header is the schema format, and no SQLite reads one above 4
    // (sqlite.org/fileformat2.html). A file that can't be read here proves nothing.
    private static func hasUnknownSchemaFormat(_ url: URL) -> Bool {
        guard let file = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? file.close() }
        guard let header = try? file.read(upToCount: 48), header.count == 48 else { return false }
        return header[47] > 4
    }

    // Whether every byte of the database and its "-wal" file can be read. Run ahead of the check,
    // and again as proof when the check complains.
    nonisolated static func readsCompletely(_ url: URL) -> Bool {
        ["", "-wal"].allSatisfy { suffix in
            let path = url.path + suffix
            if !suffix.isEmpty && !FileManager.default.fileExists(atPath: path) { return true }
            do {
                let file = try FileHandle(forReadingFrom: URL(filePath: path))
                defer { try? file.close() }
                while try autoreleasepool(invoking: { try file.read(upToCount: 1 << 20)?.isEmpty == false }) {}
                return true
            } catch {
                return false
            }
        }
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

    // Renames the store and its companion files (-wal, -shm, -journal) to "…-unreadable-<time>".
    // The companions hold the newest changes, and a new database would wipe a -wal file left
    // behind by an old one. So the main file goes last (nothing new is created while it's still
    // there), and if any move fails, the earlier ones are undone.
    private static func moveAside(storeAt url: URL, move: (URL, URL) throws -> Void) throws -> String {
        let stamp = Int(Date.now.timeIntervalSince1970)
        let fileManager = FileManager.default
        let backup = URL(fileURLWithPath: url.path + "-unreadable-\(stamp)")
        var moved: [(from: URL, to: URL)] = []
        do {
            for suffix in ["-journal", "-wal", "-shm", ""] {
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
