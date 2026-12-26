//
//  P1NumberTests.swift
//  Pantry PingTests
//
//  Typing and editing numbers in any region. Every test names its region, so the results don't
//  depend on the phone (or Mac) they run on.
//

import Foundation
import SwiftData
import Testing
@testable import Pantry_Ping

private enum Region {
    static let us = Locale(identifier: "en_US")
    static let germany = Locale(identifier: "de_DE")
    static let france = Locale(identifier: "fr_FR")
    static let india = Locale(identifier: "en_IN")
    static let switzerland = Locale(identifier: "de_CH")
    static let egypt = Locale(identifier: "ar_EG")
    static let all = [us, germany, france, india, switzerland, egypt]
}

// Numbers that used to change: rounded to three decimals, or read back 1,000 times off.
private let trickyNumbers = [28.3495, 0.0625, 0.0004, 1500, 1234.5, 0.125, 1.125, 1_234_567.891, 62]

@MainActor
struct NumberParserTests {
    private func expect(_ text: String, _ expected: Double?, in regions: [Locale] = Region.all) {
        for region in regions {
            #expect(NumberInput.double(text, locale: region) == expected, "“\(text)” in \(region.identifier)")
        }
    }

    private func expectProblem(_ text: String, _ problem: NumberInput.Problem, in regions: [Locale] = Region.all) {
        for region in regions {
            #expect(NumberInput.read(text, locale: region) == .failure(problem), "“\(text)” in \(region.identifier)")
        }
    }

    @Test func clearNumbersMeanTheSameEverywhere() {
        expect("4.5", 4.5)
        expect("4,5", 4.5)
        expect("0,125", 0.125)
        expect("0.125", 0.125)
        expect("1234.567", 1234.567)
        expect("1234,5", 1234.5)
        expect("1000", 1000)
        expect(" 12 ", 12)
        expect("0", 0)
        expect("007", 7)
        expect("1.299,50", 1299.5)
        expect("1,299.50", 1299.5)
        expect("1.234.567,8", 1_234_567.8)
        expect("1.500.000", 1_500_000)
        expect("1,500,000", 1_500_000)
    }

    // One separator before exactly three digits: the region decides, or nobody can.
    @Test func aLoneSeparatorBeforeThreeDigitsFollowsTheRegion() {
        expect("1.500", 1.5, in: [Region.us, Region.india, Region.switzerland])
        expect("1.500", 1500, in: [Region.germany])
        expectProblem("1.500", .ambiguous, in: [Region.france, Region.egypt])
        expect("1,500", 1500, in: [Region.us, Region.india])
        expect("1,500", 1.5, in: [Region.germany, Region.france])
        expectProblem("1,500", .ambiguous, in: [Region.switzerland, Region.egypt])
        expect("1,000", 1000, in: [Region.us])
        expect("123,456", 123_456, in: [Region.us])
        expect("-1.500", -1500, in: [Region.germany])
    }

    @Test func spacesAndApostrophesOnlyGroupThousands() {
        for space in [" ", "\u{A0}", "\u{202F}", "\u{2009}", "'", "\u{2019}"] {
            expect("1\(space)500", 1500)
            expect("1\(space)234\(space)567,25", 1_234_567.25)
            // The thousands separator is already known, so the other one must be the decimal.
            expect("1\(space)500.250", 1500.25)
            expectProblem("15\(space)00", .notANumber)
            expectProblem("1\(space)5", .notANumber)
            expectProblem("0\(space)500", .notANumber)
        }
        expectProblem("1 500'000", .notANumber)
    }

    @Test func indianGroupingIsReadOnlyWhereItIsUsed() {
        expect("1,23,456", 123_456, in: [Region.india, Locale(identifier: "hi_IN")])
        expect("12,34,567.5", 1_234_567.5, in: [Region.india])
        expectProblem("1,23,456", .notANumber, in: [Region.us, Region.germany, Region.france, Region.switzerland])
        expectProblem("1.23.456", .notANumber)
        expectProblem("123,45,678", .notANumber)
    }

