//
//  BarcodeFlowTests.swift
//  Pantry PingUITests
//

import XCTest

// Scan (typed, since the Simulator has no camera) → pre-filled product → saved →
// scanning again recognizes it. Uses a stubbed lookup instead of the internet.
final class BarcodeFlowTests: PantryPingUITestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-remindersEnabled", "NO", "-hasCompletedOnboarding", "YES", "-appMode", "fitness", "-stubFoodLookup"]
        app.launch()
    }

    private func lookUp(_ code: String) {
        tap(app.buttons["Add Item"].firstMatch, until: app.buttons["Scan Barcode"])
        tap(app.buttons["Scan Barcode"], until: app.textFields["Barcode number"])
        type(code, into: app.textFields["Barcode number"])
        app.buttons["Look Up"].tap()
    }

    func testScannedProductIsPrefilledSavedAndRecognizedNextTime() {
        lookUp("016000275287")
        XCTAssertTrue(element(containing: "Found in Open Food Facts").waitForExistence(timeout: 10))
        XCTAssertEqual(app.textFields["Item name, e.g. Protein Granola"].value as? String, "Cheerios")
        keepScreenshot(named: "Scanned product form")
        // A barcode can't say when it was bought or when it expires: Save waits for a date.
        let save = app.navigationBars["New Item"].buttons["Save"]
        XCTAssertFalse(save.isEnabled)
        XCTAssertTrue(element(containing: "Enter when you bought this item").exists)
        app.buttons["+2 weeks"].tap()
        XCTAssertTrue(save.isEnabled)
        save.tap()

        // 510 g box of 39 g servings.
        let cheerios = row("Cheerios")
        XCTAssertTrue(cheerios.waitForExistence(timeout: 10))
        XCTAssertTrue(cheerios.label.contains(regional("510 g · 13.08 servings")), "Row label was: \(cheerios.label)")

        // The purchase date was never entered, so it says so instead of showing today.
        tap(cheerios, until: app.buttons["Use Some"])
        let purchased = element(containing: "Purchased")
        scrollTo(purchased)
        XCTAssertTrue(element(containing: "Not entered").exists)
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // Scanning the same barcode again goes straight to Buy Again — still with no date assumed.
        lookUp("016000275287")
        XCTAssertTrue(app.navigationBars["Buy Again"].waitForExistence(timeout: 10))
        XCTAssertTrue(element(containing: "Serving 39 g").exists)
        XCTAssertFalse(app.navigationBars["Buy Again"].buttons["Save"].isEnabled)
    }

    func testUnknownBarcodeStillLetsYouAddTheProduct() {
        lookUp("000000000017")
        XCTAssertTrue(element(containing: "wasn't found").waitForExistence(timeout: 10))
        // Only a purchase date this time: the use-by date stays empty.
        // Before the name: on a small phone, typing it scrolls the date switch out of view.
        app.switches["Purchase date"].switches.firstMatch.tap()
        type("Mystery Snack", into: app.textFields["Item name, e.g. Protein Granola"])
        app.navigationBars["New Item"].buttons["Save"].tap()
        XCTAssertTrue(row("Mystery Snack").waitForExistence(timeout: 10))

        // Now it's recognized.
        lookUp("000000000017")
        XCTAssertTrue(app.navigationBars["Buy Again"].waitForExistence(timeout: 10))
    }

    func testWithoutAConnectionAddByHandKeepsTheBarcode() {
        lookUp("999999999993")
        XCTAssertTrue(element(containing: "Couldn't reach").waitForExistence(timeout: 10))
        // A number of the wrong length takes the old barcode's button away with its message.
        let field = app.textFields["Barcode number"]
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12) + "123456789")
        app.buttons["Look Up"].tap()
        XCTAssertTrue(element(containing: "doesn't look like").waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Add by Hand"].exists)
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 9) + "999999999993")
        app.buttons["Look Up"].tap()
        XCTAssertTrue(element(containing: "Couldn't reach").waitForExistence(timeout: 10))
        tap(app.buttons["Add by Hand"], until: app.textFields["Item name, e.g. Protein Granola"])
        // Before the name: on a small phone, typing it scrolls the date switch out of view.
        app.switches["Purchase date"].switches.firstMatch.tap()
        type("Offline Snack", into: app.textFields["Item name, e.g. Protein Granola"])
        app.navigationBars["New Item"].buttons["Save"].tap()
        XCTAssertTrue(row("Offline Snack").waitForExistence(timeout: 10))

        lookUp("999999999993")
        XCTAssertTrue(app.navigationBars["Buy Again"].waitForExistence(timeout: 10))
    }
}
