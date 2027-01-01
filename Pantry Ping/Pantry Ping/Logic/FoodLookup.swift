//
//  FoodLookup.swift
//  Pantry Ping
//

import Foundation

// Where a product's nutrition numbers came from. Shown next to the numbers so database
// values are never mistaken for ones the user checked, and never presented as certain.
// Raw values are saved, so they must never be renamed.
nonisolated enum NutritionDataSource: String, Hashable {
    case entered
    case usda
    case openFoodFacts

    var displayName: String {
        switch self {
        case .entered: "Entered by you"
        case .usda: "USDA FoodData Central"
        case .openFoodFacts: "Open Food Facts"
        }
    }
}

// What a barcode lookup found: enough to pre-fill the New Product form.
// Nutrition is per ONE serving of `servingSize` `servingUnit`, like everywhere else.
nonisolated struct FoodLookupResult: Hashable {
    var barcode: String
    var name: String
    var servingSize: Double
    var servingUnit: MeasureUnit
    var nutrition: NutritionFacts
    // The package size printed on the box, when the database has it (e.g. 510 g).
    var packageAmount: Double?
    var packageUnit: MeasureUnit?
    var source: NutritionDataSource
}

// Looks a barcode up online. Open Food Facts (worldwide, crowd-sourced, no key needed) is
// always used. USDA FoodData Central (official US label data) is checked first only when
// the user has added their own free USDA key — there's no shared key built into the app.
// Only the barcode is sent, plus the user's own key when asking USDA. Like any internet
// service, both also see the phone's IP address (see PrivacyPolicyView).
// The parsing functions are pure, so they're tested against real saved responses.
enum FoodLookup {
    enum Outcome: Equatable {
        case found(FoodLookupResult)
        case notFound
        // No database could be reached.
        case offline
        // A database was reached, but only answered with an error or something unreadable.
        case unavailable
    }

    // Limits on what a database may send. Anyone can edit Open Food Facts, so its answers
    // are treated as untrusted.
    nonisolated static let maximumNameLength = 120
    nonisolated static let maximumNumber = 1_000_000.0
    nonisolated static let maximumResponseBytes = 2_000_000

    // Which databases a lookup asks, in order. USDA only with the user's own key.
    nonisolated static func sources(usdaKey: String?) -> [NutritionDataSource] {
        personalKey(usdaKey) == nil ? [.openFoodFacts] : [.usda, .openFoodFacts]
    }

