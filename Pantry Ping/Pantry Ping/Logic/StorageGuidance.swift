//
//  StorageGuidance.swift
//  Pantry Ping
//

import Foundation

// A suggested use-by timeline from general guidance. It is only applied when the user
// taps "Use suggestion", and the resulting date stays labeled "suggested" everywhere.
struct StorageSuggestion: Equatable {
    let days: Int
    let message: String
    let source: String

    func date(from start: Date, calendar: Calendar = .current) -> Date {
        CalendarDay.noon(calendar.date(byAdding: .day, value: days, to: start) ?? start, calendar: calendar)
    }
}

// Deliberately tiny: suggestions exist only where USDA publishes a clear, general rule,
// and each uses the conservative (shortest) end of the range. Everything else relies on the
// dates the user enters.
enum StorageGuidance {
    static let source = "USDA FSIS"

    // Shown beside every suggested date.
    static let caveat = "General guidance for food kept at 40°F (4°C) or below, not a safety guarantee. When in doubt, throw it out."

    static let cookingWarning = "Cooking doesn't make spoiled food safe."

    static let freezerNote = "Food kept frozen at 0°F (−18°C) the whole time stays safe, but quality declines over time."

    // Shown on the edit form when a new storage location also changes the food's state, so
    // the change is never a surprise. `datePassed`: its use-by date passed before freezing.
    static func moveNote(for newState: FoodState, from oldState: FoodState, to location: StorageLocation,
                         hasDate: Bool, datePassed: Bool) -> String {
        var parts: [String]
        if newState == .frozen {
            parts = ["Will be marked Frozen."]
            if datePassed {
                parts.append("Its date has passed, and freezing doesn't reset it.")
            } else {
                parts.append(hasDate ? "The old use-by date is turned off; add one for best quality if you like."
                                     : "Add a date for best quality if you like.")
            }
            if oldState == .thawed { parts.append("Only refreeze food that was thawed in the fridge.") }
        } else {
            parts = ["Will be marked Thawed."]
            if location == .pantry {
                parts.append("Food that needs refrigeration shouldn't be thawed or kept in the pantry.")
            }
            if datePassed {
                parts.append("Its date had passed before it was frozen, and freezing doesn't reset it.")
            } else {
                parts.append(hasDate ? "The old date is turned off; set a new use-by date." : "Set a use-by date.")
            }
        }
        return parts.joined(separator: " ")
    }

    // The same for a saved meal. Meals have no food state and don't record when they were
    // frozen, so a passed date is never assumed to be only about quality.
    static func mealMoveNote(to location: StorageLocation, hasDate: Bool, datePassed: Bool, isSuggested: Bool) -> String? {
        var parts: [String] = []
        if location == .pantry {
            parts.append("Cooked meals that need refrigeration shouldn't be kept in the pantry.")
        }
        if datePassed {
            parts.append(location == .freezer ? "Its date has passed, and freezing doesn't reset it."
                : isSuggested ? "Its date had passed before it was frozen, and freezing doesn't reset it."
                : "Its date has passed. If that was before it was frozen, freezing doesn't reset it, so throw it out. If it was a best-quality date, set a new use-by date.")
        } else {
            if hasDate { parts.append("The old use-by date is turned off.") }
            if location == .fridge {
                parts.append("Thawed leftovers generally keep 3–4 days in the fridge, so set a new use-by date.")
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    private static let leftovers = StorageSuggestion(
        days: 3,
        message: "Cooked leftovers generally keep 3–4 days in the fridge. Suggested: 3 days.",
        source: source
    )

    // Suggestion when an item moves into `newState`, or nil when there's no general rule.
    // Freezing never gets one: frozen food's limit is quality, not a date.
    static func suggestion(for newState: FoodState, category: GroceryCategory) -> StorageSuggestion? {
        switch newState {
        case .cooked:
            return leftovers
        case .thawed where category == .meatSeafood:
            return StorageSuggestion(
                days: 1,
                message: "Thawed in the fridge, ground meat, poultry, and seafood generally keep 1–2 days. Suggested: 1 day. Thawed in cold water or the microwave? Cook it right away.",
                source: source
            )
        default:
            return nil
        }
    }

    // Meal-prep batches follow the leftovers rule when refrigerated.
    static func suggestion(forPreparedMealIn storage: StorageLocation) -> StorageSuggestion? {
        storage == .fridge ? leftovers : nil
    }
}
