//
//  P1WorkflowFlowTests.swift
//  Pantry PingUITests
//

import XCTest

// The sample kitchen, "Did you eat the rest?", past-date ingredients, and undoing — in the
// real app.
final class P1WorkflowFlowTests: PantryPingUITestCase {
    private let notice = "Sample kitchen: food changes aren't saved."

    private func launch(_ arguments: [String]) {
        app.terminate()
        app.launchArguments = ["-hasCompletedOnboarding", "YES"] + arguments
        app.launch()
    }

    private func openMeal(_ name: String) {
        tap(app.tabBars.buttons["Meals"], until: row(name))
        tap(row(name), until: app.buttons["Eat a Portion"])
    }

    // Opens an item from the Kitchen tab, closing any search and item left open there.
    private func openItem(_ name: String) {
        app.tabBars.buttons["Kitchen"].tap()
        search(name)
        tap(row(name), until: app.buttons["Use Some"])
    }

    private func addIngredient(_ name: String, _ amount: String, unit: String? = nil) {
        for _ in 0..<6 where !app.buttons["Add Ingredient"].isHittable { app.swipeDown() }
        tap(app.buttons["Add Ingredient"], until: app.buttons["From Kitchen"])
        search(name)
        let option = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "\(name),")).firstMatch
        tap(option, until: picker("Unit"))
        type(amount, into: app.textFields["Amount"])
        if let unit { choose(unit, inPicker: picker("Unit")) }
        app.buttons.matching(NSPredicate(format: "label == %@", "Add")).firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Add Ingredient"].waitForNonExistence(timeout: 5))
    }

    // MARK: - Sample kitchen

    // Someone whose food is all used up tries the samples, plays with them, and leaves (or is
    // interrupted). Their own history must be exactly as it was.
    func testTheSampleKitchenNeverTouchesRealData() {
        let disk = ["-uiTestingDiskStore", "-remindersEnabled", "NO", "-appMode", "fitness"]
        launch(disk + ["-resetStore"])
        openNewProductForm()
        type("Oat Milk", into: app.textFields["Item name, e.g. Protein Granola"])
        app.navigationBars["New Item"].buttons["Save"].tap()
        tap(row("Oat Milk"), until: app.buttons["Used Up"])
        app.buttons["Used Up"].tap()

        loadSamples()
        let exit = app.buttons["Exit Sample Kitchen"]
        XCTAssertTrue(element(containing: notice).waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(exit.frame.height, 44)
        XCTAssertLessThanOrEqual(exit.frame.maxY, app.buttons["Settings"].frame.minY,
                                 "The notice must sit above the toolbar, not over it")
        keepScreenshot(named: "Sample kitchen")
        tap(row("Milk"), until: app.buttons["Thrown Away"])
        app.buttons["Thrown Away"].tap()
        XCTAssertTrue(row("Milk").waitForNonExistence(timeout: 5))
        // The notice stays on every tab.
        app.tabBars.buttons["Log"].tap()
        XCTAssertTrue(row("Quaker Protein Granola").exists || element(containing: "Quaker Protein Granola").waitForExistence(timeout: 5))
        XCTAssertTrue(exit.isHittable)
        exit.tap()

        func assertOnlyRealData() {
            XCTAssertTrue(app.staticTexts["Your kitchen is empty"].waitForExistence(timeout: 15))
            XCTAssertFalse(element(containing: notice).exists)
            tap(app.tabBars.buttons["Log"], until: app.staticTexts["Nothing logged today"])
            tap(app.tabBars.buttons["Meals"], until: app.staticTexts["No prepared meals"])
            tap(app.tabBars.buttons["Shopping"], until: app.staticTexts["Your list is empty"])
            tap(app.tabBars.buttons["History"], until: row("Oat Milk"))
            XCTAssertFalse(row("Eggs").exists)
            tap(app.segmentedControls.buttons["Past Items"], until: row("Oat Milk"))
            XCTAssertFalse(row("Milk").exists)
            tap(app.tabBars.buttons["Kitchen"], until: app.buttons["Try Sample Items"])
        }
        assertOnlyRealData()

        // A second visit starts fresh: the milk thrown away before is back, once.
        loadSamples()
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Milk,")).count, 1)

        // Killed while in the sample kitchen, after the automatic save has had time to run.
        sleep(3)
        launch(disk)
        assertOnlyRealData()
    }

    // The question belongs to real food; samples must not use up the one chance to ask it.
    // iOS asks only once per install, so this can only fail on a simulator that hasn't answered.
    func testTheSampleKitchenNeverAsksToSendNotifications() {
        launch(["-uiTesting", "-remindersEnabled", "YES", "-appMode", "fitness"])
        app.buttons["Try Sample Items"].tap()
        let question = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        let asked = question.waitForExistence(timeout: 6)
        if asked { question.buttons.element(boundBy: 0).tap() }
        XCTAssertFalse(asked, "Samples asked for permission to send notifications")
        XCTAssertTrue(row("Strawberries").exists)
    }

    func testTheSampleNoticeWorksAtTheLargestTextSize() {
        launch(["-uiTesting", "-remindersEnabled", "NO", "-appMode", "fitness",
                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        app.buttons["Try Sample Items"].tap()
        let exit = app.buttons["Exit Sample Kitchen"]
        XCTAssertTrue(exit.waitForExistence(timeout: 10))
        keepScreenshot(named: "Sample kitchen at the largest text size")
        XCTAssertGreaterThanOrEqual(exit.frame.height, 44)
        XCTAssertTrue(app.frame.contains(exit.frame))
        XCTAssertLessThanOrEqual(exit.frame.maxY, app.buttons["Settings"].frame.minY)
        exit.tap()
        XCTAssertTrue(exit.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Your kitchen is empty"].waitForExistence(timeout: 5))
    }

    // MARK: - "Did you eat the rest?"

    func testMarkingAMealUsedUpAsksAndLogsTheRestOnce() {
        loadSamples()
        // One of the sample meal's 4 portions was eaten yesterday.
        openMeal("Chicken Rice Bowls")
        let yes = app.buttons["Yes, Log 3 portions as Eaten"]
        tap(app.buttons["Used Up"], until: yes)
        keepScreenshot(named: "Meal: did you eat the rest?")

        // Closing the question changes nothing.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75)).tap()
        XCTAssertTrue(yes.waitForNonExistence(timeout: 5))
        XCTAssertTrue(element(containing: "3 portions left").exists)
        XCTAssertTrue(app.buttons["Eat a Portion"].exists)

        tap(app.buttons["Used Up"], until: yes)
        yes.tap()
        let past = row("Chicken Rice Bowls")
        XCTAssertTrue(past.waitForExistence(timeout: 10))
        XCTAssertTrue(past.label.contains("Used Up"), "Meal label was: \(past.label)")

        app.tabBars.buttons["Log"].tap()
        let entries = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", "Chicken Rice Bowls,"))
        XCTAssertTrue(entries.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(entries.count, 1)
        XCTAssertTrue(entries.firstMatch.label.contains("3 portions"), "Entry: \(entries.firstMatch.label)")
    }

    func testSayingNoLogsNothingForAMeal() {
        loadSamples()
        openMeal("Chicken Rice Bowls")
        let no = app.buttons["No, Just Mark Used Up"]
        tap(app.buttons["Used Up"], until: no)
        tap(no, until: row("Chicken Rice Bowls"))
        XCTAssertTrue(row("Chicken Rice Bowls").label.contains("Used Up"))
        tap(app.tabBars.buttons["Log"], until: element(containing: "Quaker Protein Granola"))
        XCTAssertFalse(element(containing: "Chicken Rice Bowls").exists)
    }

    func testCasualModeFinishesAMealWithoutAsking() {
        launch(["-uiTesting", "-remindersEnabled", "NO", "-appMode", "casual"])
        loadSamples()
        openMeal("Chicken Rice Bowls")
        app.buttons["Used Up"].tap()
        let past = row("Chicken Rice Bowls")
        XCTAssertTrue(past.waitForExistence(timeout: 10))
        XCTAssertTrue(past.label.contains("Used Up"), "Meal label was: \(past.label)")
    }

    // One banana with known calories used to leave the kitchen without a word.
    func testASinglePieceWithKnownNutritionAsks() {
        openNewProductForm()
        type("Banana", into: app.textFields["Item name, e.g. Protein Granola"])
        tap(app.buttons["Serving & Nutrition"].firstMatch, until: app.textFields["Serving size"])
        type("1", into: app.textFields["Serving size"])
        choose("pieces", inPicker: picker("Serving unit"))
        type("105", into: app.textFields["Calories"])
        // Choosing a serving size clears the default "1 piece", so it's entered again.
        reach(app.textFields["Package size"])
        type("1", into: app.textFields["Package size"])
        app.navigationBars["New Item"].buttons["Save"].tap()

        let banana = row("Banana")
        XCTAssertTrue(banana.waitForExistence(timeout: 10))
        banana.swipeRight()
        let yes = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Yes, Log 1 piece")).firstMatch
        tap(app.buttons["Used Up"], until: yes)
        yes.tap()
        tap(app.tabBars.buttons["Log"], until: element(containing: "Banana"))
        XCTAssertTrue(element(containing: "105 kcal").exists)
    }

    // MARK: - Meals from past-date ingredients

    func testPastDateIngredientsWarnEverywhereAndRiskyOnesGetNoSuggestedDate() {
        loadSamples()
        makePastaBakePastItsDate()

        tap(app.tabBars.buttons["Meals"], until: app.buttons["New Meal Prep"].firstMatch)
        tap(app.buttons["New Meal Prep"].firstMatch, until: app.textFields["Meal name, e.g. Chicken Rice Bowls"])
        let warning = element(containing: "past their date")
        let suggestion = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Use Suggestion")).firstMatch
        let toggle = app.switches["Use-by date"]

        // Strawberries past their date: a warning, wherever the meal is stored.
        addIngredient("Strawberries", "1")
        scrollTo(suggestion)
        XCTAssertTrue(warning.exists)
        for place in ["Freezer", "Pantry", "Fridge"] {
            for _ in 0..<4 where !app.segmentedControls.buttons[place].isHittable { app.swipeDown() }
            app.segmentedControls.buttons[place].tap()
            XCTAssertTrue(warning.waitForExistence(timeout: 5), "No warning for a \(place) meal")
        }
        scrollTo(suggestion)
        suggestion.tap()
        scrollTo(toggle)
        XCTAssertEqual(toggle.value as? String, "1")

        // Old leftovers added afterwards: the suggested date goes, and no new one is offered.
        addIngredient("Pasta Bake", "1")
        scrollTo(toggle)
        keepScreenshot(named: "Meal from risky ingredients")
        XCTAssertEqual(toggle.value as? String, "0")
        XCTAssertFalse(suggestion.exists)
        for _ in 0..<2 where !warning.exists { app.swipeDown() }
        XCTAssertTrue(element(containing: "no date is suggested").exists)
    }

    // Makes a meal today, stored in the fridge with the suggested date.
    private func makeMealWithSuggestedDate(_ ingredient: String, _ amount: String, unit: String? = nil) {
        tap(app.tabBars.buttons["Meals"], until: app.buttons["New Meal Prep"].firstMatch)
        tap(app.buttons["New Meal Prep"].firstMatch, until: app.textFields["Meal name, e.g. Chicken Rice Bowls"])
        type("Sunday Bake", into: app.textFields["Meal name, e.g. Chicken Rice Bowls"])
        addIngredient(ingredient, amount, unit: unit)
        type("2", into: app.textFields["Portions"])
        let suggestion = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Use Suggestion")).firstMatch
        scrollTo(suggestion)
        suggestion.tap()
        app.navigationBars["New Meal Prep"].buttons["Save"].tap()
        XCTAssertTrue(row("Sunday Bake").waitForExistence(timeout: 10))
    }

    private func makePastaBakePastItsDate() {
        openItem("Pasta Bake")
        tap(app.buttons["Edit"], until: app.switches["Use-by date"])
        pickYesterday()
        app.buttons["Save"].tap()
        XCTAssertTrue(element(containing: "Past date").waitForExistence(timeout: 10))
    }

    private func editMeal() {
        tap(app.tabBars.buttons["Meals"], until: row("Sunday Bake"))
        tap(row("Sunday Bake"), until: app.buttons["Eat a Portion"])
        tap(app.buttons["Edit"], until: app.navigationBars["Edit Meal"])
    }

    private func store(in place: String) {
        let button = app.segmentedControls.buttons[place]
        for _ in 0..<6 where !(button.exists && button.isHittable) { app.swipeUp() }
        for _ in 0..<6 where !(button.exists && button.isHittable) { app.swipeDown() }
        button.tap()
        sleep(1)
    }

    // Moving a meal to the freezer and back brings its date back, but not a suggested one when
    // old leftovers were added in between.
    func testASuggestedDateDoesNotComeBackBesideARiskyIngredient() {
        loadSamples()
        makePastaBakePastItsDate()
        makeMealWithSuggestedDate("Rice", "90", unit: "g")
        editMeal()
        store(in: "Freezer")
        addIngredient("Pasta Bake", "1")
        store(in: "Fridge")
        let toggle = app.switches["Use-by date"]
        scrollTo(toggle)
        XCTAssertTrue(element(containing: "no date is suggested").exists)
        XCTAssertEqual(toggle.value as? String, "0")
    }

    // The leftovers' date was corrected after the meal was saved. Opening the meal mustn't
    // change its saved date, but must say not to rely on it.
    func testASavedSuggestedDateIsCalledUnreliableWhenAnIngredientWasPastItsDate() {
        loadSamples()
        makeMealWithSuggestedDate("Pasta Bake", "0.5")
        makePastaBakePastItsDate()
        editMeal()
        let toggle = app.switches["Use-by date"]
        scrollTo(toggle)
        keepScreenshot(named: "Saved suggested date, risky ingredient")
        XCTAssertTrue(element(containing: "don't rely on it").exists)
        XCTAssertFalse(element(containing: "no date is suggested").exists)
        XCTAssertEqual(toggle.value as? String, "1")
    }

    // In and out of the sample kitchen as fast as taps go.
    func testLeavingAndReenteringTheSampleKitchenQuickly() {
        for _ in 0..<6 {
            app.buttons["Try Sample Items"].tap()
            app.buttons["Exit Sample Kitchen"].tap()
        }
        XCTAssertTrue(app.staticTexts["Your kitchen is empty"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.state, .runningForeground)
    }

    // Changes the open form's use-by date to yesterday in the calendar.
    private func pickYesterday() {
        let toggle = app.switches["Use-by date"]
        scrollTo(toggle)
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: .now)!
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = isGermanRegion ? "EEEE, d. MMMM" : "EEEE, MMMM d"
        // The calendar opens on the item's date, which can be in a later month.
        let dayButton = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", format.string(from: yesterday))).firstMatch
        let previousMonth = app.buttons["Previous Month"].firstMatch
        tap(app.datePickers.firstMatch.buttons.firstMatch, until: previousMonth)
        for _ in 0..<2 where !dayButton.exists { previousMonth.tap(); sleep(1) }
        keepScreenshot(named: "Picking yesterday")
        XCTAssertTrue(dayButton.exists)
        dayButton.tap()
        // Closes the calendar; the form's title bar does nothing when tapped.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.97)).tap()
        XCTAssertTrue(previousMonth.waitForNonExistence(timeout: 5))
    }

    // MARK: - Undoing

    // The rice was corrected to a smaller package, so the 90 g can't go back: say so and stay.
    func testAMealPrepThatCannotBeUndoneSaysWhyAndStays() {
        loadSamples()
        tap(app.tabBars.buttons["Meals"], until: app.buttons["New Meal Prep"].firstMatch)
        tap(app.buttons["New Meal Prep"].firstMatch, until: app.textFields["Meal name, e.g. Chicken Rice Bowls"])
        type("Rice Salad", into: app.textFields["Meal name, e.g. Chicken Rice Bowls"])
        addIngredient("Rice", "90", unit: "g")
        type("2", into: app.textFields["Portions"])
        app.navigationBars["New Meal Prep"].buttons["Save"].tap()
        XCTAssertTrue(row("Rice Salad").waitForExistence(timeout: 10))

        openItem("Rice")
        correctRiceSize("730")

        openMeal("Rice Salad")
        let undo = app.buttons["Undo Meal Prep"].firstMatch
        scrollTo(undo)
        undoMealPrep(undo)

        let problem = app.alerts["Couldn't Undo Meal Prep"]
        XCTAssertTrue(problem.waitForExistence(timeout: 5))
        XCTAssertTrue(problem.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "package size")).firstMatch.exists)
        keepScreenshot(named: "Meal prep that can't be undone")
        problem.buttons["OK"].tap()
        XCTAssertTrue(app.navigationBars["Rice Salad"].exists, "It must stay on the meal")

        // With the package size put right, the same button works and closes the meal.
        // The Kitchen tab still shows the rice.
        app.tabBars.buttons["Kitchen"].tap()
        correctRiceSize("1000")
        app.tabBars.buttons["Meals"].tap()
        scrollTo(undo)
        undoMealPrep(undo)
        XCTAssertTrue(app.navigationBars["Rice Salad"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(row("Chicken Rice Bowls").waitForExistence(timeout: 5))
        XCTAssertFalse(row("Rice Salad").exists)
    }

    private func correctRiceSize(_ grams: String) {
        tap(app.buttons["Correct Amount"], until: app.textFields["Corrected package size"])
        type(grams, into: app.textFields["Corrected package size"])
        app.navigationBars["Correct Amount"].buttons["Save"].tap()
        XCTAssertTrue(app.navigationBars["Correct Amount"].waitForNonExistence(timeout: 5))
    }

    // Taps "Undo Meal Prep", then the question's own button rather than the one behind it.
    private func undoMealPrep(_ button: XCUIElement) {
        button.tap()
        let confirm = app.buttons.matching(NSPredicate(format: "label == %@", "Undo Meal Prep"))
        XCTAssertTrue(confirm.element(boundBy: 1).waitForExistence(timeout: 5))
        confirm.allElementsBoundByIndex.first { $0.isHittable }?.tap()
    }

    // The sample meal is partly eaten: there's no button, and the screen says why.
    func testAPartlyEatenMealExplainsWhyItCannotBeUndone() {
        loadSamples()
        openMeal("Chicken Rice Bowls")
        let reason = element(containing: "Some of this meal has been eaten")
        scrollTo(reason)
        XCTAssertTrue(reason.exists)
        XCTAssertFalse(app.buttons["Undo Meal Prep"].exists)
    }

    // Swipe → Undo on a use that isn't eating: 180 g of rice went into the sample meal.
    func testUndoingAMealPrepUsePutsTheAmountBack() {
        loadSamples()
        openItem("Rice")
        XCTAssertTrue(element(containing: "820 g").waitForExistence(timeout: 5))
        let use = element(containing: "Used in meal prep")
        scrollTo(use)
        use.swipeLeft()
        tap(app.buttons["Undo"].firstMatch, until: app.buttons["Undo This Use"])
        XCTAssertTrue(element(containing: "Put 180 g").exists)
        XCTAssertTrue(element(containing: "keeps its ingredient list").exists)
        keepScreenshot(named: "Undo a meal-prep use")
        app.buttons["Undo This Use"].tap()
        XCTAssertTrue(use.waitForNonExistence(timeout: 5))
        // All 1000 g is there again: 45 g a serving.
        let amount = element(containing: regional("22.22 servings left"))
        for _ in 0..<6 where !amount.exists { app.swipeDown() }
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
    }

    // MARK: - Unknown purchase dates

    private func lookUp(_ code: String) {
        tap(app.buttons["Add Item"].firstMatch, until: app.buttons["Scan Barcode"])
        tap(app.buttons["Scan Barcode"], until: app.textFields["Barcode number"])
        type(code, into: app.textFields["Barcode number"])
        app.buttons["Look Up"].tap()
    }

    // A barcode nobody knows, typed in under a name that's already saved. "Buy it again" is
    // still a scan, so it must still ask for a date.
    func testBuyingASavedProductAgainAfterAScanStillNeedsADate() {
        launch(["-uiTesting", "-remindersEnabled", "NO", "-appMode", "fitness", "-stubFoodLookup"])
        openNewProductForm()
        type("Oat Milk", into: app.textFields["Item name, e.g. Protein Granola"])
        app.navigationBars["New Item"].buttons["Save"].tap()
        XCTAssertTrue(row("Oat Milk").waitForExistence(timeout: 10))

        lookUp("000000000017")
        XCTAssertTrue(element(containing: "wasn't found").waitForExistence(timeout: 10))
        type("Oat Milk", into: app.textFields["Item name, e.g. Protein Granola"])
        let offer = element(containing: "already saved")
        // It can also exist while hidden behind the title bar, where a tap doesn't reach it.
        let titleBar = app.navigationBars["New Item"]
        for _ in 0..<3 where !offer.exists || offer.frame.minY < titleBar.frame.maxY { app.swipeDown() }
        tap(offer, until: app.navigationBars["Buy Again"])
        let save = app.navigationBars["Buy Again"].buttons["Save"]
        XCTAssertFalse(save.isEnabled)
        XCTAssertTrue(element(containing: "Enter when you bought this item").exists)
        app.buttons["+2 weeks"].tap()
        XCTAssertTrue(save.isEnabled)
        save.tap()

        let cartons = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Oat Milk"))
        XCTAssertTrue(cartons.element(boundBy: 1).waitForExistence(timeout: 10))
        tap(app.tabBars.buttons["History"], until: app.staticTexts["Purchase Date Not Entered"])

        // The barcode now belongs to the saved product, and scanning it still needs a date.
        tap(app.tabBars.buttons["Kitchen"], until: app.buttons["Add Item"].firstMatch)
        lookUp("000000000017")
        XCTAssertTrue(app.navigationBars["Buy Again"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.navigationBars["Buy Again"].buttons["Save"].isEnabled)
    }

    // Saving the edit form without touching the purchase date must not turn it into today.
    func testEditingAnItemKeepsItsPurchaseDateUnknown() {
        launch(["-uiTesting", "-remindersEnabled", "NO", "-appMode", "fitness", "-stubFoodLookup"])
        lookUp("016000275287")
        XCTAssertTrue(app.buttons["+2 weeks"].waitForExistence(timeout: 10))
        app.buttons["+2 weeks"].tap()
        app.navigationBars["New Item"].buttons["Save"].tap()
        tap(row("Cheerios"), until: app.buttons["Use Some"])

        tap(app.buttons["Edit"], until: app.navigationBars["Edit Cheerios"])
        let toggle = app.switches["Purchase date"]
        scrollTo(toggle)
        XCTAssertEqual(toggle.value as? String, "0")
        type("Top shelf", into: app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue == %@", "Notes")).firstMatch)
        app.navigationBars["Edit Cheerios"].buttons["Save"].tap()
        XCTAssertTrue(app.navigationBars["Edit Cheerios"].waitForNonExistence(timeout: 5))

        let purchased = element(containing: "Purchased")
        scrollTo(purchased)
        XCTAssertTrue(element(containing: "Not entered").exists)
        let notes = element(containing: "Top shelf")
        scrollTo(notes)
        XCTAssertTrue(notes.exists, "The edit itself was saved")
    }
}