    @Test func digitsAndSeparatorsOfOtherScriptsWork() {
        expect("١٢٣", 123)
        expect("١٬٢٣٤٫٥", 1234.5)
        expect("١٫٥٠٠", 1.5)
        expect("١٬٥٠٠", 1500)
        expect("१२.५", 12.5)
        expect("\u{2212}5", -5)
        expect("-5", -5)
    }

    @Test func halfTypedNumbersKeepWorking() {
        expect("4.", 4)
        expect("4,", 4)
        expect(".5", 0.5)
        expect(",5", 0.5)
        expect("1,500.", 1500)
    }

    @Test func anythingElseIsNotANumber() {
        for text in ["abc", "1e3", "0x10", "nan", "inf", "5-3", "5-", "--5", "+5", "12abc", "1.2.3", "1,,5", "1..5",
                     "1,234.567,8", "1.234,567.8", "15.00,5", ".", ",", "-", "-.", "½", "2²", "三", "5 g", "5%",
                     "1.500.", ".500.000", "1٬5"] {
            expectProblem(text, .notANumber)
        }
        // Too many digits for a Double.
        expectProblem(String(repeating: "9", count: 400), .notANumber)
    }

    @Test func blankIsNotAProblem() {
        for text in ["", " ", "\n", "\u{A0}"] {
            #expect(NumberInput.read(text, locale: Region.us) == .blank)
            #expect(NumberInput.readMoney(text, locale: Region.us) == .blank)
        }
    }

    @Test func moneyMayHaveADollarSignAtEitherEnd() {
        for region in Region.all {
            for text in ["$1,299.00", "1.299,00 $", "US$1,299.00", "USD 1 299,00", "1299 usd", "$1299 USD"] {
                #expect(NumberInput.decimal(text, locale: region) == 1299, "\(text) in \(region.identifier)")
            }
            #expect(NumberInput.decimal("4,99", locale: region) == Decimal(string: "4.99"))
            #expect(NumberInput.decimal("$0.10", locale: region) == Decimal(string: "0.1"))
            for text in ["$", "4$99", "$$5", "4.99 each", "5-3", "12abc", "€5", "US 5"] {
                #expect(NumberInput.readMoney(text, locale: region) == .failure(.notANumber), "\(text) in \(region.identifier)")
            }
            #expect(NumberInput.decimal(String(repeating: "9", count: 400), locale: region) == nil)
        }
        #expect(NumberInput.readMoney("$1.500", locale: Region.france) == .failure(.ambiguous))
    }

    @Test func textForAFieldHasNoThousandsSeparators() {
        #expect(NumberInput.text(1234.5, locale: Region.us) == "1234.5")
        #expect(NumberInput.text(1234.5, locale: Region.germany) == "1234,5")
        #expect(NumberInput.text(1500.0, locale: Region.france) == "1500")
        #expect(NumberInput.text(1_234_567.0, locale: Region.india) == "1234567")
        #expect(NumberInput.text(1234.5, locale: Region.switzerland) == "1234.5")
        #expect(NumberInput.text(1234.5, locale: Region.egypt) == "1234٫5")
        #expect(NumberInput.text(Decimal(string: "1299.99"), locale: Region.germany) == "1299,99")
        // Not "0", which would look like nothing at all.
        #expect(NumberInput.text(0.0004, locale: Region.germany) == "0,0004")
        #expect(NumberInput.text(nil as Double?, locale: Region.us) == "")
    }

    @Test func whatAFieldShowsReadsBackAsTheSameNumber() {
        for region in Region.all {
            for value in trickyNumbers + [0, -3.5, 999, 1000, 0.001, 0.0009] {
                let read = NumberInput.double(NumberInput.text(value, locale: region), locale: region)
                // Half of the third decimal, plus a little for Double's own rounding (28.3495 → 28.35).
                #expect(read.map { abs($0 - value) < 0.000501 } == true, "\(value) in \(region.identifier)")
            }
        }
    }
}

