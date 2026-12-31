//
//  AppMode.swift
//  Pantry Ping
//

import Foundation

// How Pantry Ping presents the same kitchen. One preference over one database: switching
// never adds, deletes, or rewrites food, uses, meals, or nutrition — it only changes what's
// shown and how amounts are entered. Raw values are saved, so they must never be renamed.
enum AppMode: String, CaseIterable, Identifiable {
    // Simple inventory: quick "Half" / "Most" estimates, no calories or Food Log.
    case casual
    // Exact amounts, calories and macros, and the Food Log.
    case fitness

    static let storageKey = "appMode"
    // Installs from before modes existed keep the full experience they already had.
    static let defaultForExistingInstalls = AppMode.fitness

    var id: String { rawValue }

    var title: String {
        switch self {
        case .casual: "Casual"
        case .fitness: "Fitness"
        }
    }

    var subtitle: String {
        switch self {
        case .casual: "Know what you have and what to use next. Quick estimates like “Used half” — no calories or grams needed."
        case .fitness: "Exact amounts in grams, ounces, or servings, with calories, protein, carbs, fat, and a daily Food Log."
        }
    }

    var systemImage: String {
        switch self {
        case .casual: "leaf.fill"
        case .fitness: "figure.run"
        }
    }

    // Calories and macros appear only in Fitness Mode. They stay saved either way.
    var showsNutrition: Bool { self == .fitness }
}

// A quick estimate of how much was used, as a share of what's LEFT (not of the original
// package): "Half" of the 280 g left is 140 g. Defined here once so every screen agrees.
enum QuickAmount: String, CaseIterable, Identifiable {
    case little, half, most, all

    var id: String { rawValue }

    var title: String {
        switch self {
        case .little: "A little"
        case .half: "Half"
        case .most: "Most"
        case .all: "All of it"
        }
    }

    var fractionOfRemaining: Double {
        switch self {
        case .little: 0.25
        case .half: 0.5
        case .most: 0.75
        case .all: 1
        }
    }
}

extension GroceryItem {
    // The amount a quick estimate stands for, in this package's milli-units. "All" is exactly
    // what's left; the others round to the nearest milli-unit and are never zero.
    func milli(for estimate: QuickAmount) -> Int {
        guard remainingAmountMilli > 0 else { return 0 }
        if estimate == .all { return remainingAmountMilli }
        let share = Int((Double(remainingAmountMilli) * estimate.fractionOfRemaining).rounded())
        return min(max(share, 1), remainingAmountMilli)
    }
}
