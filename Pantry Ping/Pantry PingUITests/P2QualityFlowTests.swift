//
//  P2QualityFlowTests.swift
//  Pantry PingUITests
//

import XCTest

// Meals weighed after they were saved, bringing a finished meal back, and problems that can't
// be missed — in the real app.
final class P2QualityFlowTests: PantryPingUITestCase {
    private func openMeal(_ name: String) {
        tap(app.tabBars.buttons["Meals"], until: row(name))
        tap(row(name), until: app.buttons["Eat a Portion"])
    }

    // Tapping the far end puts the cursor after the digit, so delete removes it.
    private func replaceOneDigit(in field: XCUIElement, with text: String) {
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap()
        field.typeText(XCUIKeyboardKey.delete.rawValue + text)
        dismissKeyboard()
        XCTAssertEqual(field.value as? String, text)
    }

    // A meal saved with portions only gets its weight in Edit. From then on it can be eaten by
    // the gram.
    func testAMealWeighedLaterCanBeEatenByTheGram() {
        tap(app.tabBars.buttons["Meals"], until: app.buttons["New Meal Prep"].firstMatch)
        tap(app.buttons["New Meal Prep"].firstMatch, until: app.textFields["Meal name, e.g. Chicken Rice Bowls"])
        type("Chili", into: app.textFields["Meal name, e.g. Chicken Rice Bowls"])

        // A number that can't be right is explained in an alert, wherever the form is scrolled to.
        type("0", into: app.textFields["Portions"])
        app.navigationBars["New Meal Prep"].buttons["Save"].tap()
        let problem = app.alerts["Couldn't Save"]
        XCTAssertTrue(problem.waitForExistence(timeout: 5))
        XCTAssertTrue(problem.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Portions")).firstMatch.exists)
        problem.buttons["OK"].tap()
        XCTAssertTrue(problem.waitForNonExistence(timeout: 5))

        replaceOneDigit(in: app.textFields["Portions"], with: "4")
        app.navigationBars["New Meal Prep"].buttons["Save"].tap()

        openMeal("Chili")
        tap(app.navigationBars.buttons["Edit"], until: app.navigationBars["Edit Meal"])
        type("400", into: app.textFields["Cooked weight"])
        app.navigationBars["Edit Meal"].buttons["Save"].tap()
        XCTAssertTrue(app.navigationBars["Edit Meal"].waitForNonExistence(timeout: 5))

        tap(app.buttons["Eat a Portion"], until: app.navigationBars["Eat Chili"])
        choose("g", inPicker: picker("Unit"))
        replaceOneDigit(in: app.textFields["Amount"], with: "150")
        app.navigationBars["Eat Chili"].buttons["Save"].tap()
        XCTAssertTrue(element(containing: regional("2.5 portions · 250 g")).waitForExistence(timeout: 5))
    }

    func testAFinishedMealCanBeBroughtBackAtOnce() {
        loadSamples()
        openMeal("Chicken Rice Bowls")
        let no = app.buttons["No, Just Mark Used Up"]
        tap(app.buttons["Used Up"], until: no)
        let undo = app.buttons["Undo"]
        tap(no, until: undo)
        keepScreenshot(named: "Meal undo banner")
        XCTAssertGreaterThanOrEqual(undo.frame.height, 44)
        undo.tap()
        XCTAssertTrue(undo.waitForNonExistence(timeout: 5))
        XCTAssertTrue(row("Chicken Rice Bowls").label.contains("3 portions left"), row("Chicken Rice Bowls").label)
    }

    func testTheFoodLogDayButtonsAreEasyToTap() {
        loadSamples()
        app.tabBars.buttons["Log"].tap()
        let previous = app.buttons["Previous Day"]
        XCTAssertTrue(previous.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(previous.frame.width, 44)
        XCTAssertGreaterThanOrEqual(previous.frame.height, 44)
        previous.tap()
        XCTAssertTrue(app.staticTexts["Yesterday"].waitForExistence(timeout: 5))
        XCTAssertTrue(element(containing: "Chicken Rice Bowls").waitForExistence(timeout: 5))
        app.buttons["Next Day"].tap()
        XCTAssertTrue(app.staticTexts["Today"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Next Day"].isEnabled)
    }
}
