//
//  Quantity.swift
//  Pantry Ping
//

import Foundation

// Amounts are stored as whole numbers of thousandths of a base unit ("milli-units"):
// 310 g is stored as 310_000. Adding and subtracting whole numbers is exact, so using
// 31 g ten times from a 310 g box lands on exactly 0 — no drifting 0.0000001 leftovers.
// Rounding happens only when an amount is turned into text.
enum Quantity {
    static let scale = 1000.0

    // Anything this large is a typo, and converting it to Int would crash.
    static let maximumValue = 1e12

    // Returns 0 for values that aren't usable (infinite, NaN, or absurdly large);
    // callers already treat 0 as "invalid amount".
    static func milli(_ value: Double) -> Int {
        guard value.isFinite, abs(value) < maximumValue else { return 0 }
        return Int((value * scale).rounded())
    }

    // Milli-units for an amount above zero, or an error when it can't be recorded. `milli`
    // gives 0 for one that's too small or too large, and 0 must never stand for real food.
    static func recordable(_ base: Double) throws -> Int {
        let milli = milli(base)
        guard milli > 0 else { throw base < 1 ? InventoryError.tooSmall : .tooLarge }
        return milli
    }

    // Converting "1 portion" of a 3-portion meal gives 333.333…, so three portions would
    // leave 0.001 behind forever. An amount within a hair of what's left means "the rest".
    // The tolerance grows with the amount (0.05%, at least 0.005 units), so typing the rounded
    // amount a screen shows also means the rest.
    // Every use is also rounded by up to half a milli-unit, and those errors add up: the 48th
    // 1-oz serving of a 3-lb bag is 28.350 g, but only 28.327 g is left. So `uses`, the number
    // already taken out, widens it by half a milli-unit each. That part never passes a quarter
    // of the amount, so after hundreds of uses a small one still isn't taken for the rest.
    // It's only for units that round (see `rounds`): 0.08 of the last 0.10 servings is exact, so
    // the other 0.02 is real food. `unitSize` is the typed unit in base units (28.3495 for oz).
    // Check that `milli` is more than 0 first: rounded to nothing, it isn't "the rest".
    static func snapped(_ milli: Int, toRemaining remaining: Int, uses: Int, unitSize: Double) -> Int {
        // Nothing is left, so there is no "rest" for it to be.
        guard remaining > 0 else { return milli }
        // The package size and this amount are rounded too, hence the 2.
        let drift = rounds(unitSize) ? min((uses + 2) / 2, milli / 4) : 0
        let tolerance = max(5, milli / 2000, drift)
        return abs(milli - remaining) <= tolerance ? remaining : milli
    }

    // Whether amounts in a unit of this size can get rounded when stored. Whole base units (a gram,
    // a 2-piece serving) don't; an ounce does, and so does an eighth of a 28.5 g serving.
    // It asks about the unit, not the amount: half a 28.35 g serving happens to be exact, but the
    // quarter servings taken before it weren't.
    private static func rounds(_ unitSize: Double) -> Bool {
        abs(unitSize - unitSize.rounded()) > 1e-6
    }

    static func value(_ milli: Int) -> Double {
        Double(milli) / scale
    }

    // "279", "4.5", "0.33" — trailing zeros dropped.
    static func number(_ value: Double, maxFractionDigits: Int) -> String {
        value.formatted(.number.precision(.fractionLength(0...maxFractionDigits)))
    }

    // "279 g", "4.5 servings", "1.5 cups"
    static func text(_ value: Double, unit: MeasureUnit) -> String {
        let digits: Int
        switch unit.dimension {
        case .mass, .volume: digits = 1
        case .count, .serving, .portion: digits = 2
        }
        // The label goes with the number shown: 1.003 reads "1 portion", not "1 portions".
        let shown = (value * pow(10, Double(digits))).rounded(.toNearestOrEven) / pow(10, Double(digits))
        return "\(number(value, maxFractionDigits: digits)) \(unit.label(for: shown))"
    }
}

// Converts what a person types (e.g. "31 g" or "0.5 servings") into a package's base unit.
// It only ever uses standard unit definitions and the product's own serving size.
// When no conversion is known it returns nil — it never guesses.
struct QuantityConverter {
    // The unit the package's amounts are stored in: g, ml, piece, serving, or portion.
    let baseUnit: MeasureUnit
    // One serving, as printed on the label (optional).
    let servingSize: Double?
    let servingUnit: MeasureUnit?

    // How many base units make one serving, when the label tells us.
    var baseUnitsPerServing: Double? {
        if baseUnit == .serving { return 1 }
        guard let servingSize, let servingUnit, servingSize > 0,
              servingUnit.dimension == baseUnit.dimension else { return nil }
        return servingSize * servingUnit.factorToBase / baseUnit.factorToBase
    }

    // `value` in `unit`, expressed in the base unit — or nil if there's no known conversion.
    func toBase(_ value: Double, from unit: MeasureUnit) -> Double? {
        if unit == baseUnit {
            return value
        }
        // Same kind of unit (e.g. oz → g): a fixed, standard conversion.
        if unit.dimension == baseUnit.dimension {
            return value * unit.factorToBase / baseUnit.factorToBase
        }
        // Servings → grams (or ml, pieces) using the label's serving size.
        if unit == .serving, let perServing = baseUnitsPerServing {
            return value * perServing
        }
        // Grams → servings, for a package counted in servings whose product has a serving size.
        if baseUnit == .serving, let servingSize, let servingUnit, servingSize > 0,
           unit.dimension == servingUnit.dimension {
            return value * unit.factorToBase / (servingSize * servingUnit.factorToBase)
        }
        return nil
    }

    // An amount in the base unit, expressed as servings — or nil if unknown.
    func servings(fromBase value: Double) -> Double? {
        guard let perServing = baseUnitsPerServing else { return nil }
        return value / perServing
    }

    // The units someone can type an amount in for this package, most natural first.
    var enterableUnits: [MeasureUnit] {
        var units: [MeasureUnit] = []
        if baseUnitsPerServing != nil {
            units.append(.serving)
        }
        switch baseUnit.dimension {
        case .mass, .volume, .count:
            units += baseUnit.sameDimensionUnits
        case .serving:
            if let servingUnit, servingSize != nil {
                units += servingUnit.sameDimensionUnits
            }
        case .portion:
            units.append(.portion)
        }
        // Remove duplicates while keeping order.
        var seen = Set<MeasureUnit>()
        return units.filter { seen.insert($0).inserted }
    }

    // "279 g · 4.5 servings" — the base amount, plus servings when they're known and different.
    func text(forBase value: Double) -> String {
        let base = Quantity.text(value, unit: baseUnit)
        guard baseUnit != .serving, let servings = servings(fromBase: value) else { return base }
        return "\(base) · \(Quantity.text(servings, unit: .serving))"
    }
}
