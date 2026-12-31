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
            let after = try Data(contentsOf: copy)
            #expect(after == bytes, "\(one.name): the file changed")
        }
        withExtendedLifetime(container) {}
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
        #expect(!DatabaseLoader.isDamaged(storeAt: copy))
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
        #expect(DatabaseLoader.problem.offersFreshStart == (expected != .storageFull))
    }

    @Test func aMissingOrEmptyFileIsNotDamage() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "default.store")
        #expect(!DatabaseLoader.isDamaged(storeAt: url))
        try Data().write(to: url)
        #expect(!DatabaseLoader.isDamaged(storeAt: url))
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
}