@MainActor
struct NumberEntryTests {
    @Test func anUntouchedFieldKeepsItsExactNumber() {
        for region in Region.all {
            for value in trickyNumbers {
                var entry = NumberEntry(value, locale: region)
                #expect(entry.value == value && entry.problem("Size", .moreThanZero) == nil)
                // Typing something and changing it back isn't an edit either.
                let shown = entry.text
                entry.text += "7"
                #expect(entry.value != value)
                entry.text = shown
                #expect(entry.value == value)
            }
        }
    }

    @Test func aRegionChangeWhileTheFormIsOpenNeverGuesses() {
        var entry = NumberEntry(1234.5, locale: Region.germany)
        #expect(entry.reading(phoneLocale: Region.us) == .value(1234.5))
        // 1500 in Germany, 1.5 in the US: it may have been typed for either.
        entry.text = "1.500"
        #expect(entry.reading(phoneLocale: Region.germany) == .value(1500))
        #expect(entry.reading(phoneLocale: Region.us) == .failure(.ambiguous))
        entry.text = "1500,5"
        #expect(entry.reading(phoneLocale: Region.us) == .value(1500.5))
        entry.text = ""
        #expect(entry.reading(phoneLocale: Region.us) == .blank)
    }

    @Test func messagesNameTheField() throws {
        var entry = NumberEntry<Double>(locale: Region.france)
        #expect(entry.problem("Serving size", .moreThanZero) == nil && entry.isBlank)
        for text in ["0", "-1", "abc", "1.500", "1000000000000"] {
            entry.text = text
            let problem = try #require(entry.problem("Serving size", .moreThanZero), "\(text)")
            #expect(problem.contains("Serving size"))
        }
        entry.text = "1.500"
        #expect(entry.problem("Serving size", .moreThanZero)?.contains("without a thousands separator, like 1500 or 1,5") == true)
        entry.text = "0"
        #expect(entry.problem("Fat", .zeroOrMore) == nil)
    }

    @Test func aNegativePriceIsRefusedUnlessItWasAlreadySaved() {
        var price = NumberEntry(Decimal(string: "-2.5"), locale: Region.germany)
        #expect(price.text == "-2,5")
        #expect(price.problem("Price", .zeroOrMore) == nil && price.value == Decimal(string: "-2.5"))
        price.text = "-3"
        #expect(price.problem("Price", .zeroOrMore) == "Price can't be negative.")
        price.text = "$3"
        #expect(price.problem("Price", .zeroOrMore) == nil && price.value == 3)
        price.text = ""
        #expect(price.problem("Price", .zeroOrMore) == nil && price.value == nil)
    }
}

@MainActor
struct DraftNumberTests {
    private static func product(_ value: Double) -> Product {
        let product = Product(name: "Granola")
        product.servingSize = value
        product.servingUnit = .gram
        product.servingsPerPackage = value
        product.nutrition = NutritionFacts(calories: value, carbs: value, protein: value, fat: value)
        product.nutritionSource = .usda
        return product
    }

    @Test(arguments: Region.all, [AppMode.casual, .fitness])
    func renamingAProductKeepsItsNumbers(region: Locale, mode: AppMode) {
        for value in trickyNumbers {
            let product = Self.product(value)
            var draft = ProductDraft(product: product, locale: region)
            draft.name = "Renamed"
            #expect(draft.problem(in: mode) == nil)
            draft.apply(to: product)
            #expect(product.name == "Renamed")
            #expect(product.servingSize == value && product.servingsPerPackage == value)
            #expect(product.nutrition == NutritionFacts(calories: value, carbs: value, protein: value, fat: value))
            // Nothing was edited, so the database is still credited.
            #expect(product.nutritionSource == .usda)
        }
    }

