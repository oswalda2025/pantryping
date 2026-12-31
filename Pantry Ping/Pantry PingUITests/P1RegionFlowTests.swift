//
//  P1RegionFlowTests.swift
//  Pantry PingUITests
//

import XCTest

// Typing, saving, and editing numbers on a phone whose region writes "1.500,5".
// The app stays in English; only the region changes.
final class P1RegionFlowTests: PantryPingUITestCase {
    private func launch(region: String) {
        app.terminate()
        app.launchArguments = ["-uiTestingDiskStore", "-resetStore", "-remindersEnabled", "NO", "-hasCompletedOnboarding", "YES",
                               "-appMode", "fitness", "-AppleLanguages", "(en)", "-AppleLocale", region]
        app.launch()
    }

    // 1500 g of flour: a serving of 62,5 g and 1.350,5 kcal.
    private func addFlour() {
        openNewProductForm()
        type("Flour", into: app.textFields["Item name, e.g. Protein Granola"])
        tap(app.buttons["Serving & Nutrition"].firstMatch, until: app.textFields["Serving size"])
        type("62,5", into: app.textFields["Serving size"])
        type("1350,5", into: app.textFields["Calories"])
        scrollTo(app.textFields["Package size"])
        type("1500", into: app.textFields["Package size"])
        app.navigationBars["New Item"].buttons["Save"].tap()
        tap(row("Flour"), until: app.buttons["Use Some"])
    }

    private func value(of field: String) -> String? { app.textFields[field].value as? String }

    func testNumbersSurviveEditingInADecimalCommaRegion() {
        launch(region: "de_DE")
        addFlour()
        XCTAssertTrue(element(containing: "1.500 g").waitForExistence(timeout: 5))

        // "1.234,5" is typed exactly as the region writes it.
        tap(app.buttons["Correct Amount"], until: app.textFields["Actually left"])
        type("1.234,5", into: app.textFields["Actually left"])
        keepScreenshot(named: "Correct amount in Germany")
        app.navigationBars["Correct Amount"].buttons["Save"].tap()
        XCTAssertTrue(element(containing: "1.234,5 g").waitForExistence(timeout: 5))

        // A price, then a second save that doesn't touch it.
        for typed in ["1.249,5", nil] {
            tap(app.buttons["Edit"], until: app.navigationBars["Edit Flour"])
            let price = app.textFields["Price"]
            scrollTo(price)
            if let typed { type(typed, into: price) } else { XCTAssertEqual(value(of: "Price"), "1249,5") }
            app.navigationBars["Edit Flour"].buttons["Save"].tap()
            XCTAssertTrue(app.navigationBars["Edit Flour"].waitForNonExistence(timeout: 5))
            // Typed the region's way, but always shown as US dollars (see `Money`).
            let shown = element(containing: "$1,249.50")
            scrollTo(shown)
            XCTAssertTrue(shown.exists)
            for _ in 0..<4 { app.swipeDown() }
        }

        // The prefilled numbers have no thousands separator and use a comma. Saving the form
        // with only the name changed must keep them: 62,5 used to come back as 625.
        let editProduct = app.buttons["Edit Saved Product"]
        scrollTo(editProduct)
        let name = app.textFields["Item name, e.g. Protein Granola"]
        tap(editProduct, until: name)
        if !app.textFields["Serving size"].exists { app.buttons["Serving & Nutrition"].firstMatch.tap() }
        XCTAssertTrue(app.textFields["Serving size"].waitForExistence(timeout: 5))
        XCTAssertEqual(value(of: "Serving size"), "62,5")
        XCTAssertEqual(value(of: "Calories"), "1350,5")
        for _ in 0..<3 where !name.isHittable { app.swipeDown() }
        type(" Mix", into: name)
        app.navigationBars.buttons["Save"].tap()
        XCTAssertTrue(app.navigationBars.buttons["Save"].waitForNonExistence(timeout: 5))
        for _ in 0..<4 { app.swipeDown() }
        XCTAssertTrue(element(containing: "1.234,5 g").waitForExistence(timeout: 5))

        // All of it is really in the database.
        sleep(3)
        app.terminate()
        app.launchArguments.removeAll { $0 == "-resetStore" }
        app.launch()
        tap(row("Flour"), until: app.buttons["Use Some"])
        XCTAssertTrue(element(containing: "1.234,5 g").waitForExistence(timeout: 5))
        let serving = element(containing: "62,5 g")
        scrollTo(serving)
        XCTAssertTrue(serving.exists)
    }

    // In France "1.500" could be 1.5 or 1500, so the form asks instead of guessing.
    func testANumberWithTwoMeaningsIsNotSaved() {
        launch(region: "fr_FR")
        addFlour()
        tap(app.buttons["Correct Amount"], until: app.textFields["Actually left"])
        type("1.200", into: app.textFields["Actually left"])
        XCTAssertTrue(element(containing: "could mean two different numbers").waitForExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars["Correct Amount"].buttons["Save"].isEnabled)
        keepScreenshot(named: "A number with two meanings in France")
    }
}
