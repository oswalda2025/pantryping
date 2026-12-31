//
//  NumberInput.swift
//  Pantry Ping
//

import Foundation

// Turns what someone typed into a number, and a number back into text they can edit.
//
// Regions write numbers differently: "1.500" is one and a half in the US but fifteen hundred
// in Germany. So text is always read in a region, and when it could mean two different numbers
// there, it's refused instead of guessed: a wrong guess is off by a thousand times.
// `nonisolated`: plain text in, plain number out, so it can be used from any thread.
nonisolated enum NumberInput {
    enum Problem: Equatable {
        case notANumber
        // Could be a decimal or a thousands separator, e.g. "1.500" in France.
        case ambiguous
    }

    // Blank ("not entered") is kept apart from text that can't be read, so a typo is never
    // saved as "not entered".
    enum Reading<Value> {
        case blank
        case value(Value)
        case failure(Problem)
    }

    // What "." and "," mean when only one of them is in the text and three digits follow it.
    struct Separators {
        var decimal: String?
        var grouping: String?
        // India and its neighbours write 1,23,456. Asked only when it matters, because
        // making a formatter is slow.
        var groupsInPairs: () -> Bool = { false }

        init(decimal: String?, grouping: String?) {
            self.decimal = decimal
            self.grouping = grouping
        }

        init(locale: Locale) {
            self.init(decimal: locale.decimalSeparator, grouping: locale.groupingSeparator)
            groupsInPairs = {
                let formatter = NumberFormatter()
                formatter.locale = locale
                formatter.numberStyle = .decimal
                return formatter.secondaryGroupingSize == 2
            }
        }
    }

    static func read(_ text: String, locale: Locale = .current) -> Reading<Double> {
        read(text, separators: Separators(locale: locale))
    }

    static func read(_ text: String, separators: Separators) -> Reading<Double> {
        switch plain(text, separators) {
        case .blank: return .blank
        case .failure(let problem): return .failure(problem)
        case .value(let digits):
            // Hundreds of digits become infinity; no amount of food is that.
            guard let number = Double(digits), number.isFinite else { return .failure(.notANumber) }
            return .value(number)
        }
    }

    // Money is read into Decimal so cents stay exact. Prices are in US dollars, so a dollar sign
    // may stand before or after the number ("$4.99", "4,99 USD"), but nowhere else.
    static func readMoney(_ text: String, locale: Locale = .current) -> Reading<Decimal> {
        var number = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Longest first, so "US$" isn't left as "US".
        let symbols = ["US$", "USD", "$"]
        if let symbol = symbols.first(where: { number.uppercased().hasPrefix($0) }) {
            number.removeFirst(symbol.count)
        }
        if let symbol = symbols.first(where: { number.uppercased().hasSuffix($0) }) {
            number.removeLast(symbol.count)
        }
        switch plain(number, Separators(locale: locale)) {
        // A dollar sign with no number isn't the same as leaving the price out.
        case .blank: return text.allSatisfy(\.isWhitespace) ? .blank : .failure(.notANumber)
        case .failure(let problem): return .failure(problem)
        case .value(let digits):
            guard let amount = Decimal(string: digits, locale: Locale(identifier: "en_US_POSIX")),
                  amount.isFinite else { return .failure(.notANumber) }
            return .value(amount)
        }
    }

    // The number, or nil when the text is blank or can't be read.
    static func double(_ text: String, locale: Locale = .current) -> Double? {
        if case .value(let number) = read(text, locale: locale) { return number }
        return nil
    }

    static func decimal(_ text: String, locale: Locale = .current) -> Decimal? {
        if case .value(let amount) = readMoney(text, locale: locale) { return amount }
        return nil
    }

    // MARK: - Text for a field

    // Text to edit: the region's decimal separator, and no thousands separators, which would
    // only be in the way. "" for nil. Rounded to three decimals for reading; `NumberEntry` keeps
    // the exact number. Screens that only show a number use `Quantity.number` instead.
    static func text(_ value: Double?, locale: Locale = .current) -> String {
        guard let value, value.isFinite else { return "" }
        let style = FloatingPointFormatStyle<Double>(locale: Locale(identifier: "en_US_POSIX")).grouping(.never)
        // A tiny number keeps its first digits: "0" would look like nothing at all.
        let isTiny = value != 0 && abs(value) < 0.001
        let plain = value.formatted(isTiny ? style.precision(.significantDigits(1...3))
                                           : style.precision(.fractionLength(0...3)))
        return localized(plain, locale)
    }

    static func text(_ value: Decimal?, locale: Locale = .current) -> String {
        value.map { localized("\($0)", locale) } ?? ""
    }

    private static func localized(_ plain: String, _ locale: Locale) -> String {
        plain.replacingOccurrences(of: ".", with: locale.decimalSeparator ?? ".")
    }

    // MARK: - Reading

    // Rewrites typed text as plain "1234.5", which every number type can read.
    private static func plain(_ text: String, _ separators: Separators) -> Reading<String> {
        var rest = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rest.isEmpty else { return .blank }
        let isNegative = rest.hasPrefix("-") || rest.hasPrefix("\u{2212}")
        if isNegative { rest.removeFirst() }

        // Digits of any script become 0-9, and look-alike separators become one of each kind.
        // The two Arabic separators each have only one meaning, so they're never ambiguous.
        var symbols: [Character] = []
        for scalar in rest.unicodeScalars {
            switch scalar {
            case ".", ",", "\u{66B}", "\u{66C}": symbols.append(Character(scalar))
            case " ", "\u{A0}", "\u{202F}", "\u{2009}": symbols.append(" ")
            case "'", "\u{2019}": symbols.append("'")
            default:
                // Only real digits: "²" and "½" are numbers to Unicode but not to people typing.
                guard scalar.properties.generalCategory == .decimalNumber,
                      let digit = scalar.properties.numericValue else { return .failure(.notANumber) }
                symbols.append(Character(String(Int(digit))))
            }
        }

        // 1. Which separator, if any, is the decimal one.
        let decimal: Character?
        switch decimalSeparator(in: symbols, separators) {
        case .value(let found): decimal = found
        case .failure(let problem): return .failure(problem)
        case .blank: decimal = nil
        }

        // 2. The decimal separator appears once, with only digits after it.
        let parts = decimal.map { symbols.split(separator: $0, omittingEmptySubsequences: false) } ?? [symbols[...]]
        guard parts.count <= 2 else { return .failure(.notANumber) }
        let fraction = parts.count == 2 ? parts[1] : []
        guard fraction.allSatisfy(\.isNumber) else { return .failure(.notANumber) }

        // 3. Whatever else is in front of it must be properly grouped thousands.
        guard let whole = ungrouped(parts[0], separators) else { return .failure(.notANumber) }

        // "4." and ",5" are half-typed but clear; a separator with no digits isn't a number.
        guard !whole.isEmpty || !fraction.isEmpty else { return .failure(.notANumber) }
        return .value("\(isNegative ? "-" : "")\(whole.isEmpty ? "0" : whole).\(fraction.isEmpty ? "0" : String(fraction))")
    }

    // The separator before the decimals, `.blank` when there are no decimals.
    private static func decimalSeparator(in symbols: [Character], _ separators: Separators) -> Reading<Character> {
        if symbols.contains("\u{66B}") { return .value("\u{66B}") }
        let used = symbols.filter { $0 == "." || $0 == "," }
        guard let last = used.last else { return .blank }
        // "1.299,50" and "1,299.50": the last one is the decimal, in every region.
        if Set(used).count == 2 { return .value(last) }
        // "1.500.000": a number has only one decimal separator, so these are thousands.
        if used.count > 1 { return .blank }

        // Another thousands separator is already in use ("1 500,250"), so this one is the decimal.
        if symbols.contains(where: { !$0.isNumber && $0 != last }) { return .value(last) }
        // One separator. It can only mean thousands when it looks like it: "1,500", not "0,125",
        // "4,5" or "1234.567".
        let parts = symbols.split(separator: last, omittingEmptySubsequences: false)
        guard parts[1].count == 3, (1...3).contains(parts[0].count), parts[0].first != "0" else { return .value(last) }
        if String(last) == separators.decimal { return .value(last) }
        if String(last) == separators.grouping { return .blank }
        return .failure(.ambiguous)
    }

    // "1 234 567" → "1234567", or nil when the separators aren't where thousands go ("15 00").
    private static func ungrouped(_ symbols: ArraySlice<Character>, _ separators: Separators) -> String? {
        guard let separator = symbols.first(where: { !$0.isNumber }) else { return String(symbols) }
        let groups = symbols.split(separator: separator, omittingEmptySubsequences: false)
        guard groups.allSatisfy({ $0.allSatisfy(\.isNumber) }),
              let first = groups.first, let last = groups.last,
              !first.isEmpty, first.first != "0", last.count == 3 else { return nil }
        let middle = groups.dropFirst().dropLast()
        let inThrees = first.count <= 3 && middle.allSatisfy { $0.count == 3 }
        let inPairs = first.count <= 2 && middle.allSatisfy { $0.count == 2 }
            && String(separator) == separators.grouping
        guard inThrees || (inPairs && separators.groupsInPairs()) else { return nil }
        return String(groups.joined())
    }
}

