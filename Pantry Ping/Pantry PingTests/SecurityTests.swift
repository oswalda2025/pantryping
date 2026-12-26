//
//  SecurityTests.swift
//  Pantry PingTests
//

import Foundation
import Testing
@testable import Pantry_Ping

// Anyone can edit Open Food Facts, so its answers are untrusted input.
struct UntrustedLookupTests {
    private func openFoodFacts(name: String = "Oats", calories: String = "100", serving: String = "40",
                               package: String = "500") throws -> FoodLookupResult? {
        let json: [String: Any] = ["status": 1, "product": [
            "product_name": name, "serving_quantity": serving, "serving_quantity_unit": "g",
            "product_quantity": package, "product_quantity_unit": "g",
            "nutriments": ["energy-kcal_serving": calories, "proteins_serving": "5"],
        ]]
        return try FoodLookup.parseOpenFoodFacts(JSONSerialization.data(withJSONObject: json), barcode: "12345678")
    }

    @Test(arguments: ["inf", "nan", "-inf", "infinity", "1e300", "-5"])
    func impossibleNumbersAreDropped(bad: String) throws {
        let result = try #require(try openFoodFacts(calories: bad, serving: bad, package: bad))
        #expect(result.nutrition.calories == nil)
        #expect(result.servingSize == 100, "Falls back to 100 g")
        #expect(result.packageAmount == nil)
    }

    @Test func impossibleUSDANumbersAreDropped() throws {
        let json = #"""
        {"foods":[{"description":"OATS","gtinUpc":"12345678","servingSize":1e300,"servingSizeUnit":"g",
        "packageWeight":"99999999999999999999 g",
        "foodNutrients":[{"nutrientId":1008,"unitName":"KCAL","value":-3},{"nutrientId":1003,"unitName":"G","value":1e300}]}]}
        """#
        let result = try #require(try FoodLookup.parseUSDA(Data(json.utf8), barcode: "12345678"))
        #expect(result.servingSize == 100)
        #expect(result.nutrition.isEmpty)
        #expect(result.packageAmount == nil)
    }

    @Test func namesAreShortenedAndLoseHiddenCharacters() throws {
        let long = try #require(try openFoodFacts(name: String(repeating: "a", count: 50_000)))
        #expect(long.name.count <= FoodLookup.maximumNameLength)
        // A right-to-left override can make text read as something else; line breaks break rows.
        let hidden = try #require(try openFoodFacts(name: "Oats\u{202E}\n\u{0}Milk"))
        #expect(hidden.name == "Oats Milk")
        // Joined emoji and accents are ordinary text and stay.
        #expect(try openFoodFacts(name: "Crème 👨‍👩‍👧")?.name == "Crème 👨‍👩‍👧")
        // Nothing but hidden characters is no name at all.
        #expect(try openFoodFacts(name: "\u{202E}\u{0}") == nil)
    }

    @Test(arguments: ["inf", "nan", "-infinity", "1e999"])
    func typedNumbersMustBeFinite(text: String) {
        #expect(NumberInput.double(text) == nil)
    }
}

struct LookupPrivacyTests {
    @Test func theUSDAKeyIsNeverPartOfTheAddress() {
        let request = FoodLookup.usdaRequest("016000275287", key: "my-secret")
        #expect(request.url?.absoluteString.contains("my-secret") == false)
        #expect(request.url?.absoluteString.contains("query=00016000275287") == true)
        #expect(request.value(forHTTPHeaderField: "X-Api-Key") == "my-secret")
    }

    @Test(arguments: [
        ("https://api.nal.usda.gov/other", true),
        ("http://api.nal.usda.gov/other", false),
        ("https://example.com/other", false),
        ("https://api.nal.usda.gov.example.com/other", false),
    ])
    func redirectsStayOnTheSameSecureSite(target: String, allowed: Bool) {
        let start = URL(string: "https://api.nal.usda.gov/fdc/v1/foods/search")
        #expect(SameSiteRedirects.allows(from: start, to: URL(string: target)) == allowed)
    }
}

struct USDAKeyStoreTests {
    private let store = USDAKeyStore(service: "test-\(UUID().uuidString)")

    @Test func aKeyIsSavedReplacedAndDeleted() {
        defer { store.save("") }
        #expect(store.read() == "")
        #expect(store.save("first"))
        #expect(store.save("second"))
        #expect(store.read() == "second")
        #expect(store.save(""))
        #expect(store.read() == "")
        #expect(store.save(""), "Deleting nothing is fine")
    }

    @Test func aKeyFromAnEarlierVersionMovesOutOfPlainStorage() throws {
        let name = "test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name); store.save("") }
        defaults.set("old-key", forKey: USDAKeyStore.oldDefaultsKey)
        store.moveFromDefaults(defaults)
        #expect(store.read() == "old-key")
        #expect(defaults.string(forKey: USDAKeyStore.oldDefaultsKey) == nil)
        // Running again at every launch must not erase the moved key.
        store.moveFromDefaults(defaults)
        #expect(store.read() == "old-key")
    }
}
