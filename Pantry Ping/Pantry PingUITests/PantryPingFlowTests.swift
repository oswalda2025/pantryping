//
//  PantryPingFlowTests.swift
//  Pantry PingUITests
//

import XCTest

// End-to-end checks of the core kitchen flows, tapping through the real app.
// UI tests still use XCTest: Swift Testing doesn't drive the UI yet.
final class PantryPingFlowTests: PantryPingUITestCase {

    func testEmptyStateIsShownOnFirstLaunch() {
        XCTAssertTrue(app.staticTexts["Your kitchen is empty"].waitForExistence(timeout: 5))
    }

    func testAddGroceryShowsCountdown() {
        openNewProductForm()
        type("Oat Milk", into: app.textFields["Item name, e.g. Protein Granola"])
        let quickPick = app.buttons["+3 days"]
        scrollTo(quickPick)
        quickPick.tap()
        app.navigationBars["New Item"].buttons["Save"].tap()

        let newRow = row("Oat Milk")
        XCTAssertTrue(newRow.waitForExistence(timeout: 10))
        XCTAssertTrue(newRow.label.contains("3 days left"), "Row label was: \(newRow.label)")
        XCTAssertTrue(app.staticTexts["Use Soon"].exists)
    }

    // "How many" makes separate items; "3 months+" puts them at the bottom, in Your Food.
    func testBuyingTwoOfTheSameItemMakesTwoSeparateItems() {
        openNewProductForm()
        type("Black Beans", into: app.textFields["Item name, e.g. Protein Granola"])
        let stepper = app.steppers.firstMatch
        scrollTo(stepper)
        stepper.buttons["Increment"].tap()
        reach(element(containing: "Adds 2 separate items"))
        XCTAssertTrue(element(containing: "Adds 2 separate items").waitForExistence(timeout: 5))
        let longShelfLife = app.buttons["3 months+"]
        scrollTo(longShelfLife)
        longShelfLife.tap()
        keepScreenshot(named: "New item, two cans")
        app.navigationBars["New Item"].buttons["Save"].tap()

        let cans = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Black Beans"))
        XCTAssertTrue(cans.element(boundBy: 1).waitForExistence(timeout: 10), "Two separate items")
        XCTAssertEqual(cans.count, 2)
        XCTAssertTrue(app.staticTexts["Your Food"].exists)
        XCTAssertTrue(cans.firstMatch.label.contains("days left"), "Row label was: \(cans.firstMatch.label)")
        // The purchase date tells them apart.
        XCTAssertTrue(cans.firstMatch.label.contains("Bought"), "Row label was: \(cans.firstMatch.label)")
    }

    func testSaveIsDisabledWithoutAName() {
        openNewProductForm()
        let save = app.navigationBars["New Item"].buttons["Save"]
        XCTAssertTrue(save.exists)
        XCTAssertFalse(save.isEnabled)
    }

    func testSampleGroceriesAreGroupedByUrgency() {
        loadSamples()
        keepScreenshot(named: "Kitchen with sample groceries")
        XCTAssertTrue(app.staticTexts["Past Date"].exists)
        XCTAssertTrue(app.staticTexts["Needs Attention"].exists)
        XCTAssertTrue(row("Strawberries").label.contains("Past date · yesterday"))
        XCTAssertTrue(row("Milk").label.contains("Expires tomorrow"))

        // Lists only create rows that are on screen, so filter to the Freezer to reach the chicken.
        let chicken = row("Chicken Breast")
        tap(app.segmentedControls.buttons["Freezer"], until: chicken)
        XCTAssertTrue(chicken.label.contains("Frozen 4 days ago"), "Row label was: \(chicken.label)")
    }

    func testUsedUpMovesItemToHistory() {
        loadSamples()
        tap(row("Milk"), until: app.buttons["Used Up"])
        app.buttons["Used Up"].tap()

        XCTAssertTrue(row("Spinach").waitForExistence(timeout: 5))
        XCTAssertFalse(row("Milk").exists)

        tap(app.buttons["History"].firstMatch, until: app.segmentedControls.buttons["Past Items"])
        let historyRow = row("Milk")
        tap(app.segmentedControls.buttons["Past Items"], until: historyRow)
        XCTAssertTrue(historyRow.label.contains("Used up today"), "History label was: \(historyRow.label)")
    }

    func testFreezeMovesItemToFreezer() {
        loadSamples()
        search("Yogurt")
        tap(row("Greek Yogurt"), until: app.buttons["Use Some"])
        reach(app.buttons["Freeze"])
        let sheetBar = app.navigationBars["Freeze Greek Yogurt"]
        tap(app.buttons["Freeze"], until: sheetBar)
        keepScreenshot(named: "Freeze sheet")
        sheetBar.buttons["Freeze"].tap()

        // The sample kitchen's notice makes the page shorter, so reaching Freeze can scroll
        // the date at the top out of the list. Scroll back up before checking it.
        XCTAssertTrue(app.buttons["Thaw"].waitForExistence(timeout: 5))
        let frozenToday = element(containing: "Frozen today")
        scrollUpTo(frozenToday)
        XCTAssertTrue(frozenToday.waitForExistence(timeout: 5))
    }

    func testDeleteFromDetailRemovesItem() {
        loadSamples()
        search("Rice")
        tap(row("Rice"), until: app.buttons["Use Some"])
        let delete = app.buttons["Delete Item"]
        scrollTo(delete)
        delete.tap()

        let confirm = app.buttons["Delete"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()

        // Back on the list, the search for "Rice" now finds nothing.
        XCTAssertTrue(app.staticTexts["No Results for \u{201C}Rice\u{201D}"].waitForExistence(timeout: 10))
        XCTAssertFalse(row("Rice").exists)
    }

    func testLocationFilterAndSearch() {
        loadSamples()
        tap(app.segmentedControls.buttons["Pantry"], until: row("Rice"))
        XCTAssertFalse(row("Milk").exists)

        tap(app.segmentedControls.buttons["All"], until: row("Milk"))
        search("egg")
        XCTAssertTrue(row("Eggs").waitForExistence(timeout: 5))
        XCTAssertFalse(row("Spinach").exists)
    }
}
