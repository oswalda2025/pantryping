//
//  DatabaseDamageTests.swift
//  Pantry PingTests
//
//  A database file can open and still be damaged inside. It must be noticed at launch,
//  explained, and left byte for byte as it was. Healthy files must never be flagged.
//

import Foundation
import SQLite3
import SwiftData
import Testing
@testable import Pantry_Ping

private func rows(_ url: URL, _ query: String) -> [String] {
    var database: OpaquePointer?, statement: OpaquePointer?, result: [String] = []
    sqlite3_open(url.path, &database)
    defer { sqlite3_finalize(statement); sqlite3_close(database) }
    sqlite3_prepare_v2(database, query, -1, &statement, nil)
    while sqlite3_step(statement) == SQLITE_ROW {
        result.append(sqlite3_column_text(statement, 0).map { String(cString: $0) } ?? "")
    }
    return result
}

// A SQLite file layer whose reads fail when told to, as a struggling disk would.
private enum FaultyDisk {
    nonisolated(unsafe) static var reads = 0
    // How many connections have finished with the file.
    nonisolated(unsafe) static var closes = 0
    // Given the read's number and where in the file it is.
    nonisolated(unsafe) static var fails: (Int, Int64) -> Bool = { _, _ in false }
    // The same for the "-wal" file, counted on its own.
    nonisolated(unsafe) static var walReads = 0
    nonisolated(unsafe) static var walFails: (Int, Int64) -> Bool = { _, _ in false }
    nonisolated(unsafe) static var realWALMethods: UnsafePointer<sqlite3_io_methods>!
    nonisolated(unsafe) static let walMethods = UnsafeMutablePointer<sqlite3_io_methods>.allocate(capacity: 1)
    nonisolated(unsafe) static var real: UnsafeMutablePointer<sqlite3_vfs>!
    nonisolated(unsafe) static var realMethods: UnsafePointer<sqlite3_io_methods>!
    nonisolated(unsafe) static let methods = UnsafeMutablePointer<sqlite3_io_methods>.allocate(capacity: 1)
    static let name = "faulty"

    static let installed: Void = {
        real = sqlite3_vfs_find(nil)
        let mine = UnsafeMutablePointer<sqlite3_vfs>.allocate(capacity: 1)
        mine.initialize(to: real.pointee)
        mine.pointee.zName = UnsafePointer(strdup(name))
        mine.pointee.pNext = nil
        mine.pointee.xOpen = { _, path, file, flags, out in
            let result = real.pointee.xOpen!(real, path, file, flags, out)
            if result == SQLITE_OK, flags & SQLITE_OPEN_MAIN_DB != 0, let used = file?.pointee.pMethods {
                realMethods = used
                methods.initialize(to: used.pointee)
                methods.pointee.iVersion = min(used.pointee.iVersion, 2) // no memory mapping
                methods.pointee.xRead = { file, buffer, count, offset in
                    reads += 1
                    if fails(reads, offset) { return SQLITE_IOERR | 1 << 8 } // "short of reading"
                    return realMethods.pointee.xRead!(file, buffer, count, offset)
                }
                methods.pointee.xClose = { file in
                    closes += 1
                    return realMethods.pointee.xClose!(file)
                }
                file!.pointee.pMethods = UnsafePointer(methods)
            }
            if result == SQLITE_OK, flags & SQLITE_OPEN_WAL != 0, let used = file?.pointee.pMethods {
                realWALMethods = used
                walMethods.initialize(to: used.pointee)
                walMethods.pointee.iVersion = min(used.pointee.iVersion, 2)
                walMethods.pointee.xRead = { file, buffer, count, offset in
                    walReads += 1
                    if walFails(walReads, offset) { return SQLITE_IOERR | 1 << 8 }
                    return realWALMethods.pointee.xRead!(file, buffer, count, offset)
                }
                file!.pointee.pMethods = UnsafePointer(walMethods)
            }
            return result
        }
        sqlite3_vfs_register(mine, 0) // not the default: only those who ask for it get it
    }()
}

@MainActor @Suite(.serialized) struct DatabaseDamageTests {
    private let schema = Schema(versionedSchema: CurrentSchema.self)