    @Test func aBadServingSizeIsNeverSavedAsNotEntered() throws {
        for text in ["0", "-5", "abc", "1.2.3", "1e3"] {
            var draft = ProductDraft(name: "Granola", locale: Region.us)
            draft.servingSizeText = text
            #expect(try #require(draft.problem(in: .casual), "\(text)").contains("Serving size"))
            draft.servingSizeText = ""
            draft.servingsPerPackageText = text
            #expect(try #require(draft.problem(in: .casual), "\(text)").contains("Servings per package"))
        }
        let blank = ProductDraft(name: "Granola", locale: Region.us)
        #expect(blank.problem(in: .fitness) == nil)
        // Zero is a real answer for nutrition.
        var water = ProductDraft(name: "Water", locale: Region.us)
        water.caloriesText = "0"
        #expect(water.problem(in: .fitness) == nil && water.nutrition.calories == 0)
    }

    @Test func hiddenNutritionNeverBlocksSavingInCasualMode() {
        let product = Self.product(100)
        var draft = ProductDraft(product: product, locale: Region.germany)
        draft.caloriesText = "abc"
        #expect(draft.problem(in: .fitness)?.contains("Calories") == true)
        #expect(draft.problem(in: .casual) == nil)
        draft.apply(to: product)
        #expect(product.calories == 100)

        // The same for a stored number that couldn't be typed today.
        product.calories = -1
        draft = ProductDraft(product: product, locale: Region.germany)
        #expect(draft.problem(in: .casual) == nil && draft.problem(in: .fitness) == nil)
    }

    private func lookup(package: Double? = 1500) -> FoodLookupResult {
        FoodLookupResult(barcode: "016000275287", name: "Oats", servingSize: 28.3495, servingUnit: .gram,
                         nutrition: NutritionFacts(calories: 1050.04, carbs: 0.125, protein: 3.333333, fat: nil),
                         packageAmount: package, packageUnit: package == nil ? nil : .gram, source: .openFoodFacts)
    }

    @Test(arguments: Region.all)
    func aBarcodeLookupFillsTheFormWithTheSameNumbers(region: Locale) {
        var draft = ProductDraft(lookup: lookup(), locale: region)
        #expect(draft.problem(in: .fitness) == nil)
        #expect(draft.servingSize == 28.3495)
        #expect(draft.nutrition == NutritionFacts(calories: 1050, carbs: 0.1, protein: 3.3, fat: nil))
        #expect(draft.nutritionSource == .openFoodFacts)
        // The same number typed again is still the database's; another one isn't.
        draft.caloriesText = "1050"
        #expect(draft.nutritionSource == .openFoodFacts)
        draft.caloriesText = "1051"
        #expect(draft.nutritionSource == .entered)

        var package = PackageDraft(product: nil, locale: region)
        package.prefill(from: lookup())
        #expect(package.amountText == "1500")
        #expect(package.amount == 1500 && package.unit == .gram && package.problem == nil)
        package.prefill(from: lookup(package: nil))
        #expect(package.amountEntry.isBlank && package.unit == .serving)
    }

    @Test(arguments: Region.all)
    func buyingAgainUsesTheExactServings(region: Locale) {
        for value in trickyNumbers {
            let draft = PackageDraft(product: Self.product(value), locale: region)
            #expect(draft.amount == value && draft.unit == .serving && draft.problem == nil)
        }
    }

    @Test func servingsPerPackageFillInThePackageSize() {
        var product = ProductDraft(name: "Oats", locale: Region.germany)
        var package = PackageDraft(product: nil, locale: Region.germany)
        for (text, amount) in [("1", 1.0), ("1.", 1), ("1.5", 1.5), ("1.50", 1.5), ("1.500", 1500)] {
            product.servingsPerPackageText = text
            package.followServings(product.servingsPerPackageEntry)
            #expect(package.amount == amount && package.unit == .serving, "\(text)")
        }
        product.servingsPerPackageText = ""
        package.followServings(product.servingsPerPackageEntry)
        #expect(package.amountEntry.isBlank)
        // A size typed by hand is never replaced.
        package.amountText = "750"
        product.servingsPerPackageText = "12"
        package.followServings(product.servingsPerPackageEntry)
        #expect(package.amount == 750)
    }

