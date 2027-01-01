//
//  ModeAndCorrectionFlowTests.swift
//  Pantry PingUITests
//

import XCTest

// Casual/Fitness Mode, correcting amounts and meals, and undoing a Used Up — in the real app.
final class ModeAndCorrectionFlowTests: PantryPingUITestCase {

    private func launch(_ extra: [String]) {
        app.terminate()
        app.launchArguments = ["-uiTesting", "-remindersEnabled", "NO", "-hasCompletedOnboarding", "YES"] + extra
        app.launch()
    }

    private func openGranola() {
        tap(app.tabBars.buttons["Kitchen"], until: app.searchFields.firstMatch)
        search("Granola")
        tap(row("Quaker Protein Granola"), until: app.buttons["Use Some"])
    }

    // Scrolls the whole screen and checks the text never appears.
    private func assertNotOnScreen(_ text: String, _ message: String) {
        for _ in 0..<6 {
            XCTAssertFalse(element(containing: text).exists, message)
            app.swipeUp()
        }
        XCTAssertFalse(element(containing: text).exists, message)
    }

    private func setMode(_ mode: String) {
        // While searching, iOS swaps the toolbar for the search bar's own button
        // ("Close" on iOS 26, "Cancel" before).
        for label in ["Close", "Cancel"] where app.navigationBars.buttons[label].exists {
            app.navigationBars.buttons[label].tap()
        }
        tap(app.buttons["Settings"], until: app.navigationBars["Settings"])
        let option = app.buttons[mode]
        scrollTo(option)
        option.tap()
        app.navigationBars["Settings"].buttons["Done"].tap()
    }

    func testCasualModeHidesNutritionAndUsesEstimates() {
        launch(["-appMode", "casual"])
        loadSamples()
        XCTAssertFalse(app.tabBars.buttons["Log"].exists)

        openGranola()
        // Lists only create rows on screen, so scroll through the whole screen before checking.
        assertNotOnScreen("260 kcal", "Calories are hidden in Casual Mode")
        let useSome = app.buttons["Use Some"]
        scrollUpTo(useSome)
        tap(useSome, until: app.navigationBars["Use Some"])
        XCTAssertFalse(app.staticTexts["Reason"].exists)
        tap(row("Half"), until: element(containing: "Leaves about"))
        keepScreenshot(named: "Casual use some")
        app.navigationBars["Use Some"].buttons["Save"].tap()

        XCTAssertTrue(app.navigationBars["Use Some"].waitForNonExistence(timeout: 10))

        // Half of the 279 g left. It's at the top, which may be scrolled out of view.
        // The whole text, because History mentions "139.5 g" too.
        let amountLeft = element(containing: regional("139.5 g · 2.25 servings left"))
        scrollUpTo(amountLeft)
        XCTAssertTrue(amountLeft.waitForExistence(timeout: 10))
        let history = app.staticTexts["History"]
        scrollTo(history)
        XCTAssertTrue(element(containing: regional("about 139.5 g")).exists, "Estimated uses are labeled as estimates")
    }

    func testSwitchingModesHidesAndRestoresNutritionWithoutLosingIt() {
        launch(["-resetMode"])
        loadSamples()
        openGranola()
        let calories = element(containing: "260 kcal")
        scrollTo(calories)
        XCTAssertTrue(calories.exists)
        app.navigationBars.buttons.element(boundBy: 0).tap()

        setMode("Casual")
        XCTAssertFalse(app.tabBars.buttons["Log"].waitForExistence(timeout: 2))
        openGranola()
        assertNotOnScreen("260 kcal", "Calories are hidden in Casual Mode")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        setMode("Fitness")
        XCTAssertTrue(app.tabBars.buttons["Log"].waitForExistence(timeout: 5))
        openGranola()
        scrollTo(calories)
        XCTAssertTrue(calories.exists, "Nutrition comes back unchanged")
    }

    func testModeIsRememberedAfterRestart() {
        launch(["-resetMode"])
        setMode("Casual")
        XCTAssertFalse(app.tabBars.buttons["Log"].exists)
        launch([])
        XCTAssertTrue(app.tabBars.buttons["Kitchen"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.tabBars.buttons["Log"].exists, "Casual Mode should survive a restart")
        launch(["-resetMode"])
    }

    func testCorrectAmountFixesTheNumberWithoutLoggingIt() {
        loadSamples()
        openGranola()
        tap(app.buttons["Correct Amount"], until: app.navigationBars["Correct Amount"])
        type("200", into: app.textFields["Actually left"])
        keepScreenshot(named: "Correct amount")
        app.navigationBars["Correct Amount"].buttons["Save"].tap()

        XCTAssertTrue(element(containing: regional("200 g · 3.23 servings left")).waitForExistence(timeout: 10))
        let history = app.staticTexts["History"]
        scrollTo(history)
        XCTAssertTrue(element(containing: "Amount corrected").exists)

        // The Food Log still has only the 31 g eaten in the samples: a correction isn't eating.
        tap(app.tabBars.buttons["Log"], until: app.staticTexts["Food Log"])
        let granolaEntries = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", "Quaker Protein Granola,"))
        XCTAssertTrue(granolaEntries.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(granolaEntries.count, 1)
        XCTAssertTrue(granolaEntries.firstMatch.label.contains("31 g"), "Entry: \(granolaEntries.firstMatch.label)")
    }

    func testEditingAMealIngredientMovesOnlyTheDifference() {
        loadSamples()
        tap(app.tabBars.buttons["Meals"], until: row("Chicken Rice Bowls"))
        tap(row("Chicken Rice Bowls"), until: app.buttons["Eat a Portion"])
        tap(app.navigationBars.buttons["Edit"], until: app.navigationBars["Edit Meal"])

        // The sample meal took 180 g of rice; it was really 150 g.
        tap(row("Rice"), until: app.navigationBars["Ingredient Amount"])
        type("150", into: app.textFields["Amount"])
        app.navigationBars["Ingredient Amount"].buttons["Save"].tap()
        keepScreenshot(named: "Edit meal")
        app.navigationBars["Edit Meal"].buttons["Save"].tap()
        XCTAssertTrue(app.buttons["Eat a Portion"].waitForExistence(timeout: 10))

        // 1000 g − 150 g. Not 1000 − 180 − 150, and not 1000 − 180 + 180.
        tap(app.tabBars.buttons["Kitchen"], until: app.searchFields.firstMatch)
        search("Rice")
        XCTAssertTrue(element(containing: "850 g").waitForExistence(timeout: 10))
    }

    func testUndoBannerAfterSwipe() {
        loadSamples()
        let milk = row("Milk")
        XCTAssertTrue(milk.waitForExistence(timeout: 5))
        reach(milk)
        milk.swipeRight()
        tap(app.buttons["Used Up"], until: app.buttons["Undo"])
        app.buttons["Undo"].tap()
        XCTAssertTrue(row("Milk").waitForExistence(timeout: 5))
    }

    func testUndoBannerBringsBackAMistappedItem() {
        loadSamples()
        tap(row("Milk"), until: app.buttons["Used Up"])
        app.buttons["Used Up"].tap()
        let undo = app.buttons["Undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        keepScreenshot(named: "Undo banner")
        undo.tap()
        XCTAssertTrue(row("Milk").waitForExistence(timeout: 5))
    }
}
