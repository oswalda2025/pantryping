//
//  LargeTextCoverageFlowTests.swift
//  Pantry PingUITests
//
//  At large text, the empty-screen messages must never lie over a control.
//  Every test taps the middle of the control and checks what actually happens.
//

import XCTest

final class LargeTextCoverageFlowTests: PantryPingUITestCase {
    private let sizes = ["AccessibilityXL", "AccessibilityXXXL"]
    private let kitchen = ["-remindersEnabled", "NO", "-hasCompletedOnboarding", "YES", "-appMode", "casual"]

    private func launch(_ arguments: [String], textSize: String? = nil) {
        app.terminate()
        app.launchArguments = arguments
            + (textSize.map { ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\($0)"] } ?? [])
        app.launch()
    }

    // A tap where a finger would land: whatever is drawn there gets it.
    private func tapMiddle(of element: XCUIElement) {
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    // Short drags until the element is clear of the + button and tab bar. A whole swipe
    // carries the place filter off the top at the largest text sizes.
    private func bringAboveAddButton(_ element: XCUIElement) {
        let add = app.buttons["Add Item"].firstMatch
        for _ in 0..<6 where !element.exists || element.frame.maxY > add.frame.minY {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).press(
                forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)),
                withVelocity: .slow, thenHoldForDuration: 0.3)
        }
    }

    func testAddButtonWorksOnAnEmptyKitchen() {
        for size in sizes {
            launch(["-uiTesting"] + kitchen, textSize: size)
            let add = app.buttons["Add Item"].firstMatch
            XCTAssertTrue(add.waitForExistence(timeout: 10), size)
            sleep(1)
            tapMiddle(of: add)
            XCTAssertTrue(app.navigationBars["Add Item"].waitForExistence(timeout: 5), size)
        }
    }

    func testTrySampleItemsCanBeReachedAndTapped() {
        for size in sizes {
            launch(["-uiTesting"] + kitchen, textSize: size)
            let samples = app.buttons["Try Sample Items"]
            let add = app.buttons["Add Item"].firstMatch
            XCTAssertTrue(add.waitForExistence(timeout: 10), size)
            for _ in 0..<5 where !(samples.exists && samples.frame.maxY < add.frame.minY) {
                app.swipeUp(velocity: .slow)
                sleep(1)
            }
            XCTAssertTrue(samples.exists, size)
            tapMiddle(of: samples)
            XCTAssertTrue(element(containing: "Sample kitchen").waitForExistence(timeout: 5), size)
        }
    }

    func testUndoBringsBackTheLastFood() {
        let onDisk = kitchen + ["-uiTestingDiskStore"]
        for size in sizes {
            launch(onDisk + ["-resetStore"])
            openNewProductForm()
            type("Oats", into: app.textFields["Item name, e.g. Protein Granola"])
            app.navigationBars["New Item"].buttons["Save"].tap()
            XCTAssertTrue(row("Oats").waitForExistence(timeout: 8), size)
            sleep(3) // Let the save reach the file before the restart.

            launch(onDisk, textSize: size)
            scrollTo(row("Oats"))
            row("Oats").tap()
            let used = app.buttons["Used Up"].firstMatch
            _ = used.waitForExistence(timeout: 5)
            scrollTo(used)
            used.tap()
            let undo = app.buttons["Undo"].firstMatch
            XCTAssertTrue(undo.waitForExistence(timeout: 5), size)
            tapMiddle(of: undo)
            sleep(1)
            scrollTo(row("Oats"), maxSwipes: 3)
            XCTAssertTrue(row("Oats").exists, size)
            XCTAssertFalse(element(containing: "Sample kitchen").exists, size)
        }
        launch(onDisk + ["-resetStore"]) // Leave no food behind.
    }

    // "Nothing in the Freezer" must leave the place filter usable, or there is no way back.
    func testPlaceFilterWorksOverAnEmptyPlace() {
        let onDisk = kitchen + ["-uiTestingDiskStore"]
        launch(onDisk + ["-resetStore"])
        openNewProductForm()
        type("Oats", into: app.textFields["Item name, e.g. Protein Granola"])
        app.navigationBars["New Item"].buttons["Save"].tap()
        XCTAssertTrue(row("Oats").waitForExistence(timeout: 8))
        sleep(3)
        for size in sizes {
            launch(onDisk, textSize: size)
            let freezer = app.buttons["Freezer"].firstMatch
            XCTAssertTrue(app.buttons["Add Item"].firstMatch.waitForExistence(timeout: 8), size)
            bringAboveAddButton(freezer) // At the largest size the row doesn't exist until scrolled to.
            XCTAssertTrue(freezer.exists, size)
            tapMiddle(of: freezer)
            XCTAssertTrue(element(containing: "Nothing in the Freezer").waitForExistence(timeout: 5), size)
            sleep(1)
            let all = app.buttons["All"].firstMatch
            bringAboveAddButton(all)
            tapMiddle(of: all)
            XCTAssertTrue(element(containing: "Nothing in the Freezer").waitForNonExistence(timeout: 5), size)
        }
        launch(onDisk + ["-resetStore"])
    }

    func testPreviousDayWorksInAnEmptyFoodLog() {
        for size in sizes {
            launch(["-uiTesting", "-remindersEnabled", "NO", "-hasCompletedOnboarding", "YES", "-appMode", "fitness"], textSize: size)
            let previous = app.buttons["Previous Day"].firstMatch
            let next = app.buttons["Next Day"].firstMatch
            // Only getting to the tab may be retried: the first tap after launch can be lost.
            tap(app.tabBars.buttons["Log"], until: previous)
            XCTAssertTrue(app.staticTexts["Nothing logged today"].waitForExistence(timeout: 5), size)
            XCTAssertTrue(previous.isHittable, size)
            XCTAssertGreaterThanOrEqual(min(previous.frame.width, previous.frame.height), 44, size)
            XCTAssertFalse(next.isEnabled, size)
            sleep(1)
            tapMiddle(of: previous) // Once, and it has to work: this is what's being tested.
            XCTAssertTrue(app.staticTexts["Yesterday"].waitForExistence(timeout: 5), size)
            // The log below is now yesterday's, and there's a way back.
            XCTAssertTrue(app.staticTexts["Nothing logged"].waitForExistence(timeout: 5), size)
            XCTAssertFalse(app.staticTexts["Nothing logged today"].exists, size)
            XCTAssertTrue(next.isEnabled, size)
        }
    }
}