    @Test func packageProblemsNameTheField() {
        var draft = PackageDraft(product: nil, locale: Region.switzerland)
        #expect(draft.problem == nil && draft.amount == 1)
        draft.amountText = ""
        #expect(draft.problem == "Enter the package size.")
        for text in ["0", "-1", "abc", "1,500"] {
            draft.amountText = text
            #expect(draft.problem?.contains("Package size") == true, "\(text)")
        }
        draft.amountText = "1’500"
        #expect(draft.problem == nil && draft.amount == 1500)
        for text in ["-1", "abc", "1,500"] {
            draft.priceText = text
            #expect(draft.problem?.contains("Price") == true, "\(text)")
        }
        draft.priceText = "$1,299.00"
        #expect(draft.problem == nil && draft.price == 1299)
    }

    @Test func mealNumbersAreCheckedOneByOne() {
        for bad in ["0", "abc", "-2", "1.500"] {
            var numbers = MealNumbers(meal: nil, locale: Region.france)
            numbers.portions.text = "4"
            numbers.weight.text = bad
            #expect(numbers.problem(in: .casual)?.contains("Cooked weight") == true, "\(bad)")
            numbers.portions.text = bad
            numbers.weight.text = "800"
            #expect(numbers.problem(in: .casual)?.contains("Portions") == true, "\(bad)")
        }
        var numbers = MealNumbers(meal: nil, locale: Region.france)
        numbers.weight.text = "1 500,5"
        #expect(numbers.problem(in: .fitness) == nil)
        #expect(numbers.yield.portions == nil && numbers.yield.cookedWeightGrams == 1500.5)

        numbers.entersNutrition = true
        numbers.calories.text = "x"
        #expect(numbers.problem(in: .fitness)?.contains("Calories") == true)
        #expect(numbers.problem(in: .casual) == nil)
        numbers.calories.text = "250,5"
        #expect(numbers.problem(in: .fitness)?.contains("number of portions") == true)
        numbers.portions.text = "4"
        #expect(numbers.problem(in: .fitness) == nil)
        #expect(numbers.batchNutrition?.calories == 1002)
    }
}

@MainActor
struct UseAmountTests {
    let context: ModelContext