    // The trimmed key, or nil when none was entered.
    nonisolated static func personalKey(_ usdaKey: String?) -> String? {
        (usdaKey?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
    }

    // MARK: - Barcodes

    // Just the digits of the long form, without leading zeros — so "016000275287",
    // "0016000275287" and USDA's 14-digit "00016000275287" all compare equal.
    nonisolated static func canonical(_ barcode: String) -> String {
        let digits = longForm(barcode.filter(\.isNumber))
        let trimmed = digits.drop { $0 == "0" }
        return trimmed.isEmpty ? digits : String(trimmed)
    }

    // The 12 digits that a short US barcode (UPC-E, 8 digits starting with 0) stands for; any
    // other barcode unchanged. The last digit is a check digit for the long form, so a barcode
    // where it doesn't fit is something else.
    nonisolated static func longForm(_ digits: String) -> String {
        let short = digits.compactMap(\.wholeNumberValue)
        guard digits.count == 8, short.count == 8, short[0] == 0 else { return digits }
        let zeros = [0, 0, 0, 0]
        let long: [Int] = switch short[6] {
        case 0...2: short[0...2] + [short[6]] + zeros + short[3...5]
        case 3: short[0...3] + [0] + zeros + short[4...5]
        case 4: short[0...4] + [0] + zeros + [short[5]]
        default: short[0...5] + zeros + [short[6]]
        }
        let sum = long.enumerated().reduce(0) { $0 + $1.element * ($1.offset.isMultiple(of: 2) ? 3 : 1) }
        guard (10 - sum % 10) % 10 == short[7] else { return digits }
        return (long + [short[7]]).map(String.init).joined()
    }

    // USDA stores barcodes as 14 digits padded with zeros (GTIN-14).
    nonisolated static func gtin14(_ barcode: String) -> String {
        let digits = longForm(barcode.filter(\.isNumber))
        return String(repeating: "0", count: max(0, 14 - digits.count)) + digits
    }

    // MARK: - Network

    // Set when USDA refused the user's key at the last lookup; Settings says so.
    nonisolated static let keyRefusedKey = "usdaKeyWasRefused"
    // Sites that asked for a pause ("Retry-After"), and until when.
    static var pausedUntil: [String: Date] = [:]

    static func lookup(_ barcode: String, usdaKey: String?, session: URLSession = session) async -> Outcome {
        // UI tests use a fixed answer instead of the internet, so they're reliable.
        if TestArguments.all.contains("-stubFoodLookup") {
            return stubbedOutcome(barcode)
        }
        var isKnownMissing = false, reachedAnyone = false, couldNotAnswer = false

        // One at a time, in order: when USDA is used it's preferred, so it goes first.
        for source in sources(usdaKey: usdaKey) {
            let outcome = switch source {
            case .usda: await fetchUSDA(barcode, key: personalKey(usdaKey) ?? "", session: session)
            default: await fetchOpenFoodFacts(barcode, session: session)
            }
            let keyRefused = source == .usda && (outcome.failure as? URLError)?.code == .userAuthenticationRequired
            if source == .usda && (keyRefused || outcome.failure == nil) {
                UserDefaults.standard.set(keyRefused, forKey: keyRefusedKey)
            }
            switch outcome {
            case .success(let result?): return .found(result)
            case .success(nil): isKnownMissing = true
            case .failure(let error):
                if !isConnectionProblem(error) { reachedAnyone = true }
                // A refused key says nothing about the food; the other database decides.
                if !keyRefused { couldNotAnswer = true }
            }
        }
        if isKnownMissing && !couldNotAnswer { return .notFound }
        return reachedAnyone || isKnownMissing ? .unavailable : .offline
    }

    // False when a database did answer, but with an error or something unreadable.
    nonisolated private static func isConnectionProblem(_ error: Error) -> Bool {
        let badAnswers: Set<URLError.Code> = [
            .badServerResponse, .userAuthenticationRequired, .cannotParseResponse, .cannotDecodeRawData, .cannotDecodeContentData,
            .dataLengthExceedsMaximum, .httpTooManyRedirects, .redirectToNonExistentLocation, .zeroByteResource,
        ]
        return (error as? URLError).map { !badAnswers.contains($0.code) } ?? false
    }

    // Nothing about a lookup is written to the phone: no cache, no cookies.
    nonisolated static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 10
        // The whole answer, so a server can't keep a lookup going by sending it slowly.
        configuration.timeoutIntervalForResource = 20
        return URLSession(configuration: configuration, delegate: SameSiteRedirects(), delegateQueue: nil)
    }()

    nonisolated static func usdaRequest(_ barcode: String, key: String) -> URLRequest {
        var components = URLComponents(string: "https://api.nal.usda.gov/fdc/v1/foods/search")!
        components.queryItems = [
            URLQueryItem(name: "query", value: gtin14(barcode)),
            URLQueryItem(name: "dataType", value: "Branded"),
            URLQueryItem(name: "pageSize", value: "5"),
        ]
        var request = URLRequest(url: components.url!)
        // In a header, not the address: addresses end up in logs and error messages.
        request.setValue(key, forHTTPHeaderField: "X-Api-Key")
        return request
    }

    private static func fetchUSDA(_ barcode: String, key: String, session: URLSession) async -> Result<FoodLookupResult?, Error> {
        await fetch(usdaRequest(barcode, key: key), session: session) { data in
            try parseUSDA(data, barcode: barcode)
        }
    }

    private static func fetchOpenFoodFacts(_ barcode: String, session: URLSession) async -> Result<FoodLookupResult?, Error> {
        let digits = barcode.filter(\.isNumber)
        let answer = await fetchOpenFoodFacts(digits: digits, session: session)
        // It keeps the short and long forms of a barcode as separate products.
        let long = longForm(digits)
        guard long != digits, case .success(nil) = answer else { return answer }
        return await fetchOpenFoodFacts(digits: long, session: session)
    }

