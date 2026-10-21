//
//  ScreenshotTour.swift
//  Pantry PingUITests
//

import XCTest

// Visits every main screen with sample data and saves screenshots for design review.
final class ScreenshotTour: PantryPingUITestCase {
    func testTour() {
        loadSamples()
        keepScreenshot(named: "01 Kitchen")

        tap(app.buttons["Saved Products"], until: app.navigationBars["Saved Products"])
        keepScreenshot(named: "02 Saved products")
        app.buttons["Done"].tap()
        tap(app.buttons["Settings"], until: app.navigationBars["Settings"])
        keepScreenshot(named: "03 Settings")
        app.buttons["Done"].tap()

        tap(app.buttons["Meals"].firstMatch, until: row("Chicken Rice Bowls"))
        keepScreenshot(named: "04 Meals")
        tap(row("Chicken Rice Bowls"), until: app.navigationBars["Chicken Rice Bowls"])
        keepScreenshot(named: "05 Meal detail")
        tap(app.navigationBars.buttons["Edit"], until: app.navigationBars["Edit Meal"])
        keepScreenshot(named: "05b Edit meal")
        app.navigationBars["Edit Meal"].buttons["Cancel"].tap()

        tap(app.buttons["Log"].firstMatch, until: app.staticTexts["Food Log"])
        keepScreenshot(named: "06 Log")
        tap(app.buttons["Shopping"].firstMatch, until: app.staticTexts["Shopping List"])
        keepScreenshot(named: "07 Shopping")
        tap(app.buttons["History"].firstMatch, until: app.segmentedControls.buttons["Purchases"])
        keepScreenshot(named: "08 History purchases")

        tap(app.buttons["Kitchen"].firstMatch, until: app.navigationBars["Pantry Ping"])
        search("Granola")
        tap(row("Quaker Protein Granola"), until: app.navigationBars["Quaker Protein Granola"])
        keepScreenshot(named: "09 Granola detail")
        // At the largest text sizes the actions start below the fold.
        let useSome = app.buttons["Use Some"]
        scrollTo(useSome)
        tap(useSome, until: app.navigationBars["Use Some"])
        keepScreenshot(named: "09b Use some")
        app.navigationBars["Use Some"].buttons["Cancel"].tap()
        let correct = app.buttons["Correct Amount"]
        scrollTo(correct)
        tap(correct, until: app.navigationBars["Correct Amount"])
        keepScreenshot(named: "09c Correct amount")
        app.navigationBars["Correct Amount"].buttons["Cancel"].tap()
        let history = app.staticTexts["History"]
        scrollTo(history)
        keepScreenshot(named: "10 Granola detail history")

        // The add flow: + menu and the New Item form (dates at the bottom when typed by hand).
        app.navigationBars.buttons.element(boundBy: 0).tap()
        for label in ["Close", "Cancel"] where app.navigationBars.buttons[label].exists {
            app.navigationBars.buttons[label].tap()
        }
        tap(app.buttons["Add Item"].firstMatch, until: app.buttons["New Item"])
        keepScreenshot(named: "11 Add item")
        tap(app.buttons["New Item"], until: app.textFields["Item name, e.g. Protein Granola"])
        keepScreenshot(named: "12 New item form")
    }
}
