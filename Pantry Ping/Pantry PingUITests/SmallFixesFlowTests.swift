//
//  SmallFixesFlowTests.swift
//  Pantry PingUITests
//

import XCTest

final class SmallFixesFlowTests: PantryPingUITestCase {
    // Apple's smallest comfortable size for something you tap.
    func testDateShortcutsAndSampleButtonAreBigEnoughToTap() {
        let samples = app.buttons["Try Sample Items"]
        XCTAssertTrue(samples.waitForExistence(timeout: 10))
        XCTAssertGreaterThanOrEqual(samples.frame.height, 44)

        openNewProductForm()
        let shortcut = app.buttons["+1 week"]
        scrollTo(shortcut)
        XCTAssertGreaterThanOrEqual(shortcut.frame.height, 44)
    }

    // A space after a suggested word must not empty any of the four search boxes.
    func testAPaddedSearchFindsTheSameFoodInAllFourBoxes() {
        func type(_ text: String, inSearch prompt: String) {
            let field = app.searchFields[prompt]
            tap(field, until: app.keyboards.firstMatch)
            field.typeText(text)
        }
        func startOver() {
            app.terminate()
            app.launch()
            loadSamples()
        }
        loadSamples()

        // 1. The kitchen.
        type("Yogurt ", inSearch: "Search your kitchen")
        XCTAssertTrue(row("Greek Yogurt").waitForExistence(timeout: 5))
        XCTAssertTrue(row("Strawberries").waitForNonExistence(timeout: 5))

        // 2. Saved products.
        startOver()
        tap(app.buttons["Saved Products"], until: app.navigationBars["Saved Products"])
        type("Eggs ", inSearch: "Search products")
        // Product rows read "name, category". The kitchen's own rows, which can still be seen
        // behind a sheet, read "name, place, date".
        XCTAssertTrue(row("Eggs, Dairy").waitForExistence(timeout: 5))
        XCTAssertTrue(row("Spinach, Produce").waitForNonExistence(timeout: 5))

        // 3. Buy again, when adding an item.
        startOver()
        tap(app.buttons["Add Item"].firstMatch, until: app.buttons["New Item"])
        type("Eggs ", inSearch: "Search saved products")
        XCTAssertTrue(app.staticTexts["Buy Again"].waitForExistence(timeout: 5))
        XCTAssertTrue(row("Eggs, Dairy").exists)
        XCTAssertTrue(row("Spinach, Produce").waitForNonExistence(timeout: 5))

        // 4. A meal's ingredient.
        startOver()
        tap(app.buttons["Meals"].firstMatch, until: app.buttons["New Meal Prep"].firstMatch)
        tap(app.buttons["New Meal Prep"].firstMatch, until: app.buttons["Add Ingredient"])
        tap(app.buttons["Add Ingredient"], until: app.buttons["From Kitchen"])
        type("Rice ", inSearch: "Search your kitchen")
        let option = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Rice,")).firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["No matches in your kitchen."].exists)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Spinach,")).firstMatch.exists)
        keepScreenshot(named: "Padded ingredient search")
    }
}