extension NumberInput.Reading: Equatable where Value: Equatable {}

// The numbers a form field can hold: `Double` for amounts, `Decimal` for money.
nonisolated protocol FieldNumber: Comparable, SignedNumeric {
    static func read(_ text: String, locale: Locale) -> NumberInput.Reading<Self>
    static func text(_ value: Self, locale: Locale) -> String
}

nonisolated extension Double: FieldNumber {
    static func read(_ text: String, locale: Locale) -> NumberInput.Reading<Double> { NumberInput.read(text, locale: locale) }
    static func text(_ value: Double, locale: Locale) -> String { NumberInput.text(value, locale: locale) }
}

nonisolated extension Decimal: FieldNumber {
    static func read(_ text: String, locale: Locale) -> NumberInput.Reading<Decimal> { NumberInput.readMoney(text, locale: locale) }
    static func text(_ value: Decimal, locale: Locale) -> String { NumberInput.text(value, locale: locale) }
}

// One number field while its form is open. The text field edits `text`; the exact saved number is
// kept beside it, because the text is rounded for reading. A field nobody touched gives back that
// exact number, so opening a form and saving it can never change one.
struct NumberEntry<Value: FieldNumber> {
    enum Rule { case moreThanZero, zeroOrMore }

    var text: String
    // The number the field opened with, and how it was shown.
    let saved: Value?
    let savedText: String
    // The region when the form opened. The text was written for it, so it's read in it.
    let locale: Locale
    // False when a region was given instead of taken from the phone.
    private let followsPhone: Bool

