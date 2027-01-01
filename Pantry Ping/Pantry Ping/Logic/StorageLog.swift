//
//  StorageLog.swift
//  Pantry Ping
//

import OSLog

// Why saving or opening failed, for diagnosis. Error domain and code only: never food names,
// photos, keys or file paths.
nonisolated let storageLog = Logger(subsystem: "PantryPing", category: "storage")

nonisolated func logStorageFailure(_ what: String, _ error: Error? = nil) {
    let detail = (error as NSError?).map { "\($0.domain) \($0.code)" } ?? "-"
    storageLog.error("\(what, privacy: .public): \(detail, privacy: .public)")
}