    private static func fetchOpenFoodFacts(digits: String, session: URLSession) async -> Result<FoodLookupResult?, Error> {
        // `quantity` (e.g. "18 oz (510 g)") must be requested for `product_quantity` to be sent.
        let fields = "product_name,brands,quantity,serving_quantity,serving_quantity_unit,product_quantity,product_quantity_unit,nutriments"
        guard let url = URL(string: "https://world.openfoodfacts.org/api/v2/product/\(digits).json?fields=\(fields)") else {
            return .success(nil)
        }
        var request = URLRequest(url: url)
        // Open Food Facts asks apps to identify themselves.
        request.setValue("PantryPing/1.0 (iOS app)", forHTTPHeaderField: "User-Agent")
        return await fetch(request, session: session) { data in
            try parseOpenFoodFacts(data, barcode: digits)
        }
    }

    // `await` pauses here until the server answers, without freezing the screen.
    private static func fetch(_ request: URLRequest, session: URLSession,
                              parse: (Data) throws -> FoodLookupResult?) async -> Result<FoodLookupResult?, Error> {
        let host = request.url?.host() ?? ""
        if let pause = pausedUntil[host], pause > .now { return .failure(URLError(.badServerResponse)) }
        do {
            // Returns as soon as the answer starts. Whatever isn't read below is never downloaded.
            let (bytes, response) = try await session.bytes(for: request)
            defer { bytes.task.cancel() }
            if let http = response as? HTTPURLResponse, http.statusCode == 404 {
                return .success(nil)
            }
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                // "Too many requests" or "busy, come back later": wait as long as asked, up to an hour.
                if [429, 503].contains(http.statusCode),
                   let seconds = http.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init), seconds > 0 {
                    pausedUntil[host] = .now.addingTimeInterval(TimeInterval(min(seconds, 3600)))
                }
                // e.g. 429 "too many requests": try the next database.
                let refused = http.statusCode == 401 || http.statusCode == 403
                return .failure(URLError(refused ? .userAuthenticationRequired : .badServerResponse))
            }
            guard response.expectedContentLength <= maximumResponseBytes else {
                return .failure(URLError(.dataLengthExceedsMaximum))
            }
            return .success(try parse(try await read(bytes)))
        } catch {
            return .failure(error)
        }
    }

    // Stops at the size limit. `@concurrent`: away from the screen's thread, one byte at a time.
    @concurrent
    nonisolated private static func read(_ bytes: URLSession.AsyncBytes) async throws -> Data {
        var data = Data()
        for try await byte in bytes {
            guard data.count < maximumResponseBytes else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        return data
    }

    private static func stubbedOutcome(_ barcode: String) -> Outcome {
        // This barcode plays a phone without a connection.
        if barcode == "999999999993" { return .offline }
        guard canonical(barcode) == canonical("016000275287") else { return .notFound }
        return .found(FoodLookupResult(
            barcode: barcode, name: "Cheerios", servingSize: 39, servingUnit: .gram,
            nutrition: NutritionFacts(calories: 140, carbs: 29, protein: 5, fat: 2.5),
            packageAmount: 510, packageUnit: .gram, source: .openFoodFacts
        ))
    }

    // MARK: - Parsing USDA FoodData Central

    // `Decodable` structs mirror just the parts of the JSON we use.
    nonisolated private struct USDASearch: Decodable {
        struct Food: Decodable {
            let description: String?
            let brandName: String?
            let brandOwner: String?
            let gtinUpc: String?
            let servingSize: Double?
            let servingSizeUnit: String?
            let packageWeight: String?
            let foodNutrients: [Nutrient]?
        }
        struct Nutrient: Decodable {
            let nutrientId: Int?
            let unitName: String?
            let value: Double?
            let derivationDescription: String?
        }
        let foods: [Food]?
    }

    // USDA branded foods list nutrients per 100 g (or 100 ml), plus the label's serving
    // size, so one serving = value × servingSize ÷ 100. Only the label's own numbers are used.
    nonisolated static func parseUSDA(_ data: Data, barcode: String) throws -> FoodLookupResult? {
        let search = try JSONDecoder().decode(USDASearch.self, from: data)
        // `foods` is always there, empty when nothing matched.
        guard let foods = search.foods else { throw URLError(.cannotParseResponse) }
        let wanted = canonical(barcode)
        guard let food = foods.first(where: { canonical($0.gtinUpc ?? "") == wanted }) else {
            return nil
        }

        let per100 = NutritionFacts(
            calories: usdaValue(food, id: 1008, unit: "KCAL"),
            carbs: usdaValue(food, id: 1005, unit: "G"),
            protein: usdaValue(food, id: 1003, unit: "G"),
            fat: usdaValue(food, id: 1004, unit: "G")
        )

        // Serving from the label when it's in grams or ml; otherwise describe it as 100 g.
        let servingUnit: MeasureUnit?
        switch food.servingSizeUnit?.uppercased() {
        case "G", "GRM": servingUnit = .gram
        case "ML", "MLT": servingUnit = .milliliter
        default: servingUnit = nil
        }
        let serving: (Double, MeasureUnit)
        if let size = usable(food.servingSize), size > 0, let servingUnit {
            serving = (size, servingUnit)
        } else {
            serving = (100, .gram)
        }

        let package = food.packageWeight.flatMap(parsePackageSize)
        return FoodLookupResult(
            barcode: barcode.filter(\.isNumber),
            name: productName(description: food.description, brand: food.brandName ?? food.brandOwner),
            servingSize: serving.0,
            servingUnit: serving.1,
            nutrition: per100.scaled(by: serving.0 / 100),
            packageAmount: package?.0,
            packageUnit: package?.1,
            source: .usda
        )
    }

    // The first value for a nutrient, preferring the "per 100 unit" figure the label gave.
    nonisolated private static func usdaValue(_ food: USDASearch.Food, id: Int, unit: String) -> Double? {
        let matches = (food.foodNutrients ?? []).filter {
            $0.nutrientId == id && $0.unitName?.uppercased() == unit && usable($0.value) != nil
        }
        let per100 = matches.first { $0.derivationDescription?.localizedCaseInsensitiveContains("per 100") == true }
        return (per100 ?? matches.first)?.value
    }

    // MARK: - Parsing Open Food Facts

    nonisolated private struct OFFResponse: Decodable {
        struct Product: Decodable {
            let product_name: String?
            let brands: String?
            let serving_quantity: FlexibleNumber?
            let serving_quantity_unit: String?
            let product_quantity: FlexibleNumber?
            let product_quantity_unit: String?
            let quantity: String?
            let nutriments: [String: FlexibleNumber]?
        }
        let status: Int?
        let product: Product?
    }

    nonisolated static func parseOpenFoodFacts(_ data: Data, barcode: String) throws -> FoodLookupResult? {
        let response = try JSONDecoder().decode(OFFResponse.self, from: data)
        // `status` is always there: 1 for a product, 0 for none.
        guard let status = response.status else { throw URLError(.cannotParseResponse) }
        guard status == 1, let product = response.product,
              let rawName = product.product_name, !cleaned(rawName).isEmpty else {
            return nil
        }
        let nutriments = product.nutriments ?? [:]
        func value(_ key: String, _ basis: String) -> Double? { nutriments["\(key)_\(basis)"]?.value }

        let servingUnit = unit(from: product.serving_quantity_unit ?? "g", allowed: [.gram, .milliliter])
        let servingSize = product.serving_quantity?.value
        let nutrition: NutritionFacts
        let serving: (Double, MeasureUnit)

        if let servingSize, servingSize > 0, let servingUnit,
           value("energy-kcal", "serving") != nil || value("proteins", "serving") != nil {
            // Per-serving values straight from the label.
            serving = (servingSize, servingUnit)
            nutrition = NutritionFacts(
                calories: value("energy-kcal", "serving"),
                carbs: value("carbohydrates", "serving"),
                protein: value("proteins", "serving"),
                fat: value("fat", "serving")
            )
        } else {
            let per100 = NutritionFacts(
                calories: value("energy-kcal", "100g"),
                carbs: value("carbohydrates", "100g"),
                protein: value("proteins", "100g"),
                fat: value("fat", "100g")
            )
            if let servingSize, servingSize > 0, let servingUnit {
                serving = (servingSize, servingUnit)
                nutrition = per100.scaled(by: servingSize / 100)
            } else {
                // No serving on the label: describe one "serving" as 100 g.
                serving = (100, .gram)
                nutrition = per100
            }
        }

        var package: (Double, MeasureUnit)?
        if let amount = product.product_quantity?.value, amount > 0,
           let unit = unit(from: product.product_quantity_unit ?? "g", allowed: [.gram, .milliliter]) {
            package = (amount, unit)
        } else if let text = product.quantity {
            package = parsePackageSize(text)
        }

        return FoodLookupResult(
            barcode: barcode.filter(\.isNumber),
            name: productName(description: rawName, brand: product.brands?.components(separatedBy: ",").first),
            servingSize: serving.0,
            servingUnit: serving.1,
            nutrition: nutrition,
            packageAmount: package?.0,
            packageUnit: package?.1,
            source: .openFoodFacts
        )
    }

    // Open Food Facts sometimes sends numbers as text ("39") and sometimes as numbers. In text a
    // dot is always the decimal point, but anyone may have typed it, so "1,500" could be either.
    nonisolated private struct FlexibleNumber: Decodable {
        let value: Double?
        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let number = try? container.decode(Double.self) {
                value = usable(number)
            } else if let text = try? container.decode(String.self) {
                value = usable(number(text, decimal: "."))
            } else {
                value = nil
            }
        }
    }

    // MARK: - Shared helpers

    // The number, or nil when no food could have it (infinite, negative, or absurdly large).
    nonisolated private static func usable(_ value: Double?) -> Double? {
        value.flatMap { (0..<maximumNumber).contains($0) ? $0 : nil }
    }

    // A number from a database, which doesn't say which region it was written for. nil when it
    // can't be read or could mean two numbers. `decimal`: the separator known to be the decimal.
    nonisolated private static func number(_ text: String, decimal: String? = nil) -> Double? {
        guard case .value(let number) = NumberInput.read(text, separators: .init(decimal: decimal, grouping: nil)) else {
            return nil
        }
        return number
    }

    // One short line of visible text. Control characters break rows, and direction overrides
    // can make a name read as something else. The limit counts code points, because a single
    // visible letter can carry thousands of accents.
    nonisolated static func cleaned(_ text: String) -> String {
        // The two joiners hold emoji and some scripts together, so they stay.
        let joiners: Set<UInt32> = [0x200C, 0x200D]
        var visible = String.UnicodeScalarView()
        for scalar in text.unicodeScalars.prefix(maximumNameLength * 4) {
            let isHidden = CharacterSet.controlCharacters.contains(scalar) && !joiners.contains(scalar.value)
            visible.append(isHidden ? " " : scalar)
        }
        // `split` also collapses the gaps left behind.
        let line = String(visible).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return String(String.UnicodeScalarView(line.unicodeScalars.prefix(maximumNameLength)))
    }

    // "CHEERIOS CEREAL" → "Cheerios Cereal", with the brand added when the name lacks it.
    nonisolated static func productName(description: String?, brand: String?) -> String {
        func tidy(_ text: String) -> String {
            let trimmed = cleaned(text)
            return trimmed == trimmed.uppercased() ? trimmed.capitalized : trimmed
        }
        let name = tidy(description ?? "")
        guard let brand = brand.map(tidy), !brand.isEmpty else { return name }
        if name.isEmpty { return brand }
        return name.localizedCaseInsensitiveContains(brand) ? name : cleaned("\(brand) \(name)")
    }

    // "18 ONZ", "510 g", "18 oz/510 g" → the size on the label, preferring a metric one.
    // Only a size that's clear is used. Fractions ("1/2 lb"), ranges ("5-6 oz") and sizes in two
    // parts ("1 lb 8 oz") are left for the user to type, unless a clear one stands beside them.
    // "1,000 g" is a kilo on a US label and could be 1 g on a German one, so a size like that is
    // skipped: the user types it, which is better than being wrong by a thousand times.
    nonisolated static func parsePackageSize(_ text: String) -> (Double, MeasureUnit)? {
        // The number, then a metric unit or another one. Units that `unit(from:)` can't read, like
        // "cl" and "quart", are here because a size beside them may be only part of the whole.
        let pattern = /([.,]?\p{N}[\p{N}.,]*)\s*(?:(kg|kilograms?|grm|grams?|g|mlt|ml|milliliters?|cl|dl|l|liters?|litres?)|(fl\.?\s*oz|onz|ozs?|ounces?|lbs?|pounds?|qts?|quarts?|pts?|pints?|gal|gallons?))\b/
            .ignoresCase()
        var metric: [(Double, MeasureUnit)] = [], other: [(Double, MeasureUnit)] = []
        var hasUnclearMetric = false, hasUnclearOther = false
        // A real size is short. Searching a huge run of digits would freeze the app.
        // Counted in code points, because one visible letter can carry thousands of accents.
        let text = String(String.UnicodeScalarView(text.unicodeScalars.prefix(maximumNameLength)))
        for match in text.matches(of: pattern) {
            let isMetric = match.2 != nil
            let unit = (match.2 ?? match.3).flatMap { Self.unit(from: String($0), allowed: nil) }
            if isWholeNumber(after: text[..<match.1.startIndex]),
               let number = usable(number(String(match.1))), number > 0, let unit {
                if isMetric { metric.append((number, unit)) } else { other.append((number, unit)) }
            } else if isMetric {
                hasUnclearMetric = true
            } else {
                hasUnclearOther = true
            }
        }
        let sizes = metric.isEmpty ? other : metric
        guard let size = sizes.first, !(metric.isEmpty ? hasUnclearOther : hasUnclearMetric) else { return nil }
        // "16 oz/1 lb" is one size written twice; "1 lb 8 oz" isn't. Close isn't enough: "1 lb 15.9 oz".
        let agree = sizes.allSatisfy {
            $0.1.dimension != size.1.dimension
                || abs($0.0 * $0.1.factorToBase / (size.0 * size.1.factorToBase) - 1) < 0.005
        }
        return agree ? size : nil
    }

    // Whether a number is all there, judging by the text before it. Not the "2" in "1/2 lb", the
    // "6" in "5-6 oz", or the "500" in "1 500 g" (1500 g, or one pack of 500 g?). It's fine after
    // nothing, a bracket or "=", a word ("NET WT 15 OZ", "18 oz/510 g"), or a pack count ("6 x").
    nonisolated private static func isWholeNumber(after before: Substring) -> Bool {
        let fine = /(^|[(\[=~≈]|[\p{L}%)\]][.,]?(\s|\s*[\/|:;,]|\s+[-–—]\s)|[1-9][0-9]*\s*[x×])\s*$/.ignoresCase()
        let range = /\p{N}\s*(to|or|and)\s+$/.ignoresCase()
        return before.contains(fine) && !before.contains(range)
    }

    nonisolated private static func unit(from text: String, allowed: Set<MeasureUnit>?) -> MeasureUnit? {
        let key = text.lowercased().replacingOccurrences(of: " ", with: "").replacingOccurrences(of: ".", with: "")
        let unit: MeasureUnit? = switch key {
        case "g", "grm", "gram", "grams": .gram
        case "kg": .kilogram
        case "oz", "onz": .ounce
        case "lb", "lbs": .pound
        case "ml", "mlt": .milliliter
        case "l": .liter
        case "floz": .fluidOunce
        default: nil
        }
        guard let unit else { return nil }
        if let allowed, !allowed.contains(unit) { return nil }
        return unit
    }
}

// Follows a redirect only within the same site over HTTPS, so a lookup (and the user's USDA
// key) can't be passed on to anyone else.
nonisolated final class SameSiteRedirects: NSObject, URLSessionTaskDelegate {
    static func allows(from old: URL?, to new: URL?) -> Bool {
        new?.scheme == "https" && new?.host() != nil && new?.host() == old?.host()
    }

    // The completion-handler form: Swift 6.3's compiler crashes on the `async` one.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(Self.allows(from: response.url, to: request.url) ? request : nil)
    }
}

private extension Result {
    var failure: Failure? {
        if case .failure(let error) = self { error } else { nil }
    }
}
