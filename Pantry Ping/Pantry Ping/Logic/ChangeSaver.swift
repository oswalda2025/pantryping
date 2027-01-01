//
//  ChangeSaver.swift
//  Pantry Ping
//

import SwiftData
import UIKit

// The one place Pantry Ping saves to its database, so a save that fails (usually because the
// iPhone is out of storage) is always noticed and the user is told.
//
// SwiftData's own autosave is turned off: it hides failures, and it retries by itself, which
// can store new items twice (see `save`).
@MainActor
final class ChangeSaver {
    static let shared = ChangeSaver()

    // True from the first failed save until one works. The unsaved changes stay in memory.
    private(set) var hasUnsavedFailure = false
    // How many times saving has started working again. The flag above can go on and off within
    // one screen update; a count can't be missed.
    private(set) var recoveries = 0
    // True while the user still has to be told about a failure.
    private(set) var needsAlert = false
    private var lastAttempt = Date.distantPast
    private var needsDiscardedFetch = false
    private weak var alert: UIAlertController?

    // After a failure, automatic saves wait this long before trying again.
    static let retryDelay: TimeInterval = 60

    // Saves pending changes. Returns false if that failed.
    // Changes are never rolled back: they stay in memory, so trying again can still save them.
    @discardableResult
    func save(_ context: ModelContext, now: Date = .now) -> Bool {
        guard context.hasChanges else {
            noteSuccess()
            return true
        }
        lastAttempt = now
        do {
            // Don't remove this count. After a failed save, saving again stores every new item
            // twice unless the database is read in between. `FailedSaveTests` checks it.
            _ = try context.fetchCount(FetchDescriptor<GroceryItem>())
            try context.save()
            noteSuccess()
            return true
        } catch {
            if !hasUnsavedFailure { logStorageFailure("save failed", error) }
            // Alert once per run of failures, not on every quiet retry.
            if !hasUnsavedFailure { needsAlert = true }
            hasUnsavedFailure = true
            needsDiscardedFetch = true
            discardFirstFetch(context)
            return false
        }
    }

    private func noteSuccess() {
        if hasUnsavedFailure { recoveries += 1 }
        hasUnsavedFailure = false
        needsAlert = false
    }

    // The first fetch after a failed save lists each new item twice. This does that fetch and
    // drops the result, so a screen doesn't show it. If even reading fails, the next automatic
    // check tries again.
    private func discardFirstFetch(_ context: ModelContext) {
        guard needsDiscardedFetch else { return }
        var first = FetchDescriptor<GroceryItem>()
        first.fetchLimit = 1
        if (try? context.fetch(first)) != nil { needsDiscardedFetch = false }
    }

    // Called about once a second while the app is open, so every change on every screen is covered.
    func saveAutomatically(_ context: ModelContext, now: Date = .now) {
        // SwiftUI could turn autosave back on; this must stay the only thing that saves.
        if context.autosaveEnabled { context.autosaveEnabled = false }
        discardFirstFetch(context)
        if hasUnsavedFailure && now.timeIntervalSince(lastAttempt) < Self.retryDelay { return }
        save(context, now: now)
    }

    // "Not Now": stay quiet until a save works, or until the user comes back to the app.
    func alertDismissed() { needsAlert = false }

    // Coming back to the app is a good moment to try again, and to say so if it still fails.
    func retryAfterReturning(_ context: ModelContext, now: Date = .now) {
        guard hasUnsavedFailure else { return }
        if !save(context, now: now) { needsAlert = true }
    }

    // Shows the alert on top of whatever is open. A SwiftUI `.alert` on the main screen can't
    // appear over a sheet, and most changes are made in sheets. If another alert or an
    // animation is in the way, the next call tries again.
    func showAlertIfNeeded(for context: ModelContext) {
        guard needsAlert, alert?.presentingViewController == nil,
              let window = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive })?.keyWindow,
              var top = window.rootViewController else { return }
        while let presented = top.presentedViewController { top = presented }
        guard !top.isBeingPresented, !top.isBeingDismissed, !(top is UIAlertController) else { return }

        let alert = UIAlertController(
            title: "Changes Not Saved",
            message: "Pantry Ping couldn't save your latest changes. Your iPhone may be out of storage. Free up some space, but don't close Pantry Ping, or those changes will be lost.",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Try Again", style: .default) { [weak self] _ in
            guard let self else { return }
            needsAlert = false
            if !save(context) { needsAlert = true }
        })
        alert.addAction(UIAlertAction(title: "Not Now", style: .cancel) { [weak self] _ in
            self?.alertDismissed()
        })
        self.alert = alert
        top.present(alert, animated: true)
    }
}