    init() throws {
        let container = try ModelContainer(for: Schema(versionedSchema: CurrentSchema.self),
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        context = ModelContext(container)
    }

    private func bag(_ grams: Double) throws -> GroceryItem {
        let product = Product(name: "Rice")
        product.servingSize = 50
        product.servingUnit = .gram
        context.insert(product)
        let bag = try product.makePackage(amount: grams, unit: .gram, purchaseDate: .now, price: nil,
                                          expirationDate: nil, storageLocation: .pantry)
        context.insert(bag)
        return bag
    }

    @Test(arguments: Region.all)
    func useAllTakesExactlyWhatsLeft(region: Locale) throws {
        let first = try bag(1500), second = try bag(28.349)
        for package in [first, second] {
            var amount = UseAmount(for: package, locale: region)
            amount.useAll(of: package)
            #expect(try amount.milli(from: package).get() == package.remainingAmountMilli)
            // Typing over it asks for that amount instead.
            amount.entry.text = "20"
            #expect(try amount.milli(from: package).get() == 20_000)
        }
    }

    // The number belonged to the other package or unit, so it's cleared rather than reused.
    @Test func changingPackageOrUnitAfterUseAllStartsOver() throws {
        let small = try bag(100), large = try bag(1500)
        var amount = UseAmount(for: small, locale: Region.germany)
        amount.useAll(of: small)
        amount.switchPackage(to: large)
        #expect(amount.entry.isBlank && amount.milli(from: large) == .failure(.invalidAmount))

        amount.useAll(of: large)
        amount.unit = .serving
        #expect(amount.entry.isBlank && amount.unit == .serving)

        // A typed amount is kept: it's what the user wants, whichever package it comes from.
        amount.entry.text = "0,5"
        amount.switchPackage(to: small)
        #expect(try amount.milli(from: small).get() == 25_000)
        amount.unit = .gram
        #expect(try amount.milli(from: small).get() == 500)
    }

    @Test func problemsAreExplained() throws {
        let package = try bag(100)
        var amount = UseAmount(for: package, locale: Region.france)
        amount.unit = .gram
        amount.entry.text = "1.500"
        #expect(throws: InventoryError.self) { try amount.milli(from: package).get() }
        guard case .failure(let error) = amount.milli(from: package) else { return }
        #expect(error.localizedDescription.contains("two different numbers"))
        amount.entry.text = "0"
        #expect(amount.milli(from: package) == .failure(.invalidAmount))
        amount.entry.text = "0,0004"
        #expect(amount.milli(from: package) == .failure(.tooSmall))
        amount.entry.text = "101"
        #expect(amount.milli(from: package) == .failure(.notEnoughLeft(available: package.remainingText)))
    }
}

struct LabelNumberTests {
    @Test func aThousandOnALabelIsNeverReadAsOne() {
        for text in ["1,000 g", "1.500 kg", "1 500 g", "1\u{202F}500 g", "1'500 g", "2,500ml", "1.2.3 g", "0 g"] {
            #expect(FoodLookup.parsePackageSize(text) == nil, "\(text)")
        }
        // Another size on the same label can still be used.
        #expect(FoodLookup.parsePackageSize("35.3 oz (1,000 g)")! == (35.3, .ounce))
    }

    @Test func clearSizesStillWork() {
        #expect(FoodLookup.parsePackageSize("0,750 l")! == (0.75, .liter))
        #expect(FoodLookup.parsePackageSize("1,5 l")! == (1.5, .liter))
        #expect(FoodLookup.parsePackageSize("1000 g")! == (1000, .gram))
        #expect(FoodLookup.parsePackageSize("18 oz/510 g")! == (510, .gram))
        #expect(FoodLookup.parsePackageSize("18 oz 510 g")! == (510, .gram))
        #expect(FoodLookup.parsePackageSize("6 x 330 ml")! == (330, .milliliter))
        #expect(FoodLookup.parsePackageSize("1,234.5 g")! == (1234.5, .gram))
    }

    @Test(.timeLimit(.minutes(1)))
    func aHugeSizeTextIsNotSearchedForever() {
        #expect(FoodLookup.parsePackageSize(String(repeating: "1", count: 1_000_000)) == nil)
    }

    @Test(arguments: [("39", 39.0), ("1.500", 1.5), ("2,5", 2.5), ("0,125", 0.125), ("1,500", nil), ("0x10", nil), ("abc", nil)])
    func numbersSentAsText(text: String, expected: Double?) throws {
        let json = #"{"status":1,"product":{"product_name":"Oats","product_quantity":"\#(text)","nutriments":{}}}"#
        let result = try #require(try FoodLookup.parseOpenFoodFacts(Data(json.utf8), barcode: "12345678"))
        #expect(result.packageAmount == expected)
    }
}

// The whole trip: saved to disk, opened in a form, renamed, saved, and read by a fresh launch.
@MainActor
struct NumberPersistenceTests {
    private func withStore(_ url: URL, _ work: (ModelContext) throws -> Void) throws {
        let container = try ModelContainer(for: Schema(versionedSchema: CurrentSchema.self),
                                           migrationPlan: PantryPingMigrationPlan.self,
                                           configurations: ModelConfiguration(url: url))
        let context = ModelContext(container)
        try work(context)
        try context.save()
    }