    init(_ saved: Value? = nil, locale: Locale? = nil) {
        self.saved = saved
        self.locale = locale ?? .current
        followsPhone = locale == nil
        savedText = saved.map { Value.text($0, locale: locale ?? .current) } ?? ""
        text = savedText
    }

    // A new starting number for the same form, in the region `other` was opened in.
    init(_ saved: Value?, like other: NumberEntry) {
        self.init(saved, locale: other.followsPhone ? nil : other.locale)
    }

    var isUntouched: Bool { text == savedText }

    var reading: NumberInput.Reading<Value> { reading(phoneLocale: followsPhone ? .current : locale) }

    // `phoneLocale` is the phone's region now. If it changed while the form was open, text the
    // new region would read as another number may have been typed for either one, so it's refused.
    func reading(phoneLocale: Locale) -> NumberInput.Reading<Value> {
        if isUntouched { return saved.map { .value($0) } ?? .blank }
        let reading = Value.read(text, locale: locale)
        if case .value = reading, locale != phoneLocale, Value.read(text, locale: phoneLocale) != reading {
            return .failure(.ambiguous)
        }
        return reading
    }

    // nil when blank, and also when the text can't be read: check `problem` before saving.
    var value: Value? {
        if case .value(let value) = reading { return value }
        return nil
    }

    var isBlank: Bool { reading == .blank }

    // For saving a field that may be hidden: unreadable text leaves the saved number as it was.
    var valueOrSaved: Value? {
        if case .failure = reading { return saved }
        return value
    }

    // What's wrong, naming the field, or nil. Blank is fine here; forms that need the number
    // check that themselves. A saved number nobody touched is never a problem: the person
    // didn't type it, so it mustn't stop them from saving something else.
    func problem(_ name: String, _ rule: Rule) -> String? {
        if isUntouched { return nil }
        switch reading {
        case .blank:
            return nil
        case .failure(.notANumber):
            return "\(name): “\(text)” isn't a number."
        case .failure(.ambiguous):
            return "\(name): “\(text)” could mean two different numbers. Write it without a thousands separator, like 1500 or \(NumberInput.text(1.5, locale: locale))."
        case .value(let value):
            if value < 0 { return "\(name) can't be negative." }
            if value == 0 && rule == .moreThanZero { return "\(name) must be more than zero." }
            // Same limit as `Quantity.maximumValue`: anything this large is a typo.
            if let limit = Value(exactly: Int(Quantity.maximumValue)), value >= limit { return "\(name) is too large." }
            return nil
        }
    }
}

extension NumberEntry<Double> {
    // The typed amount in stored milli-units, or the reason it can't be used. `convert` is the
    // item's own conversion, which knows its units. `name` is the field's, for messages.
    func milli(_ name: String = "Amount", _ convert: (Double) throws -> Int) -> Result<Int, InventoryError> {
        // A negative amount or 0 is explained by `convert`; only it knows whether 0 is allowed.
        switch reading {
        case .blank:
            return .failure(.invalidAmount)
        case .value(let value) where value < Quantity.maximumValue:
            do {
                return .success(try convert(value))
            } catch let error as InventoryError {
                return .failure(error)
            } catch {
                return .failure(.invalidAmount)
            }
        case .value, .failure:
            return .failure(.unreadable(problem(name, .zeroOrMore) ?? "Enter an amount."))
        }
    }

    // The same, for taking food out: it also can't be more than what's `left`.
    func milli(left: Int, leftText: String, _ convert: (Double) throws -> Int) -> Result<Int, InventoryError> {
        milli("Amount", convert).flatMap { $0 <= left ? .success($0) : .failure(.notEnoughLeft(available: leftText)) }
    }
}
