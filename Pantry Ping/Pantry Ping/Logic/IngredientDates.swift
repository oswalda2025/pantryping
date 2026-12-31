//
//  IngredientDates.swift
//  Pantry Ping
//

import SwiftUI

// What a meal's ingredients say about its use-by date. Cooking doesn't make spoiled food safe,
// so food past its date is pointed out, and the leftovers suggestion (which assumes
// fresh ingredients) is withheld when one of them is the risky kind: leftovers, thawed food,
// or raw meat. That's the same rule as the Cook button on an item's own screen.
// It goes by the item's current date: once the item is deleted or gets a new date, a saved meal
// no longer knows that it was past its date.
struct IngredientDates: Equatable {
    private(set) var hasPastDate = false
    private(set) var riskyCount = 0

    init() {}

    // Judged on the day it was cooked: food that has passed its date since then was still fine.
    init(_ ingredients: [IngredientDraft], cookedOn day: Date) {
        let packages = ingredients.compactMap(\.package)
        hasPastDate = packages.contains { $0.expirationStatus(now: day) == .expired }
        riskyCount = packages.filter { $0.suggestion(for: .cooked, now: day) == nil }.count
    }

    var allowsSuggestion: Bool { riskyCount == 0 }

    // nil when no ingredient was past its date. `showsSuggestedDate` is true when a date that was
    // suggested and saved earlier is still on the form. It isn't taken off just by opening the
    // form, because then saving any other change would silently lose it (and its reminders).
    func warning(hasSuggestion: Bool, showsSuggestedDate: Bool = false) -> String? {
        guard hasPastDate else { return nil }
        let warning = "Some ingredients were past their date. \(StorageGuidance.cookingWarning)"
        if !allowsSuggestion && showsSuggestedDate {
            return warning + " The suggested date below assumes fresh ingredients, so don't rely on it."
        }
        if !allowsSuggestion { return warning + " Because of that, no date is suggested for this meal." }
        return hasSuggestion ? warning + " This suggestion assumes fresh ingredients." : warning
    }
}

extension View {
    // Takes a suggested date off the meal form when a risky ingredient is added after it was
    // applied. Belongs on the whole form: rows that are scrolled off screen don't notice changes.
    // A date the user picked is theirs, so it stays.
    func removesSuggestedDate(ifRisky dates: IngredientDates, hasDate: Binding<Bool>,
                              source: Binding<ExpirationSource>) -> some View {
        onChange(of: dates.riskyCount) {
            guard !dates.allowsSuggestion, source.wrappedValue == .suggested else { return }
            source.wrappedValue = .entered
            withAnimation { hasDate.wrappedValue = false }
        }
    }
}
