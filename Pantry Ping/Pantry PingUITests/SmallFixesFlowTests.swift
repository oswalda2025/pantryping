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
}