    private func folder() throws -> URL {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    // Leaves the shared loader as a normal launch would.
    private func reset() {
        _ = DatabaseLoader.openOrRecover(schema: schema, configuration: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    private func fill(_ url: URL, count: Int) throws -> ModelContainer {
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(url: url))
        let context = ModelContext(container)
        context.autosaveEnabled = false
        for index in 0..<count {
            let product = Product(name: "Food \(index)", category: .other)
            product.photoData = Data((0..<20_000).map { UInt8(truncatingIfNeeded: $0 &* (index + 3) &+ ($0 >> 7)) })
            context.insert(product)
            context.insert(try product.makePackage(amount: 1, unit: .piece, purchaseDate: .now, price: nil,
                                                   expirationDate: .now, storageLocation: .fridge))
            context.insert(ShoppingItem(name: "Buy \(index)"))
            context.insert(PreparedMeal(name: "Meal \(index)"))
        }
        try context.save()
        return container
    }

    @Test func everyKindOfDamageIsNoticedAndTheFileIsLeftAlone() throws {
        let folder = try folder()
        defer { reset(); try? FileManager.default.removeItem(at: folder) }
        let source = folder.appending(path: "default.store")
        let container = try fill(source, count: 400)
        _ = rows(source, "PRAGMA wal_checkpoint(TRUNCATE)")
        let good = try Data(contentsOf: source)
        let page = try #require(Int(rows(source, "PRAGMA page_size").first ?? ""))

        func number(at offset: Int, bytes: Int) -> Int { (0..<bytes).reduce(0) { $0 << 8 | Int(good[offset + $1]) } }
        var damaged: [(name: String, page: Int)] = []
        for table in ["ZPRODUCT", "ZGROCERYITEM", "ZPREPAREDMEAL", "ZSHOPPINGITEM"] {
            let found = rows(source, "SELECT rootpage FROM sqlite_master WHERE name='\(table)'")
            let root = try #require(Int(found.first ?? ""))
            damaged.append(("\(table) first page", root))
            let start = (root - 1) * page
            if good[start] == 5 { // An inner page of the table's tree: damage one of its children too.
                let cell = number(at: start + 12 + 2 * (number(at: start + 3, bytes: 2) / 2), bytes: 2)
                damaged.append(("\(table) middle page", number(at: start + cell, bytes: 4)))
            }
        }
        var photo = good.count / page / 2 // A page in the middle of a photo: no table page type, not empty.
        while good[photo * page] != 0 || good[photo * page + 1000] == 0 || good[photo * page + 2000] == 0 { photo += 1 }
        damaged.append(("photo page", photo + 1))

        for (index, one) in damaged.enumerated() {
            let copy = folder.appending(path: "copy\(index).store")
            var bytes = good
            bytes.replaceSubrange((one.page - 1) * page..<one.page * page, with: Data(repeating: 0xEE, count: page))
            try bytes.write(to: copy)

            _ = DatabaseLoader.openOrRecover(schema: schema, configuration: ModelConfiguration(url: copy))

            #expect(DatabaseLoader.failedStoreURL == copy, "\(one.name)")
            #expect(DatabaseLoader.problem == .damaged, "\(one.name)")
            #expect(DatabaseLoader.problem.offersFreshStart, "\(one.name)")
            let after = try Data(contentsOf: copy)
            #expect(after == bytes, "\(one.name): the file changed")
        }
        withExtendedLifetime(container) {}
    }

    // Byte 47 of the header is the schema format. No SQLite reads above 4, and it says so with a
    // plain "error", the code it uses for much else.
    @Test(arguments: [UInt8(5), 255])
    func aSchemaFormatNoSQLiteCanReadIsDamage(format: UInt8) throws {
        let folder = try folder()
        defer { reset(); try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "default.store")
        let container = try fill(folder.appending(path: "source.store"), count: 40)
        _ = rows(folder.appending(path: "source.store"), "PRAGMA wal_checkpoint(TRUNCATE)")
        var bytes = try Data(contentsOf: folder.appending(path: "source.store"))
        #expect(bytes[47] == 4)
        bytes[47] = format
        try bytes.write(to: url)

        _ = DatabaseLoader.openOrRecover(schema: schema, configuration: ModelConfiguration(url: url))

        #expect(DatabaseLoader.failedStoreURL == url)
        #expect(DatabaseLoader.problem == .damaged)
        #expect(DatabaseLoader.problem.offersFreshStart)
        #expect(try Data(contentsOf: url) == bytes, "the file changed")
        withExtendedLifetime(container) {}
    }

    // The same plain "error" for another reason, on a healthy file, must not count.
    @Test func anErrorThatIsNotAboutTheFileIsNotDamage() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "default.store")
        var database: OpaquePointer?
        sqlite3_open(url.path, &database)
        sqlite3_create_function(database, "made_here", 1, SQLITE_UTF8 | SQLITE_DETERMINISTIC, nil,
                                { context, _, _ in sqlite3_result_int(context, 1) }, nil, nil)
        #expect(sqlite3_exec(database, "CREATE TABLE t(a, b INT AS (made_here(a)) VIRTUAL NOT NULL); INSERT INTO t(a) VALUES(1)", nil, nil, nil) == SQLITE_OK)
        sqlite3_close(database)
        // Without that function the check itself fails, with the same code as an unreadable schema format.
        var other: OpaquePointer?, statement: OpaquePointer?
        sqlite3_open(url.path, &other)
        var code = sqlite3_prepare_v2(other, "PRAGMA quick_check(1)", -1, &statement, nil)
        if code == SQLITE_OK { code = sqlite3_step(statement) }
        sqlite3_finalize(statement)
        sqlite3_close(other)
        #expect(code == SQLITE_ERROR)

        #expect(DatabaseLoader.health(ofStoreAt: url) == .notChecked)
    }

