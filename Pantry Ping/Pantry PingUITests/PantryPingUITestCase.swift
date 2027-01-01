//
//  PantryPingUITestCase.swift
//  Pantry PingUITests
//

import XCTest

// Shared setup and helpers for every UI test class. Subclasses inherit them.
class PantryPingUITestCase: XCTestCase {
    var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        // Empty in-memory database, reminders off so no permission alert interrupts,
        // and onboarding treated as done (OnboardingTests covers it separately).
        // Fitness Mode by default, so a mode left over from another test can't leak in.
        app.launchArguments = ["-uiTesting", "-remindersEnabled", "NO", "-hasCompletedOnboarding", "YES", "-appMode", "fitness"]
        app.launch()
    }

    // Rows combine their text for accessibility ("Milk, Fridge, Expires tomorrow"),
    // so find them by how their label starts.
    func row(_ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
    }

    // Any element whose accessibility label contains `text`.
    func element(containing text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    // Taps `button` until `expected` appears. On a busy simulator the first tap right
    // after launch or an animation is occasionally dropped.
    func tap(_ button: XCUIElement, until expected: XCUIElement, attempts: Int = 3) {
        for _ in 0..<attempts {
            if button.waitForExistence(timeout: 5) { button.tap() }
            if expected.waitForExistence(timeout: 5) { return }
        }
        XCTFail("\(expected) never appeared after tapping \(button)")
    }

    // Drags slowly until `element` is clear of the bars at the top and bottom. On a small screen
    // "hittable" isn't enough: the tab bar or the keyboard can take the tap meant for it.
    // The drag is at the left edge, so it can't press a control or open a row.
    func reach(_ element: XCUIElement) {
        for _ in 0..<25 {
            let frame = element.exists ? element.frame : .zero
            if frame.height > 0 && frame.minY > 110 && frame.maxY < app.frame.height - 190 { return }
            let up = frame.height == 0 || frame.minY > 110
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: up ? 0.6 : 0.4))
                .press(forDuration: 0.05,
                       thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: up ? 0.4 : 0.6)),
                       withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        XCTFail("\(element) couldn't be brought clear of the bars")
    }

    // The tests are written with US numbers and dates. A run with "-testRegion DE" (the app
    // stays in English) shows German ones. Spelled out here, not asked of the formatter the
    // app itself uses.
    var isGermanRegion: Bool { Locale.current.region?.identifier == "DE" }

    // "4.5 servings" as the region writes it.
    func regional(_ text: String) -> String {
        isGermanRegion ? text.replacingOccurrences(of: ".", with: ",") : text
    }

    // Scrolls down until `element` is on screen (lists only create visible rows).
    func scrollTo(_ element: XCUIElement, maxSwipes: Int = 8) {
        var swipes = 0
        while !(element.exists && element.isHittable) && swipes < maxSwipes {
            app.swipeUp()
            swipes += 1
        }
    }

    // The same, but back up toward the top. One swipe isn't always enough.
    func scrollUpTo(_ element: XCUIElement, maxSwipes: Int = 8) {
        var swipes = 0
        while !(element.exists && element.isHittable) && swipes < maxSwipes {
            app.swipeDown()
            swipes += 1
        }
    }

    // Types into a field after making sure THIS field has keyboard focus (a keyboard
    // already open for the previous field doesn't count), then closes the keyboard with the
    // app's "Done" button — like a person would before moving to a field hidden behind it.
    func type(_ text: String, into field: XCUIElement) {
        XCTAssertTrue(field.waitForExistence(timeout: 5), "\(field) not found")
        for _ in 0..<4 {
            field.tap()
            if (field.value(forKey: "hasKeyboardFocus") as? Bool) == true { break }
        }
        field.typeText(text)
        dismissKeyboard()
    }

    // Taps the keyboard's "Done" button if it's showing. While the keyboard is still
    // animating, the button can exist with no usable frame, and asking whether it's hittable
    // then fails the test outright — so wait for a real frame first.
    func dismissKeyboard() {
        let done = app.toolbars.buttons["Done"]
        guard done.waitForExistence(timeout: 1) else { return }
        for _ in 0..<10 where done.exists {
            if !done.frame.isEmpty && done.isHittable {
                done.tap()
                return
            }
            usleep(200_000)
        }
    }

    // Search narrows the list so the row is on screen.
    func search(_ text: String) {
        let field = app.searchFields.firstMatch
        // The search bar hides when a long list is scrolled (e.g. at large text sizes).
        if !field.waitForExistence(timeout: 2) { app.swipeDown() }
        tap(field, until: app.keyboards.firstMatch)
        field.typeText(text)
    }

    // Saves a screenshot into the test results, handy for reviewing the design.
    func keepScreenshot(named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    // Opens the sample kitchen, which is never saved. A test that needs food to survive a
    // restart launches with "-seedSamples" (and a disk store) instead.
    // Waits for the first sample row: at the largest text sizes, later ones start off screen.
    func loadSamples() {
        tap(app.buttons["Try Sample Items"], until: row("Strawberries"))
    }

    // Opens "+" → New Product.
    func openNewProductForm() {
        tap(app.buttons["Add Item"].firstMatch, until: app.buttons["New Item"])
        tap(app.buttons["New Item"], until: app.textFields["Item name, e.g. Protein Granola"])
    }

    // A menu-style picker, found by its label (which reads "Unit, servings").
    func picker(_ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "\(label),")).firstMatch
    }

    // Picks `option` from a menu-style picker, then confirms the picker now shows it
    // (on a slow simulator a menu tap is occasionally lost).
    func choose(_ option: String, inPicker picker: XCUIElement) {
        let item = app.buttons.matching(NSPredicate(format: "label == %@", option)).firstMatch
        for _ in 0..<3 {
            tap(picker, until: item)
            item.tap()
            sleep(1)
            if picker.label.hasSuffix(", \(option)") { return }
        }
        XCTFail("Picker never showed \(option); it shows \(picker.label)")
    }
}
