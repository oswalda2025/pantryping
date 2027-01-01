//
//  LaunchBlockerFlowTests.swift
//  Pantry PingUITests
//

import XCTest

// The launch blockers (P0) as a person would meet them.
final class LaunchBlockerFlowTests: PantryPingUITestCase {
    private func relaunch(with extra: [String]) {
        app.terminate()
        app.launchArguments = ["-uiTestingDiskStore", "-remindersEnabled", "NO", "-hasCompletedOnboarding", "YES",
                               "-appMode", "fitness"] + extra
        app.launch()
    }

    // A failed save must be announced even when the change was made inside a sheet.
    func testAFailedSaveIsAnnouncedOverAnOpenSheet() {
        relaunch(with: ["-resetStore", "-seedSamples"])
        XCTAssertTrue(row("Strawberries").waitForExistence(timeout: 15))
        relaunch(with: ["-failSaves"])

        tap(app.buttons["Saved Products"], until: app.navigationBars["Saved Products"])
        tap(row("Eggs"), until: app.buttons["Add to Shopping List"])
        app.buttons["Add to Shopping List"].tap()

        let alert = app.alerts["Changes Not Saved"]
        XCTAssertTrue(alert.waitForExistence(timeout: 15))
        keepScreenshot(named: "Failed save alert")
        alert.buttons["Try Again"].tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 15), "Still failing, so it must say so again")
        alert.buttons["Not Now"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
        // The sheet the change was made in is still open underneath.
        XCTAssertTrue(app.navigationBars["Eggs"].exists)

        // Back on the main screen, a strip keeps saying that the change isn't saved.
        app.navigationBars["Eggs"].buttons.firstMatch.tap()
        app.navigationBars["Saved Products"].buttons["Done"].tap()
        XCTAssertTrue(element(containing: "Changes not saved").waitForExistence(timeout: 5))
    }

    func testChangesAreSavedWithoutLeavingTheApp() {
        relaunch(with: ["-resetStore", "-seedSamples"])
        tap(row("Spinach"), until: app.buttons["Thrown Away"])
        app.buttons["Thrown Away"].tap()
        XCTAssertTrue(row("Spinach").waitForNonExistence(timeout: 5))
        // Killed without going to the Home Screen first, so only the automatic save can help.
        sleep(3)
        relaunch(with: [])
        XCTAssertTrue(row("Strawberries").waitForExistence(timeout: 15))
        XCTAssertFalse(row("Spinach").exists, "Throwing it away wasn't saved")
    }

    func testAnUnreadableDatabaseIsExplainedAndStartFreshIsHonest() {
        relaunch(with: ["-resetStore", "-breakStore"])
        let problem = app.alerts["Saved Data Couldn't Be Opened"]
        XCTAssertTrue(problem.waitForExistence(timeout: 15))
        problem.buttons["Start Fresh…"].tap()
        let confirm = app.alerts["Start Fresh?"].buttons["Start Fresh"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        confirm.tap()
        let done = app.alerts["Reopen Pantry Ping"]
        XCTAssertTrue(done.waitForExistence(timeout: 10))
        done.buttons["OK"].tap()
        let notice = element(containing: "changes won't be saved")
        XCTAssertTrue(notice.waitForExistence(timeout: 5))
        XCTAssertLessThanOrEqual(notice.frame.maxY, app.buttons["Settings"].frame.minY,
                                 "The notice must sit above the toolbar, not over it")
        keepScreenshot(named: "Temporary kitchen notice")

        relaunch(with: [])
        XCTAssertTrue(app.buttons["Try Sample Items"].waitForExistence(timeout: 15))
        XCTAssertFalse(element(containing: "changes won't be saved").exists)
    }

    private func openEditForm(of name: String) {
        search(name)
        tap(row(name), until: app.buttons["Use Some"])
        tap(app.buttons["Edit"], until: app.segmentedControls.buttons["Freezer"])
    }

    // Edit → Fridge on frozen food marks it Thawed.
    func testMovingFrozenFoodToTheFridgeInEditThawsIt() {
        loadSamples()
        openEditForm(of: "Chicken")
        app.segmentedControls.buttons["Fridge"].tap()
        XCTAssertTrue(element(containing: "Will be marked Thawed").waitForExistence(timeout: 5))
        XCTAssertFalse(element(containing: "turned off").exists, "This item has no date to turn off")
        app.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["Add a Use-By Date"].waitForExistence(timeout: 10))
        // Below the fold on a small phone.
        for _ in 0..<8 where !element(containing: "Food State: Thawed").exists {
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(element(containing: "Food State: Thawed").waitForExistence(timeout: 10))
    }

    // Edit → Freezer on dated food: the old date goes off visibly, comes back if the move is
    // undone, and saving marks the food Frozen.
    func testMovingDatedFoodToTheFreezerInEditTurnsItsDateOff() {
        loadSamples()
        openEditForm(of: "Milk")
        let toggle = app.switches["Use-by date"]
        XCTAssertEqual(toggle.value as? String, "1")
        app.segmentedControls.buttons["Freezer"].tap()
        XCTAssertTrue(element(containing: "Will be marked Frozen").waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "0")
        keepScreenshot(named: "Edit: into the freezer")
        app.segmentedControls.buttons["Fridge"].tap()
        XCTAssertTrue(element(containing: "Will be marked Frozen").waitForNonExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "1")
        app.segmentedControls.buttons["Freezer"].tap()
        app.buttons["Save"].tap()
        XCTAssertTrue(element(containing: "Food State: Frozen").waitForExistence(timeout: 10))
        XCTAssertTrue(element(containing: "Frozen today").exists)
    }

    // A meal's suggested date goes off when it's moved to the freezer and comes back, still
    // marked "suggested", when it's moved back before saving.
    func testMovingAMealBackRestoresItsSuggestedDate() {
        loadSamples()
        tap(app.buttons["Meals"].firstMatch, until: row("Chicken Rice Bowls"))
        tap(row("Chicken Rice Bowls"), until: app.buttons["Eat a Portion"])
        app.buttons["Edit"].firstMatch.tap()
        let toggle = app.switches["Use-by date"]
        scrollTo(app.segmentedControls.buttons["Freezer"])
        app.segmentedControls.buttons["Freezer"].tap()
        scrollTo(toggle)
        XCTAssertEqual(toggle.value as? String, "0")
        for _ in 0..<4 where !app.segmentedControls.buttons["Fridge"].isHittable { app.swipeDown() }
        app.segmentedControls.buttons["Fridge"].tap()
        scrollTo(toggle)
        XCTAssertEqual(toggle.value as? String, "1")
        app.buttons["Save"].tap()
        XCTAssertTrue(element(containing: "suggested").waitForExistence(timeout: 10))
    }

    func testCancellingAPurchaseKeepsTheShoppingEntry() {
        tap(app.buttons["Shopping"].firstMatch, until: app.textFields["Add an item"])
        type("Bananas", into: app.textFields["Add an item"])
        app.buttons["Add"].tap()
        tap(app.buttons["Buy Bananas"], until: app.navigationBars["New Item"])
        app.navigationBars["New Item"].buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["New Item"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Buy Bananas"].exists)
    }

    func testPrivacyPolicyIsReachableInSettings() {
        tap(app.buttons["Settings"], until: app.navigationBars["Settings"])
        let link = app.buttons["Privacy Policy"]
        scrollTo(link)
        tap(link, until: app.navigationBars["Privacy Policy"])
        XCTAssertTrue(element(containing: "Open Food Facts").exists)
        XCTAssertTrue(element(containing: "USDA FoodData Central").exists)
        keepScreenshot(named: "Privacy policy")
    }

    // The user's USDA key lives in the Keychain, so it must survive closing Settings and
    // restarting the app, and be gone once cleared.
    func testAUSDAKeyIsRememberedAndCanBeCleared() {
        func openKeyField() -> XCUIElement {
            tap(app.buttons["Settings"], until: app.navigationBars["Settings"])
            let field = app.textFields["USDA API key (optional)"]
            scrollTo(field)
            return field
        }
        type("abc123", into: openKeyField())
        app.navigationBars["Settings"].buttons["Done"].tap()
        app.terminate()
        app.launch()
        let field = openKeyField()
        XCTAssertEqual(field.value as? String, "abc123")
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 10))
        app.navigationBars["Settings"].buttons["Done"].tap()
        app.terminate()
        app.launch()
        XCTAssertNotEqual(openKeyField().value as? String, "abc123")
    }
}