    // The unreadable format is still noticed while changes wait in the "-wal" file.
    @Test func anUnreadableSchemaFormatIsDamageWithAChangesFileToo() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appending(path: "a.store"), url = folder.appending(path: "default.store")
        let changesFile = URL(filePath: url.path + "-wal")
        let container = try fill(source, count: 40)
        _ = rows(source, "PRAGMA wal_checkpoint(TRUNCATE)")
        let context = ModelContext(container)
        context.insert(ShoppingItem(name: "Newest"))
        try context.save()
        var bytes = try Data(contentsOf: source)
        bytes[47] = 5
        try bytes.write(to: url)
        try FileManager.default.copyItem(atPath: source.path + "-wal", toPath: changesFile.path)
        let changes = try Data(contentsOf: changesFile)
        try #require(!changes.isEmpty)

        #expect(DatabaseLoader.health(ofStoreAt: url) == .damaged)
        #expect(try Data(contentsOf: url) == bytes)
        #expect(try Data(contentsOf: changesFile) == changes)
        withExtendedLifetime(container) {}
    }

    // Read failures in the "-wal" file: one, lasting, and lasting until both checks are over.
    @Test func aChangesFileThatFailsToReadIsNeverCalledDamage() throws {
        let folder = try folder()
        defer { FaultyDisk.walFails = { _, _ in false }; reset(); try? FileManager.default.removeItem(at: folder) }
        let source = folder.appending(path: "a.store"), url = folder.appending(path: "default.store")
        let changesFile = URL(filePath: url.path + "-wal")
        let container = try fill(source, count: 20)
        for suffix in ["", "-wal"] {
            try FileManager.default.copyItem(atPath: source.path + suffix, toPath: url.path + suffix)
        }
        let main = try Data(contentsOf: url), changes = try Data(contentsOf: changesFile)
        FaultyDisk.installed
        FaultyDisk.walReads = 0
        #expect(DatabaseLoader.health(ofStoreAt: url, vfs: FaultyDisk.name) == .healthy)
        let total = FaultyDisk.walReads
        try #require(total > 10, "the checks didn't read the changes file")

        var calledDamaged: [String] = []
        for at in [1, 2, 3, total / 4, total / 2, total - 1] {
            for (kind, fails) in [("one", { (read: Int) in read == at }), ("lasting", { read in read >= at }),
                                  ("until both checks are over", { read in read >= at && FaultyDisk.closes < 2 })] {
                FaultyDisk.walReads = 0
                FaultyDisk.closes = 0
                FaultyDisk.walFails = { read, _ in fails(read) }
                let found = DatabaseLoader.health(ofStoreAt: url, vfs: FaultyDisk.name,
                                                  isReadable: { _ in kind != "until both checks are over" || FaultyDisk.closes >= 2 })
                if found == .damaged { calledDamaged.append("\(kind) from read \(at)") }
            }
        }
        #expect(calledDamaged == [])
        #expect(try Data(contentsOf: url) == main)
        #expect(try Data(contentsOf: changesFile) == changes)

        // Once it reads again, the same files open with everything in them.
        FaultyDisk.walFails = { _, _ in false }
        let again = DatabaseLoader.openOrRecover(schema: schema, configuration: ModelConfiguration(url: url))
        #expect(DatabaseLoader.failedStoreURL == nil)
        #expect(try ModelContext(again).fetchCount(FetchDescriptor<GroceryItem>()) == 20)
        withExtendedLifetime(container) {}
    }

    @Test func aLockedDatabaseIsNeverCalledDamage() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "default.store")
        do { withExtendedLifetime(try fill(url, count: 20)) {} }
        var holder: OpaquePointer?
        defer { sqlite3_close(holder) }
        sqlite3_open(url.path, &holder)
        #expect(sqlite3_exec(holder, "PRAGMA locking_mode=EXCLUSIVE; BEGIN EXCLUSIVE; DELETE FROM ZSHOPPINGITEM", nil, nil, nil) == SQLITE_OK)

        #expect(DatabaseLoader.health(ofStoreAt: url) == .notChecked)

        #expect(sqlite3_exec(holder, "ROLLBACK", nil, nil, nil) == SQLITE_OK)
        sqlite3_close(holder)
        holder = nil
        #expect(DatabaseLoader.health(ofStoreAt: url) == .healthy)
    }

    // Cut off in the middle of a write, a database in the older "-journal" mode is inconsistent
    // until the next open rolls that write back. It isn't damaged.
    @Test func anUnfinishedWriteWaitingToBeRolledBackIsNotDamage() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appending(path: "a.store"), url = folder.appending(path: "default.store")
        var database: OpaquePointer?
        sqlite3_open(source.path, &database)
        defer { sqlite3_close(database) }
        #expect(sqlite3_exec(database, """
            PRAGMA journal_mode=DELETE; PRAGMA cache_size=10; PRAGMA cache_spill=1;
            CREATE TABLE t(a INTEGER PRIMARY KEY, b TEXT); CREATE INDEX i ON t(b);
            WITH RECURSIVE n(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM n WHERE x < 5000)
            INSERT INTO t SELECT x, hex(x * 7919 % 5000) || hex(zeroblob(40)) FROM n;
            BEGIN; UPDATE t SET b = b || hex(zeroblob(200));
            """, nil, nil, nil) == SQLITE_OK)
        for suffix in ["", "-journal"] {
            try FileManager.default.copyItem(atPath: source.path + suffix, toPath: url.path + suffix)
        }
        let main = try Data(contentsOf: url)

        #expect(DatabaseLoader.health(ofStoreAt: url) != .damaged)
        #expect(try Data(contentsOf: url) == main)
        #expect(FileManager.default.fileExists(atPath: url.path + "-journal"))
        // Opened normally, it rolls the write back and is sound.
        #expect(rows(url, "PRAGMA quick_check") == ["ok"])
    }

    @Test func aDiskThatFailsToReadIsNeverCalledDamage() throws {
        let folder = try folder()
        defer { FaultyDisk.fails = { _, _ in false }; try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "default.store")
        let container = try fill(url, count: 100)
        _ = rows(url, "PRAGMA wal_checkpoint(TRUNCATE)")
        let before = try Data(contentsOf: url)
        FaultyDisk.installed
        func damaged() -> Bool { DatabaseLoader.health(ofStoreAt: url, vfs: FaultyDisk.name) == .damaged }

        FaultyDisk.reads = 0
        #expect(!damaged())
        let total = FaultyDisk.reads
        try #require(total > 10)

        var single: [Int] = [], lasting: [Int] = []
        for at in [1, 2, 5, total / 4, total / 2, total - 1] {
            FaultyDisk.reads = 0
            FaultyDisk.fails = { read, _ in read == at }
            if damaged() { single.append(at) }
            FaultyDisk.reads = 0
            FaultyDisk.fails = { read, _ in read >= at }
            if damaged() { lasting.append(at) }
        }
        #expect(single == [], "one failed read, at these reads, was called damage")
        #expect(lasting == [], "reads failing from here on were called damage")
        #expect(try Data(contentsOf: url) == before)
        withExtendedLifetime(container) {}
    }

    // A bad spot on the disk fails the same way every time, so asking twice isn't proof.
    @Test func aSpotThatNeverReadsIsUnconfirmedAndOffersNoFreshStart() throws {
        let folder = try folder()
        defer { FaultyDisk.fails = { _, _ in false }; reset(); try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "default.store")
        let container = try fill(url, count: 100)
        _ = rows(url, "PRAGMA wal_checkpoint(TRUNCATE)")
        let page = try #require(Int64(rows(url, "PRAGMA page_size").first ?? ""))
        let root = try #require(Int64(rows(url, "SELECT rootpage FROM sqlite_master WHERE name='ZGROCERYITEM'").first ?? ""))
        FaultyDisk.installed
        FaultyDisk.fails = { _, offset in offset == (root - 1) * page }

        let found = DatabaseLoader.health(ofStoreAt: url, vfs: FaultyDisk.name, isReadable: { _ in false })
        #expect(found == .unconfirmed)

        _ = DatabaseLoader.openOrRecover(schema: schema, configuration: ModelConfiguration(url: url),
                                         health: { _ in found })
        #expect(DatabaseLoader.failedStoreURL == url)
        #expect(DatabaseLoader.problem == .other)
        #expect(!DatabaseLoader.problem.offersFreshStart)

        // Once the disk reads again, the same file opens with everything in it.
        let again = DatabaseLoader.openOrRecover(schema: schema, configuration: ModelConfiguration(url: url))
        #expect(DatabaseLoader.failedStoreURL == nil)
        let count = try ModelContext(again).fetchCount(FetchDescriptor<GroceryItem>())
        #expect(count == 100)
        withExtendedLifetime(container) {}
    }

    // The disk can't read one page from the start until just after the second check, then
    // recovers. Both checks report the same thing. Tried at every page in turn.
    @Test func anOutageThatOutlastsBothChecksIsNeverCalledDamage() throws {
        let folder = try folder()
        defer { FaultyDisk.fails = { _, _ in false }; try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "default.store")
        let container = try fill(url, count: 60)
        _ = rows(url, "PRAGMA wal_checkpoint(TRUNCATE)")
        let page = try #require(Int64(rows(url, "PRAGMA page_size").first ?? ""))
        let pages = try #require(Int64(rows(url, "PRAGMA page_count").first ?? ""))
        FaultyDisk.installed

        var calledDamaged: [Int64] = []
        for number in 0..<pages {
            FaultyDisk.closes = 0
            FaultyDisk.fails = { _, offset in FaultyDisk.closes < 2 && offset == number * page }
            let found = DatabaseLoader.health(ofStoreAt: url, vfs: FaultyDisk.name,
                                              isReadable: { _ in FaultyDisk.closes >= 2 })
            if found == .damaged { calledDamaged.append(number + 1) }
        }
        #expect(calledDamaged == [], "pages of \(pages)")
        withExtendedLifetime(container) {}
    }

    @Test func aFileThatCannotBeReadToTheEndIsNotReadable() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "default.store")
        #expect(!DatabaseLoader.readsCompletely(url), "no file")
        try Data(repeating: 1, count: 3_000_000).write(to: url)
        #expect(DatabaseLoader.readsCompletely(url))
        // A folder where the "-wal" file belongs opens, but can't be read.
        try FileManager.default.createDirectory(atPath: url.path + "-wal", withIntermediateDirectories: false)
        #expect(!DatabaseLoader.readsCompletely(url))
    }

    // The newest changes of a running app sit in the "-wal" file next to the database.
    @Test func aHealthyFileWithUnmergedChangesIsNotFlaggedOrChanged() throws {
        let folder = try folder()
        defer { reset(); try? FileManager.default.removeItem(at: folder) }
        let source = folder.appending(path: "a.store"), copy = folder.appending(path: "default.store")
        let container = try fill(source, count: 20)
        for suffix in ["", "-wal"] {
            try FileManager.default.copyItem(atPath: source.path + suffix, toPath: copy.path + suffix)
        }
        let main = try Data(contentsOf: copy), changes = try Data(contentsOf: URL(filePath: copy.path + "-wal"))
        #expect(!changes.isEmpty)

        // The check itself writes nothing.
        #expect(DatabaseLoader.health(ofStoreAt: copy) == .healthy)
        #expect(try Data(contentsOf: copy) == main)
        #expect(try Data(contentsOf: URL(filePath: copy.path + "-wal")) == changes)

        _ = DatabaseLoader.openOrRecover(schema: schema, configuration: ModelConfiguration(url: copy))

        #expect(DatabaseLoader.failedStoreURL == nil)
        withExtendedLifetime(container) {}
    }

    // A folder where the file should be can't be opened, but nothing says it is damaged.
    @Test(arguments: [(0, DatabaseLoader.Problem.storageFull), (5_000_000_000, .other)])
    func aDatabaseThatWontOpenIsPutDownToAFullPhoneOnlyWhenItIsFull(free: Int, expected: DatabaseLoader.Problem) throws {
        let folder = try folder()
        defer { reset(); try? FileManager.default.removeItem(at: folder) }

        _ = DatabaseLoader.openOrRecover(schema: schema, configuration: ModelConfiguration(url: folder),
                                         freeBytes: { _ in free })

        #expect(DatabaseLoader.failedStoreURL == folder)
        #expect(DatabaseLoader.problem == expected)
        #expect(!DatabaseLoader.problem.offersFreshStart)
    }

    @Test func aMissingOrEmptyFileIsNotDamage() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "default.store")
        #expect(DatabaseLoader.health(ofStoreAt: url) != .damaged)
        try Data().write(to: url)
        #expect(DatabaseLoader.health(ofStoreAt: url) != .damaged)
    }

    // The room left on the real volume is readable.
    @Test func freeSpaceCanBeRead() {
        #expect((DatabaseLoader.freeBytes(near: URL.temporaryDirectory.appending(path: "x")) ?? 0) > 0)
    }

    @Test func anOlderDatabaseStillUpgrades() throws {
        let folder = try folder()
        defer { reset(); try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "default.store")
        do {
            let old = try ModelContainer(for: Schema(versionedSchema: SchemaV1.self),
                                         configurations: ModelConfiguration(url: url))
            let context = ModelContext(old)
            context.insert(SchemaV1.GroceryItem(name: "Eggs"))
            try context.save()
        }

        #expect(DatabaseLoader.health(ofStoreAt: url) == .healthy, "an old store is not damaged")
        let opened = DatabaseLoader.openOrRecover(schema: schema, configuration: ModelConfiguration(url: url))

        #expect(DatabaseLoader.failedStoreURL == nil)
        let items = try ModelContext(opened).fetchCount(FetchDescriptor<GroceryItem>())
        #expect(items == 1)
    }
}

// A really full volume. Runs only when pointed at a small disk image (never a real disk):
// TEST_RUNNER_PP_SMALL_DISK=<mount point> with xcodebuild.
private let smallDisk = ProcessInfo.processInfo.environment["PP_SMALL_DISK"]

@MainActor @Suite(.serialized, .enabled(if: smallDisk != nil)) struct DatabaseFullDiskTests {
    @Test(arguments: [false, true]) func aHealthyKitchenOnAFullDiskIsNotCalledDamaged(leftWithChangesFile: Bool) throws {
        let root = URL(filePath: smallDisk ?? "/")
        let size = try root.resourceValues(forKeys: [.volumeTotalCapacityKey]).volumeTotalCapacity ?? .max
        try #require(size < 100_000_000, "Refusing to fill a disk this large")
        let folder = root.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let schema = Schema(versionedSchema: CurrentSchema.self)
        defer {
            _ = DatabaseLoader.openOrRecover(schema: schema, configuration: ModelConfiguration(isStoredInMemoryOnly: true))
            try? FileManager.default.removeItem(at: folder)
        }
        let made = folder.appending(path: "a.store"), url = folder.appending(path: "default.store")
        let writer = try ModelContainer(for: schema, configurations: ModelConfiguration(url: made))
        let context = ModelContext(writer)
        for index in 0..<50 { context.insert(GroceryItem(name: "Food \(index)")) }
        try context.save()
        // The copy is what a relaunch finds: nothing else holds it open.
        if !leftWithChangesFile {
            var database: OpaquePointer?
            sqlite3_open(made.path, &database)
            sqlite3_exec(database, "PRAGMA wal_checkpoint(TRUNCATE)", nil, nil, nil)
            sqlite3_close(database)
        }
        for suffix in leftWithChangesFile ? ["", "-wal"] : [""] {
            try FileManager.default.copyItem(atPath: made.path + suffix, toPath: url.path + suffix)
        }
        let before = try Data(contentsOf: url)

        let filler = folder.appending(path: "filler")
        FileManager.default.createFile(atPath: filler.path, contents: nil)
        let handle = try FileHandle(forWritingTo: filler)
        for chunk in [1_000_000, 65_536, 4096, 512, 1] {
            while (try? handle.write(contentsOf: Data(repeating: 1, count: chunk))) != nil {}
        }
        try handle.close()

        let full = DatabaseLoader.openOrRecover(schema: schema, configuration: ModelConfiguration(url: url))
        let wasRefused = DatabaseLoader.failedStoreURL != nil
        if wasRefused {
            #expect(DatabaseLoader.problem == .storageFull)
            #expect(!DatabaseLoader.problem.offersFreshStart)
        }
        print("PP full disk, changes file \(leftWithChangesFile): refused \(wasRefused)")
        #expect(try Data(contentsOf: url) == before)

        try FileManager.default.removeItem(at: filler)
        let again = DatabaseLoader.openOrRecover(schema: schema, configuration: ModelConfiguration(url: url))
        #expect(DatabaseLoader.failedStoreURL == nil)
        let count = try ModelContext(again).fetchCount(FetchDescriptor<GroceryItem>())
        #expect(count == 50)
        withExtendedLifetime((writer, full)) {}
    }

    // A photo that doesn't fit must be reported as not saved, and be saved once there is room.
    @Test func aPhotoThatDoesNotFitIsReportedAndSavedLater() throws {
        let root = URL(filePath: smallDisk ?? "/")
        let size = try root.resourceValues(forKeys: [.volumeTotalCapacityKey]).volumeTotalCapacity ?? .max
        try #require(size < 100_000_000, "Refusing to fill a disk this large")
        let folder = root.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "default.store")
        let schema = Schema(versionedSchema: CurrentSchema.self)
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(url: url))
        let context = ModelContext(container)
        context.autosaveEnabled = false
        // A running app has already read its kitchen. Core Data aborts, uncatchably, if its very
        // first read happens with no room left.
        _ = try context.fetchCount(FetchDescriptor<Product>())

        let filler = folder.appending(path: "filler")
        FileManager.default.createFile(atPath: filler.path, contents: nil)
        let handle = try FileHandle(forWritingTo: filler)
        for chunk in [1_000_000, 65_536, 4096, 512, 1] {
            while (try? handle.write(contentsOf: Data(repeating: 1, count: chunk))) != nil {}
        }
        try handle.close()

        let photo = Data((0..<ProductPhoto.maximumBytes).map { UInt8(truncatingIfNeeded: $0) })
        let product = Product(name: "Jam", category: .other)
        product.photoData = photo
        context.insert(product)
        let saver = ChangeSaver()
        #expect(!saver.save(context), "a save on a full disk claimed to work")
        #expect(saver.hasUnsavedFailure && saver.needsAlert)

        try FileManager.default.removeItem(at: filler)
        #expect(saver.save(context))
        let saved = try ModelContext(container).fetch(FetchDescriptor<Product>())
        #expect(saved.count == 1 && saved.first?.photoData == photo)
    }
}
