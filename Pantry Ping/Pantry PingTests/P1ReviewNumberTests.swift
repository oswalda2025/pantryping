//
//  P1ReviewNumberTests.swift
//  Pantry PingTests
//
//  Written by a reviewer who didn't write the number code.
//

import Foundation
import Testing
@testable import Pantry_Ping

struct SeededRandom: RandomNumberGenerator {
    var state: UInt64
    init(_ seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

@MainActor
struct NumberReviewTests {
    private static let every = Locale.availableIdentifiers.sorted().map(Locale.init(identifier:))

    // Field text reads back as the number it shows, in every region iOS knows.
    @Test func fieldTextReadsBackInEveryRegion() {
        var random = SeededRandom(41)
        var bad: [String] = []
        for locale in Self.every {
            for _ in 0..<12 {
                let whole = Int.random(in: 0...5_000_000, using: &random) >> Int.random(in: 0...20, using: &random)
                let thousandths = Int.random(in: 0...999, using: &random)
                let d = Double(whole * 1000 + thousandths) / 1000
                let m = Decimal(whole * 1000 + thousandths) / 1000
                let td = NumberInput.text(d, locale: locale), tm = NumberInput.text(m, locale: locale)
                if NumberInput.double(td, locale: locale) != d { bad.append("D \(locale.identifier) \(d) “\(td)”") }
                if NumberInput.decimal(tm, locale: locale) != m { bad.append("M \(locale.identifier) \(m) “\(tm)”") }
            }
        }
        #expect(bad.isEmpty, "\(bad.count): \(bad.prefix(8))")
        #expect(Self.every.count > 300)
    }

    // What the app or another app displays (grouped, regional digits), pasted into a field:
    // the same number, or refused. Never a different number.
    @Test func pastedDisplayTextIsNeverAnotherNumber() {
        var random = SeededRandom(42)
        var wrong: [String] = []
        for locale in Self.every {
            for value in [1500, 1234.5, 98_765.25, 1_234_567.125, 0.375, 7.125, 100_000, Double(Int.random(in: 1000...9_999_999, using: &random))] {
                for digits in [3...3, 0...3] {
                    let shown = value.formatted(.number.precision(.fractionLength(digits)).locale(locale))
                    switch NumberInput.read(shown, locale: locale) {
                    case .value(let back): if back != value { wrong.append("\(locale.identifier) \(value) “\(shown)” → \(back)") }
                    default: break // Refusing is always safe.
                    }
                }
            }
        }
        #expect(wrong.isEmpty, "\(wrong.count): \(wrong.prefix(10))")
    }

    private func check(_ region: String, _ text: String, _ expected: NumberInput.Reading<Double>) {
        #expect(NumberInput.read(text, locale: Locale(identifier: region)) == expected, "\(region) “\(text)”")
    }

    @Test func otherRegions() {
        for r in ["sv_SE", "pl_PL"] {
            check(r, "2.750", .failure(.ambiguous)); check(r, "2,750", .value(2.75))
            check(r, "2 750", .value(2750)); check(r, "2\u{A0}750,5", .value(2750.5)); check(r, "12 345 678", .value(12_345_678))
        }
        for r in ["es_ES", "pt_BR", "it_IT", "tr_TR", "id_ID"] {
            check(r, "2.750", .value(2750)); check(r, "2,750", .value(2.75)); check(r, "0.750", .value(0.75))
            check(r, "12.345.678", .value(12_345_678)); check(r, "12.345,678", .value(12345.678))
        }
        check("de_CH", "2.750", .value(2.75)); check("de_CH", "2,750", .failure(.ambiguous))
        check("de_CH", "2\u{2019}750.5", .value(2750.5)); check("de_CH", "2'750", .value(2750))
        check("hi_IN", "2,750", .value(2750)); check("hi_IN", "2.750", .value(2.75)); check("hi_IN", "12,34,567.5", .value(1_234_567.5))
        check("hi_IN", "१,२३,४५६", .value(123_456)); check("en_US", "12,34,567", .failure(.notANumber))
        check("fa_IR", "۲٫۷۵۰", .value(2.75)); check("fa_IR", "۲٬۷۵۰", .value(2750)); check("fa_IR", "۲۷۵۰", .value(2750))
        check("en_US", "2.750", .value(2.75)); check("en_US", "2,750", .value(2750))
    }

    @Test func signsSpacesAndPastes() {
        for r in ["en_US", "de_DE", "sv_SE", "pt_BR"] {
            for text in ["- 7", "7-", "+7", "(7)", "–7", "7\t000", "7\n000", "7  000", "70 00", "7 000 00", "7 kg", "~7", "7,", "7e2", "7_000",
                         "7.0.0", "7,0,0", "1.000,000,5", "1,000.000.5", "1 000.000 5", "1'000 000", "7\u{200E}", "7/2", "7:30", "٧/٢", "Ⅶ", "7\u{301}"] {
                let result = NumberInput.read(text, locale: Locale(identifier: r))
                if text == "7," { #expect(result == .value(7)) } else {
                    #expect(result == .failure(.notANumber), "\(r) “\(text)” → \(result)")
                }
            }
            check(r, "-7,5", .value(-7.5)); check(r, "\u{2212}7 000,5", .value(-7000.5)); check(r, "\u{202F}7,5\n", .value(7.5)); check(r, "0007", .value(7))
        }
    }

    @Test func veryLongAndVerySmall() {
        let us = Locale(identifier: "en_US")
        #expect(NumberInput.double("0." + String(repeating: "0", count: 30) + "7") == 7e-31)
        #expect(NumberInput.double(String(repeating: "7", count: 5000)) == nil)
        for value in [0.0004, 0.00012, 7e-9, 3.21e-15] {
            for locale in [us, Locale(identifier: "pt_BR"), Locale(identifier: "fa_IR")] {
                let text = NumberInput.text(value, locale: locale)
                let back = NumberInput.double(text, locale: locale) ?? .nan
                #expect(abs(back - value) <= value * 0.01, "\(value) “\(text)” → \(back)")
            }
        }
        #expect(NumberInput.readMoney("$-4", locale: us) == .value(-4))
        #expect(NumberEntryProbe.price("$-4") != nil && NumberEntryProbe.price("-0.01") != nil)
        #expect(NumberEntryProbe.price("999999999999999") != nil)
    }

    @MainActor enum NumberEntryProbe {
        static func price(_ text: String) -> String? {
            var e = NumberEntry<Decimal>(nil, locale: Locale(identifier: "en_US")); e.text = text
            return e.problem("Price", .zeroOrMore)
        }
    }

    // Region switched while the form is open: untouched keeps the number; edited is right or refused.
    @Test func regionSwitchNeverChangesANumber() {
        let regions = ["en_US", "es_ES", "sv_SE", "de_CH", "hi_IN", "fa_IR"].map(Locale.init(identifier:))
        var random = SeededRandom(43)
        for from in regions { for to in regions {
            for _ in 0..<40 {
                let v = Double(Int.random(in: 1...9_999_999, using: &random)) / 1000
                var entry = NumberEntry(v + 0.0001234, locale: from)
                #expect(entry.reading(phoneLocale: to) == .value(v + 0.0001234))
                entry.text = NumberInput.text(v + 1, locale: from)
                if case .value(let got) = entry.reading(phoneLocale: to) { #expect(abs(got - v - 1) < 1e-9, "\(from.identifier)→\(to.identifier) “\(entry.text)” → \(got)") }
            }
        } }
    }

    @Test func labelsAndPrefill() {
        #expect(FoodLookup.parsePackageSize("2,250 g") == nil)
        #expect(FoodLookup.parsePackageSize("2.250 kg") == nil)
        #expect(FoodLookup.parsePackageSize("Net 2 x 0,750 l")?.0 == 0.75)
        #expect(FoodLookup.parsePackageSize("1.234,5 g")?.0 == 1234.5)
        #expect(FoodLookup.parsePackageSize("6 x 330 ml")?.0 == 330)
        let lookup = FoodLookupResult(barcode: "4006381333931", name: "Reis", servingSize: 125.5, servingUnit: .gram,
                                      nutrition: NutritionFacts(calories: 1350.44), packageAmount: 2750, packageUnit: .gram, source: .openFoodFacts)
        for r in ["pt_BR", "sv_SE", "fa_IR", "de_CH"] {
            var draft = PackageDraft(product: nil, afterScan: true, locale: Locale(identifier: r))
            draft.prefill(from: lookup)
            #expect(draft.amount == 2750 && draft.unit == .gram, "\(r) “\(draft.amountText)”")
            #expect(ProductDraft(lookup: lookup, locale: Locale(identifier: r)).nutrition.calories == 1350.4)
        }
        // A scanned "1 kg" package is not the untouched default "1".
        var one = PackageDraft(product: nil, afterScan: true, locale: Locale(identifier: "en_US"))
        one.prefill(from: FoodLookupResult(barcode: "4006381333931", name: "Reis", servingSize: 50, servingUnit: .gram,
                                           nutrition: .empty, packageAmount: 1, packageUnit: .kilogram, source: .openFoodFacts))
        var product = ProductDraft(name: "Reis", locale: Locale(identifier: "en_US"))
        product.servingsPerPackageText = "2"
        one.followServings(product.servingsPerPackageEntry)
        #expect(one.amount == 1 && one.unit == .kilogram, "scanned 1 kg became \(one.amountText) \(one.unit.rawValue)")
    }
}
