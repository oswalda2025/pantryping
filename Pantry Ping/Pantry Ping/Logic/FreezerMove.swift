//
//  FreezerMove.swift
//  Pantry Ping
//

import Foundation

// Changing where food is stored can also change what happened to it: food put in the freezer
// is frozen, and food taken out is thawing. These rules keep the Edit screens in step with the
// Freeze and Thaw buttons.
extension GroceryItem {
    // The food-state change that moving to `location` means, or nil when it's only a move.
    func stateChange(movingTo location: StorageLocation) -> FoodState? {
        switch (storageLocation == .freezer, location == .freezer) {
        case (false, true): foodState == .frozen ? nil : .frozen
        case (true, false): .thawed
        default: nil
        }
    }

    // Food in the freezer that was never marked Frozen was either bought frozen or put in the
    // wrong place by mistake. Only the user knows which.
    var isInFreezerWithoutBeingFrozen: Bool {
        storageLocation == .freezer && foodState != .frozen
    }

    // True when the use-by date had already passed before the food was frozen. Freezing doesn't
    // reset food, so that date still counts. Food added straight to the freezer counts from the
    // day it was added.
    func datePassedBeforeFreezing(calendar: Calendar = .current) -> Bool {
        guard let expirationDate,
              let frozenOn = dateFrozen ?? (storageLocation == .freezer ? dateAdded : nil) else { return false }
        return calendar.startOfDay(for: expirationDate) < calendar.startOfDay(for: frozenOn)
    }

    // Saves the storage location and use-by date from the edit form. The location stays exactly
    // what the user picked (e.g. bread thawed in the pantry).
    // `changesFoodState` is false when the user says the food was never frozen.
    func applyEdit(location: StorageLocation, useByDate: Date?, changesFoodState: Bool = true, on date: Date = .now) {
        // Only touch the date when it actually changed, so an unchanged date keeps its
        // source (e.g. "suggested") and the original package date isn't overwritten.
        let dateChanged = !CalendarDay.isSame(expirationDate, useByDate)
        if changesFoodState, let newState = stateChange(movingTo: location) {
            // A date kept while thawing is one the user chose to keep.
            let source = dateChanged || newState == .thawed ? .entered : expirationSource
            changeFoodState(to: newState, newExpirationDate: useByDate, source: source, location: location, on: date)
            return
        }
        move(to: location, on: date)
        if dateChanged { setUseByDate(useByDate, isCorrection: true) }
    }
}

// The same rules for a saved meal. Meals have no food state, only a place and a date.
extension PreparedMeal {
    func crossesFreezer(movingTo location: StorageLocation) -> Bool {
        (storageLocation == .freezer) != (location == .freezer)
    }

    // Freezing doesn't reset a date that has passed. Meals don't record when they were frozen,
    // so any passed date is kept.
    func keepsDateWhenMoved(now: Date) -> Bool {
        expirationStatus(now: now) == .expired
    }

    // The leftovers suggestion after moving to `location`, and the day it counts from. Leftovers
    // taken out of the freezer count from today, but only when their date shows they were frozen
    // in time. With no date, or one that has passed, thawing must not make them look fresh.
    func suggestion(movingTo location: StorageLocation, now: Date) -> (suggestion: StorageSuggestion, start: Date)? {
        let crosses = crossesFreezer(movingTo: location)
        if crosses && (expirationDate == nil || keepsDateWhenMoved(now: now)) { return nil }
        return StorageGuidance.suggestion(forPreparedMealIn: location).map { ($0, crosses ? now : preparedDate) }
    }
}

// The use-by date in an edit form while the user changes where food is stored. A date from
// before freezing or thawing no longer fits, so it's switched off, visibly and before saving.
// Moving back restores it, and a date the user just picked is never touched.
struct FreezerDateRule {
    // The saved date, as it was when the form opened.
    let savedDate: Date?
    private(set) var isDateTurnedOff = false

    init(savedDate: Date?) { self.savedDate = savedDate }

    // `keepsDate` is true when the date still matters, e.g. it had passed before freezing.
    mutating func update(crossesFreezer: Bool, keepsDate: Bool, hasDate: inout Bool, date: inout Date) {
        guard let savedDate else { return }
        if crossesFreezer {
            guard !isDateTurnedOff, !keepsDate, hasDate, CalendarDay.isSame(date, savedDate) else { return }
            hasDate = false
            isDateTurnedOff = true
        } else if isDateTurnedOff {
            isDateTurnedOff = false
            if !hasDate {
                date = savedDate
                hasDate = true
            }
        }
    }
}