    @Test(arguments: Region.all, [AppMode.casual, .fitness])
    func renamingEverythingKeepsEveryStoredNumber(region: Locale, mode: AppMode) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "numbers.store")
        let price = Decimal(string: "1299.99")
        let batch = NutritionFacts(calories: 1234.5678, carbs: 0.0625, protein: 1500, fat: 0.0004)

        try withStore(url) { context in
            for (index, value) in trickyNumbers.enumerated() {
                let product = Product(name: "Product \(index)")
                product.servingSize = value
                product.servingUnit = .gram
                product.servingsPerPackage = value
                product.nutrition = NutritionFacts(calories: value, carbs: value, protein: value, fat: nil)
                context.insert(product)
            }
            let rice = Product(name: "Rice")
            context.insert(rice)
            let bag = try rice.makePackage(amount: 1500, unit: .gram, purchaseDate: .now, price: price,
                                           expirationDate: nil, storageLocation: .pantry)
            context.insert(bag)
            _ = try MealPrep.makeMeal(name: "Bowls",
                                      ingredients: [IngredientDraft(name: "Rice", package: bag, amount: 1000.125, unit: .gram)],
                                      yield: .init(portions: 1.125, cookedWeightGrams: 1234.5678),
                                      preparedDate: .now, storageLocation: .fridge, expirationDate: nil,
                                      expirationSource: .entered, manualBatchNutrition: batch, notes: "", in: context)
        }

        // Only names change, in every form that shows a number.
        try withStore(url) { context in
            for product in try context.fetch(FetchDescriptor<Product>()) {
                var draft = ProductDraft(product: product, locale: region)
                draft.name += " renamed"
                #expect(draft.problem(in: mode) == nil)
                draft.apply(to: product)
            }
            let bag = try #require(try context.fetch(FetchDescriptor<GroceryItem>()).first)
            let entry = NumberEntry(bag.price, locale: region)
            #expect(entry.problem("Price", .zeroOrMore) == nil)
            bag.price = entry.value
            let meal = try #require(try context.fetch(FetchDescriptor<PreparedMeal>()).first)
            let numbers = MealNumbers(meal: meal, locale: region)
            #expect(numbers.problem(in: mode) == nil)
            try MealPrep.correctMeal(meal, name: "Bowls renamed",
                                     ingredients: (meal.ingredients ?? []).map(IngredientDraft.init(editing:)),
                                     yield: numbers.yield, manualBatchNutrition: numbers.batchNutrition,
                                     storageLocation: .fridge, expirationDate: nil, expirationSource: .entered,
                                     notes: "", in: context)
        }

        try withStore(url) { context in
            let products = try context.fetch(FetchDescriptor<Product>())
            for (index, value) in trickyNumbers.enumerated() {
                let product = try #require(products.first { $0.name == "Product \(index) renamed" })
                #expect(product.servingSize == value && product.servingUnit == .gram)
                #expect(product.servingsPerPackage == value)
                #expect(product.nutrition == NutritionFacts(calories: value, carbs: value, protein: value, fat: nil))
            }
            let bag = try #require(try context.fetch(FetchDescriptor<GroceryItem>()).first)
            #expect(bag.price == price)
            #expect(bag.startingAmountMilli == 1_500_000 && bag.remainingAmountMilli == 499_875)
            let meal = try #require(try context.fetch(FetchDescriptor<PreparedMeal>()).first)
            #expect(meal.name == "Bowls renamed")
            #expect(meal.totalPortions == 1.125 && meal.totalWeightGrams == 1234.5678)
            #expect(meal.startingAmountMilli == 1_234_568 && meal.remainingAmountMilli == 1_234_568)
            #expect(meal.batchNutrition == batch && meal.nutritionSource == .manual)
            #expect(meal.ingredients?.map(\.amountMilli) == [1_000_125])
        }
    }
}
